import 'manifest.dart';
import 'sql_guard.dart';

// Host version/labels/caps, migration planning + summary, and the
// persisted AppMeta record (moved verbatim from models.dart in the
// Stage-8 coherence split).

/// Host version for the minHost gate (D62) and user-facing banner.
/// Bump together with pubspec.yaml on every release.
const String kHostVersion = '1.5.0';

/// Plain-language label for a stored format string (DC-2 glossary).
/// Unknown values say so instead of silently claiming HTML (UX4-05).
String formatLabel(String format) => switch (format) {
  'html' => 'HTML app',
  'python' => 'Python app',
  'hybrid' => 'Hybrid app',
  _ => 'Unknown app type',
};

/// The one user-facing name for a schema version (UX4-05): every
/// surface says "saved-data version N"; `schemaVersion` stays in code
/// and in copied AI prompts only.
String schemaLabel(int version) => 'saved-data version $version';

/// Binary-unit size for the details sheet (0 B / 1.5 KB / 2.3 MB).
String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  const units = ['KB', 'MB', 'GB'];
  var v = bytes / 1024;
  var u = 0;
  while (v >= 1024 && u < units.length - 1) {
    v /= 1024;
    u++;
  }
  final s = v.toStringAsFixed(1).replaceAll(RegExp(r'\.0$'), '');
  return '$s ${units[u]}';
}

/// Trims and collapses whitespace runs (incl. newlines/tabs) to single
/// spaces - the one normalization rename/import names share.
String normalizeAppName(String raw) =>
    raw.trim().replaceAll(RegExp(r'\s+'), ' ');

/// Rename validation (lens 8): null when valid. [self] is the app
/// being renamed (identity short-circuit lets existing legacy names
/// pass); collisions with a DIFFERENT app hard-block because the
/// display name is the fallback identity key for manifest-less apps.
String? appNameError(
  String normalized, {
  required AppMeta self,
  required List<AppMeta> apps,
}) {
  if (normalized.toLowerCase() == self.name.trim().toLowerCase()) {
    return null;
  }
  if (normalized.isEmpty) return 'Enter a name for this app.';
  if (normalized.runes.length > 80) {
    return 'Keep the name to 80 characters or fewer (currently ${normalized.runes.length}).';
  }
  if (RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]').hasMatch(normalized)) {
    return 'Names cannot include control characters.';
  }
  if (normalized.toLowerCase() == 'untitled app') {
    return 'Untitled app is reserved for apps whose file did not give a name. Choose a different name.';
  }
  for (final a in apps) {
    if (a.uuid != self.uuid &&
        a.name.toLowerCase() == normalized.toLowerCase()) {
      return 'Another app is already named "${a.name}". Names must be different so updates go to the right app. Try adding a distinguishing word.';
    }
  }
  return null;
}

/// Default name for a duplicate: "{name} (copy)", then "(copy 2)"...
/// first case-insensitively free; total capped at 80 characters.
String copyNameFor(AppMeta source, List<AppMeta> apps) {
  final taken = {for (final a in apps) a.name.toLowerCase()};
  String candidate(int n) {
    final suffix = n <= 1 ? ' (copy)' : ' (copy $n)';
    final base = source.name.runes.length + suffix.length > 80
        ? String.fromCharCodes(source.name.runes.take(80 - suffix.length))
        : source.name;
    return '$base$suffix';
  }

  var n = 1;
  while (taken.contains(candidate(n).toLowerCase())) {
    n++;
  }
  return candidate(n);
}

/// Two-pass import identity (extracted pure, lens 8 AM-13): an
/// id match is authoritative and wins over name-only matches.
({AppMeta? match, bool byId}) findImportMatch(
  List<AppMeta> apps, {
  String? manifestId,
  required String name,
}) {
  if (manifestId != null && manifestId.isNotEmpty) {
    for (final a in apps) {
      if (a.manifestId != null &&
          a.manifestId!.toLowerCase() == manifestId.toLowerCase()) {
        return (match: a, byId: true);
      }
    }
  }
  for (final a in apps) {
    if (a.name.toLowerCase() == name.toLowerCase()) {
      return (match: a, byId: false);
    }
  }
  return (match: null, byId: false);
}

/// Unified intake cap (D91): the SAME byte value on every path and in
/// MainActivity.kt (33,554,432 = 32 MiB; the native side previously
/// used decimal 32,000,000, so some files imported via one path and
/// were refused via another).
const int kMaxIntakeBytes = 32 * 1024 * 1024;

/// Cap for files an app picks through the bridge `pickFile()` (D63).
const int kMaxPickedFileBytes = 10 * 1024 * 1024;

/// Cap for `monofile.exportText` payloads (bridge resource discipline).
const int kMaxExportTextChars = 10 * 1024 * 1024;

