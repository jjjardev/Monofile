import 'dart:convert';

import 'hosts.dart';

/// v1 permission vocabulary (D37): notifications is the only supported
/// permission; anything else a manifest claims is dropped, never
/// persisted as approved (single source for the former literals).
const String kSupportedPermission = 'notifications';

// Manifest + header parsing (D22/D43/D47/D59; moved verbatim from
// models.dart in the Stage-8 coherence split).

class Migration {
  final int to;
  final String sql;
  const Migration(this.to, this.sql);
  factory Migration.fromJson(Map<String, dynamic> j) => Migration(
    j['to'] is num
        ? (j['to'] as num).toInt()
        : int.tryParse(j['to']?.toString() ?? '') ?? 0,
    j['sql']?.toString() ?? '',
  );
}

class Manifest {
  final String? id;
  final String name;
  final String version;
  final String minHost;
  final List<String> runtime;
  final List<String> permissions;
  final List<String> networkAllowlist;

  /// Declared network mode as written in the file ('' when absent).
  /// The host enforces the ALLOWLIST either way (P5-01); preserved
  /// only so canonical re-serialization round-trips instead of
  /// flipping every deny-mode manifest to "allowlist".
  final String networkMode;
  final int schemaVersion;
  final List<Migration> migrations;

  /// Optional plain-text usage summary ("usage" key, <=2000 chars):
  /// what the tool does, its arguments/input, and output shape. The
  /// Python CLI host page shows it as the embedded help panel before
  /// the first run (rev17). Empty when the file declares none.
  final String usageText;
  const Manifest({
    this.id,
    required this.name,
    this.version = '1.0',
    this.minHost = '1.0',
    this.runtime = const [],
    this.permissions = const [],
    this.networkAllowlist = const [],
    this.networkMode = '',
    this.schemaVersion = 0,
    this.migrations = const [],
    this.usageText = '',
  });

  /// Declared permissions ∩ v1 vocabulary, deduplicated, order kept.
  /// The single capability filter for install/upgrade/runner paths.
  List<String> get declaredPermissions {
    final out = <String>[];
    for (final p in permissions) {
      if (p == kSupportedPermission && !out.contains(p)) out.add(p);
    }
    return out;
  }

  /// Declared network hosts that pass [isValidHost], lowercased and
  /// deduplicated. The single host filter for every enforcement path.
  List<String> get declaredHosts {
    final out = <String>[];
    for (final h in networkAllowlist) {
      final l = h.toLowerCase();
      if (isValidHost(l) && !out.contains(l)) out.add(l);
    }
    return out;
  }

  /// Canonical manifest JSON - the ONE serialization used by every
  /// prompt builder (Stage-2: replaces two divergent hand-built maps,
  /// one of which fabricated a stub manifest for Improve prompts).
  Map<String, dynamic> toJson() => {
    if (id != null) 'id': id,
    if (usageText.isNotEmpty) 'usage': usageText,
    'name': name,
    'version': version,
    'minHost': minHost,
    'runtime': runtime,
    'permissions': permissions,
    'network': {
      'mode': networkMode.isNotEmpty
          ? networkMode
          : (networkAllowlist.isEmpty ? 'deny' : 'allowlist'),
      'allowlist': networkAllowlist,
    },
    'schema': {
      'version': schemaVersion,
      'migrations': [
        for (final m in migrations) {'to': m.to, 'sql': m.sql},
      ],
    },
  };
}

String _cappedUsage(Object? v) {
  if (v is! String) return '';
  var s = v.trim();
  if (s.length > 2000) s = s.substring(0, 2000);
  return s;
}

