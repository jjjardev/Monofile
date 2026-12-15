// Result-dialog dismissal after a successful apply (VC4026 device
// catch): tapping Update applied the upgrade but left the dialog
// open with Update still tappable. The handler must pop to the
// root after every successful apply, including the Console Fix
// shape where the override already popped (context unmounted).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:monofile/agent_service.dart';
import 'package:monofile/domain/app_format.dart';
import 'package:monofile/storage.dart';
import 'package:monofile/screens/prompt_kit_screen.dart'
    show showAgentResultDialog;

void main() {
  late MonofileStore store;

  setUp(() {
    store = MonofileStore()
      ..debugSetRoot(Directory.systemTemp.createTempSync());
  });

  const result = AgentResult(
    code: '<!-- Monofile app v1 -->',
    formatLabel: 'html',
    format: AppFormat.html,
    failures: [],
    warnings: [],
    attempts: 1,
    tokensUsed: null,
    transportError: null,
  );

  Future<void> pumpOpener(
    WidgetTester tester, {
    required Future<void> Function(String code) override,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () async {
                await showAgentResultDialog(
                  ctx,
                  store,
                  result,
                  installOverride: override,
                  applyLabel: 'Update app',
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Checks passed'), findsOneWidget);
  }

  testWidgets('Improve-style override: dialog pops to root after apply', (
    tester,
  ) async {
    var applied = 0;
    await pumpOpener(
      tester,
      override: (code) async {
        applied++;
      },
    );

    await tester.tap(find.text('Update app'));
    await tester.pumpAndSettle();

    expect(applied, 1);
    expect(find.text('Checks passed'), findsNothing);
    expect(find.text('open'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Console-style override: pre-popped root stays safe', (
    tester,
  ) async {
    var applied = 0;
    BuildContext? homeCtx;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) {
              homeCtx = ctx;
              return ElevatedButton(
                onPressed: () async {
                  await showAgentResultDialog(
                    ctx,
                    store,
                    result,
                    installOverride: (code) async {
                      // Mirrors the Console Fix override: closes
                      // everything to the root before applying.
                      Navigator.of(homeCtx!).popUntil((r) => r.isFirst);
                      applied++;
                    },
                    applyLabel: 'Update app',
                  );
                },
                child: const Text('open'),
              );
            },
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Checks passed'), findsOneWidget);

    await tester.tap(find.text('Update app'));
    await tester.pumpAndSettle();

    expect(applied, 1);
    expect(find.text('Checks passed'), findsNothing);
    expect(find.text('open'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