/// Reduces an untrusted app-supplied filename to a flat safe basename
/// (no directories, no leading dots, bounded length).
String safeFileName(String raw) {
  var name = raw
      .split('/')
      .last
      .split('\\')
      .last
      .replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_')
      .replaceAll(RegExp(r'^\.+'), '');
  if (name.isEmpty) name = 'export.txt';
  if (name.length > 80) name = name.substring(0, 80);
  return name;
}

/// Plain-language label for a permission string (DC-2 glossary).
String permissionLabel(String permission) => switch (permission) {
  'notifications' => 'Notifications',
  _ => permission,
};

/// Validates that the migrations in (from, to] form a contiguous chain
/// from [from]+1 to [to].
bool chainComplete(List<Migration> migrations, int from, int target) {
  if (target <= from) return true;
  final sorted = migrations.where((m) => m.to > from && m.to <= target).toList()
    ..sort((a, b) => a.to.compareTo(b.to));
  var expect = from + 1;
  for (final mig in sorted) {
    if (mig.to != expect) return false;
    expect++;
  }
  return expect == target + 1;
}

List<Migration> planMigrations(List<Migration> all, int from, int to) {
  return all.where((m) => m.to > from && m.to <= to).toList()
    ..sort((a, b) => a.to.compareTo(b.to));
}

/// Plain-language summary lines for a migration set (D7/D45, DC-4).
List<String> migrationSummary(List<Migration> migrations) {
  final out = <String>[];
  final createTable = RegExp(
    r'CREATE\s+TABLE\s+(?:IF\s+NOT\s+EXISTS\s+)?["`\[]?(\w+)',
    caseSensitive: false,
  );
  final addColumn = RegExp(
    r'ALTER\s+TABLE\s+["`\[]?(\w+)["`\]]?\s+ADD\s+COLUMN\s+["`\[]?(\w+)',
    caseSensitive: false,
  );
  final dropTable = RegExp(
    r'DROP\s+TABLE\s+(?:IF\s+EXISTS\s+)?["`\[]?(\w+)',
    caseSensitive: false,
  );
  final createIndex = RegExp(
    r'CREATE\s+(?:UNIQUE\s+)?INDEX\s+(?:IF\s+NOT\s+EXISTS\s+)?["`\[]?(\w+)',
    caseSensitive: false,
  );
  final createTrigger = RegExp(
    r'CREATE\s+TRIGGER\s+(?:IF\s+NOT\s+EXISTS\s+)?["`\[]?(\w+)',
    caseSensitive: false,
  );
  final createView = RegExp(
    r'CREATE\s+VIEW\s+(?:IF\s+NOT\s+EXISTS\s+)?["`\[]?(\w+)',
    caseSensitive: false,
  );
  final dropColumn = RegExp(
    r'ALTER\s+TABLE\s+["`\[]?(\w+)["`\]]?\s+DROP\s+COLUMN\s+["`\[]?(\w+)',
    caseSensitive: false,
  );
  final deleteFrom = RegExp(
    r'\bDELETE\s+FROM\s+["`\[]?(\w+)',
    caseSensitive: false,
  );
  final updateTable = RegExp(
    r'\bUPDATE\s+(?:OR\s+\w+\s+)?["`\[]?(\w+)',
    caseSensitive: false,
  );
  for (final mig in migrations) {
    // Summaries scan comment-stripped SQL so `DROP/**/TABLE` cannot
    // hide a destructive statement from the consent text (Stage-0).
    final sql = stripSqlComments(mig.sql);
    var matched = false;
    for (final m in createTable.allMatches(sql)) {
      out.add('Creates a new table: ${m.group(1)}');
      matched = true;
    }
    for (final m in addColumn.allMatches(sql)) {
      out.add('Adds a ${m.group(2)} column to ${m.group(1)}');
      matched = true;
    }
    for (final m in dropTable.allMatches(sql)) {
      out.add(
        'WARNING: drops table ${m.group(1)} (data in it will be removed)',
      );
      matched = true;
    }
    for (final m in dropColumn.allMatches(sql)) {
      out.add(
        'WARNING: removes the ${m.group(2)} column from ${m.group(1)} (saved values in it will be lost)',
      );
      matched = true;
    }
    for (final m in deleteFrom.allMatches(sql)) {
      out.add('WARNING: deletes saved rows from ${m.group(1)}');
      matched = true;
    }
    for (final m in updateTable.allMatches(sql)) {
      out.add('Updates saved data in ${m.group(1)}');
      matched = true;
    }
    // Indexes/triggers/views are implementation detail (DC-4): one
    // grouped plain line instead of three jargon lines.
    if (createIndex.hasMatch(sql) ||
        createTrigger.hasMatch(sql) ||
        createView.hasMatch(sql)) {
      out.add(
        'Plus behind-the-scenes technical changes that do not affect your saved data',
      );
      matched = true;
    }
    if (!matched) {
      out.add(
        'Updates how your saved data is organized (${schemaLabel(mig.to)})',
      );
    }
  }
  return out;
}

