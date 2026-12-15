import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:encrypt/encrypt.dart';

import 'encrypted_backup.dart';
import 'models.dart';
import 'storage.dart';

/// Encrypted whole-library move bundle (.monofilelib v1, rev2):
/// one password-encrypted file carrying every selected app's code
/// and verified database snapshot, moved by file share, a user
/// folder, or direct LAN. There is no merge and no server: the
/// receiving side shows a plan (new, replace, or fork as a copy)
/// before anything installs, and nothing auto-runs.
///
/// Memory discipline (the host is small): the payload is built in a
/// temp file by streaming copies, encrypted in 1 MiB chunks, and
/// decrypted back to a temp file the same way. Only one app's code
/// and database bytes are ever held in RAM at a time, during apply.
///
/// File layout:
///   line 1: JSON header {magic, version, bundleUuid, createdAt,
///           salt b64, iterations, chunkSize, plainSize}
///   frames: [4B big-endian cipher len][12B nonce][ciphertext+tag]
/// Each chunk AAD binds magic, bundle uuid, chunk index, and the
/// SHA-256 of the previous frame (nonce plus ciphertext), so chunk
/// reorder, splice, and truncation fail authentication. Wrong
/// password and tampering both surface as BakAuthException (D101).
///
/// Plaintext layout:
///   [4B big-endian manifest len][manifest JSON][payload bytes]
/// Manifest entries carry payload-relative offsets plus per-entry
/// SHA-256 hashes, verified at apply time before any install.

const String kLibMagic = 'monofile-lib';
const int kLibVersion = 1;
const int kLibChunkSize = 1048576;
const int _copyBuffer = 65536;

class LibraryBundleEntry {
  final String uuid;
  final String? manifestId;
  final String name;
  final String version;
  final int schemaVersion;
  final String format;
  final String source;
  final List<String> tags;
  final bool pinned;
  final int codeOffset;
  final int codeLen;
  final String codeSha256;
  final int dbOffset;
  final int dbLen;
  final String dbSha256;
  // Carried as proposals only. The receiving host re-intersects
  // them with the declared sets from the moved code itself.
  final List<String> approvedPermissions;
  final List<String> approvedHosts;

  const LibraryBundleEntry({
    required this.uuid,
    required this.manifestId,
    required this.name,
    required this.version,
    required this.schemaVersion,
    required this.format,
    required this.source,
    required this.tags,
    required this.pinned,
    required this.codeOffset,
    required this.codeLen,
    required this.codeSha256,
    required this.dbOffset,
    required this.dbLen,
    required this.dbSha256,
    required this.approvedPermissions,
    required this.approvedHosts,
  });

  Map<String, dynamic> toJson() => {
    'uuid': uuid,
    'manifestId': manifestId,
    'name': name,
    'version': version,
    'schemaVersion': schemaVersion,
    'format': format,
    'source': source,
    'tags': tags,
    'pinned': pinned,
    'codeOffset': codeOffset,
    'codeLen': codeLen,
    'codeSha256': codeSha256,
    'dbOffset': dbOffset,
    'dbLen': dbLen,
    'dbSha256': dbSha256,
    'approvedPermissions': approvedPermissions,
    'approvedHosts': approvedHosts,
  };

  factory LibraryBundleEntry.fromJson(Map<String, dynamic> j) {
    String s(String k) => j[k]?.toString() ?? '';
    int n(String k) => (j[k] as num?)?.toInt() ?? 0;
    List<String> sl(String k) =>
        (j[k] is List) ? (j[k] as List).map((e) => e.toString()).toList() : [];
    return LibraryBundleEntry(
      uuid: s('uuid'),
      manifestId: j['manifestId']?.toString(),
      name: s('name'),
      version: s('version'),
      schemaVersion: n('schemaVersion'),
      format: s('format'),
      source: s('source'),
      tags: sl('tags'),
      pinned: j['pinned'] == true,
      codeOffset: n('codeOffset'),
      codeLen: n('codeLen'),
      codeSha256: s('codeSha256'),
      dbOffset: n('dbOffset'),
      dbLen: n('dbLen'),
      dbSha256: s('dbSha256'),
      approvedPermissions: sl('approvedPermissions'),
      approvedHosts: sl('approvedHosts'),
    );
  }
}

