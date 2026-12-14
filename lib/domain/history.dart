/// Visual Git history nodes (per-app, in the app's history directory).
///
/// One node = one recorded state of an app: a code snapshot, a DB
/// snapshot, and this record as the commit point. Restore appends a
/// new node copied from the target (parentId = the target) - there is
/// no pointer-move checkout, so newer versions are never deleted by
/// restoring. Retention: newest 30 nodes / 96 MiB per app (see
/// pruneHistory in storage.dart); legacy snapshots/ keep D64 rules.
library;

enum HistoryReason {
  install,
  upgrade,
  rollback,
  restore,
  restoreCodeOnly,
  duplicate,
  import,
  bootstrap,
}

const int kHistoryKeepNodes = 30;
const int kHistoryMaxBytes = 96 * 1024 * 1024;

class HistoryNode {
  final int formatVersion; // record schema, currently 1
  final String id; // "n<tsMs>-<8hex>"
  final String? parentId;
  final String? prevHeadId;
  final String? restoredFromId;
  final DateTime createdAt;
  final HistoryReason reason;
  final String label;
  final String? detail;
  final String source;
  final String version;
  final String? manifestId;
  final String format;
  final int schemaVersion; // DB schema at capture
  final int codeSchemaVersion; // declared by the code snapshot (0 if none)
  final String codeHash;
  final String? dbHash; // null iff !hasDb
  final int codeBytes;
  final int dbBytes;
  final bool hasDb;
  final String dbEncoding; // "raw" now; "gzip" reserved

  const HistoryNode({
    this.formatVersion = 1,
    required this.id,
    this.parentId,
    this.prevHeadId,
    this.restoredFromId,
    required this.createdAt,
    required this.reason,
    required this.label,
    this.detail,
    required this.source,
    required this.version,
    this.manifestId,
    required this.format,
    required this.schemaVersion,
    required this.codeSchemaVersion,
    required this.codeHash,
    this.dbHash,
    required this.codeBytes,
    required this.dbBytes,
    required this.hasDb,
    this.dbEncoding = 'raw',
  });

  Map<String, dynamic> toJson() => {
        'formatVersion': formatVersion,
        'id': id,
        'parentId': parentId,
        'prevHeadId': prevHeadId,
        'restoredFromId': restoredFromId,
        'createdAt': createdAt.toIso8601String(),
        'reason': reason.name,
        'label': label,
        'detail': detail,
        'source': source,
        'version': version,
        'manifestId': manifestId,
        'format': format,
        'schemaVersion': schemaVersion,
        'codeSchemaVersion': codeSchemaVersion,
        'codeHash': codeHash,
        'dbHash': dbHash,
        'codeBytes': codeBytes,
        'dbBytes': dbBytes,
        'hasDb': hasDb,
        'dbEncoding': dbEncoding,
      };

  /// Tolerant like AppMeta.fromJson; throws only on missing id/hash
  /// so loadHistory can skip the entry and keep its siblings.
  factory HistoryNode.fromJson(Map<String, dynamic> j) {
    final id = j['id']?.toString() ?? '';
    final codeHash = j['codeHash']?.toString() ?? '';
    if (id.isEmpty || codeHash.isEmpty) {
      throw const FormatException('history node: missing id/codeHash');
    }
    int asInt(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;
    HistoryReason reasonOf(Object? v) {
      for (final r in HistoryReason.values) {
        if (r.name == v) return r;
      }
      return HistoryReason.bootstrap;
    }

    return HistoryNode(
      formatVersion: asInt(j['formatVersion']) == 0 ? 1 : asInt(j['formatVersion']),
      id: id,
      parentId: j['parentId']?.toString(),
      prevHeadId: j['prevHeadId']?.toString(),
      restoredFromId: j['restoredFromId']?.toString(),
      createdAt:
          DateTime.tryParse(j['createdAt']?.toString() ?? '') ?? DateTime.now(),
      reason: reasonOf(j['reason']),
      label: j['label']?.toString() ?? '',
      detail: j['detail']?.toString(),
      source: j['source']?.toString() ?? '',
      version: j['version']?.toString() ?? '1.0',
      manifestId: j['manifestId']?.toString(),
      format: j['format']?.toString() ?? 'html',
      schemaVersion: asInt(j['schemaVersion']),
      codeSchemaVersion: asInt(j['codeSchemaVersion']),
      codeHash: codeHash,
      dbHash: j['dbHash']?.toString(),
      codeBytes: asInt(j['codeBytes']),
      dbBytes: asInt(j['dbBytes']),
      hasDb: j['hasDb'] == true,
      dbEncoding: j['dbEncoding']?.toString() ?? 'raw',
    );
  }
}
