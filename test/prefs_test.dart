import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:monofile/prefs.dart';
import 'package:monofile/storage.dart';

void main() {
  group('Prefs.fromJson (lens 9)', () {
    test(
      'legacy v1 {sortMode} -> sort preserved, onboarding grandfathered',
      () {
        final p = Prefs.fromJson({'sortMode': 2});
        expect(p.sortMode, 2);
        expect(p.onboardingDone, isTrue); // existing users never re-onboarded
        expect(p.themeMode, ThemeMode.system);
        expect(p.toJson()['version'], 2);
        expect(p.toJson()['sortMode'], 2);
      },
    );
    test('v2 explicit onboarding values round-trip', () {
      expect(
        Prefs.fromJson({'version': 2, 'onboardingDone': false}).onboardingDone,
        isFalse,
      );
      expect(
        Prefs.fromJson({'version': 2, 'onboardingDone': true}).onboardingDone,
        isTrue,
      );
      expect(Prefs.fromJson({'version': 2}).onboardingDone, isFalse);
      expect(
        Prefs.fromJson({'onboardingDone': 'yes'}).onboardingDone,
        isTrue,
      ); // non-bool + legacy = grandfathered
    });
    test('sortMode tolerance matches legacy behavior', () {
      expect(Prefs.fromJson({'sortMode': 99}).sortMode, 2);
      expect(Prefs.fromJson({'sortMode': -3}).sortMode, 0);
      expect(Prefs.fromJson({'sortMode': 1.7}).sortMode, 1);
      expect(Prefs.fromJson({'sortMode': '1'}).sortMode, 0);
    });
    test('themeMode strings exact-match only', () {
      expect(Prefs.fromJson({'themeMode': 'dark'}).themeMode, ThemeMode.dark);
      expect(Prefs.fromJson({'themeMode': 'light'}).themeMode, ThemeMode.light);
      expect(Prefs.fromJson({'themeMode': 'DARK'}).themeMode, ThemeMode.system);
      expect(Prefs.fromJson({'themeMode': 1}).themeMode, ThemeMode.system);
      expect(Prefs.fromJson({'themeMode': 'auto'}).themeMode, ThemeMode.system);
    });
    test('lastDesignThemeId trimmed, bounded, unknown preserved', () {
      expect(
        Prefs.fromJson({'lastDesignThemeId': '  ocean  '}).lastDesignThemeId,
        'ocean',
      );
      expect(
        Prefs.fromJson({'lastDesignThemeId': ''}).lastDesignThemeId,
        isNull,
      );
      expect(
        Prefs.fromJson({'lastDesignThemeId': 42}).lastDesignThemeId,
        isNull,
      );
      expect(
        Prefs.fromJson({'lastDesignThemeId': 'x' * 65}).lastDesignThemeId,
        isNull,
      );
      const p = Prefs(lastDesignThemeId: 'ocean');
      expect(p.toJson()['lastDesignThemeId'], 'ocean');
      expect(const Prefs().toJson().containsKey('lastDesignThemeId'), isFalse);
    });
    test('unknown keys preserved, reserved keys cannot smuggle', () {
      final p = Prefs.fromJson({
        'version': 99,
        'sortMode': 1,
        'futureFlag': true,
      });
      expect(p.toJson()['futureFlag'], isTrue);
      expect(p.toJson()['version'], 2);
    });
    test('per-field isolation: bad sort keeps dark theme', () {
      final p = Prefs.fromJson({
        'version': 2,
        'sortMode': 'x',
        'themeMode': 'dark',
      });
      expect(p.sortMode, 0);
      expect(p.themeMode, ThemeMode.dark);
    });
    test('copyWith sentinel clears design theme id', () {
      const p = Prefs(lastDesignThemeId: 'ocean');
      expect(p.copyWith(sortMode: 1).lastDesignThemeId, 'ocean');
      expect(p.copyWith(lastDesignThemeId: null).lastDesignThemeId, isNull);
    });
  });

  group('CustomPrompt.fromJson', () {
    test('valid entry parses; invalid entries throw (loader skips)', () {
      final p = CustomPrompt.fromJson({
        'id': 'u1',
        'name': 'Mine',
        'body': 'prompt body',
        'createdAtMs': 5,
        'updatedAtMs': 9,
      });
      expect(p.name, 'Mine');
      expect(
        () => CustomPrompt.fromJson({'id': '', 'name': 'x', 'body': 'y'}),
        throwsFormatException,
      );
      expect(
        () => CustomPrompt.fromJson({'id': 'a', 'name': 'x', 'body': ''}),
        throwsFormatException,
      );
      expect(
        () => CustomPrompt.fromJson({'id': 'a', 'name': 'x' * 81, 'body': 'y'}),
        throwsFormatException,
      );
    });
  });

  group('storage prefs persistence (no clobber)', () {
    late Directory tmp;
    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('prefs-test-');
    });
    tearDown(() async {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });

    test(
      'setThemeMode then saveSortMode preserves both keys on disk',
      () async {
        final store = MonofileStore()..debugSetRoot(tmp);
        await store.setThemeMode(ThemeMode.dark);
        await store.saveSortMode(2);
        final j = jsonDecode(
          await File('${tmp.path}/prefs.json').readAsString(),
        );
        expect(j['themeMode'], 'dark');
        expect(j['sortMode'], 2);
        expect(j['version'], 2);
        await store.setOnboardingDone(true);
        final j2 = jsonDecode(
          await File('${tmp.path}/prefs.json').readAsString(),
        );
        expect(j2['onboardingDone'], isTrue);
        expect(j2['themeMode'], 'dark');
      },
    );

    test('custom prompts roundtrip + sort save does not touch file', () async {
      final store = MonofileStore()..debugSetRoot(tmp);
      expect(
        await store.upsertCustomPrompt(
          CustomPrompt(
            id: 'p1',
            name: 'Mine',
            body: 'hello {idea}',
            createdAtMs: 0,
            updatedAtMs: 0,
          ),
        ),
        isTrue,
      );
      final before = await File(
        '${tmp.path}/custom_prompts.json',
      ).readAsString();
      await store.saveSortMode(1);
      expect(
        await File('${tmp.path}/custom_prompts.json').readAsString(),
        before,
      );
      final store2 = MonofileStore()..debugSetRoot(tmp);
      await store2.loadCustomPrompts();
      expect(store2.customPrompts.single.name, 'Mine');
      expect(store2.customPrompts.single.body, 'hello {idea}');
      expect(await store2.deleteCustomPrompt('p1'), isTrue);
      expect(store2.customPrompts, isEmpty);
    });

    test('rev17: libraryGrid/qnaMode round-trip + defaults', () {
      const p0 = Prefs();
      expect(p0.libraryGrid, isFalse);
      expect(p0.qnaMode, isFalse);
      final p1 = p0.copyWith(libraryGrid: true, qnaMode: true);
      final back = Prefs.fromJson(p1.toJson());
      expect(back.libraryGrid, isTrue);
      expect(back.qnaMode, isTrue);
      // Legacy file without the keys -> false, and reserved keys are
      // not duplicated via unknownKeys.
      final legacy = Prefs.fromJson({'version': 2, 'sortMode': 1});
      expect(legacy.libraryGrid, isFalse);
      expect(legacy.qnaMode, isFalse);
      expect(legacy.unknownKeys.containsKey('libraryGrid'), isFalse);
      expect(legacy.unknownKeys.containsKey('qnaMode'), isFalse);
      // Garbage values coerce to false.
      final junk = Prefs.fromJson({'libraryGrid': 'yes', 'qnaMode': 1});
      expect(junk.libraryGrid, isFalse);
      expect(junk.qnaMode, isFalse);
    });

    test('upsert rejects over-cap and at-cap new prompts', () async {
      final store = MonofileStore()..debugSetRoot(tmp);
      expect(
        await store.upsertCustomPrompt(
          CustomPrompt(
            id: 'x',
            name: 'n' * 81,
            body: 'b',
            createdAtMs: 0,
            updatedAtMs: 0,
          ),
        ),
        isFalse,
      );
      expect(store.customPrompts, isEmpty);
    });
  });
}
