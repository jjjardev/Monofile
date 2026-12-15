import 'package:flutter/material.dart';

import '../community_fetch.dart';
import '../domain/app_meta.dart';
import '../domain/community_catalog.dart';
import '../theme/app_tokens.dart';
import 'library.dart' show IntakePayload;

/// Community example-apps browse: a fixed-repo, payment-free
/// listing. Tapping Install downloads the file and hands it to the
/// EXISTING intake queue: the nutrition label, confirm sheet and
/// duplicate dialog always run; nothing auto-installs here.
class CommunityStoreScreen extends StatefulWidget {
  final ValueNotifier<IntakePayload?> intake;
  final CommunityFetcher? fetcher;
  const CommunityStoreScreen({super.key, required this.intake, this.fetcher});

  @override
  State<CommunityStoreScreen> createState() => _CommunityStoreScreenState();
}

class _CommunityStoreScreenState extends State<CommunityStoreScreen> {
  late final CommunityFetcher _fetcher = widget.fetcher ?? CommunityFetcher();
  List<CommunityApp>? _apps;
  String? _error;
  final Map<String, List<CommunityFile>> _files = {};
  final Set<String> _filesLoading = {};
  final Set<String> _filesFailed = {};
  String? _downloading;

  @override
  void initState() {
    super.initState();
    _loadApps();
  }

  String _errorCopy(CommunityFetchException e) => switch (e.kind) {
    CommunityFetchKind.offline =>
      "Couldn't load example apps. Check your connection and try again.",
    CommunityFetchKind.timeout => 'Loading example apps timed out. Try again.',
    CommunityFetchKind.httpStatus when e.status == 403 || e.status == 429 =>
      'GitHub is busy right now (its free limit). Try again in a bit, or open the collection in your browser.',
    CommunityFetchKind.httpStatus =>
      'GitHub could not load the example list right now. Try again, or open the collection in your browser.',
    CommunityFetchKind.tooLarge => 'That file is larger than the 32 MB limit.',
    CommunityFetchKind.badRedirect =>
      'GitHub sent us somewhere unexpected. Nothing was downloaded.',
    CommunityFetchKind.integrity =>
      'That file did not match its listing, so nothing was downloaded.',
    CommunityFetchKind.badJson =>
      'GitHub sent an unreadable response. Try again, or open the collection in your browser.',
  };

  Future<void> _loadApps() async {
    setState(() => _error = null);
    try {
      final apps = await _fetcher.fetchApps();
      if (!mounted) return;
      setState(() => _apps = apps);
    } on CommunityFetchException catch (e) {
      if (!mounted) return;
      setState(() => _error = _errorCopy(e));
    } catch (_) {
      if (!mounted) return;
      setState(
        () => _error =
            "Couldn't load example apps. Check your connection and try again.",
      );
    }
  }

  Future<void> _loadFiles(String slug) async {
    if (_files.containsKey(slug) || _filesLoading.contains(slug)) return;
    setState(() {
      _filesLoading.add(slug);
      _filesFailed.remove(slug);
    });
    try {
      final files = await _fetcher.fetchFiles(slug);
      if (!mounted) return;
      setState(() {
        _files[slug] = files;
        _filesLoading.remove(slug);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _filesLoading.remove(slug);
        _filesFailed.add(slug);
      });
    }
  }

  Future<void> _install(CommunityApp app, CommunityFile file) async {
    if (_downloading != null) return;
    setState(() => _downloading = '${app.slug}/${file.name}');
    try {
      final text = await _fetcher.downloadText(app.slug, file);
      if (!mounted) return;
      if (text.trim().isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('That file was empty. Nothing was installed.'),
          ),
        );
        return;
      }
      widget.intake.value = IntakePayload(
        text,
        'github: jjjardev/monofile-apps - apps/${app.slug}/${file.name}',
      );
      Navigator.pop(context);
    } on CommunityFetchException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(_errorCopy(e))));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            "Couldn't download that file. Check your connection and try again.",
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _downloading = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Example apps')),
      body: _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.xxl),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.cloud_off_outlined,
                      size: 40,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    Text(_error!, textAlign: TextAlign.center),
                    const SizedBox(height: AppSpacing.lg),
                    FilledButton(
                      onPressed: _loadApps,
                      child: const Text('Try again'),
                    ),
                  ],
                ),
              ),
            )
          : _apps == null
          ? Center(
              child: Semantics(
                container: true,
                liveRegion: true,
                label: 'Loading example apps',
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const CircularProgressIndicator(
                      semanticsLabel: 'Loading example apps',
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    const Text('Loading example apps...'),
                  ],
                ),
              ),
            )
          : _apps!.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.xxl),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'No example apps found right now.',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    FilledButton(
                      onPressed: _loadApps,
                      child: const Text('Try again'),
                    ),
                  ],
                ),
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(AppSpacing.lg),
              children: [
                Text(
                  'Free example apps from the Monofile Apps collection on GitHub. Nothing installs until you tap a file and approve it.',
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: AppSpacing.lg),
                for (final app in _apps!)
                  Card(
                    child: ExpansionTile(
                      leading: Icon(
                        Icons.folder_outlined,
                        color: theme.colorScheme.primary,
                      ),
                      title: Text(app.slug),
                      onExpansionChanged: (open) {
                        if (open) _loadFiles(app.slug);
                      },
                      children: [
                        if (_filesLoading.contains(app.slug))
                          const Padding(
                            padding: EdgeInsets.all(AppSpacing.lg),
                            child: Row(
                              children: [
                                SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    semanticsLabel: 'Loading files',
                                  ),
                                ),
                                SizedBox(width: AppSpacing.md),
                                Text('Loading files...'),
                              ],
                            ),
                          )
                        else if (_filesFailed.contains(app.slug))
                          Padding(
                            padding: const EdgeInsets.all(AppSpacing.lg),
                            child: Row(
                              children: [
                                const Expanded(
                                  child: Text(
                                    "Couldn't load this app's files. Check your connection and try again.",
                                  ),
                                ),
                                TextButton(
                                  onPressed: () => _loadFiles(app.slug),
                                  child: const Text('Try again'),
                                ),
                              ],
                            ),
                          )
                        else
                          for (final file in _files[app.slug] ?? const [])
                            ListTile(
                              title: Text(file.name),
                              subtitle: Text(
                                [
                                  if (file.size >= 0) formatBytes(file.size),
                                  if (file.oversized)
                                    'Too large for Monofile (> 32 MB)',
                                ].join(' - '),
                              ),
                              trailing: Semantics(
                                container: true,
                                button: true,
                                enabled:
                                    !(_downloading != null || file.oversized),
                                label: file.oversized
                                    ? 'Install ${file.name}, too large for Monofile'
                                    : 'Install ${file.name}',
                                child: ExcludeSemantics(
                                  child: FilledButton(
                                    onPressed:
                                        (_downloading != null || file.oversized)
                                        ? null
                                        : () => _install(app, file),
                                    child: Text(
                                      _downloading == '${app.slug}/${file.name}'
                                          ? 'Downloading...'
                                          : 'Install',
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        if ((_files[app.slug]?.length ?? 0) > 1)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(
                              AppSpacing.lg,
                              0,
                              AppSpacing.lg,
                              AppSpacing.md,
                            ),
                            child: Text(
                              'Paired files (like an HTML app and its Python CLI) share one app - install one; the second will offer an upgrade instead.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
    );
  }
}
