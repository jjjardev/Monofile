import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../encrypted_backup.dart';
import '../export_block.dart';
import '../step_row.dart';
import '../models.dart';
import '../storage.dart';
import '../theme/app_tokens.dart';
import 'community_store_screen.dart';
import 'history_screen.dart';
import 'onboarding_screen.dart';
import 'prompt_kit_screen.dart';
import 'runner.dart';
import 'settings_screen.dart';

class IntakePayload {
  final String text;
  final String source;
  const IntakePayload(this.text, this.source);
}

String newUuid() {
  final r = Random.secure();
  final bytes = List<int>.generate(16, (_) => r.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

class LibraryScreen extends StatefulWidget {
  final MonofileStore store;
  final ValueNotifier<IntakePayload?> intake;
  // Home-screen shortcut and notification taps (rev5): set by the
  // host to a Monofile app UUID; the library opens that app.
  final ValueNotifier<String?>? openApp;
  const LibraryScreen({
    super.key,
    required this.store,
    required this.intake,
    this.openApp,
  });

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  final _search = TextEditingController();
  String _query = '';
  bool _busy = false;

  MonofileStore get store => widget.store;

  @override
  void initState() {
    super.initState();
    _sortMode = store.sortMode; // persisted choice
    _libraryGrid = store.prefs.libraryGrid;
    widget.intake.addListener(_onIntake);
    widget.openApp?.addListener(_onOpenAppRequest);
    // Cold start from a shortcut or notification can arrive before
    // the first frame; the post-frame callback picks it up.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _maybeShowOnboarding();
      _onOpenAppRequest();
    });
  }

  bool _onboardingVisible = false;

  /// First-launch welcome guide: pushed over the always-
  /// mounted library. Intake wins: a cold-start payload already in
  /// the notifier (or queued) suppresses the guide for this session,
  /// and live intents queue behind it (see _drainIntake pause).
  Future<void> _maybeShowOnboarding() async {
    if (store.prefs.onboardingDone) return;
    if (widget.intake.value != null || _intakeQueue.isNotEmpty) return;
    await _openOnboarding(replay: false);
  }

  Future<void> _openOnboarding({required bool replay}) async {
    if (!mounted || _onboardingVisible) return;
    _onboardingVisible = true;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => OnboardingScreen(
          replay: replay,
          onFinish: () {
            if (!replay) unawaited(store.setOnboardingDone(true));
          },
        ),
      ),
    );
    _onboardingVisible = false;
    _drainIntake(); // resume anything queued while the guide was open
  }

  @override
  void dispose() {
    widget.intake.removeListener(_onIntake);
    widget.openApp?.removeListener(_onOpenAppRequest);
    _search.dispose();
    super.dispose();
  }

  // Shortcut or notification tap for one named app (rev5). Consumes
  // the request once; a deleted app lands back on the library with a
  // plain message instead of a dead tap.
  Future<void> _onOpenAppRequest() async {
    final uuid = widget.openApp?.value;
    if (uuid == null || uuid.isEmpty) return;
    widget.openApp!.value = null;
    AppMeta? found;
    for (final a in store.apps) {
      if (a.uuid == uuid) {
        found = a;
        break;
      }
    }
    if (!mounted) return;
    if (found == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('That app is no longer in your library.')),
      );
      return;
    }
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => RunnerScreen(store: store, app: found!),
      ),
    );
    if (mounted) setState(() {});
  }

  final List<IntakePayload> _intakeQueue = [];
  bool _draining = false;

  void _onIntake() {
    final p = widget.intake.value;
    if (p == null) return;
    widget.intake.value = null;
    // The too-large sentinel queues like any payload:
    // while the welcome guide is open, _drainIntake stays paused and
    // the error dialog appears after, never on top of the guide.
    if (p.source != '__error_too_large__' && p.text.trim().isEmpty) return;
    _intakeQueue.add(p);
    _drainIntake();
  }

  // Sequential queue: a second delivery while one import is open waits
  // its turn instead of being dropped by the busy guard (F3 follow-up).
  // Paused while the welcome guide is visible: payloads queue and
  // drain when it closes.
  Future<void> _drainIntake() async {
    if (_draining || _onboardingVisible) return;
    _draining = true;
    while (_intakeQueue.isNotEmpty) {
      final p = _intakeQueue.removeAt(0);
      if (p.source == '__error_too_large__') {
        await _errorDialog(
          'File too large',
          'That shared file is larger than the 32 MB limit. Nothing was installed.',
        );
        continue;
      }
      await _importText(p.text, p.source);
    }
    _draining = false;
  }

  int _sortMode = 0; // 0 recent, 1 A-Z, 2 recently added
  bool _libraryGrid = false; // persisted grid/list showcase

  List<AppMeta> get _visible {
    final q = _query.trim().toLowerCase();
    // Lowercase once per computation: the former comparator
    // allocated fresh toLowerCase() strings inside every comparison.
    final lowerName = {
      for (final a in store.apps) a.uuid: a.name.toLowerCase(),
    };
    final list =
        store.apps.where((a) {
          if (q.isEmpty) return true;
          return lowerName[a.uuid]!.contains(q) ||
              a.format.toLowerCase().contains(q) ||
              a.tags.any((t) => t.toLowerCase().contains(q));
        }).toList()..sort((a, b) {
          // Pinned apps always stay on top, within every sort.
          if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
          if (_sortMode == 1) {
            return lowerName[a.uuid]!.compareTo(lowerName[b.uuid]!);
          }
          if (_sortMode == 2) {
            return b.createdAt.compareTo(a.createdAt);
          }
          final byOpened = b.lastOpenedAt.compareTo(a.lastOpenedAt);
          if (byOpened != 0) return byOpened;
          return lowerName[a.uuid]!.compareTo(lowerName[b.uuid]!);
        });
    return list;
  }

  Future<void> _importFromFile() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['html', 'htm', 'py', 'txt', 'bak'],
    );
    final f = files.isEmpty ? null : files.single;
    if (f == null || !mounted) return;
    // Reject oversized files from metadata BEFORE reading them.
    // Unified 32 MB limit: an export-with-data of a
    // large app DB must be re-importable through every path.
    final knownSize = f.path != null ? await File(f.path!).length() : 0;
    if (knownSize > kMaxIntakeBytes) {
      await _errorDialog(
        'File too large',
        'This file is larger than the 32 MB limit. Nothing was installed.',
      );
      return;
    }
    // Streamed counted read: the cap is enforced DURING the
    // read, never after materializing a potentially huge file.
    final Uint8List bytes;
    if (f.path != null) {
      final out = BytesBuilder(copy: false);
      var total = 0;
      await for (final chunk in File(f.path!).openRead()) {
        total += chunk.length;
        if (total > kMaxIntakeBytes) {
          await _errorDialog(
            'File too large',
            'This file is larger than the 32 MB limit. Nothing was installed.',
          );
          return;
        }
        out.add(chunk);
      }
      bytes = out.takeBytes();
    } else {
      bytes = await f.readAsBytes();
      if (bytes.length > kMaxIntakeBytes) {
        await _errorDialog(
          'File too large',
          'This file is larger than the 32 MB limit. Nothing was installed.',
        );
        return;
      }
    }
    final text = utf8.decode(bytes, allowMalformed: true);
    if (text.trim().isEmpty) {
      await _errorDialog(
        'Empty file',
        'That file has no text in it, so there is nothing to install.',
      );
      return;
    }
    // Enqueue through the notifier: sequential with share
    // intents, never dropped while another import is busy.
    widget.intake.value = IntakePayload(text, 'file: ${f.name}');
  }

  Future<void> _importFromPaste() async {
    final controller = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Paste AI output'),
        content: SizedBox(
          width: dialogWidth(ctx),
          height: dialogMaxHeight(context, fraction: 0.85),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Paste the AI\'s whole reply here. Monofile removes its self-check '
                'notes, the lines that mark where the file starts and ends, and '
                'any words before or after the file. Only the app file is installed.',
              ),
              const SizedBox(height: AppSpacing.md),
              Expanded(
                child: TextField(
                  controller: controller,
                  maxLines: null,
                  expands: true,
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: 'Paste app file',
                    hintText: 'Paste the complete app file from your AI…',
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: controller,
            builder: (_, v, _) => FilledButton(
              onPressed: v.text.trim().isEmpty
                  ? null
                  : () => Navigator.pop(ctx, controller.text),
              child: const Text('Check this app'),
            ),
          ),
        ],
      ),
    );
    controller.dispose();
    // Byte-accurate cap: UTF-16 char count undercounts UTF-8
    // bytes by up to 4x, so measure the encoded form.
    if (text != null &&
        (text.length > kMaxIntakeBytes ||
            utf8.encode(text).length > kMaxIntakeBytes) &&
        mounted) {
      await _errorDialog(
        'Paste too large',
        'That paste is larger than the 32 MB limit. Nothing was installed.',
      );
      return;
    }
    if (text != null && text.trim().isNotEmpty && mounted) {
      widget.intake.value = IntakePayload(text, 'pasted');
    }
  }

  /// Create-password dialog: length hint only, confirm
  /// match, eye toggles, mandatory forgotten-password warning.
  /// Returns the password, or null on cancel.
  Future<String?> _askBackupPassword() async {
    final pw = TextEditingController();
    final confirm = TextEditingController();
    var obscure1 = true;
    var obscure2 = true;
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Protect this backup'),
          content: SizedBox(
            width: dialogWidth(ctx),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: dialogMaxHeight(ctx, fraction: 0.85),
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'If you forget this password, this backup cannot be recovered - Monofile does not keep a copy of it.',
                    ),
                    const SizedBox(height: AppSpacing.md),
                    ValueListenableBuilder<TextEditingValue>(
                      valueListenable: pw,
                      builder: (context, v, child) {
                        final len = v.text.length;
                        final hint = len < 8
                            ? 'Use at least 8 characters - a short phrase you can remember works well.'
                            : len < 12
                            ? 'Okay, but longer is safer.'
                            : '12 characters or more.';
                        return TextField(
                          controller: pw,
                          autofocus: true,
                          textInputAction: TextInputAction.next,
                          obscureText: obscure1,
                          enableSuggestions: false,
                          autocorrect: false,
                          decoration: InputDecoration(
                            labelText: 'Password',
                            helperText: hint,
                            border: const OutlineInputBorder(),
                            suffixIcon: IconButton(
                              icon: Icon(
                                obscure1
                                    ? Icons.visibility
                                    : Icons.visibility_off,
                              ),
                              tooltip: obscure1
                                  ? 'Show password'
                                  : 'Hide password',
                              onPressed: () =>
                                  setDialogState(() => obscure1 = !obscure1),
                            ),
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: AppSpacing.md),
                    ValueListenableBuilder<TextEditingValue>(
                      valueListenable: confirm,
                      builder: (context, v, child) {
                        final mismatch = v.text.isNotEmpty && v.text != pw.text;
                        return TextField(
                          controller: confirm,
                          textInputAction: TextInputAction.done,
                          obscureText: obscure2,
                          enableSuggestions: false,
                          autocorrect: false,
                          decoration: InputDecoration(
                            labelText: 'Confirm password',
                            errorText: mismatch
                                ? "Those passwords do not match"
                                : null,
                            border: const OutlineInputBorder(),
                            suffixIcon: IconButton(
                              icon: Icon(
                                obscure2
                                    ? Icons.visibility
                                    : Icons.visibility_off,
                              ),
                              tooltip: obscure2
                                  ? 'Show confirm password'
                                  : 'Hide confirm password',
                              onPressed: () =>
                                  setDialogState(() => obscure2 = !obscure2),
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: pw,
              builder: (context, v1, child) =>
                  ValueListenableBuilder<TextEditingValue>(
                    valueListenable: confirm,
                    builder: (context, v2, child) => FilledButton(
                      onPressed: (v1.text.length >= 8 && v1.text == v2.text)
                          ? () => Navigator.pop(ctx, pw.text)
                          : null,
                      child: const Text('Protect backup'),
                    ),
                  ),
            ),
          ],
        ),
      ),
    );
    pw.dispose();
    confirm.dispose();
    return result;
  }

  /// Unlock dialog loop for .bak intake: retries on wrong password
  /// until correct or cancelled. Returns plaintext or null.
  Future<String?> _unlockBackupText(String rawText) async {
    final BakEnvelope env;
    try {
      env = parseBakEnvelope(rawText);
    } on FormatException {
      if (mounted) {
        await _errorDialog(
          'Damaged backup',
          'This backup file looks damaged or incomplete. Ask the sender to export it again. Nothing was installed.',
        );
      }
      return null;
    }
    final bytes = utf8.encode(rawText);
    String? errorText;
    while (mounted) {
      final controller = TextEditingController();
      var obscure = true;
      if (!mounted) return null;
      final password = await showDialog<String>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: Text('Unlock ${env.appName} backup'),
            content: SizedBox(
              width: dialogWidth(ctx),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: dialogMaxHeight(ctx, fraction: 0.85),
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Created ${_fmtDate(env.createdAt)}'),
                      const SizedBox(height: AppSpacing.md),
                      TextField(
                        controller: controller,
                        obscureText: obscure,
                        enableSuggestions: false,
                        autocorrect: false,
                        autofocus: true,
                        decoration: InputDecoration(
                          labelText: 'Backup password',
                          errorText: errorText,
                          border: const OutlineInputBorder(),
                          suffixIcon: IconButton(
                            icon: Icon(
                              obscure ? Icons.visibility : Icons.visibility_off,
                            ),
                            tooltip: obscure
                                ? 'Show password'
                                : 'Hide password',
                            onPressed: () =>
                                setDialogState(() => obscure = !obscure),
                          ),
                        ),
                        onSubmitted: (v) => Navigator.pop(ctx, v),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: controller,
                builder: (context, v, child) => FilledButton(
                  onPressed: v.text.isEmpty
                      ? null
                      : () => Navigator.pop(ctx, controller.text),
                  child: const Text('Unlock'),
                ),
              ),
            ],
          ),
        ),
      );
      controller.dispose();
      if (password == null || !mounted) return null;
      try {
        return await restoreFromBytesIsolated(bytes, password);
      } on BakAuthException {
        errorText =
            "That password did not unlock this backup. Check it and try again, or cancel. Nothing was installed.";
      } on FormatException {
        if (mounted) {
          await _errorDialog(
            'Damaged backup',
            'This backup file looks damaged or incomplete. Ask the sender to export it again. Nothing was installed.',
          );
        }
        return null;
      }
    }
    return null;
  }

  String _fmtDate(DateTime d) {
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final l = d.toLocal();
    return '${l.day} ${months[l.month - 1]} ${l.year}, '
        '${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}';
  }

  /// Encrypted backup export: password -> produce export ->
  /// size gates -> encrypt in isolate -> write .monofile.bak -> share.
  /// Returns true only when the share actually completed/timed out
  /// into a chosen target (delete-flow safety rule).
  Future<bool> _backupEncrypted(AppMeta meta) async {
    final password = await _askBackupPassword();
    if (password == null || !mounted) return false;
    // Pre-snapshot projection gate (encrypted envelope expands 4/3).
    try {
      final dbF = store.dbFile(meta);
      var projected = await store.codeFile(meta).length();
      if (await dbF.exists()) {
        projected += ((await dbF.length()) * 4 / 3).ceil();
        final wal = File('${dbF.path}-wal');
        if (await wal.exists()) {
          projected += ((await wal.length()) * 4 / 3).ceil();
        }
      }
      if (estimatedBakBytes(projected) > kMaxIntakeBytes - 1024) {
        await _errorDialog(
          'Backup too large',
          "This app's saved data is too large to protect in one encrypted backup file (over the limit another Monofile can open). Export with data instead, or free space inside the app first.",
        );
        return false;
      }
    } catch (_) {}
    BuildContext? busyCtx;
    if (mounted) {
      unawaited(
        showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (dctx) {
            busyCtx = dctx;
            return AlertDialog(
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const CircularProgressIndicator(
                    semanticsLabel: 'Protecting your backup',
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  Semantics(
                    container: true,
                    liveRegion: true,
                    label: 'Protecting your backup',
                    child: const Text('Protecting your backup...'),
                  ),
                ],
              ),
            );
          },
        ),
      );
    }
    ({File file, String mime}) produced;
    Uint8List bakBytes;
    try {
      produced = await _produceExportFile(meta, withData: true);
      final plainBytes = await produced.file.readAsBytes();
      if (estimatedBakBytes(plainBytes.length) > kMaxIntakeBytes - 1024) {
        throw const FormatException(
          "This app's saved data is too large to protect in one encrypted backup file.",
        );
      }
      bakBytes = await backupToBytesIsolated(plainBytes, password, meta.name);
    } catch (e) {
      if (busyCtx != null && busyCtx!.mounted) {
        Navigator.of(busyCtx!).pop();
      }
      if (mounted) {
        await _errorDialog(
          isOutOfSpaceError(e) ? 'Not enough free space' : 'Backup failed',
          e is FormatException
              ? e.message
              : isOutOfSpaceError(e)
              ? 'There is not enough free space to create the backup. Free up some space, then try again.'
              : 'The encrypted backup could not be created. Your app and its saved data are unchanged.\n\nDetails: ${logSafeLine(e)}',
        );
      }
      return false;
    }
    if (busyCtx != null && busyCtx!.mounted) {
      Navigator.of(busyCtx!).pop();
    }
    final dir = store.exportsDir();
    await dir.create(recursive: true);
    final safe = meta.name.replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '_');
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final bakFile = File('${dir.path}/$safe-$stamp.monofile.bak');
    await bakFile.writeAsBytes(bakBytes);
    final shared = await SharePlus.instance
        .share(
          ShareParams(
            files: [XFile(bakFile.path, mimeType: 'application/octet-stream')],
            text: '${meta.name} (Monofile encrypted backup)',
          ),
        )
        .then((r) => r.status == ShareResultStatus.success)
        .timeout(const Duration(seconds: 20), onTimeout: () => true);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            shared
                ? 'Encrypted backup created for ${meta.name}. Keep the password somewhere safe - without it the backup cannot be opened.'
                : 'Share cancelled: nothing was saved outside the app.',
          ),
        ),
      );
    }
    return shared;
  }

  Future<void> _importText(String rawText, String source) async {
    if (_busy) return;
    // Encrypted backup sniff BEFORE the busy dialog: unlock
    // first, then fall through with the plaintext export text so the
    // existing decode/confirm flow applies unchanged.
    var effectiveText = rawText;
    if (isEncryptedBackupText(rawText)) {
      final unlocked = await _unlockBackupText(rawText);
      if (unlocked == null || !mounted) return;
      effectiveText = unlocked;
    }
    setState(() => _busy = true);
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      // Same surface treatment as the upgrade/rollback busy dialogs
      //: theme-surface card, onSurface text: the former
      // bare white-on-scrim label had no surface of its own.
      builder: (_) => AlertDialog(
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(semanticsLabel: 'Installing'),
            const SizedBox(height: AppSpacing.lg),
            Semantics(
              container: true,
              liveRegion: true,
              label: 'Installing',
              child: const Text('Installing…'),
            ),
          ],
        ),
      ),
    );
    try {
      ExportData? embedded;
      var code = effectiveText;
      try {
        // Off-isolate: regex capture + base64 + SHA-256 of a
        // 15MB-class export froze the UI isolate sync, unlike encode
        // which already ran in compute().
        embedded = await compute(decodeExport, effectiveText);
        if (embedded != null) code = stripExportBlock(effectiveText);
      } on FormatException catch (e) {
        if (mounted) {
          Navigator.pop(context);
          await _errorDialog(
            'This file\'s embedded data is corrupt.',
            '${e.message}\nThe app was not installed. Ask the sender to re-export it.',
          );
        }
        return;
      }
      var detected = detectFormat(code);
      if (detected == AppFormat.html || detected == AppFormat.hybrid) {
        code = sanitizeHtmlDocument(code);
      } else if (detected == AppFormat.python) {
        code = sanitizePythonDocument(code);
        detected = detectFormat(code);
      }
      final format = detected;
      final manifest = parseManifest(code);
      final header = parseHeader(code);
      if (manifest != null && !minHostAllowed(manifest.minHost, kHostVersion)) {
        if (mounted) {
          Navigator.pop(context);
          await _errorDialog(
            'This app needs a newer Monofile.',
            'It requires Monofile version ${manifest.minHost} or newer; you have $kHostVersion. Update Monofile, then share the file again.',
          );
        }
        return;
      }
      // Name resolution: manifest name wins unless it is the
      // parser's 'Untitled app' default; then <title>, then the
      // Intent line (case-insensitive key, first segment only,
      // truncated: a whole Intent sentence used to become the name
      // and break identity matching).
      final intent = header.entries
          .where((e) => e.key.toLowerCase() == 'intent')
          .firstOrNull
          ?.value;
      final intentName = intent == null
          ? null
          : (intent.split('\u2014').first.trim().length > 60
                ? '${intent.split('\u2014').first.trim().substring(0, 60)}…'
                : intent.split('\u2014').first.trim());
      final manifestName = manifest?.name;
      final name =
          (manifestName != null &&
              manifestName.trim().isNotEmpty &&
              manifestName != 'Untitled app')
          ? manifestName
          : (titleOf(code) ?? intentName ?? 'Untitled app');
      // Header vs manifest drift note: host reads manifest
      // only; surface a mismatch instead of silently ignoring it.
      final headerMismatches = <String>[];
      if (manifest != null) {
        String? h(String key) => header.entries
            .where((e) => e.key.toLowerCase() == key)
            .firstOrNull
            ?.value
            .trim();
        if (h('app-id') != null &&
            manifest.id != null &&
            h('app-id')!.toLowerCase() != manifest.id!.toLowerCase()) {
          headerMismatches.add('App-Id');
        }
        final hsv = int.tryParse(h('schema-version') ?? '');
        if (hsv != null && hsv != manifest.schemaVersion) {
          headerMismatches.add('Schema-Version');
        }
        if (h('minhost') != null &&
            h('minhost')!.toLowerCase() != manifest.minHost.toLowerCase()) {
          headerMismatches.add('MinHost');
        }
      }
      final hash = sha256.convert(utf8.encode(code)).toString();
      AppMeta? existing;
      // Two-pass identity via the pure matcher:
      // an id match is authoritative and wins over name-only matches.
      final found = findImportMatch(
        store.apps,
        manifestId: manifest?.id,
        name: name,
      );
      existing = found.match;
      var existingById = found.byId;
      if (!mounted) return;
      Navigator.pop(context);
      if (existing != null) {
        final choice = await showDialog<String>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('An app like this already exists'),
            content: Text(
              'Existing: ${existing!.name} v${existing.version}\n'
              'Source: ${existing.source} · first file ID ${existing.contentHash.substring(0, 12)}…\n\n'
              'New file from: $source\n'
              'Hash: ${hash.substring(0, 12)}…\n\n'
              'Upgrade replaces the code but keeps the existing database and updates it to match the new file. Install as copy creates a separate app with its own database.'
              '${existingById ? '' : '\n\nThis file matches by name only (no app-id match), so it is not treated as an upgrade of that app by default. Install as copy is recommended.'}',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, 'cancel'),
                child: const Text('Cancel'),
              ),
              if (existingById)
                TextButton(
                  onPressed: () => Navigator.pop(ctx, 'copy'),
                  child: const Text('Install as copy'),
                )
              else
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, 'copy'),
                  child: const Text('Install as copy'),
                ),
              if (existingById)
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, 'upgrade'),
                  child: const Text('Upgrade existing'),
                )
              else
                TextButton(
                  onPressed: () => Navigator.pop(ctx, 'upgrade'),
                  child: const Text('Upgrade existing'),
                ),
            ],
          ),
        );
        if (choice == null || choice == 'cancel') return;
        if (choice == 'upgrade') {
          await _upgrade(
            existing,
            code,
            manifest,
            source,
            hasEmbeddedData: embedded != null,
          );
          return;
        }
      }
      // Confirm-and-run sheet before first install (F3/G2, D36/D8):
      // nothing runs or persists until the user confirms what arrived.
      if (!mounted) return;
      final perms = manifest?.declaredPermissions ?? const <String>[];
      final hosts = manifest?.declaredHosts ?? const <String>[];
      // Declared-versus-found trust rows (rev7). Pure static scan of
      // the text already in hand; nothing executes before confirm.
      final trust = scanForTrust(code: code, manifest: manifest);
      final choice = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Install $name?'),
          // Nutrition label as readable icon rows, scrollable
          // at large font scales; provenance tucked into File details.
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${formatLabel(format.name)} · version ${manifest?.version ?? '1.0'}',
                ),
                if (embedded != null)
                  const Padding(
                    padding: EdgeInsets.only(top: AppSpacing.xs),
                    child: Text('Includes saved data from the sender.'),
                  ),
                const SizedBox(height: 14),
                if (perms.isEmpty)
                  const Row(
                    children: [
                      Icon(Icons.shield_outlined, size: 20),
                      SizedBox(width: 10),
                      Expanded(child: Text('No permissions requested')),
                    ],
                  )
                else
                  for (final p in perms)
                    Padding(
                      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(Icons.notifications_outlined, size: 20),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              '${permissionLabel(p)}: this app may show system notifications',
                            ),
                          ),
                        ],
                      ),
                    ),
                if (hosts.isEmpty)
                  const Row(
                    children: [
                      Icon(Icons.wifi_off_outlined, size: 20),
                      SizedBox(width: 10),
                      Expanded(
                        child: Text('No network access (fully offline)'),
                      ),
                    ],
                  )
                else
                  Padding(
                    padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.language, size: 20),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Contact ${hosts.join(', ')} to fetch this app\'s data and images',
                          ),
                        ),
                      ],
                    ),
                  ),
                if (hosts.isNotEmpty)
                  const Text(
                    'Denying network keeps the app offline; features that fetch data will be limited.',
                  ),
                if ((manifest?.networkAllowlist.length ?? 0) > hosts.length)
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.sm),
                    child: Text(
                      '${(manifest?.networkAllowlist.length ?? 0) - hosts.length} declared host(s) were invalid and will be ignored (host names only, such as example.com).',
                      style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                        color: Theme.of(ctx).colorScheme.error,
                      ),
                    ),
                  ),
                if (headerMismatches.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.sm),
                    child: Text(
                      'Note: the summary at the top of this file disagrees with the app details stored in the file (${headerMismatches.join(', ')}). Monofile uses the stored app details.',
                      style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                        color: Theme.of(ctx).colorScheme.error,
                      ),
                    ),
                  ),
                if (trust.hasFindings) ...[
                  const SizedBox(height: AppSpacing.md),
                  Text(
                    'What Monofile found in the code',
                    style: Theme.of(ctx).textTheme.titleSmall,
                  ),
                  for (final h in trust.undeclaredHosts)
                    Padding(
                      padding: const EdgeInsets.only(top: AppSpacing.xs),
                      child: Text(
                        'Tries to contact $h, which is not listed above. Monofile blocks contact with hosts that are not listed, even after install.',
                        style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                          color: Theme.of(ctx).colorScheme.error,
                        ),
                      ),
                    ),
                  if (trust.foundHosts.isNotEmpty &&
                      trust.undeclaredHosts.isEmpty)
                    const Padding(
                      padding: EdgeInsets.only(top: AppSpacing.xs),
                      child: Text(
                        'The hosts it contacts match the list above.',
                      ),
                    ),
                  if (trust.hasRemoteScript)
                    Padding(
                      padding: const EdgeInsets.only(top: AppSpacing.xs),
                      child: Text(
                        'Contains a remote script or stylesheet tag. Monofile blocks remote scripts, so that part will not run.',
                        style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                          color: Theme.of(ctx).colorScheme.error,
                        ),
                      ),
                    ),
                  if (trust.hasBuiltSql)
                    Padding(
                      padding: const EdgeInsets.only(top: AppSpacing.xs),
                      child: Text(
                        'Builds database queries by joining text together instead of using placeholders. That can delete saved rows.',
                        style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                          color: Theme.of(ctx).colorScheme.error,
                        ),
                      ),
                    ),
                  if (trust.notifyUndeclared)
                    Padding(
                      padding: const EdgeInsets.only(top: AppSpacing.xs),
                      child: Text(
                        'Tries to show notifications without asking for the notifications permission. Those calls will be refused.',
                        style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                          color: Theme.of(ctx).colorScheme.error,
                        ),
                      ),
                    ),
                  for (final w in trust.destructiveWarnings)
                    Padding(
                      padding: const EdgeInsets.only(top: AppSpacing.xs),
                      child: Text(
                        w,
                        style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                          color: Theme.of(ctx).colorScheme.error,
                        ),
                      ),
                    ),
                  if (trust.cannotTell)
                    const Padding(
                      padding: EdgeInsets.only(top: AppSpacing.xs),
                      child: Text(
                        'Monofile could not fully check this file: it contains encoded or dynamically built code.',
                      ),
                    ),
                ],
                const SizedBox(height: AppSpacing.md),
                const Text(
                  'Runs in its own private space with its own database. You can change permissions later: tap ⋮ beside the app in your library, then Permissions.',
                ),
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  childrenPadding: EdgeInsets.zero,
                  title: const Text('File details'),
                  children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'Source: $source',
                        style: Theme.of(ctx).textTheme.bodySmall,
                      ),
                    ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'File ID (tells versions of this app apart): ${hash.substring(0, 16)}…',
                        style: Theme.of(ctx).textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            if (perms.isNotEmpty || hosts.isNotEmpty)
              TextButton(
                onPressed: () => Navigator.pop(ctx, 'deny'),
                child: const Text('Run without permissions'),
              ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, 'approve'),
              child: const Text('Install and run'),
            ),
          ],
        ),
      );
      if (choice == null) return;
      final created = await _installFresh(
        code,
        format,
        manifest,
        embedded,
        name,
        hash,
        source,
        approvePermissions: choice == 'approve',
        historyReason: existing != null
            ? HistoryReason.duplicate
            : embedded != null
            ? HistoryReason.import
            : HistoryReason.install,
      );
      // The sheet promised confirm-and-RUN (spec §3.1/AC-1): open the
      // app now instead of stranding the user on "tap it to run".
      if (mounted) {
        unawaited(
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => RunnerScreen(store: store, app: created),
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted && Navigator.canPop(context)) Navigator.pop(context);
      if (mounted) {
        await _errorDialog(
          isOutOfSpaceError(e) ? 'Not enough free space' : 'Install failed',
          isOutOfSpaceError(e)
              ? 'There is not enough free space to install this app. Free up some space, then share the file again. Nothing was installed.'
              : 'This file could not be installed. It may be incomplete or not a Monofile app. Nothing was changed.\n\nDetails: ${logSafeLine(e)}',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<AppMeta> _installFresh(
    String code,
    AppFormat format,
    Manifest? manifest,
    ExportData? embedded,
    String name,
    String hash,
    String source, {
    bool approvePermissions = true,
    HistoryReason historyReason = HistoryReason.install,
  }) async {
    final declaredPerms = manifest?.declaredPermissions ?? const <String>[];
    final declaredHosts = manifest?.declaredHosts ?? const <String>[];
    final meta = AppMeta(
      uuid: newUuid(),
      manifestId: manifest?.id,
      name: name,
      version: manifest?.version ?? '1.0',
      format: format.name,
      source: source,
      contentHash: hash,
      createdAt: DateTime.now(),
      lastOpenedAt: DateTime.now(),
      approvedPermissions: approvePermissions ? declaredPerms : const [],
      approvedHosts: approvePermissions ? declaredHosts : const [],
      deniedPermissions: approvePermissions ? const [] : declaredPerms,
      deniedHosts: approvePermissions ? const [] : declaredHosts,
    );
    await store.appDir(meta.uuid).create(recursive: true);
    await store.writeCodeAtomically(meta, code);
    try {
      await store.installFreshDb(
        meta,
        manifest,
        embedded?.bytes,
        embedded?.schemaVersion ?? 0,
      );
    } catch (_) {
      // No half-installed app dirs left behind on failure.
      try {
        await store.appDir(meta.uuid).delete(recursive: true);
      } catch (_) {}
      rethrow;
    }
    store.apps.add(meta);
    await store.save();
    // Visual Git genesis (own try: history failure never fails install).
    try {
      await store.recordCurrentState(meta, reason: historyReason);
    } catch (e) {
      debugPrint('monofile: history record (install) failed: $e');
    }
    if (mounted) {
      setState(() {});
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('${meta.name} installed.')));
    }
    return meta;
  }

  Future<void> _upgrade(
    AppMeta meta,
    String code,
    Manifest? manifest,
    String source, {
    bool hasEmbeddedData = false,
  }) async {
    final newSchema = manifest?.schemaVersion ?? meta.schemaVersion;
    if (newSchema < meta.schemaVersion) {
      await _errorDialog(
        'Upgrade blocked',
        'This file uses ${schemaLabel(newSchema)}, which is older than the installed app (${schemaLabel(meta.schemaVersion)}). Downgrades are not applied; your app is unchanged.',
      );
      return;
    }
    final plan = manifest == null
        ? <Migration>[]
        : planMigrations(manifest.migrations, meta.schemaVersion, newSchema);
    if (manifest != null &&
        newSchema > meta.schemaVersion &&
        !chainComplete(manifest.migrations, meta.schemaVersion, newSchema)) {
      await _errorDialog(
        'Upgrade blocked',
        'The new file is missing a step needed to move your saved data from ${schemaLabel(meta.schemaVersion)} to ${schemaLabel(newSchema)}. Ask the AI that built this app to include the missing step, then share the file again. Your current app is unchanged.',
      );
      return;
    }
    // Summary FIRST: the user decides from the plan alone,
    // before any snapshot is taken. Deltas vs currently approved
    // permissions/hosts and the embedded-data caveat are shown here.
    final summary = migrationSummary(plan);
    final newPerms = (manifest?.declaredPermissions ?? const <String>[])
        .where(
          (p) =>
              !meta.approvedPermissions.contains(p) &&
              !meta.deniedPermissions.contains(p),
        )
        .toList();
    final newHosts = (manifest?.declaredHosts ?? const <String>[])
        .where(
          (h) =>
              !meta.approvedHosts.contains(h) && !meta.deniedHosts.contains(h),
        )
        .toList();
    // Approvals for capabilities the new file no longer
    // declares are pruned at apply time (and disclosed here).
    final declaredPermSet = (manifest?.declaredPermissions ?? const <String>[])
        .toSet();
    final declaredHostSet = (manifest?.declaredHosts ?? const <String>[])
        .toSet();
    final removedPerms = meta.approvedPermissions
        .where((p) => !declaredPermSet.contains(p))
        .toList();
    final removedHosts = meta.approvedHosts
        .where((h) => !declaredHostSet.contains(h))
        .toList();
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Upgrade ${meta.name}?'),
        content: Text(
          '${plan.isEmpty ? 'Only the code changes. Your saved data stays as-is.' : 'What will change:\n${summary.map((s) => '• $s').join('\n')}'}'
          '${newPerms.isEmpty && newHosts.isEmpty ? '' : '\n\nNew in this update - you will be asked to approve these next, before anything is applied:\n${[...newPerms.map((p) => '• ${permissionLabel(p)}'), ...newHosts.map((h) => '• Network access to $h')].join('\n')}'}'
          '${removedPerms.isEmpty && removedHosts.isEmpty ? '' : '\n\nPermissions and network access this file no longer asks for will be turned off:\n${[...removedPerms.map((p) => '• ${permissionLabel(p)}'), ...removedHosts.map((h) => '• Network access to $h')].join('\n')}'}'
          '${manifest == null && (meta.manifestId != null || meta.schemaVersion > 0) ? '\n\nNote: this file does not include a permission/network list, so its declared permissions and network access will be removed.' : ''}'
          '${hasEmbeddedData ? '\n\nNote: data embedded in the new file will not be imported by an upgrade.' : ''}'
          '\n\nA safety copy of your saved data will be taken first; you can roll back from the app menu.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Apply upgrade'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    if (!mounted) return;
    // One permission conversation: new asks are decided HERE,
    // before Apply: not deferred to a third ask at next open. Each
    // capability defaults to the manifest declaration (on).
    final approvedNewPerms = <String>{...newPerms};
    final approvedNewHosts = <String>{...newHosts};
    if (newPerms.isNotEmpty || newHosts.isNotEmpty) {
      final picked = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: const Text('New permissions in this update'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final p in newPerms)
                    SwitchListTile(
                      title: Text(permissionLabel(p)),
                      subtitle: const Text(
                        'This app may show system notifications',
                      ),
                      value: approvedNewPerms.contains(p),
                      onChanged: (v) => setDialogState(() {
                        v
                            ? approvedNewPerms.add(p)
                            : approvedNewPerms.remove(p);
                      }),
                    ),
                  for (final h in newHosts)
                    SwitchListTile(
                      title: Text('Network access to $h'),
                      subtitle: const Text(
                        'This app may contact this host (https only)',
                      ),
                      value: approvedNewHosts.contains(h),
                      onChanged: (v) => setDialogState(() {
                        v
                            ? approvedNewHosts.add(h)
                            : approvedNewHosts.remove(h);
                      }),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel upgrade'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Apply with these approvals'),
              ),
            ],
          ),
        ),
      );
      if (picked != true) return;
    }
    if (!mounted) return;
    // Crash-safe apply: quiesce the bridge, snapshot
    // (pruned + integrity-verified inside takeSnapshot), migrate the
    // verified COPY, then swap db -> code -> meta with an intent
    // journal on disk so a kill mid-swap rolls back on next launch (D34).
    // Quiesce (with in-flight drain) happens inside the try below,
    // after the busy dialog is up, so the wait is visible.
    final stage = ValueNotifier<String>(
      'Making a safety copy of your saved data…',
    );
    BuildContext? busyCtx;
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dctx) {
          busyCtx = dctx;
          return AlertDialog(
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircularProgressIndicator(
                  semanticsLabel: 'Upgrading ${meta.name}',
                ),
                const SizedBox(height: AppSpacing.lg),
                ValueListenableBuilder<String>(
                  valueListenable: stage,
                  builder: (_, v, _) => Semantics(
                    container: true,
                    liveRegion: true,
                    label: v,
                    child: Text(v),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
    void closeBusy() {
      if (busyCtx != null && busyCtx!.mounted) {
        Navigator.of(busyCtx!).pop();
      }
    }

    // Pre-mutation metadata snapshot: the catch path restores these
    // fields before clearing the journal, so a failed save() after
    // the swap can never stamp the new schema over the old DB
    // (formerly meta was left mutated in memory).
    final preVersion = meta.version;
    final preSchema = meta.schemaVersion;
    final preManifestId = meta.manifestId;
    final preFormat = meta.format;
    final preLastOpened = meta.lastOpenedAt;
    final preApprovedPerms = List<String>.of(meta.approvedPermissions);
    final preApprovedHosts = List<String>.of(meta.approvedHosts);
    final preDeniedPerms = List<String>.of(meta.deniedPermissions);
    final preDeniedHosts = List<String>.of(meta.deniedHosts);
    File? migratedCopy;
    var swapped = false;
    String? snapshotPath;
    try {
      await store.quiesceApp(meta.uuid); // drains in-flight bridge work
      final snapshot = await store.takeSnapshot(meta, 'preupgrade');
      snapshotPath = snapshot.path;
      if (plan.isNotEmpty) {
        stage.value = 'Checking the update on a copy…';
        migratedCopy = File('${store.appDir(meta.uuid).path}/upgrade-copy.db');
        final problems = await store.applyMigrationsToCopy(
          snapshot,
          plan,
          migratedCopy,
        );
        if (problems.isNotEmpty) {
          closeBusy();
          await _errorDialog(
            'Upgrade refused: nothing changed',
            'Checking the update on a copy failed:\n${problems.join('\n')}\nYour app and data are unchanged. The saved copy made before the update was kept.',
          );
          return;
        }
      }
      stage.value = 'Applying…';
      await store.writeUpgradeIntent(meta, snapshot.path);
      await store.closeDb(meta.uuid);
      if (migratedCopy != null) {
        await store.replaceDbFile(migratedCopy, meta);
      }
      await store.writeCodeAtomically(meta, code);
      swapped = true;
      meta
        ..version = manifest?.version ?? meta.version
        ..schemaVersion = newSchema
        ..manifestId = manifest?.id ?? meta.manifestId
        ..format = detectFormat(code).name
        ..lastOpenedAt = DateTime.now()
        ..approvedPermissions = [
          ...meta.approvedPermissions.where(declaredPermSet.contains),
          ...approvedNewPerms.where(
            (p) => !meta.approvedPermissions.contains(p),
          ),
        ]
        ..deniedPermissions = [
          ...meta.deniedPermissions,
          ...newPerms.where((p) => !approvedNewPerms.contains(p)),
        ]
        ..approvedHosts = [
          ...meta.approvedHosts.where(declaredHostSet.contains),
          ...approvedNewHosts.where((h) => !meta.approvedHosts.contains(h)),
        ]
        ..deniedHosts = [
          ...meta.deniedHosts,
          ...newHosts.where((h) => !approvedNewHosts.contains(h)),
        ];
      await store.save();
      await store.clearUpgradeIntent(meta);
      // Visual Git: record the upgraded state (own try: a history
      // failure must never trigger the rollback catch above).
      try {
        await store.recordCurrentState(
          meta,
          reason: HistoryReason.upgrade,
          label: 'Upgraded to v${manifest?.version ?? meta.version}',
        );
      } catch (e) {
        debugPrint('monofile: history record (upgrade) failed: $e');
      }
    } catch (e) {
      // Best-effort in-session restore; if it also fails, the intent
      // journal left on disk makes the next launch roll back.
      var restored = false;
      if (snapshotPath != null) {
        try {
          final snap = File(snapshotPath);
          final companion = File(
            snap.path.replaceAll(RegExp(r'\.db$'), '.html'),
          );
          await store.closeDb(meta.uuid);
          await store.replaceDbFile(snap, meta);
          if (await companion.exists()) {
            final oldCode = await companion.readAsString();
            await store.writeCodeAtomically(meta, oldCode);
          }
          // Restore pre-upgrade metadata BEFORE clearing the journal
          // and re-save it, so in-memory/persisted meta matches the
          // rolled-back files.
          meta
            ..version = preVersion
            ..schemaVersion = preSchema
            ..manifestId = preManifestId
            ..format = preFormat
            ..lastOpenedAt = preLastOpened
            ..approvedPermissions = preApprovedPerms
            ..approvedHosts = preApprovedHosts
            ..deniedPermissions = preDeniedPerms
            ..deniedHosts = preDeniedHosts;
          try {
            await store.save();
          } catch (_) {}
          await store.clearUpgradeIntent(meta);
          restored = true;
        } catch (_) {}
      }
      closeBusy();
      if (mounted) {
        await _errorDialog(
          isOutOfSpaceError(e)
              ? 'Not enough free space'
              : (restored || !swapped
                    ? 'Upgrade failed: nothing changed'
                    : 'Upgrade failed'),
          isOutOfSpaceError(e)
              ? 'There is not enough free space to upgrade safely. Free up some space, then share the file again. Your app is unchanged.'
              : restored
              ? 'The upgrade hit a problem and was rolled back. Your app and data are as they were.'
              : 'The upgrade was interrupted. Reopen Monofile and it will finish rolling back from the snapshot automatically; your app may be temporarily unavailable until then.',
        );
      }
      return;
    } finally {
      store.unquiesceApp(meta.uuid);
      if (migratedCopy != null) {
        for (final suffix in ['', '-wal', '-shm']) {
          try {
            final f = File('${migratedCopy.path}$suffix');
            if (await f.exists()) await f.delete();
          } catch (_) {}
        }
      }
    }
    closeBusy();
    if (mounted) {
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${meta.name} upgraded. Data preserved.')),
      );
    }
  }

  Future<void> _errorDialog(String title, String body) async {
    if (!mounted) return;
    // Plain-language headline first; raw details collapsed behind an
    // expander (stack text never leads the dialog).
    final split = body.indexOf('\n\nDetails: ');
    final lead = split >= 0 ? body.substring(0, split) : body;
    final details = split >= 0 ? body.substring(split + 12) : null;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(lead),
              if (details != null)
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  childrenPadding: EdgeInsets.zero,
                  title: const Text('Details'),
                  children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: SelectableText(details),
                    ),
                  ],
                ),
            ],
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  Future<bool> _export(AppMeta meta, {required bool withData}) async {
    // Busy indicator for with-data exports: a multi-MB
    // snapshot+encode looked like a freeze with no feedback before.
    BuildContext? busyCtx;
    if (withData && mounted) {
      unawaited(
        showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (dctx) {
            busyCtx = dctx;
            return AlertDialog(
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const CircularProgressIndicator(semanticsLabel: 'Exporting'),
                  const SizedBox(height: 16),
                  Semantics(
                    container: true,
                    liveRegion: true,
                    label: 'Exporting ${meta.name}',
                    child: Text('Exporting ${meta.name} with its saved data…'),
                  ),
                ],
              ),
            );
          },
        ),
      );
    }
    try {
      final produced = await _produceExportFile(meta, withData: withData);
      // Busy covers PRODUCING the file only. The share sheet is system
      // UI: when the chosen target is Monofile itself the share future
      // may never complete (device-verified hang), so close the dialog
      // first and bound the wait.
      if (busyCtx != null && busyCtx!.mounted) {
        Navigator.of(busyCtx!).pop();
        busyCtx = null;
      }
      final shared = await SharePlus.instance
          .share(
            ShareParams(
              files: [XFile(produced.file.path, mimeType: produced.mime)],
              text:
                  '${meta.name} (Monofile export${withData ? ', with data' : ''})',
            ),
          )
          .then((r) => r.status == ShareResultStatus.success)
          .timeout(const Duration(seconds: 20), onTimeout: () => true);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              shared
                  ? 'Exported ${meta.name}${withData ? ' with data' : ''}. Pick where to save it in the share sheet.'
                  : 'Share cancelled: nothing was saved outside the app.',
            ),
          ),
        );
      }
      return shared;
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isOutOfSpaceError(e)
                  ? 'Export failed: not enough free space on this device.'
                  : 'Export failed: ${logSafeLine(e)}',
            ),
          ),
        );
      }
      return false;
    } finally {
      if (busyCtx != null && busyCtx!.mounted) {
        Navigator.of(busyCtx!).pop();
      }
    }
  }

  /// Produces the export file (snapshot + encode + write). Sharing is
  /// the caller's step, after the busy dialog closes (see _export).
  Future<({File file, String mime})> _produceExportFile(
    AppMeta meta, {
    required bool withData,
  }) async {
    final code = await store.codeFile(meta).readAsString();
    String out;
    var mime = 'text/html';
    if (withData) {
      // Backup honesty: an export larger than the intake cap
      // can never be re-imported: and export is the ONLY backup path
      // (Auto Backup excluded, D87). Refuse BEFORE snapshotting with a
      // plain explanation instead of producing a dead file (worst
      // case: "export then delete" trusting an un-restorable backup).
      final dbF = store.dbFile(meta);
      // UTF-8 bytes, not UTF-16 length (undercounts non-ASCII).
      var projected = utf8.encode(code).length;
      if (await dbF.exists()) {
        projected += ((await dbF.length()) * 4 / 3).ceil();
        final wal = File('${dbF.path}-wal');
        if (await wal.exists()) {
          projected += ((await wal.length()) * 4 / 3).ceil();
        }
      }
      if (projected + 1024 > kMaxIntakeBytes) {
        throw const FormatException(
          'This app\'s saved data is too large to export in one file (over the 32 MB limit another Monofile can open). Export code only, or free space inside the app first.',
        );
      }
      final snap = await store.takeSnapshot(meta, 'export');
      final bytes = await snap.readAsBytes();
      out = await encodeExportIsolated(
        code: stripExportBlock(code),
        dbBytes: bytes,
        schemaVersion: meta.schemaVersion,
        isHtml: meta.format == 'html' || meta.format == 'hybrid',
      );
      mime = meta.format == 'python' ? 'text/x-python' : 'text/html';
    } else {
      out = stripExportBlock(code);
    }
    final dir = Directory('${store.root.path}/exports');
    await dir.create(recursive: true);
    final safe = meta.name.replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '_');
    final ext = meta.format == 'python' ? 'py' : 'html';
    // Timestamped so repeated exports never silently overwrite.
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final file = File('${dir.path}/$safe-$stamp.$ext');
    await file.writeAsString(out);
    return (file: file, mime: mime);
  }

  Future<void> _editTags(AppMeta meta) async {
    final controller = TextEditingController(text: meta.tags.join(', '));
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Tags for ${meta.name}'),
        content: SizedBox(
          width: dialogWidth(ctx),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: dialogMaxHeight(ctx, fraction: 0.85),
            ),
            child: SingleChildScrollView(
              child: TextField(
                controller: controller,
                autofocus: true,
                textInputAction: TextInputAction.done,
                decoration: const InputDecoration(
                  labelText: 'Tags',
                  hintText: 'Separate tags with commas, e.g. health, work',
                  border: OutlineInputBorder(),
                ),
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final parsed = <String>[];
    for (final raw in controller.text.split(',')) {
      final t = raw.trim().toLowerCase();
      if (t.isNotEmpty && !parsed.contains(t)) parsed.add(t);
    }
    controller.dispose();
    if (parsed.isEmpty && meta.tags.isNotEmpty && mounted) {
      final confirmClear = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Clear all tags?'),
          content: Text(
            'This removes every tag from ${meta.name}. This cannot be undone.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Keep tags'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Clear tags'),
            ),
          ],
        ),
      );
      if (confirmClear != true) return;
    }
    meta.tags = parsed;
    await store.save();
    if (mounted) {
      setState(() {});
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Tags saved.')));
    }
  }

  Future<void> _rollback(AppMeta meta) async {
    final snap = await store.latestPreUpgradeSnapshot(meta);
    if (snap == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No snapshot to roll back to.')),
      );
      return;
    }
    // Companion code file is mandatory: without it rollback would pair
    // an old database with new code. Abort BEFORE touching data.
    final companion = File(snap.path.replaceAll(RegExp(r'\.db$'), '.html'));
    if (!await companion.exists()) {
      if (!mounted) return;
      await _errorDialog(
        'Roll back unavailable',
        'This snapshot has no saved app code, so rolling back safely is not possible. Your app and data are unchanged.',
      );
      return;
    }
    // Never roll back onto a corrupt snapshot: verify the
    // snapshot database before the confirm dialog even offers it.
    final snapProblems = await store.fileIntegrityProblems(snap);
    if (snapProblems.isNotEmpty) {
      if (!mounted) return;
      await _errorDialog(
        'Roll back unavailable',
        'This saved copy is damaged (${snapProblems.first}), so rolling back to it could lose data. Your app is unchanged.',
      );
      return;
    }
    if (!mounted) return;
    final when = snap.lastModifiedSync().toLocal();
    final whenText =
        '${when.year}-${when.month.toString().padLeft(2, '0')}-${when.day.toString().padLeft(2, '0')} ${when.hour.toString().padLeft(2, '0')}:${when.minute.toString().padLeft(2, '0')}';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Roll back ${meta.name}?'),
        content: Text(
          'This restores the snapshot from $whenText (saved-data version ${store.snapshotSchema(snap)}), taken before the last upgrade. Both app code and data return to that point; changes since then will be lost.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Roll back'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    // Busy indicator during the restore copy.
    BuildContext? busyCtx;
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dctx) {
          busyCtx = dctx;
          return AlertDialog(
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const CircularProgressIndicator(semanticsLabel: 'Rolling back'),
                SizedBox(height: AppSpacing.lg),
                Semantics(
                  container: true,
                  liveRegion: true,
                  label: 'Rolling back',
                  child: Text('Rolling back…'),
                ),
              ],
            ),
          );
        },
      ),
    );
    final rbPreVersion = meta.version;
    final rbPreSchema = meta.schemaVersion;
    final rbPreManifestId = meta.manifestId;
    final rbPreFormat = meta.format;
    try {
      await store.quiesceApp(meta.uuid); // drains in-flight bridge work
      // Same intent journal as upgrades: a kill mid-restore
      // reconciles to this exact snapshot on next launch.
      await store.writeUpgradeIntent(meta, snap.path);
      await store.closeDb(meta.uuid);
      await store.replaceDbFile(snap, meta);
      // Restore code + metadata from the snapshot companion,
      // code via temp+rename so a kill cannot truncate the live file.
      final companionCode = await companion.readAsString();
      await store.writeCodeAtomically(meta, companionCode);
      final restoredManifest = parseManifest(companionCode);
      meta
        ..schemaVersion = store.snapshotSchema(snap)
        ..version = restoredManifest?.version ?? meta.version
        ..manifestId = restoredManifest?.id ?? meta.manifestId
        ..format = detectFormat(companionCode).name;
      await store.save();
      await store.clearUpgradeIntent(meta);
      try {
        await store.recordCurrentState(
          meta,
          reason: HistoryReason.rollback,
          label: 'Rolled back',
          detail: snap.path.split('/').last,
        );
      } catch (e) {
        debugPrint('monofile: history record (rollback) failed: $e');
      }
    } catch (e) {
      // Restore pre-rollback meta in memory; the retained journal
      // reconciles files+meta from its recorded snapshot at next
      // launch if this restore also failed partway.
      meta
        ..version = rbPreVersion
        ..schemaVersion = rbPreSchema
        ..manifestId = rbPreManifestId
        ..format = rbPreFormat;
      if (busyCtx != null && busyCtx!.mounted) {
        Navigator.of(busyCtx!).pop();
      }
      if (mounted) {
        await _errorDialog(
          'Roll back failed',
          'The restore hit a problem. Your app may be unchanged; reopening Monofile will finish the roll back from the snapshot automatically.\n\nDetails: ${logSafeLine(e)}',
        );
      }
      return;
    } finally {
      store.unquiesceApp(meta.uuid);
    }
    if (busyCtx != null && busyCtx!.mounted) {
      Navigator.of(busyCtx!).pop();
    }
    if (mounted) {
      setState(() {});
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('${meta.name} rolled back.')));
    }
  }

  /// Revocable permissions: shows approved permissions and
  /// network hosts with switches; changes take effect the next time the
  /// app is opened (network approvals need a reload of the running page).
  Future<void> _permissions(AppMeta meta) async {
    if (!mounted) return;
    Manifest? manifest;
    try {
      manifest = parseManifest(await store.codeFile(meta).readAsString());
    } catch (_) {}
    final declaredPerms = manifest?.declaredPermissions ?? const <String>[];
    final declaredHosts = manifest?.declaredHosts ?? const <String>[];
    final allPerms = <String>{
      ...declaredPerms,
      ...meta.approvedPermissions,
      ...meta.deniedPermissions,
    }.toList();
    final allHosts = <String>{
      ...declaredHosts,
      ...meta.approvedHosts,
      ...meta.deniedHosts,
    }.toList();

    Future<void> apply() async {
      await store.save();
      if (mounted) setState(() {});
    }

    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text('${meta.name} permissions'),
          content: SizedBox(
            width: dialogWidth(ctx),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: dialogMaxHeight(ctx, fraction: 0.85),
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (allPerms.isEmpty && allHosts.isEmpty)
                      const Text(
                        'This app asks for no permissions and runs fully offline.',
                      ),
                    ...allPerms.map(
                      (p) => SwitchListTile(
                        title: Text(p == 'notifications' ? 'Notifications' : p),
                        subtitle: Text(
                          meta.approvedPermissions.contains(p)
                              ? 'Allowed: this app may show system notifications.'
                              : 'Denied: notifications from this app are blocked.',
                        ),
                        value: meta.approvedPermissions.contains(p),
                        onChanged: (v) async {
                          if (v) {
                            meta.approvedPermissions = {
                              ...meta.approvedPermissions,
                              p,
                            }.toList();
                            meta.deniedPermissions = meta.deniedPermissions
                                .where((x) => x != p)
                                .toList();
                          } else {
                            meta.approvedPermissions = meta.approvedPermissions
                                .where((x) => x != p)
                                .toList();
                            meta.deniedPermissions = {
                              ...meta.deniedPermissions,
                              p,
                            }.toList();
                          }
                          await apply();
                          setLocal(() {});
                        },
                      ),
                    ),
                    ...allHosts.map(
                      (h) => SwitchListTile(
                        title: Text('Network: $h'),
                        subtitle: Text(
                          meta.approvedHosts.contains(h)
                              ? 'Allowed: this app may contact this host.'
                              : 'Denied: contact with this host is blocked.',
                        ),
                        value: meta.approvedHosts.contains(h),
                        onChanged: (v) async {
                          if (v) {
                            meta.approvedHosts = {
                              ...meta.approvedHosts,
                              h,
                            }.toList();
                            meta.deniedHosts = meta.deniedHosts
                                .where((x) => x != h)
                                .toList();
                          } else {
                            meta.approvedHosts = meta.approvedHosts
                                .where((x) => x != h)
                                .toList();
                            meta.deniedHosts = {
                              ...meta.deniedHosts,
                              h,
                            }.toList();
                          }
                          await apply();
                          setLocal(() {});
                        },
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    const Text(
                      'Changes take effect the next time the app is opened. Denied features stop working. The app keeps running.',
                      style: TextStyle(fontSize: 12),
                    ),
                  ],
                ),
              ),
            ),
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Done'),
            ),
          ],
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _delete(AppMeta meta) async {
    final messenger = ScaffoldMessenger.of(context);
    final scheme = Theme.of(context).colorScheme;
    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete ${meta.name}?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'This permanently deletes the app, its database, and all snapshots. You can undo this right after deleting.',
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'backup'),
            child: const Text('Export encrypted backup first'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'export'),
            child: const Text('Export with data first'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: scheme.error,
              foregroundColor: scheme.onError,
            ),
            onPressed: () => Navigator.pop(ctx, 'delete'),
            child: const Text('Delete app and its data'),
          ),
        ],
      ),
    );
    if (action == 'backup') {
      final backedUp = await _backupEncrypted(meta);
      // Same rule as plain export: re-offer delete only when the
      // backup actually left the device. A cancelled password dialog
      // must never funnel into deletion.
      if (backedUp && mounted) await _delete(meta);
      return;
    }
    if (action == 'export') {
      final exported = await _export(meta, withData: true);
      // Offer the delete decision again ONLY if the backup actually
      // left the device: a cancelled or refused export
      // must never funnel into deletion.
      if (exported && mounted) await _delete(meta);
      return;
    }
    if (action != 'delete') return;
    // Staged delete with Undo: metadata goes now, files are
    // purged only after the undo window closes.
    await store.stageDelete(meta);
    if (!mounted) return;
    setState(() {});
    var restored = false;
    messenger.showSnackBar(
      SnackBar(
        content: Text('Deleted ${meta.name}.'),
        // 15s: a 5s window is not operable by TalkBack/switch
        // scanning; purge follows at 16s. Amends D93's 5s (see D99).
        duration: const Duration(seconds: 15),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () {
            restored = true;
            unawaited(
              store.unstageDelete(meta).then((_) {
                if (mounted) setState(() {});
              }),
            );
          },
        ),
      ),
    );
    unawaited(
      Future<void>.delayed(const Duration(seconds: 16), () async {
        if (!restored) await store.purgeAppDir(meta.uuid);
      }),
    );
  }

  Future<void> _showAppDetails(AppMeta a) async {
    final sizesF = store.appSizes(a);
    final action = await showDialog<String>(
      context: context,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        Widget row(String label, String value) => Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.sm),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 130,
                child: Text(label, style: theme.textTheme.bodySmall),
              ),
              Expanded(child: Text(value)),
            ],
          ),
        );
        String dt(DateTime d) =>
            '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
        return AlertDialog(
          title: const Text('App details'),
          content: SizedBox(
            width: dialogWidth(ctx),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  row('Name', a.name),
                  row('Version', 'v${a.version}'),
                  row('Format', formatLabel(a.format)),
                  row('Saved data', schemaLabel(a.schemaVersion)),
                  row('Created', dt(a.createdAt)),
                  row('Last opened', dt(a.lastOpenedAt)),
                  row('First imported from', a.source),
                  row(
                    'App ID in file',
                    a.manifestId ??
                        'None - this copy is identified by its install, not by an app ID in its file',
                  ),
                  row('Tags', a.tags.isEmpty ? 'None' : a.tags.join(', ')),
                  row(
                    'First file hash',
                    a.contentHash.length > 16
                        ? '${a.contentHash.substring(0, 16)}...'
                        : (a.contentHash.isEmpty
                              ? 'None recorded'
                              : a.contentHash),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Text(
                    'Storage on this device',
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  FutureBuilder(
                    future: sizesF,
                    builder: (context, snap) {
                      if (!snap.hasData) {
                        return const Text('Calculating...');
                      }
                      final s = snap.data!;
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          row('Code', formatBytes(s.codeBytes)),
                          row(
                            'Saved data',
                            formatBytes(s.dbBytes + s.walBytes + s.shmBytes),
                          ),
                          if (s.walBytes > 0)
                            row(
                              '  including temporary database files',
                              formatBytes(s.walBytes),
                            ),
                          row(
                            'Thumbnail',
                            s.thumbBytes > 0
                                ? formatBytes(s.thumbBytes)
                                : 'No thumbnail yet',
                          ),
                          row(
                            'Snapshots',
                            s.snapshotCount == 0
                                ? 'None yet'
                                : '${formatBytes(s.snapshotsBytes)} - ${s.snapshotCount} saved',
                          ),
                          if (s.historyBytes > 0)
                            row('Version history', formatBytes(s.historyBytes)),
                          row(
                            'Exports matching this name',
                            formatBytes(s.exportsBytes),
                          ),
                          const SizedBox(height: AppSpacing.sm),
                          row(
                            'Total on this device',
                            formatBytes(s.totalBytes),
                          ),
                          const SizedBox(height: AppSpacing.md),
                          Text(
                            'Copy or export this app',
                            style: theme.textTheme.titleSmall,
                          ),
                          const SizedBox(height: AppSpacing.xs),
                          Text(
                            'Use the buttons below to share this app as a file, protect it with a password, or duplicate it on this device.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                          Text(
                            'The amount for exports matching this name is an estimate based on file name, so it is not included in the total. Sizes are measured when this sheet opens and can change while an app runs.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'duplicate'),
              child: const Text('Duplicate'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'export_code'),
              child: const Text('Export code only'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'export_data'),
              child: const Text('Export with data'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, 'backup_encrypted'),
              child: const Text('Export encrypted backup'),
            ),
          ],
        );
      },
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'export_data':
        await _export(a, withData: true);
        break;
      case 'export_code':
        await _export(a, withData: false);
        break;
      case 'backup_encrypted':
        await _backupEncrypted(a);
        break;
      case 'duplicate':
        await _duplicateApp(a);
        break;
    }
  }

  Future<void> _renameApp(AppMeta a) async {
    final controller = TextEditingController(text: a.name);
    controller.selection = TextSelection(
      baseOffset: 0,
      extentOffset: controller.text.length,
    );
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rename app'),
        content: SizedBox(
          width: dialogWidth(ctx),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: dialogMaxHeight(ctx, fraction: 0.85),
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ValueListenableBuilder<TextEditingValue>(
                    valueListenable: controller,
                    builder: (context, v, child) {
                      final normalized = normalizeAppName(v.text);
                      final err = appNameError(
                        normalized,
                        self: a,
                        apps: store.apps,
                      );
                      return TextField(
                        controller: controller,
                        autofocus: true,
                        decoration: InputDecoration(
                          labelText: 'App name',
                          helperText:
                              'Shown in your library. This does not change the app file itself.',
                          errorText: err,
                          border: const OutlineInputBorder(),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Text(
                    a.manifestId == null
                        ? 'Heads up: this app has no app ID in its file, so future updates are matched by this name. After renaming, a future update may install as a separate copy instead of upgrading this app and its saved data.'
                        : 'Future updates with the same app ID will still match this app.',
                  ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: controller,
            builder: (context, v, child) {
              final normalized = normalizeAppName(v.text);
              final ok =
                  appNameError(normalized, self: a, apps: store.apps) == null &&
                  normalized != a.name;
              return FilledButton(
                onPressed: ok ? () => Navigator.pop(ctx, true) : null,
                child: const Text('Save name'),
              );
            },
          ),
        ],
      ),
    );
    if (saved != true || !mounted) {
      controller.dispose();
      return;
    }
    final newName = normalizeAppName(controller.text);
    controller.dispose();
    try {
      await store.renameApp(a, newName);
    } catch (e) {
      if (mounted) {
        await _errorDialog(
          'Rename failed',
          'The name was not changed.\n\nDetails: ${logSafeLine(e)}',
        );
      }
      return;
    }
    if (mounted) {
      setState(() {});
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Renamed to "$newName".')));
    }
  }

  Future<void> _duplicateApp(AppMeta a) async {
    Manifest? manifest;
    try {
      manifest = parseManifest(await store.codeFile(a).readAsString());
    } catch (_) {}
    final declaredPerms = manifest?.declaredPermissions ?? const <String>[];
    final declaredHosts = manifest?.declaredHosts ?? const <String>[];
    final nameController = TextEditingController(
      text: copyNameFor(a, store.apps),
    );
    final approvedPerms = <String>{
      for (final p in declaredPerms)
        if (a.approvedPermissions.contains(p)) p,
    };
    final approvedHosts = <String>{
      for (final h in declaredHosts)
        if (a.approvedHosts.contains(h)) h,
    };
    // Validation dummy: identity is a NEW app, so the source's own
    // name must also collide-block (appNameError short-circuit uses
    // self; a fresh dummy self makes every existing name a collision).
    final dummy = AppMeta(
      uuid: '__new__',
      name: '',
      format: a.format,
      source: 'duplicate',
      contentHash: '',
      createdAt: DateTime.now(),
      lastOpenedAt: DateTime.now(),
    );
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Duplicate app?'),
          content: SizedBox(
            width: dialogWidth(ctx),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: dialogMaxHeight(ctx, fraction: 0.85),
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'This creates a separate copy called "${a.name}" with the same code and a copy of its saved data as of now. The two apps will not share changes afterwards.',
                    ),
                    const SizedBox(height: AppSpacing.md),
                    ValueListenableBuilder<TextEditingValue>(
                      valueListenable: nameController,
                      builder: (context, v, child) {
                        final err = appNameError(
                          normalizeAppName(v.text),
                          self: dummy,
                          apps: store.apps,
                        );
                        return TextField(
                          controller: nameController,
                          autofocus: true,
                          textInputAction: TextInputAction.done,
                          decoration: InputDecoration(
                            labelText: 'Name for the copy',
                            errorText: err,
                            border: const OutlineInputBorder(),
                          ),
                        );
                      },
                    ),
                    if (declaredPerms.isNotEmpty ||
                        declaredHosts.isNotEmpty) ...[
                      const SizedBox(height: AppSpacing.md),
                      for (final perm in declaredPerms)
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(permissionLabel(perm)),
                          subtitle: const Text(
                            'This copy may show system notifications',
                          ),
                          value: approvedPerms.contains(perm),
                          onChanged: (v) => setDialogState(() {
                            v
                                ? approvedPerms.add(perm)
                                : approvedPerms.remove(perm);
                          }),
                        ),
                      for (final host in declaredHosts)
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text('Network access to $host'),
                          subtitle: const Text(
                            'This copy may contact this host (https only)',
                          ),
                          value: approvedHosts.contains(host),
                          onChanged: (v) => setDialogState(() {
                            v
                                ? approvedHosts.add(host)
                                : approvedHosts.remove(host);
                          }),
                        ),
                      Text(
                        'The copy starts with what you choose here. You can change this later in Permissions.',
                        style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                          color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                    const SizedBox(height: AppSpacing.md),
                    const Text(
                      'Tags are copied. Safety snapshots are not. Anything stored only inside the app page - not in its Monofile database - is not copied.',
                    ),
                  ],
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: nameController,
              builder: (context, v, child) {
                final valid =
                    appNameError(
                      normalizeAppName(v.text),
                      self: dummy,
                      apps: store.apps,
                    ) ==
                    null;
                return FilledButton(
                  onPressed: valid ? () => Navigator.pop(ctx, true) : null,
                  child: const Text('Make copy'),
                );
              },
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) {
      nameController.dispose();
      return;
    }
    final newName = normalizeAppName(nameController.text);
    nameController.dispose();
    BuildContext? busyCtx;
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dctx) {
          busyCtx = dctx;
          return AlertDialog(
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const CircularProgressIndicator(semanticsLabel: 'Duplicating'),
                const SizedBox(height: AppSpacing.lg),
                Semantics(
                  container: true,
                  liveRegion: true,
                  label: 'Duplicating ${a.name}',
                  child: Text('Duplicating ${a.name}...'),
                ),
              ],
            ),
          );
        },
      ),
    );
    try {
      final created = await store.duplicateApp(
        a,
        uuid: newUuid(),
        name: newName,
        approvedPermissions: approvedPerms,
        approvedHosts: approvedHosts,
      );
      if (busyCtx != null && busyCtx!.mounted) {
        Navigator.of(busyCtx!).pop();
      }
      if (mounted) {
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '$newName created. It is a separate copy with its own saved data.',
            ),
            action: SnackBarAction(
              label: 'Open',
              onPressed: () {
                unawaited(
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => RunnerScreen(store: store, app: created),
                    ),
                  ),
                );
              },
            ),
          ),
        );
      }
    } catch (e) {
      if (busyCtx != null && busyCtx!.mounted) {
        Navigator.of(busyCtx!).pop();
      }
      if (mounted) {
        await _errorDialog(
          isOutOfSpaceError(e) ? 'Not enough free space' : 'Duplicate failed',
          isOutOfSpaceError(e)
              ? 'There is not enough free space to make the copy. Free up some space, then try again. The original app and its saved data are unchanged.'
              : 'The copy was not created. The original app and its saved data are unchanged.\n\nDetails: ${logSafeLine(e)}',
        );
      }
    }
  }

  /// Long-press shortcut: opens the tile's own app menu via
  /// its PopupMenuButton state (the button computes its own anchor
  /// internally: deterministic, no manual rect math).
  final Map<String, GlobalKey<PopupMenuButtonState<String>>> _menuKeys = {};

  void _openAppMenu(AppMeta a) {
    _menuKeys[a.uuid]?.currentState?.showButtonMenu();
  }

  List<PopupMenuEntry<String>> _appMenuItems(AppMeta a) {
    final scheme = Theme.of(context).colorScheme;
    // Cached flag: no sync directory IO while building a menu.
    final hasSnapshot = a.hasSnapshot;
    Row item(IconData icon, String label, [Color? color]) => Row(
      children: [
        Icon(icon, color: color),
        const SizedBox(width: AppSpacing.md),
        Text(label, style: TextStyle(color: color)),
      ],
    );
    // Export trio with outcome subtitles: the three
    // exports differ in data/password, and users conflated them.
    Widget exportItem(IconData icon, String label, String sub) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        item(icon, label),
        Padding(
          padding: const EdgeInsets.only(left: 40, top: 2),
          child: Text(
            sub,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
    return [
      PopupMenuItem(
        value: 'export_data',
        child: exportItem(
          Icons.upload_file,
          'Export with data',
          'App + saved data in a file you can share',
        ),
      ),
      PopupMenuItem(
        value: 'export_code',
        child: exportItem(
          Icons.code,
          'Export code only',
          'App file only. It starts with empty saved data.',
        ),
      ),
      PopupMenuItem(
        value: 'backup_encrypted',
        child: exportItem(
          Icons.enhanced_encryption,
          'Export encrypted backup',
          'App + data protected by a password (.bak)',
        ),
      ),
      const PopupMenuDivider(),
      PopupMenuItem(
        value: 'permissions',
        child: item(Icons.shield_outlined, 'Permissions'),
      ),
      PopupMenuItem(
        value: 'tags',
        child: item(Icons.sell_outlined, 'Edit tags'),
      ),
      PopupMenuItem(
        value: 'pin',
        child: item(
          a.pinned ? Icons.push_pin_outlined : Icons.push_pin,
          a.pinned ? 'Unpin' : 'Pin to top',
        ),
      ),
      PopupMenuItem(
        value: 'home_screen',
        child: item(Icons.input, 'Add to home screen'),
      ),
      PopupMenuItem(
        value: 'history',
        child: item(Icons.timeline, 'Version history'),
      ),
      PopupMenuItem(
        value: 'details',
        child: item(Icons.info_outline, 'App details'),
      ),
      PopupMenuItem(
        value: 'rename',
        child: item(Icons.drive_file_rename_outline, 'Rename'),
      ),
      PopupMenuItem(
        value: 'duplicate',
        child: exportItem(
          Icons.content_copy_outlined,
          'Duplicate in library',
          'A separate copy on this device; no file leaves',
        ),
      ),
      PopupMenuItem(
        value: 'copy_code',
        child: exportItem(
          Icons.copy,
          'Copy app code',
          'Paste the app file anywhere as text',
        ),
      ),
      PopupMenuItem(
        value: 'rollback',
        enabled: hasSnapshot,
        child: item(
          Icons.history,
          hasSnapshot ? 'Roll back database' : 'Roll back (no snapshot yet)',
        ),
      ),
      PopupMenuItem(
        value: 'delete',
        child: item(Icons.delete_outline, 'Delete app', scheme.error),
      ),
    ];
  }

  Future<void> _onAppAction(AppMeta a, String v) async {
    switch (v) {
      case 'export_data':
        await _export(a, withData: true);
      case 'export_code':
        await _export(a, withData: false);
      case 'backup_encrypted':
        await _backupEncrypted(a);
      case 'permissions':
        await _permissions(a);
      case 'tags':
        await _editTags(a);
      case 'copy_code':
        final codeText = stripExportBlock(
          await store.codeFile(a).readAsString(),
        );
        await Clipboard.setData(ClipboardData(text: codeText));
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('App code copied.')));
        }
        break;
      case 'home_screen':
        var requested = false;
        try {
          requested =
              await const MethodChannel(
                'com.jjjardev.monofile/intake',
              ).invokeMethod<bool>('pinShortcut', {
                'uuid': a.uuid,
                'label': a.name,
              }) ??
              false;
        } catch (_) {}
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                requested
                    ? 'Follow your launcher prompt to add ${a.name} to your home screen.'
                    : 'Your launcher does not support pinned shortcuts.',
              ),
            ),
          );
        }
        break;
      case 'pin':
        a.pinned = !a.pinned;
        await store.save();
        if (mounted) setState(() {});
        break;
      case 'history':
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => HistoryScreen(store: store, app: a),
          ),
        );
      case 'details':
        await _showAppDetails(a);
      case 'rename':
        await _renameApp(a);
      case 'duplicate':
        await _duplicateApp(a);
      case 'rollback':
        await _rollback(a);
      case 'delete':
        await _delete(a);
    }
  }

  /// About/Settings surface: the spec's shell owns a
  /// settings surface; previously version/offline info was a tiny
  /// non-interactive line and per-app settings hid behind ⋮ with no
  /// signpost.
  String _relativeDay(DateTime d) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(d.year, d.month, d.day);
    final diff = today.difference(day).inDays;
    if (diff <= 0) return 'opened today';
    if (diff == 1) return 'opened yesterday';
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return 'opened ${d.day} ${months[d.month - 1]}';
  }

  /// One numbered step row for the empty-library state, merged into a
  /// single TalkBack stop.
  Widget _emptyStep(int n, String text) => StepRow(n: n, text: text);

  Widget _gridThumb(AppMeta a) {
    if (a.thumbReady) {
      return Image.file(
        store.thumbFile(a),
        width: double.infinity,
        height: double.infinity,
        cacheWidth: 360,
        fit: BoxFit.cover,
        alignment: Alignment.topCenter,
        errorBuilder: (_, _, _) => Center(child: _initialTile(a)),
      );
    }
    return Center(child: _initialTile(a));
  }

  Widget _gridCard(AppMeta a) {
    return Card(
      child: Stack(
        children: [
          InkWell(
            onTap: () async {
              await Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => RunnerScreen(store: store, app: a),
                ),
              );
              if (mounted) setState(() {});
            },
            onLongPress: () => _openAppMenu(a),
            child: MergeSemantics(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: ExcludeSemantics(
                      child: ClipRRect(
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(AppRadius.md),
                        ),
                        child: _gridThumb(a),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.md,
                      AppSpacing.sm,
                      AppSpacing.md,
                      0,
                    ),
                    child: Text(
                      a.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.md,
                      AppSpacing.xs,
                      AppSpacing.md,
                      AppSpacing.sm,
                    ),
                    child: Text(
                      '${a.pinned ? 'Pinned \u00b7 ' : ''}v${a.version} \u00b7 ${formatLabel(a.format)}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
          ),
          Positioned(
            top: 0,
            right: 0,
            child: PopupMenuButton<String>(
              key: _menuKeys.putIfAbsent(
                a.uuid,
                () => GlobalKey<PopupMenuButtonState<String>>(),
              ),
              tooltip: 'App options for ${a.name}',
              onSelected: (v) => _onAppAction(a, v),
              itemBuilder: (_) => _appMenuItems(a),
            ),
          ),
        ],
      ),
    );
  }

  Widget _thumb(AppMeta a) {
    // Real captured thumbnail from first run when available (D38).
    // Existence is cached on the meta, so build does no sync stat;
    // decoding is capped to the 52dp tile at 2x.
    if (a.thumbReady) {
      final scheme = Theme.of(context).colorScheme;
      return Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(color: scheme.outlineVariant),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.md - 1),
          child: Image.file(
            store.thumbFile(a),
            width: 52,
            height: 52,
            cacheWidth: 104,
            cacheHeight: 104,
            fit: BoxFit.cover,
            alignment: Alignment.topCenter,
            errorBuilder: (_, _, _) => _initialTile(a),
          ),
        ),
      );
    }
    return _initialTile(a);
  }

  Widget _initialTile(AppMeta a) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: 52,
      height: 52,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.md),
        color: scheme.secondaryContainer,
        border: Border.all(color: scheme.outlineVariant),
      ),
      alignment: Alignment.center,
      child: Text(
        a.name.isEmpty ? '?' : a.name.characters.first.toUpperCase(),
        style: Theme.of(context).textTheme.headlineSmall?.copyWith(
          color: scheme.onSecondaryContainer,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final visible = _visible;
    return Scaffold(
      appBar: AppBar(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.asset(
                'assets/icon_small.png',
                width: 30,
                height: 30,
                cacheWidth: 90,
                cacheHeight: 90,
              ),
            ),
            const SizedBox(width: 10),
            const Text('Monofile'),
          ],
        ),
        actions: [
          TextButton.icon(
            icon: const Icon(Icons.auto_fix_high),
            label: const Text('Monofile Builder'),
            onPressed: () async {
              await Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => PromptKitScreen(store: store),
                ),
              );
              if (mounted) setState(() {});
            },
          ),
          IconButton(
            icon: const Icon(Icons.settings),
            tooltip: 'Settings',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => SettingsScreen(
                  store: store,
                  onShowWelcome: () => _openOnboarding(replay: true),
                ),
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          if (store.apps.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.md,
                AppSpacing.lg,
                AppSpacing.sm,
              ),
              child: SearchBar(
                hintText: 'Search apps and tags',
                leading: const Icon(Icons.search),
                trailing: [
                  if (_query.isNotEmpty)
                    IconButton(
                      icon: const Icon(Icons.clear),
                      tooltip: 'Clear search',
                      onPressed: () {
                        _search.clear();
                        setState(() => _query = '');
                      },
                    ),
                  IconButton(
                    icon: Icon(
                      _libraryGrid ? Icons.view_list : Icons.grid_view,
                    ),
                    tooltip: _libraryGrid ? 'Show as list' : 'Show as grid',
                    onPressed: () {
                      setState(() => _libraryGrid = !_libraryGrid);
                      unawaited(store.setLibraryGrid(_libraryGrid));
                    },
                  ),
                  PopupMenuButton<int>(
                    icon: const Icon(Icons.sort),
                    tooltip: 'Sort apps',
                    initialValue: _sortMode,
                    onSelected: (v) {
                      setState(() => _sortMode = v);
                      unawaited(store.saveSortMode(v));
                    },
                    // CheckedPopupMenuItem: TalkBack announces the
                    // current mode as checked: a visual-only
                    // check icon was inaudible.
                    itemBuilder: (_) => [
                      for (final (value, label) in const [
                        (0, 'Recently opened'),
                        (1, 'Name A-Z'),
                        (2, 'Recently added'),
                      ])
                        CheckedPopupMenuItem(
                          value: value,
                          checked: value == _sortMode,
                          child: Text(label),
                        ),
                    ],
                  ),
                ],
                controller: _search,
                onChanged: (v) => setState(() => _query = v),
              ),
            ),
          // Version/offline reassurance shows in both states:
          // previously hidden exactly on first run).
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              0,
              AppSpacing.lg,
              AppSpacing.xs,
            ),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Monofile $kHostVersion · works fully offline',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
          if (store.apps.any((a) => a.tags.isNotEmpty))
            SizedBox(
              // 56: 48px-tall chips clipped at large text scales.
              height: 56 * MediaQuery.textScalerOf(context).scale(14) / 14,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                children: [
                  for (final tag in {for (final a in store.apps) ...a.tags})
                    Padding(
                      padding: const EdgeInsets.only(right: AppSpacing.sm),
                      child: FilterChip(
                        label: Text(tag),
                        selected: _query == tag,
                        onSelected: (selected) {
                          if (selected) {
                            _search.text = tag;
                            setState(() => _query = tag);
                          } else {
                            _search.clear();
                            setState(() => _query = '');
                          }
                        },
                      ),
                    ),
                ],
              ),
            ),
          if (_busy) const LinearProgressIndicator(),
          Expanded(
            child: store.apps.isEmpty
                ? SingleChildScrollView(
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpacing.xxxl),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            decoration: BoxDecoration(
                              color: Theme.of(
                                context,
                              ).colorScheme.primaryContainer,
                              shape: BoxShape.circle,
                            ),
                            padding: const EdgeInsets.all(AppSpacing.xl),
                            child: Icon(
                              Icons.folder_open,
                              size: 40,
                              color: Theme.of(
                                context,
                              ).colorScheme.onPrimaryContainer,
                            ),
                          ),
                          const SizedBox(height: AppSpacing.lg),
                          Text(
                            'No apps yet',
                            style: Theme.of(context).textTheme.headlineSmall
                                ?.copyWith(fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(height: AppSpacing.sm),
                          _emptyStep(
                            1,
                            'Copy a Monofile Builder prompt and describe your app idea right in the setup.',
                          ),
                          _emptyStep(
                            2,
                            'Paste the prompt into any AI and send it.',
                          ),
                          _emptyStep(
                            3,
                            'Paste the AI\'s reply back here: Monofile cleans it and installs only the app file.',
                          ),
                          const SizedBox(height: AppSpacing.lg),
                          FilledButton.icon(
                            icon: const Icon(Icons.auto_fix_high),
                            label: const Text('Build my first app'),
                            onPressed: () async {
                              await Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => PromptKitScreen(store: store),
                                ),
                              );
                              if (mounted) setState(() {});
                            },
                          ),
                          const SizedBox(height: AppSpacing.sm),
                          TextButton.icon(
                            icon: const Icon(Icons.paste),
                            label: const Text('Paste AI output'),
                            onPressed: _importFromPaste,
                          ),
                          TextButton.icon(
                            icon: const Icon(Icons.folder_open),
                            label: const Text('Open a file'),
                            onPressed: _importFromFile,
                          ),
                          const SizedBox(height: AppSpacing.lg),
                          // Example apps live in the Monofile Apps collection, not in
                          // the APK (D93): Monofile is offline-first, so
                          // the card points at where to get a file and
                          // how to bring it in (share, picker, paste).
                          Card(
                            child: Padding(
                              padding: const EdgeInsets.all(AppSpacing.lg),
                              child: Column(
                                children: [
                                  const Text(
                                    'Or try an example app first',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: AppSpacing.sm),
                                  const Text(
                                    'Example apps you can download (needs internet once; the apps then work offline) live in the Monofile Apps collection at github.com/jjjardev/monofile-apps. Isekai Indexer (an offline anime catalogue) is there too. Tap Browse example apps above to install one right here in Monofile, or download a file from the collection and open/share it in.',
                                    textAlign: TextAlign.center,
                                  ),
                                  const SizedBox(height: AppSpacing.md),
                                  FilledButton.icon(
                                    icon: const Icon(Icons.storefront_outlined),
                                    label: const Text('Browse example apps'),
                                    onPressed: () => Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                        builder: (_) => CommunityStoreScreen(
                                          intake: widget.intake,
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: AppSpacing.sm),
                                  OutlinedButton.icon(
                                    icon: const Icon(Icons.open_in_browser),
                                    label: const Text('Open in browser'),
                                    onPressed: () async {
                                      final messenger = ScaffoldMessenger.of(
                                        context,
                                      );
                                      var opened = false;
                                      try {
                                        opened =
                                            await const MethodChannel(
                                              'com.jjjardev.monofile/intake',
                                            ).invokeMethod<bool>('openUrl', {
                                              'url':
                                                  'https://github.com/jjjardev/monofile-apps',
                                            }) ??
                                            false;
                                      } catch (_) {}
                                      if (!opened && mounted) {
                                        messenger.showSnackBar(
                                          const SnackBar(
                                            content: Text(
                                              'No browser available. Use Copy Monofile Apps link below instead.',
                                            ),
                                          ),
                                        );
                                      }
                                    },
                                  ),
                                  const SizedBox(height: AppSpacing.sm),
                                  TextButton.icon(
                                    icon: const Icon(Icons.link),
                                    label: const Text(
                                      'Copy Monofile Apps link',
                                    ),
                                    onPressed: () async {
                                      final messenger = ScaffoldMessenger.of(
                                        context,
                                      );
                                      await Clipboard.setData(
                                        const ClipboardData(
                                          text:
                                              'https://github.com/jjjardev/monofile-apps',
                                        ),
                                      );
                                      if (!mounted) return;
                                      messenger.showSnackBar(
                                        const SnackBar(
                                          content: Text(
                                            'Monofile Apps link copied.',
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                : visible.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.search_off,
                          size: 40,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                        const SizedBox(height: AppSpacing.md),
                        const Text('Nothing matches your search.'),
                        TextButton(
                          onPressed: () {
                            _search.clear();
                            setState(() => _query = '');
                          },
                          child: const Text('Clear search'),
                        ),
                      ],
                    ),
                  )
                : _libraryGrid
                ? GridView.builder(
                    padding: const EdgeInsets.all(AppSpacing.lg),
                    gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 190,
                      mainAxisExtent:
                          212 * MediaQuery.textScalerOf(context).scale(14) / 14,
                      mainAxisSpacing: AppSpacing.md,
                      crossAxisSpacing: AppSpacing.md,
                    ),
                    itemCount: visible.length,
                    itemBuilder: (ctx, i) => _gridCard(visible[i]),
                  )
                : ListView.builder(
                    itemCount: visible.length,
                    itemBuilder: (ctx, i) {
                      final a = visible[i];
                      return ListTile(
                        leading: ExcludeSemantics(child: _thumb(a)),
                        title: Text(a.name),
                        subtitle: Text(
                          '${a.pinned ? 'Pinned · ' : ''}v${a.version} · ${formatLabel(a.format)} · ${_relativeDay(a.lastOpenedAt)}${a.tags.isEmpty ? '' : ' · ${a.tags.join(', ')}'}',
                        ),
                        trailing: PopupMenuButton<String>(
                          key: _menuKeys.putIfAbsent(
                            a.uuid,
                            () => GlobalKey<PopupMenuButtonState<String>>(),
                          ),
                          tooltip: 'App options for ${a.name}',
                          onSelected: (v) => _onAppAction(a, v),
                          itemBuilder: (_) => _appMenuItems(a),
                        ),
                        onTap: () async {
                          await Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) =>
                                  RunnerScreen(store: store, app: a),
                            ),
                          );
                          if (mounted) setState(() {});
                        },
                        onLongPress: () => _openAppMenu(a),
                      );
                    },
                  ),
          ),
        ],
      ),
      floatingActionButton: store.apps.isEmpty
          ? null
          : PopupMenuButton<String>(
              tooltip: 'Add an app',
              onSelected: (v) {
                if (v == 'file') _importFromFile();
                if (v == 'paste') _importFromPaste();
                if (v == 'store') {
                  unawaited(
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) =>
                            CommunityStoreScreen(intake: widget.intake),
                      ),
                    ),
                  );
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(
                  value: 'file',
                  child: Text('Open .html/.py file'),
                ),
                PopupMenuItem(value: 'paste', child: Text('Paste AI output')),
                PopupMenuItem(
                  value: 'store',
                  child: Text('Browse example apps'),
                ),
              ],
              child: SizedBox(
                width: 56,
                height: 56,
                child: Card(
                  // margin zero: CardTheme's vertical 4dp margin
                  // inset the circle to ~56x48: an ellipse. Explicit
                  // elevation restores standard FAB tonal depth.
                  margin: EdgeInsets.zero,
                  elevation: 6,
                  shape: const CircleBorder(),
                  color: Theme.of(context).colorScheme.primary,
                  child: Icon(
                    Icons.add,
                    color: Theme.of(context).colorScheme.onPrimary,
                    size: 28,
                  ),
                ),
              ),
            ),
    );
  }
}
