import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_tokens.dart';

/// First-launch welcome guide (5 pages, step state: not PageView,
/// so TalkBack focus order is deterministic). Pushed over the library
/// (which stays mounted and keeps the intake queue alive); see
/// LibraryScreen._maybeShowOnboarding for the intake interplay.
class OnboardingScreen extends StatefulWidget {
  final bool replay;
  final VoidCallback onFinish;
  const OnboardingScreen({
    super.key,
    required this.replay,
    required this.onFinish,
  });

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _Page {
  final IconData icon;
  final String headline;
  final String body;
  const _Page(this.icon, this.headline, this.body);
}

const _pages = [
  _Page(
    Icons.apps,
    'Welcome to Monofile',
    'Monofile runs small apps that each live in a single file. Each app works without an internet connection. Each app also saves its own data in its own private database on this phone.',
  ),
  _Page(
    Icons.auto_fix_high,
    'Start with Monofile Builder',
    'Describe the app you want in Monofile Builder. Monofile prepares a prompt for you, with your description at the end. Copy the prompt and paste it into an AI chat. You choose the AI service. Anything you send to that service is handled by that service, not by Monofile. Send the prompt. The AI replies with a single file for your app.',
  ),
  _Page(
    Icons.paste,
    'Bring your app back',
    'Copy the AI reply, then share it into Monofile, open the file here, or paste it in. Monofile removes extra words and notes around the file. It keeps only the app file. Read the check screen first. It shows what the app can do, including notifications or network use. Then tap Install and run if the app looks right.',
  ),
  _Page(
    Icons.shield_outlined,
    'Your data stays on this phone',
    'No account. No Monofile server runs your apps or stores their data. Monofile does not send your apps or their saved data to anyone. An app may contact a site only if its file lists that site and you approve it. If you run it without permissions, it stays offline. The same choice applies to notifications.',
  ),
  _Page(
    Icons.history,
    'Examples, updates, and backups',
    'Try an example app. Example apps live in the Monofile Apps collection at github.com/jjjarder/monofile-apps. Download a file there once, then share it into Monofile, open it here, or paste it in. The app then runs offline. Update an app safely. When a newer file arrives, Monofile explains what will change before it updates your app. It first keeps a safety copy, so you can roll back if needed. Keep a backup. Use Export with data or Export encrypted backup in the menu beside an app to save a backup file. Keep that file somewhere safe.',
  ),
];

class _OnboardingScreenState extends State<OnboardingScreen> {
  int _page = 0;

  void _finish() {
    widget.onFinish();
    Navigator.pop(context);
  }

  void _back() {
    if (_page > 0) {
      setState(() => _page--);
    } else if (widget.replay) {
      Navigator.pop(context);
    } else {
      // First launch, page 1: exit the app, seen flag stays unset so
      // the guide shows again next launch (expected Android back).
      SystemNavigator.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = _pages[_page];
    final last = _page == _pages.length - 1;
    final fadeDuration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 200);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              // Header row: Skip/Close (focus order first).
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.sm,
                  vertical: AppSpacing.xs,
                ),
                child: Row(
                  children: [
                    if (widget.replay)
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('Close'),
                      )
                    else if (!last)
                      TextButton(onPressed: _finish, child: const Text('Skip')),
                  ],
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(AppSpacing.xxl),
                  child: AnimatedOpacity(
                    key: ValueKey(_page),
                    opacity: 1,
                    duration: fadeDuration,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          decoration: BoxDecoration(
                            color: theme.colorScheme.primaryContainer,
                            shape: BoxShape.circle,
                          ),
                          padding: const EdgeInsets.all(AppSpacing.xl),
                          child: ExcludeSemantics(
                            child: Icon(
                              p.icon,
                              size: 40,
                              color: theme.colorScheme.onPrimaryContainer,
                            ),
                          ),
                        ),
                        const SizedBox(height: AppSpacing.xxl),
                        Semantics(
                          header: true,
                          child: Text(
                            p.headline,
                            style: theme.textTheme.headlineSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(height: AppSpacing.lg),
                        Text(p.body, style: theme.textTheme.bodyLarge),
                      ],
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Semantics(
                      container: true,
                      liveRegion: true,
                      label: 'Page ${_page + 1} of ${_pages.length}',
                      child: Text(
                        'Page ${_page + 1} of ${_pages.length}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md),
                    Row(
                      children: [
                        if (_page > 0)
                          TextButton(
                            onPressed: _back,
                            child: const Text('Back'),
                          ),
                        const Spacer(),
                        FilledButton(
                          onPressed: () {
                            if (last) {
                              _finish();
                            } else {
                              setState(() => _page++);
                            }
                          },
                          child: Text(
                            last
                                ? (widget.replay ? 'Done' : 'Get started')
                                : 'Next',
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
