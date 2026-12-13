import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'screens/library.dart';
import 'storage.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = MonofileStore();
  await store.init();
  runApp(MonofileApp(store: store));
}

class MonofileApp extends StatefulWidget {
  final MonofileStore store;
  const MonofileApp({super.key, required this.store});

  @override
  State<MonofileApp> createState() => _MonofileAppState();
}

class _MonofileAppState extends State<MonofileApp>
    with WidgetsBindingObserver {
  static const _intake = MethodChannel('com.jjjardev.monofile/intake');
  static const _intakeEvents =
      EventChannel('com.jjjardev.monofile/intake/events');
  final ValueNotifier<IntakePayload?> _intakePayload =
      ValueNotifier<IntakePayload?>(null);
  StreamSubscription<dynamic>? _intakeSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _pollIntake());
    // Live share/view intents while the app is running (no resume poll).
    _intakeSub = _intakeEvents.receiveBroadcastStream().listen((event) {
      if (event is Map) {
        final text = event['text']?.toString();
        final source = event['source']?.toString() ?? 'shared';
        if (source == '__error_too_large__') {
          _intakePayload.value =
              const IntakePayload('', '__error_too_large__');
          return;
        }
        if (text != null && text.trim().isNotEmpty) {
          _intakePayload.value = IntakePayload(text, source);
        }
      }
    }, onError: (_) {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _intakeSub?.cancel();
    _intakePayload.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _pollIntake();
  }

  Future<void> _pollIntake() async {
    try {
      final result = await _intake.invokeMapMethod<String, dynamic>('takePayload');
      final text = result?['text']?.toString();
      final source = result?['source']?.toString() ?? 'shared';
      if (source == '__error_too_large__') {
        _intakePayload.value = const IntakePayload('', '__error_too_large__');
        return;
      }
      if (text != null && text.trim().isNotEmpty) {
        _intakePayload.value = IntakePayload(text, source);
      }
    } catch (_) {
      // No native payload (desktop/tests): ignore.
    }
  }

  ThemeData _theme(Brightness brightness) {
    final scheme = ColorScheme.fromSeed(
        seedColor: const Color(0xFF0F766E), brightness: brightness);
    final base = ThemeData(
      colorScheme: scheme,
      useMaterial3: true,
      brightness: brightness,
    );
    return base.copyWith(
      appBarTheme: AppBarTheme(
        elevation: 0,
        scrolledUnderElevation: 0.5,
        backgroundColor: scheme.surface,
        foregroundColor: scheme.onSurface,
        titleTextStyle: base.textTheme.titleLarge?.copyWith(
          fontWeight: FontWeight.w600,
          color: scheme.onSurface,
        ),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        margin: const EdgeInsets.symmetric(vertical: 4),
        color: scheme.surfaceContainerLow,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      dialogTheme: DialogThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      ),
      searchBarTheme: SearchBarThemeData(
        elevation: const WidgetStatePropertyAll(0),
        backgroundColor: WidgetStatePropertyAll(scheme.surfaceContainerHigh),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
        ),
        padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 16)),
        constraints: const BoxConstraints(minHeight: 52),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
      ),
      listTileTheme: ListTileThemeData(
        subtitleTextStyle: base.textTheme.bodySmall?.copyWith(
          color: scheme.onSurfaceVariant,
        ),
      ),
      chipTheme: base.chipTheme.copyWith(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      dividerTheme: DividerThemeData(color: scheme.outlineVariant),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(64, 48),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Monofile',
      debugShowCheckedModeBanner: false,
      theme: _theme(Brightness.light),
      darkTheme: _theme(Brightness.dark),
      themeMode: ThemeMode.system,
      home: LibraryScreen(store: widget.store, intake: _intakePayload),
    );
  }
}
