// Trust scan (rev7) seeded-fault corpus: verdicts are written down
// from the fixture shapes, not tuned to whatever the scan happens
// to return. Benign fixtures must stay clean (namespace hosts and
// declared hosts are the known false-positive traps).
import 'package:flutter_test/flutter_test.dart';
import 'package:monofile/models.dart';

Manifest manifestWith({
  List<String> permissions = const [],
  List<String> hosts = const [],
  List<Migration> migrations = const [],
}) => Manifest(
  id: 'com.test.t',
  name: 'T',
  schemaVersion: migrations.isEmpty ? 1 : migrations.last.to,
  permissions: permissions,
  networkAllowlist: hosts,
  migrations: migrations.isEmpty
      ? const [Migration(1, 'CREATE TABLE t(id INTEGER PRIMARY KEY);')]
      : migrations,
);

void main() {
  test('declared host matches, undeclared host is flagged', () {
    const code = '''
      fetch('https://api.example.com/data');
      const ws = new WebSocket('wss://other.example.net/socket');
    ''';
    final scan = scanForTrust(
      code: code,
      manifest: manifestWith(hosts: ['api.example.com']),
    );
    expect(
      scan.foundHosts,
      containsAll(['api.example.com', 'other.example.net']),
    );
    expect(scan.undeclaredHosts, ['other.example.net']);
  });

  test('xmlns namespace hosts are not contact findings', () {
    const code =
        '<html xmlns="http://www.w3.org/1999/xhtml"><body>hi</body></html>';
    final scan = scanForTrust(code: code, manifest: manifestWith());
    expect(scan.foundHosts, isEmpty);
    expect(scan.undeclaredHosts, isEmpty);
  });

  test('remote script tag and built SQL are flagged', () {
    const code = '''
      <script src="https://cdn.example.com/x.js"></script>
      monofile.db.query("SELECT * FROM t WHERE name = '" + name + "'");
      monofile.db.query(`DELETE FROM t WHERE id = \${id}`);
    ''';
    final scan = scanForTrust(code: code, manifest: manifestWith());
    expect(scan.hasRemoteScript, isTrue);
    expect(scan.hasBuiltSql, isTrue);
  });

  test('quote-inside-quote concatenation is flagged (device case)', () {
    const code =
        '''monofile.db.query("SELECT * FROM items WHERE name = '" + name + "'");''';
    final scan = scanForTrust(code: code, manifest: manifestWith());
    expect(scan.hasBuiltSql, isTrue);
  });

  test('python f-string SQL and percent formatting are flagged', () {
    const code = '''
      monofile.db.query(f"SELECT * FROM t WHERE name = '{name}'")
      monofile.db.query("DELETE FROM t WHERE id = %s" % rid)
    ''';
    final scan = scanForTrust(code: code, manifest: manifestWith());
    expect(scan.hasBuiltSql, isTrue);
  });

  test('notify without the notifications declaration is flagged', () {
    const code = 'monofile.notify("hi", "there");';
    final denied = scanForTrust(code: code, manifest: manifestWith());
    expect(denied.notifyUndeclared, isTrue);
    final allowed = scanForTrust(
      code: code,
      manifest: manifestWith(permissions: ['notifications']),
    );
    expect(allowed.notifyUndeclared, isFalse);
  });

  test('encoded blobs land in cannot-tell, never in matches', () {
    final blob = 'QUJD' * 80;
    final scan = scanForTrust(
      code: 'const payload = "$blob"; eval(payload);',
      manifest: manifestWith(),
    );
    expect(scan.cannotTell, isTrue);
  });

  test('destructive migrations surface their WARNING lines', () {
    final scan = scanForTrust(
      code: '<html></html>',
      manifest: manifestWith(
        migrations: const [
          Migration(1, 'CREATE TABLE t(id INTEGER PRIMARY KEY, keep TEXT);'),
          Migration(2, 'DROP TABLE t;'),
        ],
      ),
    );
    expect(scan.destructiveWarnings, isNotEmpty);
    expect(scan.destructiveWarnings.join(' '), contains('drops table t'));
  });

  test('benign declared app stays clean', () {
    const code = '''
      <form><input required><button>Add</button></form>
      <script>
        await monofile.db.query('INSERT INTO items(title) VALUES(?)', [v]);
        await monofile.db.query('SELECT id, title FROM items ORDER BY id');
        fetch('https://api.example.com/items');
      </script>
    ''';
    final scan = scanForTrust(
      code: code,
      manifest: manifestWith(hosts: ['api.example.com']),
    );
    expect(scan.undeclaredHosts, isEmpty);
    expect(scan.hasRemoteScript, isFalse);
    expect(scan.hasBuiltSql, isFalse);
    expect(scan.notifyUndeclared, isFalse);
    expect(scan.cannotTell, isFalse);
  });
}
