import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:monofile/csp.dart';
import 'package:monofile/python_host.dart';
import 'package:monofile/export_block.dart';
import 'package:monofile/models.dart';
import 'package:monofile/prompt_kit.dart';

/// Test-local copy (moved from prompt_kit.dart in Stage-8 debloat:
/// production code never counted words; only PT-3 budget tests do).
int wordCount(String text) =>
    text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;

void main() {
  group('format detection (D3)', () {
    test('html detected by content', () {
      expect(
        detectFormat('<!doctype html><html><body>x</body></html>'),
        AppFormat.html,
      );
    });
    test('python detected', () {
      expect(detectFormat('import sys\nprint(sys.argv)'), AppFormat.python);
    });
    test('hybrid detected', () {
      expect(
        detectFormat(
          '<html><script type="text/python">print(1)</script></html>',
        ),
        AppFormat.hybrid,
      );
    });
  });

  group('manifest parsing (D22)', () {
    const sample = '''
<html><head>
<script type="application/json" id="monofile-manifest">
{"id":"com.example.todo","name":"Todo","version":"1.2.0","minHost":"1.0",
 "runtime":["html"],"permissions":["notifications"],
 "network":{"mode":"deny","allowlist":["api.example.com"]},
 "schema":{"version":2,"migrations":[
   {"to":1,"sql":"CREATE TABLE t (id INTEGER PRIMARY KEY);"},
   {"to":2,"sql":"ALTER TABLE t ADD COLUMN title TEXT;"}]}}
</script></head><body>x</body></html>''';
    test('parses all fields', () {
      final m = parseManifest(sample)!;
      expect(m.id, 'com.example.todo');
      expect(m.name, 'Todo');
      expect(m.permissions, ['notifications']);
      expect(m.networkAllowlist, ['api.example.com']);
      expect(m.schemaVersion, 2);
      expect(m.migrations, hasLength(2));
    });
    test('python comment manifest parses', () {
      const py =
          '# monofile-manifest: {"id":"com.example.cli","name":"CLI Tool","version":"0.1","minHost":"1.0","schema":{"version":1,"migrations":[{"to":1,"sql":"CREATE TABLE log (id INTEGER PRIMARY KEY, msg TEXT);"}]}}\nprint("hi")';
      final m = parseManifest(py)!;
      expect(m.name, 'CLI Tool');
      expect(m.schemaVersion, 1);
      expect(m.migrations, hasLength(1));
    });
    test('python preamble stripped', () {
      const dirty = 'CHECK parses: PASS\nSome prose here\nimport sys\nprint(1)';
      expect(sanitizePythonDocument(dirty).startsWith('import sys'), isTrue);
      const clean = '#!/usr/bin/env python3\nprint(1)';
      expect(sanitizePythonDocument(clean), clean);
    });
    test(
      'python preamble strip keeps assignment-first code + header comments (R-05)',
      () {
        const assignFirst = 'x = 1\ndef f():\n    return x\n';
        expect(sanitizePythonDocument(assignFirst), assignFirst);
        const headed =
            '#!/usr/bin/env python3\n# Monofile-Builder: 1\nimport sys\nprint(1)';
        expect(sanitizePythonDocument(headed), headed);
        const prose = 'Here is your code:\nimport sys\nprint(2)';
        expect(sanitizePythonDocument(prose).startsWith('import sys'), isTrue);
      },
    );
    test('extractPythonBlocks strips script blocks (hybrid)', () {
      const html =
          '<html><head></head><body><script type="text/python">def f():\n    return 1</script><p>x</p></body></html>';
      final r = extractPythonBlocks(html);
      expect(r.blocks, hasLength(1));
      expect(r.blocks.first, contains('def f()'));
      expect(r.html, isNot(contains('text/python')));
      expect(r.html, contains('<p>x</p>'));
    });
    test('missing manifest is null, not an error', () {
      expect(parseManifest('<html><body>hi</body></html>'), isNull);
    });
  });

  group('minHost comparison (D62)', () {
    test('numeric with zero padding', () {
      expect(minHostAllowed('1.0', '1.0.0'), isTrue);
      expect(minHostAllowed('1.0.1', '1.0'), isFalse);
      expect(minHostAllowed('0.9', '1.0'), isTrue);
      expect(minHostAllowed('2', '1.0'), isFalse);
      expect(minHostAllowed('1.0', '10.0'), isTrue);
    });
  });

  group('statement allowlist (D54)', () {
    test('allows data statements', () {
      expect(statementAllowed('SELECT * FROM t WHERE id=?'), isTrue);
      expect(statementAllowed("INSERT INTO t VALUES ('a;b')"), isTrue);
      expect(statementAllowed('UPDATE t SET x=1;'), isTrue);
      expect(statementAllowed('DELETE FROM t WHERE id=1'), isTrue);
    });
    test('denies filesystem functions and WITH-writes (F2/F4)', () {
      expect(statementAllowed("SELECT readfile('/data/db')"), isFalse);
      expect(statementAllowed("SELECT writefile('/tmp/x','a')"), isFalse);
      expect(
        statementAllowed('WITH c AS (SELECT 1) INSERT INTO t SELECT * FROM c'),
        isFalse,
      );
      expect(statementAllowed('WITH c AS (SELECT 1) SELECT * FROM c'), isTrue);
      expect(statementAllowed('SELECT "a;DROP TABLE t" FROM t'), isTrue);
      expect(migrationSqlAllowed("SELECT readfile('x')"), isFalse);
      expect(migrationSqlAllowed('CREATE TABLE t (id INTEGER)'), isTrue);
      expect(statementAllowed('INSERT INTO marks(total) VALUES(?)'), isTrue);
      expect(isValidHost('api.example.com'), isTrue);
      expect(isValidHost('bad"host'), isFalse);
      expect(isValidHost('-evil.com'), isFalse);
    });
    test(
      'denies quoted-identifier filesystem functions + WITH writes (S-02)',
      () {
        expect(
          statementAllowed('SELECT "readfile"(\'/etc/hostname\')'),
          isFalse,
        );
        expect(statementAllowed("SELECT `readfile`('/etc/hostname')"), isFalse);
        expect(
          statementAllowed("SELECT [readfile]('/etc/hostname/')"),
          isFalse,
        );
        expect(statementAllowed("SELECT \"writefile\"('/x','y')"), isFalse);
        expect(migrationSqlAllowed('SELECT "readfile"(\'x\')'), isFalse);
        expect(
          statementAllowed(
            "WITH c AS (SELECT 1) UPDATE t SET msg='x' WHERE id=1",
          ),
          isFalse,
        );
        expect(
          statementAllowed("WITH c AS (SELECT 1) DELETE FROM t WHERE id=1"),
          isFalse,
        );
        expect(
          statementAllowed('WITH c AS (SELECT 1) SELECT * FROM c'),
          isTrue,
        );
        expect(
          statementAllowed(
            'WITH c(x) AS (SELECT 1), d AS (SELECT 2) SELECT * FROM c',
          ),
          isTrue,
        );
        expect(migrationSqlAllowed("CREATE TABLE t (id INTEGER)"), isTrue);
      },
    );
    test('isValidHost rejects IP literals, accepts names', () {
      expect(isValidHost('127.0.0.1'), isFalse);
      expect(isValidHost('192.168.1.1'), isFalse);
      expect(isValidHost('169.254.169.254'), isFalse);
      expect(isValidHost('999.999.999.999'), isFalse);
      expect(isValidHost('API.Example.COM'), isTrue);
    });
    test('denies DDL and control', () {
      expect(statementAllowed('DROP TABLE t'), isFalse);
      expect(statementAllowed('CREATE TABLE t (id INTEGER)'), isFalse);
      expect(statementAllowed('ATTACH DATABASE "x.db" AS x'), isFalse);
      expect(statementAllowed('PRAGMA wal_checkpoint'), isFalse);
      expect(statementAllowed('VACUUM'), isFalse);
      expect(statementAllowed('SELECT 1; DROP TABLE t'), isFalse);
      expect(statementAllowed('BEGIN'), isFalse);
    });
    test('Stage-0: comments cannot hide denied words from the scan', () {
      // Probe-verified bypass: SQLite treats comments as whitespace
      // between a quoted function name and its argument list.
      expect(
        statementAllowed('SELECT "readfile"/*x*/(\'/etc/passwd\')'),
        isFalse,
      );
      expect(
        statementAllowed('SELECT "readfile"--x\n(\'/etc/passwd\')'),
        isFalse,
      );
      expect(
        statementAllowed('SELECT "writefile"/*x*/(\'/tmp/x\',\'a\')'),
        isFalse,
      );
      expect(
        statementAllowed("SELECT `readfile`/*x*/('/etc/passwd')"),
        isFalse,
      );
      expect(
        statementAllowed("SELECT [readfile]/*x*/('/etc/passwd')"),
        isFalse,
      );
      expect(statementAllowed('SELECT "load_extension"/*x*/(\'x\')'), isFalse);
      expect(statementAllowed('/*x*/DROP/**/TABLE t'), isFalse);
      expect(migrationSqlAllowed("SELECT \"readfile\"/*x*/('x')"), isFalse);
      expect(migrationSqlAllowed("SELECT readfile/*x*/('x')"), isFalse);
    });
    test('Stage-0: comments cannot forge a WITH...SELECT target', () {
      expect(
        statementAllowed(
          'WITH x AS (SELECT 1 /* ) SELECT 1 ( */ ) DELETE FROM t RETURNING *',
        ),
        isFalse,
      );
      expect(
        statementAllowed(
          'WITH x AS (SELECT [a) SELECT 1 (b] FROM t) INSERT INTO t SELECT * FROM x',
        ),
        isFalse,
      );
    });
    test('Stage-0: pragma_* table-valued functions denied', () {
      expect(statementAllowed('SELECT * FROM pragma_database_list'), isFalse);
      expect(
        statementAllowed('SELECT * FROM pragma_table_info(\'t\')'),
        isFalse,
      );
    });
    test('Stage-0: legitimate comment-bearing reads still allowed', () {
      expect(
        statementAllowed('SELECT /* hint */ * FROM t -- trailing'),
        isTrue,
      );
      expect(statementAllowed('-- lead\nSELECT * FROM t'), isTrue);
      expect(statementAllowed('SELECT "name" FROM t'), isTrue);
      expect(statementAllowed("SELECT '-- not a comment' FROM t"), isTrue);
      expect(statementAllowed("SELECT '/* not a comment */' FROM t"), isTrue);
    });
    test('Stage-0: hex-IP hosts rejected', () {
      expect(isValidHost('0x7f.0.0.1'), isFalse);
      expect(isValidHost('deadbeef.com'), isTrue);
    });
    test('Stage-0: capReadStatement appends a depth-0 LIMIT only', () {
      expect(
        capReadStatement('SELECT * FROM t'),
        'SELECT * FROM t LIMIT ${kMaxBridgeRows + 1}',
      );
      expect(
        capReadStatement('SELECT * FROM t;'),
        'SELECT * FROM t LIMIT ${kMaxBridgeRows + 1}',
      );
      expect(
        capReadStatement('SELECT * FROM t LIMIT 5'),
        'SELECT * FROM t LIMIT 5',
      );
      expect(
        capReadStatement("SELECT 'LIMIT' FROM t"),
        "SELECT 'LIMIT' FROM t LIMIT ${kMaxBridgeRows + 1}",
      );
      expect(
        capReadStatement('SELECT * FROM (SELECT * FROM t LIMIT 3)'),
        'SELECT * FROM (SELECT * FROM t LIMIT 3) LIMIT ${kMaxBridgeRows + 1}',
      );
      expect(
        capReadStatement('WITH c AS (SELECT 1) SELECT * FROM c'),
        'WITH c AS (SELECT 1) SELECT * FROM c LIMIT ${kMaxBridgeRows + 1}',
      );
    });
    test('Stage-8: capReadStatement clamps bypass forms (DS7-04)', () {
      const cap = kMaxBridgeRows + 1;
      expect(
        capReadStatement('SELECT * FROM t LIMIT -1'),
        'SELECT * FROM t LIMIT $cap',
      );
      expect(
        capReadStatement('SELECT * FROM t LIMIT 20000'),
        'SELECT * FROM t LIMIT $cap',
      );
      expect(
        capReadStatement('SELECT * FROM t LIMIT 99999999999999999'),
        'SELECT * FROM t LIMIT $cap',
      );
      expect(
        capReadStatement('SELECT * FROM t LIMIT 5 OFFSET 2'),
        'SELECT * FROM t LIMIT 5 OFFSET 2',
      );
      expect(
        capReadStatement('SELECT * FROM t ORDER BY x OFFSET 5'),
        'SELECT * FROM t ORDER BY x LIMIT $cap OFFSET 5',
      );
      expect(
        capReadStatement('SELECT * FROM t LIMIT 10, -1'),
        'SELECT * FROM t LIMIT 10, $cap',
      );
      expect(
        capReadStatement('SELECT * FROM t LIMIT 10, 50000'),
        'SELECT * FROM t LIMIT 10, $cap',
      );
      expect(
        () => capReadStatement('SELECT * FROM t LIMIT ?'),
        throwsFormatException,
      );
    });
    test('Stage-8 fix: LIMIT ? substitutes clamped literal, drops arg', () {
      // Regression (device-verified): Isekai Indexer pages with
      // LIMIT ? - rejecting it broke a working app.
      final a = capReadStatementForParams('SELECT * FROM t LIMIT ?', [5]);
      expect(a.sql, 'SELECT * FROM t LIMIT 5');
      expect(a.params, isEmpty);
      final b = capReadStatementForParams('SELECT * FROM t LIMIT ?', [20000]);
      expect(b.sql, 'SELECT * FROM t LIMIT ${kMaxBridgeRows + 1}');
      final c = capReadStatementForParams(
        'SELECT * FROM t WHERE x > ? LIMIT ? OFFSET ?',
        [9, 3, 0],
      );
      expect(c.sql, 'SELECT * FROM t WHERE x > ? LIMIT 3 OFFSET ?');
      expect(c.params, [9, 0]);
      final d = capReadStatementForParams(
        'SELECT * FROM t WHERE x = ? LIMIT ?2',
        [9, 20000],
      );
      expect(d.sql, 'SELECT * FROM t WHERE x = ? LIMIT ${kMaxBridgeRows + 1}');
      expect(d.params, [9]);
      final e = capReadStatementForParams('SELECT * FROM t LIMIT -1 OFFSET ?', [
        7,
      ]);
      expect(e.sql, 'SELECT * FROM t LIMIT ${kMaxBridgeRows + 1} OFFSET ?');
      expect(e.params, [7]);
    });
    test('Stage-8: splitSqlStatements is trigger/string aware (DS7-02)', () {
      expect(
        splitSqlStatements(
          'CREATE TABLE a(x); INSERT INTO a VALUES(1); ALTER TABLE a ADD COLUMN y;',
        ),
        hasLength(3),
      );
      expect(splitSqlStatements("INSERT INTO t VALUES('a;b;c')"), hasLength(1));
      final trig = splitSqlStatements(
        'CREATE TRIGGER trg AFTER INSERT ON t BEGIN UPDATE t SET x=1; SELECT 1; END; CREATE TABLE z(y);',
      );
      expect(trig, hasLength(2));
      expect(trig.first, contains('BEGIN'));
      expect(
        splitSqlStatements('-- comment; here\nSELECT 1; /* ; */ SELECT 2'),
        hasLength(2),
      );
      expect(
        splitSqlStatements(
          'CREATE TRIGGER trg AFTER INSERT ON t BEGIN SELECT CASE WHEN 1 THEN 2 END; END;',
        ),
        hasLength(1),
      );
    });
    test('Stage-8: summary warns on DROP COLUMN / DELETE (DS7-09)', () {
      final s = migrationSummary([
        const Migration(2, 'ALTER TABLE notes DROP COLUMN body;'),
        const Migration(3, 'DELETE FROM notes WHERE archived=1;'),
      ]).join(' ');
      expect(s, contains('WARNING: removes the body column from notes'));
      expect(s, contains('WARNING: deletes saved rows from notes'));
    });
    test('Stage-8: declared capabilities single filter (ARCH-08)', () {
      const m = Manifest(
        name: 'X',
        permissions: ['notifications', 'camera', 'notifications'],
        networkAllowlist: [
          'EXAMPLE.com',
          'bad_host',
          'exa mple.com',
          'example.com',
          '127.0.0.1',
        ],
      );
      expect(m.declaredPermissions, ['notifications']);
      expect(m.declaredHosts, ['example.com']);
      expect(hostAllowed('EXAMPLE.com', const ['example.com']), isTrue);
      expect(hostAllowed('example.com.', const ['example.com']), isFalse);
      expect(hostAllowed('127.0.0.1', const ['127.0.0.1']), isFalse);
      expect(hostAllowed('other.com', const ['example.com']), isFalse);
    });
    test('Stage-8: private address ranges incl mapped v6 (S8-04)', () {
      expect(isPrivateAddress(InternetAddress('::ffff:127.0.0.1')), isTrue);
      expect(isPrivateAddress(InternetAddress('::ffff:8.8.8.8')), isFalse);
      expect(isPrivateAddress(InternetAddress('0.0.0.0')), isTrue);
      expect(isPrivateAddress(InternetAddress('224.0.0.1')), isTrue);
      expect(isPrivateAddress(InternetAddress('100.64.1.1')), isTrue);
      expect(isPrivateAddress(InternetAddress('::1')), isTrue);
      expect(isPrivateAddress(InternetAddress('fe80::1')), isTrue);
      expect(isPrivateAddress(InternetAddress('8.8.8.8')), isFalse);
      expect(
        isPrivateAddress(InternetAddress('2606:4700:4700::1111')),
        isFalse,
      );
    });
    test('Stage-8: pickPublicAddress skips private (S8-04 pinning)', () {
      expect(
        pickPublicAddress([
          InternetAddress('10.0.0.5'),
          InternetAddress('::ffff:127.0.0.1'),
          InternetAddress('93.184.216.34'),
        ])?.address,
        '93.184.216.34',
      );
      expect(
        pickPublicAddress([
          InternetAddress('127.0.0.1'),
          InternetAddress('::1'),
        ]),
        isNull,
      );
      expect(pickPublicAddress(const []), isNull);
    });
    test('Stage-8: safeFileName + glossary fallbacks', () {
      expect(safeFileName('../etc/passwd'), 'passwd');
      expect(safeFileName(''), 'export.txt');
      expect(safeFileName('a/b\\c d.txt'), 'c_d.txt');
      expect(safeFileName('...hidden'), 'hidden');
      expect(formatLabel('html'), 'HTML app');
      expect(formatLabel('weird'), 'Unknown app type');
      expect(schemaLabel(3), 'saved-data version 3');
    });
    test('Stage-8: multi-CTE WITH target still classified (DS7-11)', () {
      expect(
        statementAllowed(
          'WITH a AS (SELECT 1), b AS (SELECT 2) SELECT * FROM a',
        ),
        isTrue,
      );
      expect(
        statementAllowed('WITH a AS (SELECT 1), b AS (SELECT 2) DELETE FROM t'),
        isFalse,
      );
      expect(
        statementAllowed(
          'WITH RECURSIVE c(x) AS (VALUES(1) UNION ALL SELECT x+1 FROM c LIMIT 5) SELECT * FROM c',
        ),
        isTrue,
      );
    });
    test('Stage-8: CSP builders deny by default, allow approved (T9-03)', () {
      final noneHtml = buildHtmlCsp(const []);
      expect(noneHtml, contains("connect-src 'none'"));
      expect(noneHtml, contains("object-src 'none'"));
      expect(noneHtml, contains("base-uri 'none'"));
      final html = buildHtmlCsp(const ['EXAMPLE.com', 'bad_host', '127.0.0.1']);
      expect(html, contains('https://example.com wss://example.com'));
      expect(html, isNot(contains('bad_host')));
      expect(html, isNot(contains('127.0.0.1')));
      final py = buildPythonCsp(const []);
      expect(py, contains('appassets.androidplatform.net'));
      expect(py, contains("object-src 'none'"));
      expect(
        buildPythonCsp(const ['api.example.com']),
        contains('https://api.example.com'),
      );
    });
    test('Stage-8: synthetic manifest uses canonical keys (ARCH-10)', () {
      final a = AppMeta(
        uuid: 'u1',
        manifestId: 'com.x.y',
        name: 'X',
        version: '2.0',
        schemaVersion: 3,
        format: 'html',
        source: 'test',
        contentHash: 'h',
        createdAt: DateTime(2026),
        lastOpenedAt: DateTime(2026),
      );
      final j = syntheticManifestFor(a).toJson();
      expect(j['id'], 'com.x.y');
      expect(j['schema'], {'version': 3, 'migrations': []});
      expect(j.containsKey('schemaVersion'), isFalse);
      expect(j.containsKey('manifestId'), isFalse);
    });
    test('Stage-8: kHostVersion matches pubspec (T9-06)', () async {
      final text = await File('pubspec.yaml').readAsString();
      final m = RegExp(
        r'^version:\s*([0-9]+\.[0-9]+\.[0-9]+)\+',
        multiLine: true,
      ).firstMatch(text);
      expect(m, isNotNull);
      expect(m!.group(1), kHostVersion);
    });
    test('Stage-0: logSafeLine strips SQL params and flattens', () {
      final s = logSafeLine(
        "DatabaseException(UNIQUE constraint failed (code 206 SQLITE_CONSTRAINT) sql 'INSERT INTO t VALUES(?,?)' args ['secret-key-123'])\nnext",
      );
      expect(s, isNot(contains('secret-key-123')));
      expect(s, isNot(contains('\n')));
      expect(s.length, lessThanOrEqualTo(203));
    });
    test('Stage-0: migration summary sees through comments', () {
      final s = migrationSummary([
        const Migration(2, 'DROP/**/TABLE users;'),
        const Migration(
          3,
          'CREATE TRIGGER trg AFTER INSERT ON t BEGIN SELECT 1; END;',
        ),
        const Migration(4, 'CREATE VIEW v AS SELECT * FROM t;'),
      ]).join(' ');
      expect(s, contains('WARNING: drops table users'));
      // DC-4 (UX4-04): indexes/triggers/views collapse to one grouped
      // plain-language line instead of per-object jargon.
      expect(s, contains('behind-the-scenes technical changes'));
      expect(s, isNot(contains('Adds a trigger')));
      expect(s, isNot(contains('Adds a view')));
    });
  });

  group('migration chain (D59)', () {
    final migs = [
      const Migration(1, 'CREATE TABLE t(id INTEGER);'),
      const Migration(2, 'ALTER TABLE t ADD COLUMN x TEXT;'),
    ];
    test('complete chain validates', () {
      expect(chainComplete(migs, 0, 2), isTrue);
      expect(chainComplete(migs, 1, 2), isTrue);
      expect(planMigrations(migs, 1, 2), hasLength(1));
    });
    test('gap fails', () {
      expect(chainComplete([const Migration(2, 'SELECT 1')], 0, 2), isFalse);
    });
    test('summary is plain language', () {
      final s = migrationSummary(migs).join(' ');
      expect(s, contains('Creates a new table: t'));
      expect(s, contains('Adds a x column to t'));
    });
  });

  group('Stage-1 data safety', () {
    test(
      'truncated export block rejects instead of installing code-only',
      () async {
        final bytes = Uint8List.fromList(utf8.encode('fake-sqlite-bytes'));
        final full = await encodeExportIsolated(
          code: '<html></html>',
          dbBytes: bytes,
          schemaVersion: 1,
          isHtml: true,
        );
        // Damaged closing delimiter.
        final damaged = full.replaceAll('<!-- /monofile:data -->', '');
        expect(() => decodeExport(damaged), throwsA(isA<FormatException>()));
        // Header only, no payload.
        const headerOnly =
            '<html><!-- monofile:data v1 sha256:abc bytes:3 schema:1 -->';
        expect(() => decodeExport(headerOnly), throwsA(isA<FormatException>()));
        // Swapped/garbled header fields.
        final garbled = full.replaceAll('schema:1', 'schema:x');
        expect(() => decodeExport(garbled), throwsA(isA<FormatException>()));
        // Absent block still means no data (legacy code-only files).
        expect(decodeExport('<html>plain</html>'), isNull);
      },
    );
    test('ENOSPC classification', () {
      expect(
        isOutOfSpaceError(
          FileSystemException(
            'No space left on device',
            '',
            OSError('No space left on device', 28),
          ),
        ),
        isTrue,
      );
      expect(isOutOfSpaceError(Exception('database or disk is full')), isTrue);
      expect(isOutOfSpaceError(Exception('some other failure')), isFalse);
    });
    test('manifest coercion tolerates stringly fields', () {
      final m = manifestFromMap({
        'id': 42,
        'name': 'Coerced',
        'schema': {
          'version': '3',
          'migrations': [
            {'to': '2', 'sql': 'ALTER TABLE t ADD COLUMN x TEXT;'},
            {'to': 3},
          ],
        },
        'network': {
          'allowlist': ['EXAMPLE.com'],
        },
        'permissions': 'notifications',
      });
      expect(m.id, '42');
      expect(m.schemaVersion, 3);
      expect(m.migrations, hasLength(2));
      expect(m.migrations.first.to, 2);
      expect(m.migrations.last.sql, '');
      expect(m.networkAllowlist, ['example.com']);
      expect(m.permissions, isEmpty); // non-list tolerated, not trusted
    });
  });

  group('export block (D58)', () {
    test('roundtrip html', () async {
      final bytes = Uint8List.fromList(utf8.encode('fake-sqlite-bytes'));
      final out = await encodeExportIsolated(
        code: '<html></html>',
        dbBytes: bytes,
        schemaVersion: 3,
        isHtml: true,
      );
      final back = decodeExport(out)!;
      expect(back.bytes, bytes);
      expect(back.schemaVersion, 3);
      expect(stripExportBlock(out), contains('<html></html>'));
      expect(stripExportBlock(out), isNot(contains('monofile:data')));
    });
    test('roundtrip python', () async {
      final bytes = Uint8List.fromList([1, 2, 3, 250]);
      final out = await encodeExportIsolated(
        code: 'print(1)',
        dbBytes: bytes,
        schemaVersion: 1,
        isHtml: false,
      );
      expect(decodeExport(out)!.bytes, bytes);
    });
    test('corrupt checksum rejected', () async {
      final bytes = Uint8List.fromList(utf8.encode('abc'));
      final out = await encodeExportIsolated(
        code: '<html/>',
        dbBytes: bytes,
        schemaVersion: 1,
        isHtml: true,
      );
      final tampered = out.replaceFirst('sha256:', 'sha256:0');
      expect(() => decodeExport(tampered), throwsFormatException);
    });
  });

  group('Monofile Builder prompt kit (D42-D51)', () {
    test('word budgets', () {
      // PT-3 tightened to the spec's ~1500 after the Stage-8 prompt
      // swarm trimmed every New variant under it (measured:
      // HTML ~1160, Python ~1425, Hybrid ~1500).
      expect(wordCount(variantNewHtml()), lessThanOrEqualTo(1500));
      expect(wordCount(variantNewPython()), lessThanOrEqualTo(1500));
      expect(wordCount(variantHybrid()), lessThanOrEqualTo(1500));
    });
    test(
      'python tail carries a complete worked example + host limits (F-03/F-15)',
      () {
        final py = variantNewPython();
        expect(py, contains('Example (adapt it):'));
        expect(py, contains('com.yourname.counter'));
        expect(py, contains('10 seconds'));
        // Honest limits (P3-01): 256 MB was never enforced (watchdog
        // only, recorded deviation) - prompt must not claim a cap.
        expect(py, contains('No enforced memory cap'));
        expect(py, isNot(contains('memory cap is 256 MB')));
        expect(variantHybrid(), contains('no pip imports'));
      },
    );
    test('shared console full prompt helper equals manual composition', () {
      final manual = buildConsolePromptFull(
        improvePrompt: buildImprovePrompt(
          code: 'x',
          manifestJson: '{}',
          schemaVersion: 1,
          schemaText: 'SCHEMA',
          changeRequest: 'fix it',
          runtime: 'html',
        ),
        consoleLog: 'line1\nline2',
      );
      final helped = buildConsoleFullPromptFor(
        code: 'x',
        manifestJson: '{}',
        schemaVersion: 1,
        schemaText: 'SCHEMA',
        userMessage: 'fix it',
        consoleLog: 'line1\nline2',
        runtime: 'html',
      );
      expect(helped, manual);
      final empty = buildConsoleFullPromptFor(
        code: 'x',
        manifestJson: '{}',
        schemaVersion: 1,
        schemaText: 'SCHEMA',
        userMessage: '',
        consoleLog: '',
        runtime: 'html',
      );
      expect('<describe the change you want here>'.allMatches(empty).length, 1);
      expect(empty, contains('(console empty)'));
    });

    test('consoleLogSnapshot joins and suffixes only when truncated', () {
      expect(consoleLogSnapshot(['a', 'b'], false), 'a\nb');
      expect(
        consoleLogSnapshot(['a', 'b'], true),
        'a\nb\n[earliest lines truncated - host keeps the most recent 500]',
      );
      expect(consoleLogSnapshot(const [], false), '');
    });

    test('no TAM jargon in user-facing prompts', () {
      for (final p in [
        variantNewHtml(),
        variantNewPython(),
        variantHybrid(),
        buildImprovePrompt(code: 'x', manifestJson: '{}', schemaVersion: 1),
        buildConverterPrompt(sourceCode: '<html></html>'),
        buildConsolePromptLight(
          appName: 'A',
          version: '1.0',
          schemaVersion: 1,
          consoleLog: 'x',
        ),
        buildConsolePromptFull(
          improvePrompt: buildImprovePrompt(
            code: 'x',
            manifestJson: '{}',
            schemaVersion: 1,
          ),
          consoleLog: 'x',
        ),
      ]) {
        expect(p.contains('TAM'), isFalse);
        expect(p, contains('Monofile Builder'));
      }
    });
    test('rev17: QnA mode blocks, suppression, budgets', () {
      for (final (name, off, on) in [
        ('html', variantNewHtml(), variantNewHtml(qna: true)),
        ('py', variantNewPython(), variantNewPython(qna: true)),
        ('hy', variantHybrid(), variantHybrid(qna: true)),
      ]) {
        expect(off, isNot(contains('FEASIBILITY FIRST')), reason: name);
        expect(on, contains('FEASIBILITY FIRST'), reason: name);
        expect(on, contains('Verdict:'), reason: name);
        expect(on, contains('STOP after step 3'), reason: name);
        expect(on, contains('Recommended:'), reason: name);
        // Contradictory classic bullet suppressed while qna is on.
        expect(on, isNot(contains('ask at most 3 questions')), reason: name);
        expect(off, contains('ask at most 3 questions'), reason: name);
        // User slot still last.
        expect(
          on.trim().endsWith('>') || on.contains('<describe your app here>'),
          isTrue,
          reason: name,
        );
        expect(wordCount(on), lessThanOrEqualTo(1750), reason: name);
      }
      final imp = buildImprovePrompt(
        code: 'x',
        manifestJson: '{}',
        schemaVersion: 1,
        qna: true,
      );
      expect(imp, contains('FEASIBILITY FIRST'));
      expect(imp, contains('existing data must survive'));
      expect(imp, contains('Verdict:'));
      expect(imp, contains('STOP after step 3'));
      expect(imp, contains('Recommended:'));
      expect(wordCount(imp), lessThanOrEqualTo(1750));
      final impOff = buildImprovePrompt(
        code: 'x',
        manifestJson: '{}',
        schemaVersion: 1,
      );
      expect(impOff, isNot(contains('FEASIBILITY FIRST')));
      final conv = buildConverterPrompt(sourceCode: '<html></html>', qna: true);
      expect(conv, contains('FEASIBILITY FIRST'));
      expect(conv, contains('Verdict:'));
      expect(conv, contains('STOP after step 3'));
      expect(conv, contains('Recommended:'));
      expect(wordCount(conv), lessThanOrEqualTo(1750));
      final convOff = buildConverterPrompt(sourceCode: '<html></html>');
      expect(convOff, isNot(contains('FEASIBILITY FIRST')));
    });

    test('rev17: Python CLI self-describing contract + usage manifest', () {
      final py = variantNewPython();
      expect(py, contains('SELF-DESCRIBING CLI'));
      expect(py, contains('--help/-h'));
      expect(py, contains('zero side effects'));
      expect(py, contains('"usage"'));
      expect(py, contains('help panel'));
      // Manifest usage field parses and caps.
      final m = parseManifest(
        '# monofile-manifest: {"id":"com.x.y","name":"Y","version":"1.0","minHost":"1.0","runtime":["python"],"permissions":[],"network":{"mode":"deny","allowlist":[]},"schema":{"version":0,"migrations":[]},"usage":"  does things  "}',
      );
      expect(m, isNotNull);
      expect(m!.usageText, 'does things');
      expect(m.toJson()['usage'], 'does things');
      final big = parseManifest(
        '# monofile-manifest: {"id":"com.x.y","name":"Y","usage":"${'x' * 3000}"}',
      );
      expect(big!.usageText.length, 2000);
      // No usage key -> empty, and toJson omits it.
      final bare = parseManifest(
        '# monofile-manifest: {"id":"com.x.y","name":"Y"}',
      );
      expect(bare!.usageText, '');
      expect(bare.toJson().containsKey('usage'), isFalse);
    });

    test('rev17: CLI host page carries help panel + actions (regression)', () {
      // Device round caught a silent anchor miss: JS referenced
      // #usage/#helpbtn/#copyout elements the HTML never emitted,
      // killing the page script on load ('Loading tool...' forever).
      final page = pythonHostPage('Tool');
      expect(page, contains('id="howto"'));
      expect(page, contains('How to use this tool'));
      expect(page, contains('id="usage"'));
      expect(page, contains('id="helpbtn"'));
      expect(page, contains('id="copyout"'));
      expect(page, contains('MANIFEST_USAGE'));
      expect(page, contains('Loading help...'));
      expect(page, contains('Run --help'));
      expect(page, contains('Copy output'));
      expect(page, contains('No built-in help for this tool yet.'));
      // Served JS must carry two-char \\n escapes, never literal
      // newlines inside its string literals (device SyntaxError).
      expect(page, contains(r'CLI rules:\n'));
      expect(page, isNot(contains('CLI rules:\n')));
      final withUsage = pythonHostPage('Tool', usage: 'does <b>things</b>');
      expect(withUsage, contains('\\u003cb>things'));
      expect(withUsage, isNot(contains('<b>things</b>')));
    });

    test('rev17: builder guidebook entries are complete', () {
      expect(kBuilderGuide.length, 8);
      final ids = <String>{};
      for (final e in kBuilderGuide) {
        expect(e.pickBecause, isNot(contains('\u2014')));
        expect(e.avoidWhen, isNot(contains('\u2014')));
        expect(e.example, isNot(contains('\u2014')));
        expect(e.name, isNotEmpty);
        expect(e.pickBecause, isNotEmpty);
        expect(e.avoidWhen, isNotEmpty);
        expect(e.example, isNotEmpty);
        if (e.actionId != null) ids.add(e.actionId!);
      }
      expect(ids, {
        'newHtml',
        'newPython',
        'newHybrid',
        'convert',
        'improve',
        'optimize',
        'restyle',
      });
    });

    test('rev17: AppMeta pinned round-trips', () {
      final a = AppMeta(
        uuid: 'u1',
        name: 'Pinned',
        format: 'html',
        source: 't',
        contentHash: 'h',
        createdAt: DateTime(2026),
        lastOpenedAt: DateTime(2026),
        pinned: true,
      );
      expect(a.toJson()['pinned'], isTrue);
      expect(AppMeta.fromJson(a.toJson()).pinned, isTrue);
      final b = AppMeta.fromJson({...a.toJson(), 'pinned': null});
      expect(b.pinned, isFalse);
    });

    test('Stage-8: rename/copy-name/formatBytes helpers (lens 8)', () {
      AppMeta app(String uuid, String name, {String? manifestId}) => AppMeta(
        uuid: uuid,
        name: name,
        manifestId: manifestId,
        format: 'html',
        source: 't',
        contentHash: 'h',
        createdAt: DateTime(2026),
        lastOpenedAt: DateTime(2026),
      );
      final a = app('u1', 'Todo', manifestId: 'com.x.todo');
      final b = app('u2', 'Notes');
      expect(formatBytes(0), '0 B');
      expect(formatBytes(1023), '1023 B');
      expect(formatBytes(1024), '1 KB');
      expect(formatBytes(1536), '1.5 KB');
      expect(normalizeAppName('  My   App\n Name '), 'My App Name');
      expect(appNameError('', self: a, apps: [a, b]), contains('Enter a name'));
      expect(
        appNameError('notes', self: a, apps: [a, b]),
        contains('already named'),
      );
      expect(
        appNameError('Untitled app', self: a, apps: [a, b]),
        contains('reserved'),
      );
      expect(
        appNameError('todo', self: a, apps: [a, b]),
        isNull,
      ); // case-only own
      expect(appNameError('Renamed', self: a, apps: [a, b]), isNull);
      expect(copyNameFor(a, [a]), 'Todo (copy)');
      expect(copyNameFor(a, [a, app('u3', 'Todo (copy)')]), 'Todo (copy 2)');
      // Identity: id match wins over name; rename does not break id match.
      a.name = 'Renamed';
      final byId = findImportMatch(
        [a, b],
        manifestId: 'COM.X.TODO',
        name: 'Notes',
      );
      expect(byId.match?.uuid, 'u1');
      expect(byId.byId, isTrue);
      final byName = findImportMatch([a, b], name: 'notes');
      expect(byName.match?.uuid, 'u2');
    });
    test('Stage-8: python CHECK-line strip + manifest contract (P5/P7)', () {
      // Trailing CHECK lines (bare or #-comments) strip on paste;
      // exact file endings otherwise preserved (R-05 test above).
      expect(
        sanitizePythonDocument(
          'x = 1\nCHECK parses: PASS\n# CHECK y: FAIL\n',
        ).startsWith('x = 1\nCHECK'),
        isFalse,
      );
      expect(sanitizePythonDocument('x = 1\n'), 'x = 1\n');
      // Non-numeric minHost segments are refused, not parsed as 0.
      expect(minHostAllowed('v2.0', '1.3.0'), isFalse);
      expect(minHostAllowed('1.10', '1.3.0'), isFalse);
      expect(minHostAllowed('1.0', '1.3.0'), isTrue);
      // Network mode round-trips (deny stays deny in canonical JSON).
      final m = manifestFromMap({
        'name': 'X',
        'network': {'mode': 'deny', 'allowlist': <String>[]},
      });
      expect(m.toJson()['network'], {'mode': 'deny', 'allowlist': []});
      final m2 = manifestFromMap({
        'name': 'X',
        'network': {
          'mode': 'allowlist',
          'allowlist': ['a.com'],
        },
      });
      expect((m2.toJson()['network'] as Map)['mode'], 'allowlist');
      // Header first-wins: later example lines cannot overwrite.
      final h = parseHeader('<!-- Intent: First\nIntent: Second -->\n');
      expect(h['Intent'], 'First');
    });
    test('Stage-8 prompt contract: single-sourced rules (PK-03/04/06/12)', () {
      // One net contract everywhere it is taught (Python/Hybrid/Convert):
      // same positional order; Python spelling carries its defaults.
      expect(
        variantNewPython(),
        contains("monofile.net.post(url, body='', headers=None"),
      );
      expect(
        variantHybrid(),
        contains('monofile.net.post(url, body, headers, timeout, method)'),
      );
      expect(
        buildConverterPrompt(sourceCode: 'print(1)'),
        contains('monofile.net.post'),
      );
      // Shared self-check verbatim in Improve, Convert, console-light;
      // New variants carry the same five item lines in core §7.
      const items = [
        'Parses as one complete file',
        'No undeclared network or permissions',
        'Parameterized SQL only (? placeholders, no string-built SQL)',
        'Migration preserves existing data (no dropped columns or rows)',
        'Loading, empty and error states handled',
      ];
      final improve = buildImprovePrompt(
        code: 'x',
        manifestJson: '{}',
        schemaVersion: 1,
      );
      final convert = buildConverterPrompt(sourceCode: '<html></html>');
      final light = buildConsolePromptLight(
        appName: 'A',
        version: '1',
        schemaVersion: 1,
        consoleLog: 'x',
      );
      for (final p in [improve, convert, light, variantNewHtml()]) {
        for (final item in items) {
          expect(p, contains(item), reason: 'missing self-check: $item');
        }
        expect(p, contains('CHECK <item>: PASS'));
      }
      // Convert states each bridge rule once (bridgeReminder dropped).
      final placeholders = '? placeholders'.allMatches(convert).length;
      expect(placeholders, lessThanOrEqualTo(2));
      // Python-only APIs the prompts must document.
      final py = variantNewPython();
      expect(py, contains('executemany'));
      expect(py, contains('monofile.transaction()'));
      expect(py, contains('NO monofile.pickFile')); // JS-only (P7-04)
      expect(py, contains('RuntimeError as e'));
      expect(py, contains('/scratch'));
      // Stamp present in every builder (PK-12).
      for (final p in [
        variantNewHtml(),
        variantNewPython(),
        variantHybrid(),
        improve,
        convert,
        light,
      ]) {
        expect(p, contains(promptVersionStamp));
      }
      expect(promptVersionStamp, isNot(contains('host 1.0')));
    });
    test(
      'Stage-8 prompt contract: hybrid array args + register (P7-01/02)',
      () {
        final h = variantHybrid();
        expect(h, contains('monofile.py.call("add_item", [box.value])'));
        expect(h, contains('monofile.js.register'));
        expect(h, contains('"runtime":["html","python"]'));
        expect(h, contains('INSERT INTO items(title)'));
        expect(h, isNot(contains('argsObject')));
        expect(h, isNot(contains('items(name)')));
      },
    );
    test('improve prompt: schema by default, rows opt-in (D32)', () {
      final noRows = buildImprovePrompt(
        code: 'CODE',
        manifestJson: '{}',
        schemaVersion: 2,
      );
      expect(noRows, contains('CURRENT FILE:'));
      expect(noRows, contains('SAMPLE ROWS: not included'));
      // Schema shape is emitted even when sample rows are off (F-01).
      final withSchema = buildImprovePrompt(
        code: 'CODE',
        manifestJson: '{}',
        schemaVersion: 2,
        schemaText: 'TABLE t (id INTEGER PRIMARY KEY, title TEXT)',
      );
      expect(withSchema, contains('CURRENT SCHEMA:'));
      expect(
        withSchema,
        contains('TABLE t (id INTEGER PRIMARY KEY, title TEXT)'),
      );
      expect(noRows, contains('derive it from the manifest migrations'));
      final withRows = buildImprovePrompt(
        code: 'CODE',
        manifestJson: '{}',
        schemaVersion: 2,
        includeSampleRows: true,
        sampleRowsText: 'TABLE t (id)',
      );
      expect(withRows, contains('TABLE t (id)'));
    });
    test('new-app prompt ends with idea slot replaceable by user', () {
      for (final p in [variantNewHtml(), variantNewPython(), variantHybrid()]) {
        expect(p, contains('YOUR APP IDEA'));
        expect(p, contains('<describe your app here>'));
      }
    });
    test(
      'console copy prompts: full includes file+log, light excludes file body (D79/D80)',
      () {
        final full = buildConsolePromptFull(
          improvePrompt: 'IMPROVE\nCURRENT FILE:\nCODEBODY',
          consoleLog: '[12:00:00] db.query SELECT -> 0 row(s)',
        );
        expect(full, contains('CODEBODY'));
        expect(full, contains('CONSOLE LOG FROM THE PHONE:'));
        expect(full, contains('db.query SELECT'));
        final light = buildConsolePromptLight(
          appName: 'Todo',
          version: '1.0',
          schemaVersion: 1,
          consoleLog: '[12:00:01] console: boom',
        );
        expect(light, contains('previous messages'));
        expect(light, contains('console: boom'));
        expect(light, isNot(contains('CURRENT FILE')));
      },
    );
    test(
      'converter prompt: embeds source, translates storage, ends with notes slot (D84)',
      () {
        final def = buildConverterPrompt(sourceCode: '<html>old app</html>');
        expect(def, contains('CONVERT MODE'));
        expect(def, contains('SOURCE FILE:'));
        expect(def, contains('<html>old app</html>'));
        expect(def, contains('localStorage'));
        expect(def, contains('sqlite3'));
        expect(def, contains('monofile.net.post'));
        expect(def.contains('TAM'), isFalse);
        expect(
          def.trim().endsWith(
            '<describe anything to preserve or change, or leave the conversion faithful to the source>',
          ),
          isTrue,
        );
        final filled = buildConverterPrompt(
          sourceCode: 'print(1)',
          notes: 'Keep the CLI flags',
        );
        expect(filled.trim().endsWith('Keep the CLI flags'), isTrue);
        expect(wordCount(filled), lessThanOrEqualTo(1650));
      },
    );
    test('every prompt ends with the user description slot', () {
      for (final p in [variantNewHtml(), variantNewPython(), variantHybrid()]) {
        expect(p.trim().endsWith('<describe your app here>'), isTrue);
      }
      final improveDefault = buildImprovePrompt(
        code: 'C',
        manifestJson: '{}',
        schemaVersion: 1,
      );
      expect(
        improveDefault.trim().endsWith('<describe the change you want here>'),
        isTrue,
      );
      final improveFilled = buildImprovePrompt(
        code: 'C',
        manifestJson: '{}',
        schemaVersion: 1,
        changeRequest: 'Add a search box',
      );
      expect(improveFilled.trim().endsWith('Add a search box'), isTrue);
      // Stage-2 single-slot contract: the user's message fills the
      // Improve slot; the full copy then ends with the console log and
      // carries exactly one user slot (no second competing slot).
      final fullDefault = buildConsolePromptFull(
        improvePrompt: buildImprovePrompt(
          code: 'C',
          manifestJson: '{}',
          schemaVersion: 1,
          changeRequest: 'It crashes on save',
        ),
        consoleLog: 'L',
      );
      expect(fullDefault.trim().endsWith('L'), isTrue);
      expect(fullDefault, contains('It crashes on save'));
      expect(
        RegExp('<describe the change you want here>').allMatches(fullDefault),
        isEmpty,
      );
      final lightFilled = buildConsolePromptLight(
        appName: 'A',
        version: '1',
        schemaVersion: 1,
        consoleLog: 'L',
        userMessage: 'It crashes on save',
      );
      expect(lightFilled.trim().endsWith('It crashes on save'), isTrue);
    });
    test('prompt names bridge contract', () {
      final p = variantNewHtml();
      expect(p, contains('monofile.db.query'));
      expect(p, contains('CHECK '));
      expect(p, contains('complete contiguous chain'));
      expect(p, contains('textContent'));
      expect(p, contains('first screen IS the app'));
    });
  });
  group('pyodide integrity (D85)', () {
    test('parseSha256Sums + bundled assets match their hashes', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final sums = parseSha256Sums(
        await rootBundle.loadString('assets/pyodide/SHA256SUMS.txt'),
      );
      expect(sums, hasLength(5));
      expect(sums['pyodide.asm.wasm']!.length, 64);
      for (final entry in sums.entries) {
        final data = await rootBundle.load('assets/pyodide/${entry.key}');
        expect(
          sha256.convert(data.buffer.asUint8List()).toString(),
          entry.value,
          reason: 'asset ${entry.key} must match SHA256SUMS.txt',
        );
      }
      final parsed = parseSha256Sums('AB12  x.bin\n\nzz yy\n');
      expect(parsed, isEmpty);
    });
  });

  group('sanitizeHtmlDocument (Stage 3 fix)', () {
    test('strips CHECK preamble before header', () {
      const dirty =
          'CHECK parses: PASS\n<!-- Monofile-Builder: 1 -->\n<!doctype html><html><body>x</body></html>\nthanks!';
      final clean = sanitizeHtmlDocument(dirty);
      expect(clean.startsWith('<!--'), isTrue);
      expect(clean, isNot(contains('thanks')));
    });
    test('clean document unchanged', () {
      const clean = '<!doctype html><html><body>x</body></html>\n';
      expect(sanitizeHtmlDocument(clean), clean);
    });
  });
}
