import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

/// Export-with-data encoding (D58): base64 SQLite snapshot between fixed
/// versioned delimiter lines carrying SHA-256 and byte length.

class ExportData {
  final Uint8List bytes;
  final int schemaVersion;
  const ExportData(this.bytes, this.schemaVersion);
}

// The synchronous encodeExport was removed in Stage-8 debloat (zero
// production callers; tests now roundtrip via encodeExportIsolated).

final _htmlBlock = RegExp(
  r'<!--\s*monofile:data v1 sha256:([0-9a-f]+) bytes:(\d+) schema:(\d+)\s*-->(.*?)<!--\s*/monofile:data\s*-->',
  dotAll: true,
);
final _textBlock = RegExp(
  r'#\s*monofile:data v1 sha256:([0-9a-f]+) bytes:(\d+) schema:(\d+)\s*\n(.*?)#\s*/monofile:data',
  dotAll: true,
);

final _htmlOpen = RegExp(r'<!--\s*monofile:data');
final _textOpen = RegExp(r'#\s*monofile:data');

/// Returns decoded data when a block is present and verifies; throws
/// [FormatException] on checksum/length mismatch; null when absent.
/// A present-but-incomplete block (truncated file, damaged closing
/// delimiter/header) also throws: silently installing code-only would
/// discard the sender's data without telling the user (Stage-1 F2).
ExportData? decodeExport(String content) {
  final m = _htmlBlock.firstMatch(content) ?? _textBlock.firstMatch(content);
  if (m == null) {
    if (_htmlOpen.hasMatch(content) || _textOpen.hasMatch(content)) {
      throw const FormatException(
        'Corrupt embedded data (incomplete data block)',
      );
    }
    return null;
  }
  final expectedHash = m.group(1)!;
  final expectedBytes = int.parse(m.group(2)!);
  final schema = int.parse(m.group(3)!);
  final b64 = m.group(4)!.replaceAll(RegExp(r'\s+'), '');
  final List<int> bytes;
  try {
    bytes = base64Decode(b64);
  } catch (_) {
    throw const FormatException('Corrupt embedded data (bad base64)');
  }
  if (bytes.length != expectedBytes) {
    throw const FormatException('Corrupt embedded data (length mismatch)');
  }
  if (sha256.convert(bytes).toString() != expectedHash) {
    throw const FormatException('Corrupt embedded data (checksum mismatch)');
  }
  return ExportData(Uint8List.fromList(bytes), schema);
}

/// Isolate entry for the expensive half of encode (hash + base64 +
/// 76-char wrapping of a multi-MB snapshot must not freeze the UI
/// isolate — Stage-1 perf; wrapping itself moved here in Stage-8
/// PERF6-08 so no full-string work returns to the UI isolate).
({String hash, String payload}) _encodeEntry(Uint8List bytes) {
  final b64 = base64Encode(bytes);
  final wrapped = StringBuffer();
  for (var i = 0; i < b64.length; i += 76) {
    final end = i + 76 < b64.length ? i + 76 : b64.length;
    wrapped.writeln(b64.substring(i, end));
  }
  return (
    hash: sha256.convert(bytes).toString(),
    payload: wrapped.toString().trimRight(),
  );
}

/// encodeExport with hashing/encoding off the UI isolate.
Future<String> encodeExportIsolated({
  required String code,
  required Uint8List dbBytes,
  required int schemaVersion,
  required bool isHtml,
}) async {
  final r = await compute(_encodeEntry, dbBytes);
  final payload = r.payload;
  if (isHtml) {
    return '$code\n<!-- monofile:data v1 sha256:${r.hash} bytes:${dbBytes.length} schema:$schemaVersion -->\n$payload\n<!-- /monofile:data -->\n';
  }
  return '$code\n# monofile:data v1 sha256:${r.hash} bytes:${dbBytes.length} schema:$schemaVersion\n$payload\n# /monofile:data\n';
}

/// Strips an embedded data block, returning clean code.
String stripExportBlock(String content) {
  var out = content.replaceAll(_htmlBlock, '');
  out = out.replaceAll(_textBlock, '');
  return '${out.trimRight()}\n';
}
