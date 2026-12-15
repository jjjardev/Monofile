import 'package:flutter/material.dart';

/// Pure prefs models (no IO): parsing/serialization lives here so it
/// is unit-testable without a filesystem. Storage IO is in storage.dart.
///
/// prefs.json v2 schema (written by Prefs.toJson):
///   {"version":2, "sortMode":0, "onboardingDone":false,
///    "themeMode":"system", "lastDesignThemeId":"ocean" (omitted when null)}
/// A file with NO "version" key is legacy v1 ({sortMode} only): the
/// onboarding flag then defaults to TRUE when absent, so existing
/// users are never re-onboarded after upgrade.

class Prefs {
  final int sortMode; // 0 recent / 1 A-Z / 2 recently added
  final bool onboardingDone;
  final ThemeMode themeMode;
  final String? lastDesignThemeId;

  /// Library presentation: false = list (default), true = grid.
  final bool libraryGrid;

  /// Builder QnA mode default for setup dialogs.
  final bool qnaMode;

  /// Last agent provider preset id and model (D110). Key material
  /// itself never lives here: it is Keystore-encrypted on device.
  final String? agentProvider;
  final String? agentModel;

  /// Agent request shaping (configurable API config): DeepSeek
  /// thinking toggle and effort, per-reply token cap, and the
  /// custom base URL for the custom preset.
  final bool agentThinking;
  final String agentEffort;
  final int agentMaxTokens;
  final String? agentBaseUrl;

  /// Reply timeout in seconds for agent calls (bounds the wait for
  /// response headers). Allowed dialog values are 60/120/180/300/600;
  /// stored values clamp to 60 to 600.
  final int agentTimeoutSeconds;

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
    this.agentProvider,
    this.agentModel,
    this.agentThinking = true,
    this.agentEffort = 'high',
    this.agentMaxTokens = 8192,
    this.agentBaseUrl,
    this.agentTimeoutSeconds = 180,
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
    Object? agentProvider = _sentinel,
    Object? agentModel = _sentinel,
    bool? agentThinking,
    String? agentEffort,
    int? agentMaxTokens,
    Object? agentBaseUrl = _sentinel,
    int? agentTimeoutSeconds,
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
      agentProvider: identical(agentProvider, _sentinel)
          ? this.agentProvider
          : agentProvider as String?,
      agentModel: identical(agentModel, _sentinel)
          ? this.agentModel
          : agentModel as String?,
      agentThinking: agentThinking ?? this.agentThinking,
      agentEffort: agentEffort ?? this.agentEffort,
      agentMaxTokens: agentMaxTokens ?? this.agentMaxTokens,
      agentTimeoutSeconds: agentTimeoutSeconds ?? this.agentTimeoutSeconds,
      agentBaseUrl: identical(agentBaseUrl, _sentinel)
          ? this.agentBaseUrl
          : agentBaseUrl as String?,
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
      'agentProvider',
      'agentModel',
      'agentThinking',
      'agentEffort',
      'agentMaxTokens',
      'agentBaseUrl',
      'agentTimeoutSeconds',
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
      agentProvider: j['agentProvider'] is String
          ? (j['agentProvider'] as String).trim().isEmpty
                ? null
                : (j['agentProvider'] as String).trim()
          : null,
      agentModel: j['agentModel'] is String
          ? (j['agentModel'] as String).trim().isEmpty
                ? null
                : (j['agentModel'] as String).trim()
          : null,
      agentThinking: j['agentThinking'] != false,
      agentEffort: const {'low', 'high', 'max'}.contains(j['agentEffort'])
          ? j['agentEffort'] as String
          : 'high',
      agentMaxTokens: j['agentMaxTokens'] is num
          ? (j['agentMaxTokens'] as num).toInt().clamp(256, 65536)
          : 8192,
      agentBaseUrl: j['agentBaseUrl'] is String
          ? (j['agentBaseUrl'] as String).trim().isEmpty
                ? null
                : (j['agentBaseUrl'] as String).trim()
          : null,
      agentTimeoutSeconds: j['agentTimeoutSeconds'] is num
          ? (j['agentTimeoutSeconds'] as num).toInt().clamp(60, 600)
          : 180,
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
    if (agentProvider != null) 'agentProvider': agentProvider,
    if (agentModel != null) 'agentModel': agentModel,
    'agentThinking': agentThinking,
    'agentEffort': agentEffort,
    'agentMaxTokens': agentMaxTokens,
    if (agentBaseUrl != null) 'agentBaseUrl': agentBaseUrl,
    'agentTimeoutSeconds': agentTimeoutSeconds,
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