class LibraryManifest {
  final String createdAt;
  final String hostVersion;
  final List<LibraryBundleEntry> apps;
  const LibraryManifest({
    required this.createdAt,
    required this.hostVersion,
    required this.apps,
  });

  Map<String, dynamic> toJson() => {
    'createdAt': createdAt,
    'hostVersion': hostVersion,
    'apps': apps.map((e) => e.toJson()).toList(),
  };

  factory LibraryManifest.fromJson(Map<String, dynamic> j) {
    final raw = j['apps'];
    if (raw is! List) {
      throw const FormatException('move file manifest has no app list');
    }
    return LibraryManifest(
      createdAt: j['createdAt']?.toString() ?? '',
      hostVersion: j['hostVersion']?.toString() ?? '',
      apps: raw
          .whereType<Map>()
          .map((e) => LibraryBundleEntry.fromJson(e.cast<String, dynamic>()))
          .where((e) => e.uuid.isNotEmpty)
          .toList(),
    );
  }
}

enum MoveAction { installNew, replace, forkCopy }

class MovePlanEntry {
  final LibraryBundleEntry entry;
  final MoveAction action;
  final String reason;
  const MovePlanEntry({
    required this.entry,
    required this.action,
    required this.reason,
  });

  String get actionLabel => switch (action) {
    MoveAction.installNew => 'New app on this phone',
    MoveAction.replace => 'Replace the copy on this phone',
    MoveAction.forkCopy => 'Install as a copy (keeps both)',
  };
}

/// Pure planner: decides new, replace, or fork per entry. Replace
/// requires the same host UUID, the same claimed manifest id, and
/// the same schema version; every other overlap is a fork, so a
/// move can never silently overwrite a diverged copy.
List<MovePlanEntry> planLibraryMove(
  List<AppMeta> existing,
  LibraryManifest manifest,
) {
  final plan = <MovePlanEntry>[];
  for (final e in manifest.apps) {
    AppMeta? byUuid;
    AppMeta? byManifest;
    for (final a in existing) {
      if (a.uuid == e.uuid) byUuid = a;
      if (e.manifestId != null &&
          e.manifestId!.isNotEmpty &&
          a.manifestId == e.manifestId) {
        byManifest = a;
      }
    }
    if (byUuid != null &&
        byUuid.manifestId == e.manifestId &&
        byUuid.schemaVersion == e.schemaVersion) {
      plan.add(
        MovePlanEntry(
          entry: e,
          action: MoveAction.replace,
          reason: 'Same app already on this phone',
        ),
      );
    } else if (byUuid != null) {
      plan.add(
        MovePlanEntry(
          entry: e,
          action: MoveAction.forkCopy,
          reason: 'This copy changed since the move file was made',
        ),
      );
    } else if (byManifest != null) {
      plan.add(
        MovePlanEntry(
          entry: e,
          action: MoveAction.forkCopy,
          reason: 'Same app exists from another phone',
        ),
      );
    } else {
      plan.add(
        MovePlanEntry(
          entry: e,
          action: MoveAction.installNew,
          reason: 'Not on this phone yet',
        ),
      );
    }
  }
  return plan;
}

class _CollectSink implements Sink<Digest> {
  Digest? digest;
  @override
  void add(Digest data) => digest = data;
  @override
  void close() {}
}

String _hashFrame(List<int> nonce, List<int> cipher) {
  final sink = _CollectSink();
  final conv = sha256.startChunkedConversion(sink);
  conv.add(nonce);
  conv.add(cipher);
  conv.close();
  return sink.digest.toString();
}

String _newUuid() {
  final r = Random.secure();
  final bytes = List<int>.generate(16, (_) => r.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(20)}';
}

