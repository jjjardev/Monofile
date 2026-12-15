// Polish-round guards (D106, POLISH.md): the slop rules are pinned so
// they cannot silently regrow. Live lib/ text carries no em dashes and
// no curly double quotes; the Android backup exclusion covers the
// root domain where app data actually lives.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('lib/ carries no em dashes or curly double quotes', () {
    final offenders = <String>[];
    for (final f in Directory('lib').listSync(recursive: true)) {
      if (f is! File || !f.path.endsWith('.dart')) continue;
      final text = f.readAsStringSync();
      if (text.contains('\u2014')) offenders.add('${f.path}: em dash');
      if (text.contains('\u201c') || text.contains('\u201d')) {
        offenders.add('${f.path}: curly double quote');
      }
    }
    expect(offenders, isEmpty, reason: offenders.join('\n'));
  });

  test('guidebook screen strings stay heading-voiced and plain', () {
    final screen = File(
      'lib/screens/prompt_kit_screen.dart',
    ).readAsStringSync();
    expect(screen, contains('Which builder should I pick?'));
    expect(screen, contains('Find the card for your situation.'));
    // QnA toggle label in all three setup dialogs (New/Improve/Convert).
    expect('QnA first'.allMatches(screen).length, 3);
  });

  test('route-selector dialogs do not autofocus-scroll selectors away', () {
    final screen = File(
      'lib/screens/prompt_kit_screen.dart',
    ).readAsStringSync();
    final improveStart = screen.indexOf('Future<void> showImproveFlow(');
    expect(improveStart, greaterThan(0));
    final improveBody = screen.substring(improveStart);
    expect(improveBody, contains('How do you want to improve it?'));
    // The change field sits below the route selector; autofocus on it
    // scrolled the selector off-screen on open (VC4025 device catch).
    final changeField = improveBody.indexOf("labelText: 'Change you want'");
    expect(changeField, greaterThan(0));
    final head = improveBody.substring(0, changeField);
    expect('autofocus: true'.allMatches(head).length, 0);
  });

  test('backup rules exclude the root domain and backup is off', () {
    final rules = File(
      'android/app/src/main/res/xml/data_extraction_rules.xml',
    ).readAsStringSync();
    expect(rules, contains('domain="root"'));
    expect(rules, contains('path="."'));
    final manifest = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();
    expect(manifest, contains('android:allowBackup="false"'));
  });
}
