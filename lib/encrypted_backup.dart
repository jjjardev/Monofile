import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:encrypt/encrypt.dart';
import 'package:flutter/foundation.dart' show compute;

/// Encrypted backup envelope (.monofile.bak), lens 5 design.
///
/// The plaintext is the existing export-with-data text (D28/D58,
/// itself SHA-256-verified on restore). Envelope is UTF-8 JSON text
/// so every intake path (picker, share, paste) carries it unchanged:
///
/// {magic:"monofile-bak", version:1, appName, createdAt,
///  kdf:{algo:"PBKDF2-HMAC-SHA256", salt:b64(16B), iterations:600000},
///  cipher:{algo:"AES-256-GCM", nonce:b64(12B), tagBytes:16},
///  ciphertext:b64(AES-GCM output, tag appended)}
///
/// KDF is hand-rolled PBKDF2-HMAC-SHA256 (NOT encrypt's Key.stretch,
/// which is PBKDF2-HMAC-SHA1 at 100 iterations). AAD binds
/// magic|version|algo|iterations|salt|nonce so header tampering
/// fails authentication. Wrong password and tampered ciphertext are
/// indistinguishable under GCM: both surface as BakAuthException.

const String kBakMagic = 'monofile-bak';
const int kBakVersion = 1;
const int kBakKdfIterations = 600000;
const int kBakSaltBytes = 16;
const int kBakNonceBytes = 12;
const int kBakKeyBytes = 32;
const int _kMinIterations = 1000;
const int _kMaxIterations = 2000000;

class BakAuthException implements Exception {
  final String message;
  const BakAuthException([this.message = 'wrong password or damaged backup']);
  @override
  String toString() => 'BakAuthException: $message';
}

class BakEnvelope {
  final String appName;
  final DateTime createdAt;
  final Uint8List salt;
  final int iterations;
  final Uint8List nonce;
  final Uint8List ciphertext; // includes the 16-byte GCM tag
  const BakEnvelope({
    required this.appName,
    required this.createdAt,
    required this.salt,
    required this.iterations,
    required this.nonce,
    required this.ciphertext,
  });
}

/// Cheap sniff before full parse. Never throws.
bool isEncryptedBackupText(String text) {
  final t = text.trim();
  if (!t.startsWith('{')) return false;
  try {
    final j = jsonDecode(t);
    return j is Map && j['magic'] == kBakMagic;
  } catch (_) {
    return false;
  }
}

Uint8List _aad({
  required int version,
  required int iterations,
  required String saltB64,
  required String nonceB64,
}) => Uint8List.fromList(
  utf8.encode(
    '$kBakMagic|$version|PBKDF2-HMAC-SHA256|$iterations|$saltB64|$nonceB64',
  ),
);

/// PBKDF2-HMAC-SHA256, single 32-byte block (dkLen == hLen).
Uint8List _pbkdf2Sha256(Uint8List password, Uint8List salt, int iterations) {
  final hmac = Hmac(sha256, password);
  final blockInput = Uint8List.fromList([
    ...salt,
    0,
    0,
    0,
    1, // INT32BE(1)
  ]);
  var u = Uint8List.fromList(hmac.convert(blockInput).bytes);
  final out = Uint8List.fromList(u);
  for (var i = 1; i < iterations; i++) {
    u = Uint8List.fromList(hmac.convert(u).bytes);
    for (var j = 0; j < out.length; j++) {
      out[j] ^= u[j];
    }
  }
  return out;
}

/// Public PBKDF2-HMAC-SHA256 (single 32-byte block) for the library
/// move bundle (rev2), which shares the D101 KDF parameters.
Uint8List pbkdf2Sha256(Uint8List password, Uint8List salt, int iterations) =>
    _pbkdf2Sha256(password, salt, iterations);

Uint8List _secureRandomBytes(int n) {
  final r = Random.secure();
  return Uint8List.fromList(List<int>.generate(n, (_) => r.nextInt(256)));
}

/// Encrypts [plaintext] (UTF-8 export-with-data bytes) into the
/// JSON envelope bytes. Empty password -> ArgumentError.
Uint8List backupToBytes({
  required Uint8List plaintext,
  required String password,
  required String appName,
  DateTime? createdAt,
  Uint8List? salt,
  Uint8List? nonce,
  int iterations = kBakKdfIterations,
}) {
  if (password.isEmpty) {
    throw ArgumentError('password must not be empty');
  }
  if (iterations < _kMinIterations || iterations > _kMaxIterations) {
    throw ArgumentError('iterations out of supported range');
  }
  final saltB = salt ?? _secureRandomBytes(kBakSaltBytes);
  final nonceB = nonce ?? _secureRandomBytes(kBakNonceBytes);
  final saltB64 = base64Encode(saltB);
  final nonceB64 = base64Encode(nonceB);
  final key = _pbkdf2Sha256(utf8.encode(password), saltB, iterations);
  try {
    final encrypter = Encrypter(AES(Key(key), mode: AESMode.gcm));
    final encrypted = encrypter.encryptBytes(
      plaintext,
      iv: IV(nonceB),
      associatedData: _aad(
        version: kBakVersion,
        iterations: iterations,
        saltB64: saltB64,
        nonceB64: nonceB64,
      ),
    );
    return utf8.encode(
      jsonEncode({
        'magic': kBakMagic,
        'version': kBakVersion,
        'appName': appName,
        'createdAt': (createdAt ?? DateTime.now().toUtc()).toIso8601String(),
        'kdf': {
          'algo': 'PBKDF2-HMAC-SHA256',
          'salt': saltB64,
          'iterations': iterations,
        },
        'cipher': {'algo': 'AES-256-GCM', 'nonce': nonceB64, 'tagBytes': 16},
        'ciphertext': base64Encode(encrypted.bytes),
      }),
    );
  } finally {
    key.fillRange(0, key.length, 0);
  }
}