/// Best-available manifest for a stored app whose file carries no
/// parseable manifest block: the ONE synthetic fallback shared by the
/// Improve prompt and console copy-for-AI paths (ARCH-10). Serializes
/// through the canonical [Manifest.toJson] like every real manifest -
/// the former hand-built maps used non-manifest keys
/// (`schemaVersion`/`manifestId`) that no parser would accept.
Manifest syntheticManifestFor(AppMeta a) => Manifest(
  id: a.manifestId,
  name: a.name,
  version: a.version,
  // Derived from the stored format (P6-02): an empty runtime list
  // in a reconstructed manifest misled Improve prompts.
  runtime: switch (a.format) {
    'python' => const ['python'],
    'hybrid' => const ['html', 'python'],
    _ => const ['html'],
  },
  schemaVersion: a.schemaVersion,
);

class AppMeta {
  final String uuid;
  String? manifestId;
  String name;
  String version;
  int schemaVersion;
  List<String> tags;
  String format; // 'html' | 'python' | 'hybrid'
  String source;
  String contentHash;
  DateTime createdAt;
  DateTime lastOpenedAt;
  bool exportedWithData;

  /// Pinned apps always sort first in the library (rev17, lens 4/7).
  bool pinned;

  /// Transient (not persisted): thumbnail file known to exist, set at
  /// load/capture so build() never stats the disk per tile (Stage-1 perf).
  bool thumbReady = false;

  /// Transient (not persisted): a preupgrade snapshot exists (PERF6-11:
  /// the app menu must not do sync directory IO during build).
  bool hasSnapshot = false;
  List<String> approvedPermissions; // persistently approved capability names
  List<String> approvedHosts; // persistently approved network hosts
  List<String> deniedPermissions; // explicitly denied at install/first run (U1)
  List<String> deniedHosts;

  /// Epoch ms of the last "Ask later" permission snooze (Stage-2):
  /// zero = never snoozed. The runner re-asks after 7 days.
  int permissionsAskedAtMs;

  AppMeta({
    required this.uuid,
    this.manifestId,
    required this.name,
    this.version = '1.0',
    this.schemaVersion = 0,
    this.tags = const [],
    required this.format,
    required this.source,
    required this.contentHash,
    required this.createdAt,
    required this.lastOpenedAt,
    this.exportedWithData = false,
    this.pinned = false,
    this.approvedPermissions = const [],
    this.approvedHosts = const [],
    this.deniedPermissions = const [],
    this.deniedHosts = const [],
    this.permissionsAskedAtMs = 0,
  });

  Map<String, dynamic> toJson() => {
    'uuid': uuid,
    'manifestId': manifestId,
    'name': name,
    'version': version,
    'schemaVersion': schemaVersion,
    'tags': tags,
    'format': format,
    'source': source,
    'contentHash': contentHash,
    'createdAt': createdAt.toIso8601String(),
    'lastOpenedAt': lastOpenedAt.toIso8601String(),
    'approvedPermissions': approvedPermissions,
    'approvedHosts': approvedHosts,
    'deniedPermissions': deniedPermissions,
    'deniedHosts': deniedHosts,
    'permissionsAskedAtMs': permissionsAskedAtMs,
    'pinned': pinned,
  };

  factory AppMeta.fromJson(Map<String, dynamic> j) => AppMeta(
    pinned: j['pinned'] == true,
    uuid: j['uuid'] as String,
    manifestId: j['manifestId'] as String?,
    name: j['name'] as String,
    version: (j['version'] ?? '1.0').toString(),
    schemaVersion: ((j['schemaVersion'] as num?)?.toInt() ?? 0),
    tags: (((j['tags'] as List?) ?? []).map((e) => e.toString()).toList()),
    format: j['format'] as String,
    source: (j['source'] ?? 'file') as String,
    contentHash: (j['contentHash'] ?? '') as String,
    createdAt:
        DateTime.tryParse(j['createdAt']?.toString() ?? '') ?? DateTime.now(),
    lastOpenedAt:
        DateTime.tryParse(j['lastOpenedAt']?.toString() ?? '') ??
        DateTime.now(),
    approvedPermissions: (((j['approvedPermissions'] as List?) ?? [])
        .map((e) => e.toString())
        .toList()),
    approvedHosts: (((j['approvedHosts'] as List?) ?? [])
        .map((e) => e.toString())
        .toList()),
    deniedPermissions: (((j['deniedPermissions'] as List?) ?? [])
        .map((e) => e.toString())
        .toList()),
    deniedHosts: (((j['deniedHosts'] as List?) ?? [])
        .map((e) => e.toString())
        .toList()),
    permissionsAskedAtMs: j['permissionsAskedAtMs'] is num
        ? (j['permissionsAskedAtMs'] as num).toInt()
        : int.tryParse(j['permissionsAskedAtMs']?.toString() ?? '') ?? 0,
  );
}