String _randomHex(int bytes) {
  final r = Random.secure();
  return List<int>.generate(
    bytes,
    (_) => r.nextInt(256),
  ).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

/// Streams [src] into [dest] at its current position in bounded
/// chunks, returning (bytes written, sha256 hex). Never holds the
/// source in memory.
Future<(int, String)> _copyAndHash(File src, RandomAccessFile dest) async {
  final sink = _CollectSink();
  final conv = sha256.startChunkedConversion(sink);
  final input = await src.open();
  var total = 0;
  try {
    while (true) {
      final chunk = await input.read(_copyBuffer);
      if (chunk.isEmpty) break;
      conv.add(chunk);
      await dest.writeFrom(chunk);
      total += chunk.length;
    }
  } finally {
    await input.close();
  }
  conv.close();
  return (total, sink.digest.toString());
}

/// Reads exactly [n] bytes or fewer at EOF (short only at EOF).
Future<Uint8List> _readN(RandomAccessFile raf, int n) async {
  final buf = BytesBuilder(copy: false);
  var remaining = n;
  while (remaining > 0) {
    final chunk = await raf.read(
      remaining > _copyBuffer ? _copyBuffer : remaining,
    );
    if (chunk.isEmpty) break;
    buf.add(chunk);
    remaining -= chunk.length;
  }
  return buf.takeBytes();
}

Uint8List _chunkAad(String bundleUuid, int index, String prevHash) =>
    Uint8List.fromList(utf8.encode('$kLibMagic|$bundleUuid|$index|$prevHash'));

/// Builds an encrypted move file at [output] from [apps] (all apps
/// when null). Memory stays bounded: snapshot files are streamed
/// into a temp payload, then encrypted in 1 MiB chunks.
Future<int> createLibraryBundle(
  MonofileStore store, {
  required String password,
  required File output,
  List<AppMeta>? apps,
  int iterations = kBakKdfIterations,
}) async {
  if (password.isEmpty) {
    throw ArgumentError('password must not be empty');
  }
  final selected = apps ?? store.apps;
  if (selected.isEmpty) {
    throw const FormatException('No apps to move yet');
  }
  final staging = Directory('${store.root.path}/move-staging');
  await staging.create(recursive: true);
  final payloadFile = File('${staging.path}/payload.bin');
  final plainFile = File('${staging.path}/plain.bin');
  final snapshots = <File>[];
  try {
    final entries = <LibraryBundleEntry>[];
    final payload = await payloadFile.open(mode: FileMode.write);
    try {
      var offset = 0;
      for (final a in selected) {
        final snap = await store.takeSnapshot(a, 'move');
        snapshots.add(snap);
        final companion = File(snap.path.replaceAll(RegExp(r'\.db$'), '.html'));
        final codeOffset = offset;
        final (codeLen, codeHash) = await _copyAndHash(companion, payload);
        offset += codeLen;
        final dbOffset = offset;
        final (dbLen, dbHash) = await _copyAndHash(snap, payload);
        offset += dbLen;
        entries.add(
          LibraryBundleEntry(
            uuid: a.uuid,
            manifestId: a.manifestId,
            name: a.name,
            version: a.version,
            schemaVersion: a.schemaVersion,
            format: a.format,
            source: a.source,
            tags: List<String>.of(a.tags),
            pinned: a.pinned,
            codeOffset: codeOffset,
            codeLen: codeLen,
            codeSha256: codeHash,
            dbOffset: dbOffset,
            dbLen: dbLen,
            dbSha256: dbHash,
            approvedPermissions: List<String>.of(a.approvedPermissions),
            approvedHosts: List<String>.of(a.approvedHosts),
          ),
        );
      }
    } finally {
      await payload.close();
    }
    final manifest = LibraryManifest(
      createdAt: DateTime.now().toUtc().toIso8601String(),
      hostVersion: kHostVersion,
      apps: entries,
    );
    final manifestJson = utf8.encode(jsonEncode(manifest.toJson()));
    final plainSize = 4 + manifestJson.length + await payloadFile.length();
    final plain = await plainFile.open(mode: FileMode.write);
    try {
      final lenBytes = ByteData(4)..setUint32(0, manifestJson.length);
      await plain.writeFrom(lenBytes.buffer.asUint8List());
      await plain.writeFrom(manifestJson);
      final pin = await payloadFile.open();
      try {
        while (true) {
          final chunk = await pin.read(_copyBuffer);
          if (chunk.isEmpty) break;
          await plain.writeFrom(chunk);
        }
      } finally {
        await pin.close();
      }
    } finally {
      await plain.close();
    }

    final bundleUuid = _randomHex(16);
    final salt = Uint8List.fromList(
      List<int>.generate(16, (_) => Random.secure().nextInt(256)),
    );
    final header = utf8.encode(
      jsonEncode({
        'magic': kLibMagic,
        'version': kLibVersion,
        'bundleUuid': bundleUuid,
        'createdAt': manifest.createdAt,
        'salt': base64Encode(salt),
        'iterations': iterations,
        'chunkSize': kLibChunkSize,
        'plainSize': plainSize,
      }),
    );
    final key = pbkdf2Sha256(utf8.encode(password), salt, iterations);
    try {
      final encrypter = Encrypter(AES(Key(key), mode: AESMode.gcm));
      final out = await output.open(mode: FileMode.write);
      try {
        await out.writeFrom(header);
        await out.writeFrom(Uint8List.fromList([10]));
        final input = await plainFile.open();
        var prevHash = 'genesis';
        var index = 0;
        try {
          while (true) {
            final chunk = await _readN(input, kLibChunkSize);
            if (chunk.isEmpty) break;
            final nonce = Uint8List.fromList(
              List<int>.generate(12, (_) => Random.secure().nextInt(256)),
            );
            final cipher = encrypter
                .encryptBytes(
                  chunk,
                  iv: IV(nonce),
                  associatedData: _chunkAad(bundleUuid, index, prevHash),
                )
                .bytes;
            final lenBytes = ByteData(4)..setUint32(0, cipher.length);
            await out.writeFrom(lenBytes.buffer.asUint8List());
            await out.writeFrom(nonce);
            await out.writeFrom(cipher);
            prevHash = _hashFrame(nonce, cipher);
            index++;
          }
        } finally {
          await input.close();
        }
      } finally {
        await out.close();
      }
    } finally {
      key.fillRange(0, key.length, 0);
    }
    return selected.length;
  } finally {
    for (final s in snapshots) {
      try {
        if (await s.exists()) await s.delete();
      } catch (_) {}
      try {
        final c = File(s.path.replaceAll(RegExp(r'\.db$'), '.html'));
        if (await c.exists()) await c.delete();
      } catch (_) {}
    }
    try {
      if (await payloadFile.exists()) await payloadFile.delete();
    } catch (_) {}
    try {
      if (await plainFile.exists()) await plainFile.delete();
    } catch (_) {}
  }
}

/// Decrypts [bundle] with [password] into a fresh staging directory
/// and returns the plaintext file. BakAuthException on wrong
/// password or tampering; FormatException on structural damage.
/// The plaintext file is caller-owned: delete it after applying.
Future<File> decryptLibraryBundle(
  File bundle, {
  required String password,
  required Directory stagingDir,
}) async {
  if (password.isEmpty) {
    throw ArgumentError('password must not be empty');
  }
  final raf = await bundle.open();
  try {
    // Header line: scan the first block for the newline.
    final head = await _readN(raf, 8192);
    final nl = head.indexOf(10);
    if (nl < 0) {
      throw const FormatException('Move file header is damaged');
    }
    final headerText = utf8.decode(head.sublist(0, nl));
    final Map<String, dynamic> header;
    try {
      header = (jsonDecode(headerText) as Map).cast<String, dynamic>();
    } catch (_) {
      throw const FormatException('Move file header is damaged');
    }
    if (header['magic'] != kLibMagic || header['version'] != kLibVersion) {
      throw const FormatException('Not a Monofile move file');
    }
    final bundleUuid = header['bundleUuid']?.toString() ?? '';
    final iterations = (header['iterations'] as num?)?.toInt() ?? -1;
    final plainSize = (header['plainSize'] as num?)?.toInt() ?? -1;
    final chunkSize = (header['chunkSize'] as num?)?.toInt() ?? -1;
    if (bundleUuid.isEmpty ||
        iterations < 1000 ||
        iterations > 2000000 ||
        plainSize < 0 ||
        chunkSize != kLibChunkSize) {
      throw const FormatException('Move file header is damaged');
    }
    final Uint8List salt;
    try {
      salt = base64Decode(header['salt'].toString());
    } catch (_) {
      throw const FormatException('Move file header is damaged');
    }
    await raf.setPosition(nl + 1);
    await stagingDir.create(recursive: true);
    final plainFile = File('${stagingDir.path}/plain.bin');
    final key = pbkdf2Sha256(utf8.encode(password), salt, iterations);
    try {
      final encrypter = Encrypter(AES(Key(key), mode: AESMode.gcm));
      final out = await plainFile.open(mode: FileMode.write);
      var prevHash = 'genesis';
      var index = 0;
      var written = 0;
      try {
        while (true) {
          final lenBytes = await _readN(raf, 4);
          if (lenBytes.isEmpty) break;
          if (lenBytes.length < 4) {
            throw const FormatException('Move file is truncated');
          }
          final cipherLen = ByteData.sublistView(lenBytes).getUint32(0);
          if (cipherLen > kLibChunkSize + 1024) {
            throw const FormatException('Move file chunk is damaged');
          }
          final nonce = await _readN(raf, 12);
          final cipher = await _readN(raf, cipherLen);
          if (nonce.length < 12 || cipher.length < cipherLen) {
            throw const FormatException('Move file is truncated');
          }
          final List<int> plain;
          try {
            plain = encrypter.decryptBytes(
              Encrypted(cipher),
              iv: IV(nonce),
              associatedData: _chunkAad(bundleUuid, index, prevHash),
            );
          } catch (_) {
            throw const BakAuthException(
              'That password did not unlock this move file, or the file is damaged',
            );
          }
          await out.writeFrom(plain);
          written += plain.length;
          prevHash = _hashFrame(nonce, cipher);
          index++;
        }
      } finally {
        await out.close();
      }
      if (written != plainSize) {
        throw const FormatException('Move file is truncated or damaged');
      }
    } finally {
      key.fillRange(0, key.length, 0);
    }
    return plainFile;
  } finally {
    await raf.close();
  }
}

/// Parses the manifest at the start of a decrypted plaintext file.
/// Returns (manifest, payload start offset).
Future<(LibraryManifest, int)> readLibraryPlainManifest(File plainFile) async {
  final raf = await plainFile.open();
  try {
    final lenBytes = await _readN(raf, 4);
    if (lenBytes.length < 4) {
      throw const FormatException('Move file payload is damaged');
    }
    final len = ByteData.sublistView(lenBytes).getUint32(0);
    if (len <= 0 || len > 16777216) {
      throw const FormatException('Move file payload is damaged');
    }
    final jsonBytes = await _readN(raf, len);
    if (jsonBytes.length < len) {
      throw const FormatException('Move file payload is damaged');
    }
    final decoded = jsonDecode(utf8.decode(jsonBytes));
    if (decoded is! Map) {
      throw const FormatException('Move file payload is damaged');
    }
    return (LibraryManifest.fromJson(decoded.cast<String, dynamic>()), 4 + len);
  } finally {
    await raf.close();
  }
}

Future<Uint8List> _readSlice(File plainFile, int offset, int len) async {
  final raf = await plainFile.open();
  try {
    await raf.setPosition(offset);
    final bytes = await _readN(raf, len);
    if (bytes.length < len) {
      throw const FormatException('Move file payload is truncated');
    }
    return bytes;
  } finally {
    await raf.close();
  }
}

String _uniqueName(List<AppMeta> apps, String wanted, String suffix) {
  var name = wanted;
  if (apps.any((a) => a.name == name)) name = '$wanted $suffix';
  var n = 2;
  while (apps.any((a) => a.name == name)) {
    name = '$wanted $suffix $n';
    n++;
  }
  return name;
}

/// Applies a confirmed plan. Returns (moved count, failure notes).
/// Replace snapshots the destination copy first, so the replaced
/// state stays restorable from Version history.
Future<(int, List<String>)> applyLibraryMove(
  MonofileStore store, {
  required File plainFile,
  required LibraryManifest manifest,
  required int payloadStart,
  required List<MovePlanEntry> plan,
}) async {
  var moved = 0;
  final failures = <String>[];
  for (final item in plan) {
    final e = item.entry;
    try {
      final codeBytes = await _readSlice(
        plainFile,
        payloadStart + e.codeOffset,
        e.codeLen,
      );
      if (sha256.convert(codeBytes).toString() != e.codeSha256) {
        throw const FormatException('Code checksum mismatch in move file');
      }
      final dbBytes = await _readSlice(
        plainFile,
        payloadStart + e.dbOffset,
        e.dbLen,
      );
      if (sha256.convert(dbBytes).toString() != e.dbSha256) {
        throw const FormatException('Data checksum mismatch in move file');
      }
      final code = utf8.decode(codeBytes);
      final parsed =
          parseManifest(code) ??
          (e.schemaVersion > 0
              ? syntheticManifestFor(
                  AppMeta(
                    uuid: e.uuid,
                    name: e.name,
                    version: e.version,
                    format: e.format,
                    source: e.source,
                    contentHash: e.codeSha256,
                    schemaVersion: e.schemaVersion,
                    manifestId: e.manifestId,
                    createdAt: DateTime.now(),
                    lastOpenedAt: DateTime.now(),
                  ),
                )
              : null);
      final declaredP = parsed?.declaredPermissions ?? const <String>[];
      final declaredH = parsed?.declaredHosts ?? const <String>[];
      if (item.action == MoveAction.replace) {
        AppMeta? dest;
        for (final a in store.apps) {
          if (a.uuid == e.uuid) dest = a;
        }
        if (dest == null) {
          throw StateError('destination app vanished during move');
        }
        final target = dest;
        await store.quiesceApp(target.uuid);
        try {
          await store.takeSnapshot(target, 'premove');
          await store.writeCodeAtomically(target, code);
          await store.installFreshDb(target, parsed, dbBytes, e.schemaVersion);
          target.version = parsed?.version ?? e.version;
          target.format = e.format;
          target.manifestId = parsed?.id ?? e.manifestId;
          target.schemaVersion = parsed?.schemaVersion ?? e.schemaVersion;
          target.contentHash = e.codeSha256;
        } finally {
          store.unquiesceApp(target.uuid);
        }
        await store.save();
        try {
          await store.recordCurrentState(
            target,
            reason: HistoryReason.import,
            label: 'Replaced by a move from another phone',
          );
        } catch (_) {}
      } else {
        final uuid = item.action == MoveAction.installNew ? e.uuid : _newUuid();
        final suffix = item.action == MoveAction.forkCopy
            ? '(from other phone)'
            : '(moved)';
        final meta = AppMeta(
          uuid: uuid,
          manifestId: parsed?.id ?? e.manifestId,
          name: _uniqueName(store.apps, e.name, suffix),
          version: parsed?.version ?? e.version,
          format: e.format,
          source: 'Moved from another phone',
          contentHash: e.codeSha256,
          createdAt: DateTime.now(),
          lastOpenedAt: DateTime.now(),
          tags: List<String>.of(e.tags),
          pinned: item.action == MoveAction.installNew && e.pinned,
          approvedPermissions: declaredP
              .where(e.approvedPermissions.contains)
              .toList(),
          approvedHosts: declaredH.where(e.approvedHosts.contains).toList(),
          deniedPermissions: declaredP
              .where((p) => !e.approvedPermissions.contains(p))
              .toList(),
          deniedHosts: declaredH
              .where((h) => !e.approvedHosts.contains(h))
              .toList(),
          schemaVersion: parsed?.schemaVersion ?? e.schemaVersion,
        );
        var added = false;
        try {
          await store.appDir(uuid).create(recursive: true);
          await store.writeCodeAtomically(meta, code);
          await store.installFreshDb(meta, parsed, dbBytes, e.schemaVersion);
          store.apps.add(meta);
          added = true;
          await store.save();
        } catch (_) {
          if (added) store.apps.remove(meta);
          try {
            await store.closeDb(uuid);
          } catch (_) {}
          try {
            await store.appDir(uuid).delete(recursive: true);
          } catch (_) {}
          rethrow;
        }
        try {
          await store.recordCurrentState(
            meta,
            reason: HistoryReason.import,
            label: 'Moved from another phone',
          );
        } catch (_) {}
      }
      moved++;
    } catch (err) {
      failures.add('${e.name}: $err');
    }
  }
  return (moved, failures);
}
