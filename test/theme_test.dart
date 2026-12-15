import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:monofile/models.dart';
import 'package:monofile/prompt_kit.dart';
import 'package:monofile/screens/library.dart';
import 'package:monofile/storage.dart';
import 'package:monofile/theme/app_theme.dart';

void main() {
  group('plain-language glossary (DC-2)', () {
    test('format and permission labels are human', () {
      expect(formatLabel('html'), 'HTML app');
      expect(formatLabel('python'), 'Python app');
      expect(formatLabel('hybrid'), 'Hybrid app');
      expect(permissionLabel('notifications'), 'Notifications');
    });
  });

  group('design system (DC-7)', () {
    testWidgets('all button types meet 48dp height', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: Scaffold(
            body: Column(
              children: [
                FilledButton(onPressed: () {}, child: const Text('F')),
                TextButton(onPressed: () {}, child: const Text('T')),
                OutlinedButton(onPressed: () {}, child: const Text('O')),
                IconButton(onPressed: () {}, icon: const Icon(Icons.add)),
              ],
            ),
          ),
        ),
      );
      for (final type in [
        FilledButton,
        TextButton,
        OutlinedButton,
        IconButton,
      ]) {
        final size = tester.getSize(find.byType(type).first);
        expect(
          size.height,
          greaterThanOrEqualTo(48),
          reason: '$type touch target',
        );
      }
    });

    testWidgets('empty library shows first-run paths', (tester) async {
      // No real IO in the widget-test body (fake-async zone): the empty
      // state never touches the filesystem, so a bare path suffices.
      final store = MonofileStore()
        ..debugSetRoot(Directory('${Directory.systemTemp.path}/muitest'));
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: LibraryScreen(
            store: store,
            intake: ValueNotifier<IntakePayload?>(null),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Build my first app'), findsOneWidget);
      expect(find.text('Open a file'), findsOneWidget);
      expect(find.text('Copy Monofile Apps link'), findsOneWidget);
      expect(find.textContaining('monofile-apps'), findsWidgets);
      expect(find.textContaining('works fully offline'), findsOneWidget);
    });
  });

  group('idea-filled new prompts (Stage-2)', () {
    test('idea replaces placeholder and still ends the prompt', () {
      final p = variantNewHtml(idea: 'A workshop checklist app');
      expect(p.trim().endsWith('A workshop checklist app'), isTrue);
      expect(p, isNot(contains('<describe your app here>')));
      final bare = variantNewHtml();
      expect(bare.trim().endsWith('<describe your app here>'), isTrue);
    });
  });
}
