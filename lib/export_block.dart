import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Export-with-data encoding (D58): base64 SQLite snapshot between fixed
/// versioned delimiter lines carrying SHA-256 and byte length.

class ExportData {
  final Uint8List bytes;
  final int schemaVersion;
  const ExportData(this.bytes, this.schemaVersion);
}

String encodeExport({
  required String code,
  required Uint8List dbBytes,
  required int schemaVersion,
  required bool isHtml,
}) {
  final hash = sha256.convert(dbBytes).toString();
  final b64 = base64Encode(dbBytes);
  final wrapped = StringBuffer();
  for (var i = 0; i < b64.length; i += 76) {
    final end = i + 76 < b64.length ? i + 76 : b64.length;
    wrapped.writeln(b64.substring(i, end));
  }
  final payload = wrapped.toString().trimRight();
  if (isHtml) {
    return '$code\n<!-- monofile:data v1 sha256:$hash bytes:${dbBytes.length} schema:$schemaVersion -->\n$payload\n<!-- /monofile:data -->\n';
  }
  return '$code\n# monofile:data v1 sha256:$hash bytes:${dbBytes.length} schema:$schemaVersion\n$payload\n# /monofile:data\n';
}

final _htmlBlock = RegExp(
    r'<!--\s*monofile:data v1 sha256:([0-9a-f]+) bytes:(\d+) schema:(\d+)\s*-->(.*?)<!--\s*/monofile:data\s*-->',
    dotAll: true);
final _textBlock = RegExp(
    r'#\s*monofile:data v1 sha256:([0-9a-f]+) bytes:(\d+) schema:(\d+)\s*\n(.*?)#\s*/monofile:data',
    dotAll: true);

/// Returns decoded data when a block is present and verifies; throws
/// [FormatException] on checksum/length mismatch; null when absent.
ExportData? decodeExport(String content) {
  final m = _htmlBlock.firstMatch(content) ?? _textBlock.firstMatch(content);
  if (m == null) return null;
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

/// Strips an embedded data block, returning clean code.
String stripExportBlock(String content) {
  var out = content.replaceAll(_htmlBlock, '');
  out = out.replaceAll(_textBlock, '');
  return '${out.trimRight()}\n';
}
