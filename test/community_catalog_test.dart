import 'dart:convert';

import 'package:monofile/domain/community_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('community catalog parsing', () {
    test('apps listing: dirs only, slug-gated, sorted', () {
      final text = jsonEncode([
        {'name': 'focus-board', 'type': 'dir', 'path': 'apps/focus-board'},
        {'name': 'Bad_Name', 'type': 'dir', 'path': 'apps/Bad_Name'},
        {'name': 'readme.md', 'type': 'file', 'path': 'apps/readme.md'},
        {'name': 'zeta', 'type': 'dir', 'path': 'apps/zeta'},
        {'name': 'trap', 'type': 'dir', 'path': 'elsewhere/trap'},
        42,
      ]);
      final apps = parseCommunityApps(text)!;
      expect(apps.map((a) => a.slug).toList(), ['focus-board', 'zeta']);
    });

    test('apps listing: error object / bad json -> null', () {
      expect(parseCommunityApps('{"message":"Not Found"}'), isNull);
      expect(parseCommunityApps('nope'), isNull);
    });

    test('files listing: installable only, flat, sorted', () {
      final text = jsonEncode([
        {'name': 'app.html', 'type': 'file', 'size': 1234, 'sha': 'abc'},
        {'name': 'README.md', 'type': 'file', 'size': 10, 'sha': 'x'},
        {'name': 'sub/app.py', 'type': 'file', 'size': 10, 'sha': 'x'},
        {'name': 'cli.py', 'type': 'file', 'size': 33554433, 'sha': 'y'},
        {'name': 'dir.html', 'type': 'dir', 'size': 1, 'sha': 'z'},
      ]);
      final files = parseCommunityFiles(text)!;
      expect(files.map((f) => f.name).toList(), ['app.html', 'cli.py']);
      expect(files.first.oversized, isFalse);
      expect(files.last.oversized, isTrue);
      expect(files.first.size, 1234);
    });

    test('url builders are fixed-host and encoded', () {
      expect(communityAppsUrl(), startsWith('https://api.github.com/'));
      expect(
        communityFilesUrl('focus-board'),
        contains('focus-board?ref=$kCommunityCatalogRef'),
      );
      expect(
        communityRawUrl('focus-board', 'app.html'),
        startsWith('https://raw.githubusercontent.com/'),
      );
      expect(isStoreUri(Uri.parse(communityAppsUrl())), isTrue);
      expect(
        isStoreUri(Uri.parse(communityRawUrl('focus-board', 'app.html'))),
        isTrue,
      );
      expect(isStoreUri(Uri.parse('https://evil.example.com/x')), isFalse);
      expect(isStoreUri(Uri.parse('http://api.github.com/x')), isFalse);
      expect(
        isStoreUri(
          Uri.parse('https://api.github.com/repos/other/repo/contents/apps'),
        ),
        isFalse,
      );
    });

    test('git blob sha verification', () {
      // sha1("blob 6\0hello\n") == git's known hash for that content
      final ok = verifyGitBlobSha(
        'ce013625030ba8dba906f756967f9e9ca394464a',
        utf8.encode('hello\n'),
      );
      expect(ok, isTrue);
      expect(verifyGitBlobSha('0000', utf8.encode('hello\n')), isFalse);
      expect(verifyGitBlobSha('', utf8.encode('anything')), isTrue);
    });

    test('slug validation', () {
      expect(isValidCommunitySlug('focus-board'), isTrue);
      expect(isValidCommunitySlug('a'), isTrue);
      expect(isValidCommunitySlug('-lead'), isFalse);
      expect(isValidCommunitySlug('UPPER'), isFalse);
      expect(isValidCommunitySlug('a/b'), isFalse);
      expect(isValidCommunitySlug(''), isFalse);
    });
  });
}
