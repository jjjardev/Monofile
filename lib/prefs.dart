import 'package:flutter/material.dart';

/// Pure prefs models (no IO): parsing/serialization lives here so it
/// is unit-testable without a filesystem. Storage IO is in storage.dart.
///
/// prefs.json v2 schema (written by Prefs.toJson):
///   {"version":2, "sortMode":0, "onboardingDone":false,
///    "themeMode":"system", "lastDesignThemeId":"ocean" (omitted when null)}
/// A file with NO "version" key is legacy v1 ({sortMode} only): the
/// onboarding flag then defaults to TRUE when absent, so existing
/// users are never re-onboarded after upgrade (lens 9 P3).

class Prefs {
  final int sortMode; // 0 recent / 1 A-Z / 2 recently added
  final bool onboardingDone;
  final ThemeMode themeMode;
  final String? lastDesignThemeId;

  /// Library presentation: false = list (default), true = grid.
  final bool libraryGrid;

  /// Builder QnA mode default for setup dialogs (decisions rev17).
  final bool qnaMode;

  /// Unrecognized top-level keys preserved verbatim across saves, so
  /// a newer build's keys survive a downgrade/upgrade cycle.
  final Map<String, dynamic> unknownKeys;

  const Prefs({
    this.sortMode = 0,
    this.onboardingDone = false,
    this.themeMode = ThemeMode.system,
    this.lastDesignThemeId,
    this.libraryGrid = false,
    this.qnaMode = false,
    this.unknownKeys = const {},
  });

  static const _sentinel = Object();

  Prefs copyWith({
    int? sortMode,
    bool? onboardingDone,
    ThemeMode? themeMode,
    Object? lastDesignThemeId = _sentinel,
    bool? libraryGrid,
    bool? qnaMode,
  }) {
    return Prefs(
      sortMode: sortMode ?? this.sortMode,
      onboardingDone: onboardingDone ?? this.onboardingDone,
      themeMode: themeMode ?? this.themeMode,
      lastDesignThemeId: identical(lastDesignThemeId, _sentinel)
          ? this.lastDesignThemeId
          : lastDesignThemeId as String?,
      libraryGrid: libraryGrid ?? this.libraryGrid,
      qnaMode: qnaMode ?? this.qnaMode,
      unknownKeys: unknownKeys,
    );
  }

  factory Prefs.fromJson(Map<String, dynamic> j) {
    final sortRaw = j['sortMode'];
    final themeRaw = j['themeMode'];
    final onboardingRaw = j['onboardingDone'];
    final legacyV1 = !j.containsKey('version');
    final designRaw = j['lastDesignThemeId'];
    final designTrimmed = designRaw is String ? designRaw.trim() : null;
    const reserved = {
      'version',
      'sortMode',
      'onboardingDone',
      'themeMode',
      'lastDesignThemeId',
      'libraryGrid',
      'qnaMode',
    };
    return Prefs(
      sortMode: sortRaw is num ? sortRaw.toInt().clamp(0, 2) : 0,
      onboardingDone: onboardingRaw is bool
          ? onboardingRaw
          : legacyV1, // absent/non-bool in a v1 file = grandfathered
      themeMode: switch (themeRaw) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      },
      lastDesignThemeId:
          (designTrimmed == null ||
              designTrimmed.isEmpty ||
              designTrimmed.length > 64)
          ? null
          : designTrimmed,
      libraryGrid: j['libraryGrid'] == true,
      qnaMode: j['qnaMode'] == true,
      unknownKeys: {
        for (final e in j.entries)
          if (!reserved.contains(e.key)) e.key: e.value,
      },
    );
  }

  Map<String, dynamic> toJson() => {
    'version': 2,
    'sortMode': sortMode,
    'onboardingDone': onboardingDone,
    'themeMode': switch (themeMode) {
      ThemeMode.light => 'light',
      ThemeMode.dark => 'dark',
      ThemeMode.system => 'system',
    },
    if (lastDesignThemeId != null) 'lastDesignThemeId': lastDesignThemeId,
    'libraryGrid': libraryGrid,
    'qnaMode': qnaMode,
    ...unknownKeys,
  };
}

/// One user-saved custom Builder prompt, persisted in the SEPARATE
/// custom_prompts.json file (never prefs.json: prompt bodies are user
/// content, edited rarely, and must not be rewritten by sort/theme taps).
class CustomPrompt {
  final String id;
  final String name;
  final String body;
  final int createdAtMs;
  final int updatedAtMs;

  const CustomPrompt({
    required this.id,
    required this.name,
    required this.body,
    required this.createdAtMs,
    required this.updatedAtMs,
  });

  static const maxPrompts = 50;
  static const maxNameChars = 80;
  static const maxBodyChars = 65536;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'body': body,
    'createdAtMs': createdAtMs,
    'updatedAtMs': updatedAtMs,
  };

  /// Throws FormatException on any invalid field; the loader skips
  /// the entry and keeps its valid siblings (library.json pattern).
  factory CustomPrompt.fromJson(Map<String, dynamic> j) {
    final id = j['id'];
    final name = j['name'];
    final body = j['body'];
    if (id is! String || id.trim().isEmpty) {
      throw const FormatException('custom prompt: bad id');
    }
    if (name is! String || name.trim().isEmpty || name.length > maxNameChars) {
      throw const FormatException('custom prompt: bad name');
    }
    if (body is! String || body.trim().isEmpty || body.length > maxBodyChars) {
      throw const FormatException('custom prompt: bad body');
    }
    int ms(Object? v) => v is num ? v.toInt() : 0;
    return CustomPrompt(
      id: id,
      name: name,
      body: body,
      createdAtMs: ms(j['createdAtMs']),
      updatedAtMs: ms(j['updatedAtMs']),
    );
  }
}
