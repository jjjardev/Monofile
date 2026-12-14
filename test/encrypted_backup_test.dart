import 'dart:convert';
import 'dart:typed_data';

import 'package:monofile/encrypted_backup.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('encrypted backup (lens 5)', () {
    Uint8List fixed(int seed, int n) =>
        Uint8List.fromList(List<int>.generate(n, (i) => (seed + i * 7) % 256));

    test('roundtrip restores exact plaintext', () {
      final plain = utf8.encode('<html>export-with-data-body</html>');
      final env = backupToBytes(
        plaintext: plain,
        password: 'correct horse battery',
        appName: 'Trip Split',
        createdAt: DateTime.utc(2026, 12, 14),
        salt: fixed(3, 16),
        nonce: fixed(9, 12),
        iterations: 1000,
      );
      final text = utf8.decode(env);
      expect(text, contains('"magic":"monofile-bak"'));
      expect(text, isNot(contains('export-with-data-body')));
      expect(
        restoreFromBytes(env, password: 'correct horse battery'),
        '<html>export-with-data-body</html>',
      );
      final parsed = parseBakEnvelope(text);
      expect(parsed.appName, 'Trip Split');
      expect(parsed.iterations, 1000);
    });

    test('wrong password -> BakAuthException', () {
      final env = backupToBytes(
        plaintext: utf8.encode('secret-data'),
        password: 'right-password',
        appName: 'X',
        salt: fixed(1, 16),
        nonce: fixed(2, 12),
        iterations: 1000,
      );
      expect(
        () => restoreFromBytes(env, password: 'wrong-password'),
        throwsA(isA<BakAuthException>()),
      );
    });

    test('empty password rejected', () {
      expect(
        () => backupToBytes(
          plaintext: utf8.encode('x'),
          password: '',
          appName: 'X',
        ),
        throwsArgumentError,
      );
    });

    test('tampered ciphertext and tampered header both fail auth (AAD)', () {
      final env = backupToBytes(
        plaintext: utf8.encode('tamper-me-not'),
        password: 'pw-123456',
        appName: 'X',
        salt: fixed(4, 16),
        nonce: fixed(5, 12),
        iterations: 1000,
      );
      final j = jsonDecode(utf8.decode(env)) as Map<String, dynamic>;
      final ct = base64Decode(j['ciphertext'] as String);
      ct[0] ^= 0xff;
      j['ciphertext'] = base64Encode(ct);
      expect(
        () =>
            restoreFromBytes(utf8.encode(jsonEncode(j)), password: 'pw-123456'),
        throwsA(isA<BakAuthException>()),
      );
      final j2 = jsonDecode(utf8.decode(env)) as Map<String, dynamic>;
      (j2['kdf'] as Map<String, dynamic>)['iterations'] = 2000;
      expect(
        () => restoreFromBytes(
          utf8.encode(jsonEncode(j2)),
          password: 'pw-123456',
        ),
        throwsA(isA<BakAuthException>()),
      );
    });

    test('structural corruption -> FormatException; sniff is safe', () {
      expect(isEncryptedBackupText('not json'), isFalse);
      expect(isEncryptedBackupText('{"magic":"other"}'), isFalse);
      expect(() => parseBakEnvelope('not json'), throwsFormatException);
      expect(
        () => parseBakEnvelope('{"magic":"monofile-bak","version":99}'),
        throwsFormatException,
      );
      expect(
        () => parseBakEnvelope(
          '{"magic":"monofile-bak","version":1,"kdf":{"algo":"PBKDF2-HMAC-SHA256","salt":"AA==","iterations":5},"cipher":{"algo":"AES-256-GCM","nonce":"AA=="},"ciphertext":"AA=="}',
        ),
        throwsFormatException,
      );
    });

    test('estimatedBakBytes grows ~4/3 with slack', () {
      expect(estimatedBakBytes(0), greaterThan(1000));
      expect(estimatedBakBytes(3000000), greaterThan(3000000));
      expect(estimatedBakBytes(3000000), lessThan(4100000));
    });

    test('isolate wrappers roundtrip', () async {
      final env = await backupToBytesIsolated(
        utf8.encode('isolate-body'),
        'pw-isolate-1',
        'Iso',
      );
      expect(
        await restoreFromBytesIsolated(env, 'pw-isolate-1'),
        'isolate-body',
      );
      expect(
        () async => restoreFromBytesIsolated(env, 'nope-nope'),
        throwsA(isA<BakAuthException>()),
      );
    });
  });
}