Manifest manifestFromMap(Map<String, dynamic> j) {
  // Coercive parsing (Stage-1 F11): Builder files in the wild carry
  // stringly-typed fields ("version":"3"); a typed cast throwing here
  // used to discard the whole manifest silently.
  final network = j['network'];
  final schema = j['schema'] is Map
      ? (j['schema'] as Map).cast<String, dynamic>()
      : null;
  List<String> strList(Object? v) =>
      v is List ? v.map((e) => e.toString()).toList() : <String>[];
  final schemaVersion = schema?['version'];
  final rawId = j['id']?.toString().trim();
  return Manifest(
    // Trimmed (P5-14): identity matching is exact; a stray space in
    // the AI's id previously forked the app into a fresh empty DB.
    id: (rawId == null || rawId.isEmpty) ? null : rawId,
    name: (j['name'] ?? 'Untitled app').toString(),
    version: (j['version'] ?? '1.0').toString(),
    minHost: (j['minHost'] ?? '1.0').toString(),
    runtime: strList(j['runtime']),
    permissions: strList(j['permissions']),
    networkAllowlist: network is Map
        ? strList(network['allowlist']).map((e) => e.toLowerCase()).toList()
        : <String>[],
    networkMode: network is Map
        ? (network['mode']?.toString().trim().toLowerCase() ?? '')
        : '',
    schemaVersion: schemaVersion is num
        ? schemaVersion.toInt()
        : int.tryParse(schemaVersion?.toString() ?? '') ?? 0,
    usageText: _cappedUsage(j['usage']),
    migrations: (schema?['migrations'] is List
        ? (schema!['migrations'] as List)
              .whereType<Map>()
              .map((e) => Migration.fromJson(e.cast<String, dynamic>()))
              .toList()
        : <Migration>[]),
  );
}

/// True when [e] represents a full-disk failure (ENOSPC), so user flows
/// can say so in plain language instead of leaking raw exceptions (D66).
bool isOutOfSpaceError(Object e) {
  final s = e.toString().toLowerCase();
  return s.contains('no space left') ||
      s.contains('disk full') ||
      s.contains('database or disk is full') ||
      s.contains('errno = 28');
}

Manifest? parseManifest(String content) {
  final patterns = [
    RegExp(
      r'''<script[^>]*id=["']monofile-manifest["'][^>]*>(.*?)</script>''',
      caseSensitive: false,
      dotAll: true,
    ),
    RegExp(
      r'''<script[^>]*type=["']application/json["'][^>]*data-monofile=["'][^>]*>(.*?)</script>''',
      caseSensitive: false,
      dotAll: true,
    ),
  ];
  for (final re in patterns) {
    final m = re.firstMatch(content);
    if (m == null) continue;
    try {
      final j = jsonDecode(m.group(1)!.trim()) as Map<String, dynamic>;
      return manifestFromMap(j);
    } catch (_) {
      return null;
    }
  }
  // Python form: leading comment "# monofile-manifest: {one-line JSON}".
  final py = RegExp(
    r'^\s*#\s*monofile-manifest:\s*(\{.*\})\s*$',
    multiLine: true,
  ).firstMatch(content);
  if (py != null) {
    try {
      final j = jsonDecode(py.group(1)!) as Map<String, dynamic>;
      return manifestFromMap(j);
    } catch (_) {
      return null;
    }
  }
  return null;
}

/// Parses the in-file Monofile Builder header block (HTML comment or
/// leading `#` comment lines in Python files).
Map<String, String> parseHeader(String content) {
  final out = <String, String>{};
  final text = content.length > 8192 ? content.substring(0, 8192) : content;
  for (final line in text.split('\n')) {
    final m = RegExp(
      r'^\s*(?:<!--|#)?\s*([A-Za-z][A-Za-z0-9-]*):\s*(.+?)\s*(?:-->)?\s*$',
    ).firstMatch(line);
    // First wins (P5-06): a later body/example line mentioning
    // "Intent:" within the 8KB window must not overwrite the header.
    if (m != null) out.putIfAbsent(m.group(1)!, () => m.group(2)!);
  }
  return out;
}

String? titleOf(String content) {
  final m = RegExp(
    r'<title[^>]*>(.*?)</title>',
    caseSensitive: false,
    dotAll: true,
  ).firstMatch(content);
  return m?.group(1)?.trim();
}

/// Numeric dotted-version comparison with zero-padding.
/// Returns true when [required] <= [host]. A non-empty requirement
/// with any non-numeric segment ("v2.0", "latest") is REFUSED
/// (P5-15): it previously parsed as 0 and bypassed the gate.
bool minHostAllowed(String required, String host) {
  if (required.trim().isNotEmpty &&
      required.split('.').any((s) => int.tryParse(s.trim()) == null)) {
    return false;
  }
  List<int> parts(String v) =>
      v.split('.').map((p) => int.tryParse(p.trim()) ?? 0).toList();
  final a = parts(required), b = parts(host);
  final n = a.length > b.length ? a.length : b.length;
  for (var i = 0; i < n; i++) {
    final av = i < a.length ? a[i] : 0;
    final bv = i < b.length ? b[i] : 0;
    if (av != bv) return av < bv;
  }
  return true;
}
