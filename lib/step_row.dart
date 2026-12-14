import 'package:flutter/material.dart';

import 'theme/app_tokens.dart';

/// One numbered step row, merged into a single TalkBack stop.
/// Shared by the library empty state and the Builder screen — the
/// former two copy-pasted implementations had already drifted
/// (V3-10/ARCH-12).
class StepRow extends StatelessWidget {
  final int n;
  final String text;
  const StepRow({super.key, required this.n, required this.text});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.only(bottom: AppSpacing.sm),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CircleAvatar(
              radius: 12,
              backgroundColor: scheme.primaryContainer,
              foregroundColor: scheme.onPrimaryContainer,
              child: Text('$n', style: Theme.of(context).textTheme.labelSmall),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(child: Text(text)),
          ],
        ),
      ),
    );
  }
}