/// Parses/validates the envelope. Throws FormatException on any
/// structural problem (bad JSON, missing fields, bad base64,
/// unsupported version/algo, iterations outside the clamp).
BakEnvelope parseBakEnvelope(String text) {
  dynamic j;
  try {
    j = jsonDecode(text);
  } catch (_) {
    throw const FormatException('backup is not valid JSON');
  }
  if (j is! Map) {
    throw const FormatException('backup envelope is not an object');
  }
  final m = j.cast<String, dynamic>();
  if (m['magic'] != kBakMagic) {
    throw const FormatException('not a Monofile backup');
  }
  if (m['version'] != kBakVersion) {
    throw FormatException('unsupported backup version: ${m['version']}');
  }
  final kdf = m['kdf'];
  final cipher = m['cipher'];
  if (kdf is! Map || cipher is! Map) {
    throw const FormatException('backup is missing kdf/cipher sections');
  }
  final kdfM = kdf.cast<String, dynamic>();
  final cipherM = cipher.cast<String, dynamic>();
  if (kdfM['algo'] != 'PBKDF2-HMAC-SHA256' ||
      cipherM['algo'] != 'AES-256-GCM') {
    throw const FormatException('unsupported backup algorithms');
  }
  final iterations = kdfM['iterations'];
  if (iterations is! num ||
      iterations < _kMinIterations ||
      iterations > _kMaxIterations) {
    throw const FormatException('backup kdf iterations out of range');
  }
  Uint8List b64Field(Object? v, String label) {
    if (v is! String) throw FormatException('backup missing $label');
    try {
      return base64Decode(v);
    } catch (_) {
      throw FormatException('backup $label is not valid base64');
    }
  }

  final salt = b64Field(kdfM['salt'], 'salt');
  final nonce = b64Field(cipherM['nonce'], 'nonce');
  final ciphertext = b64Field(m['ciphertext'], 'ciphertext');
  if (salt.length != kBakSaltBytes || nonce.length != kBakNonceBytes) {
    throw const FormatException('backup salt/nonce have wrong length');
  }
  return BakEnvelope(
    appName: m['appName']?.toString() ?? 'Monofile app',
    createdAt:
        DateTime.tryParse(m['createdAt']?.toString() ?? '') ?? DateTime.now(),
    salt: salt,
    iterations: iterations.toInt(),
    nonce: nonce,
    ciphertext: ciphertext,
  );
}

/// Decrypts envelope bytes with [password]; returns the plaintext
/// export text. BakAuthException on wrong password/tamper;
/// FormatException on structural corruption.
String restoreFromBytes(Uint8List envelopeBytes, {required String password}) {
  if (password.isEmpty) {
    throw ArgumentError('password must not be empty');
  }
  final env = parseBakEnvelope(utf8.decode(envelopeBytes));
  final key = _pbkdf2Sha256(utf8.encode(password), env.salt, env.iterations);
  try {
    final encrypter = Encrypter(AES(Key(key), mode: AESMode.gcm));
    final plain = encrypter.decryptBytes(
      Encrypted(env.ciphertext),
      iv: IV(env.nonce),
      associatedData: _aad(
        version: kBakVersion,
        iterations: env.iterations,
        saltB64: base64Encode(env.salt),
        nonceB64: base64Encode(env.nonce),
      ),
    );
    return utf8.decode(plain);
  } catch (_) {
    throw const BakAuthException();
  } finally {
    key.fillRange(0, key.length, 0);
  }
}

/// Estimated .bak size for a plaintext of [plaintextBytes] (outer
/// base64 expands by 4/3; envelope overhead ~1 KB slack included).
int estimatedBakBytes(int plaintextBytes) =>
    (((plaintextBytes + 16) * 4) / 3).ceil() + 1024;

(Uint8List, String, String) _backupEntry((Uint8List, String, String) args) => (
  backupToBytes(plaintext: args.$1, password: args.$2, appName: args.$3),
  args.$2,
  args.$3,
);

Future<Uint8List> backupToBytesIsolated(
  Uint8List plaintext,
  String password,
  String appName,
) async => (await compute(_backupEntry, (plaintext, password, appName))).$1;

String _restoreEntry((Uint8List, String) args) =>
    restoreFromBytes(args.$1, password: args.$2);

Future<String> restoreFromBytesIsolated(
  Uint8List envelopeBytes,
  String password,
) => compute(_restoreEntry, (envelopeBytes, password));
