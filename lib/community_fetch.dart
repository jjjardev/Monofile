import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'domain/app_meta.dart';
import 'domain/community_catalog.dart';
import 'domain/hosts.dart';

/// Bounded, fixed-host fetcher for the community catalog (lens 6).
/// Dart-only (no http package): pinned client, manual same-host
/// redirects, streamed counted reads, typed plain-language errors.

enum CommunityFetchKind {
  offline,
  timeout,
  httpStatus,
  tooLarge,
  badJson,
  badRedirect,
  integrity,
}

class CommunityFetchException implements Exception {
  final CommunityFetchKind kind;
  final int? status;
  const CommunityFetchException(this.kind, {this.status});
  @override
  String toString() => 'CommunityFetchException($kind, $status)';
}

class CommunityFetcher {
  CommunityFetcher({HttpClient Function()? clientFactory})
    : _clientFactory = clientFactory ?? pinnedHttpClient;

  final HttpClient Function() _clientFactory;

  Future<List<CommunityApp>> fetchApps() async {
    final text = await _getText(
      Uri.parse(communityAppsUrl()),
      maxBytes: 1024 * 1024,
      deadline: const Duration(seconds: 20),
    );
    final apps = parseCommunityApps(text);
    if (apps == null) {
      throw const CommunityFetchException(CommunityFetchKind.badJson);
    }
    return apps;
  }

  Future<List<CommunityFile>> fetchFiles(String slug) async {
    if (!isValidCommunitySlug(slug)) {
      throw const CommunityFetchException(CommunityFetchKind.badJson);
    }
    final text = await _getText(
      Uri.parse(communityFilesUrl(slug)),
      maxBytes: 1024 * 1024,
      deadline: const Duration(seconds: 20),
    );
    final files = parseCommunityFiles(text);
    if (files == null) {
      throw const CommunityFetchException(CommunityFetchKind.badJson);
    }
    return files;
  }

  /// Downloads one file (cap-enforced during the read), verifies the
  /// git blob SHA-1 against the listing when present, and returns
  /// the decoded text for the intake queue.
  Future<String> downloadText(String slug, CommunityFile file) async {
    if (!isValidCommunitySlug(slug) ||
        file.name.contains('/') ||
        file.name.contains('\\')) {
      throw const CommunityFetchException(CommunityFetchKind.badJson);
    }
    if (file.size > kMaxIntakeBytes) {
      throw const CommunityFetchException(CommunityFetchKind.tooLarge);
    }
    final bytes = await _getBytes(
      Uri.parse(communityRawUrl(slug, file.name)),
      maxBytes: kMaxIntakeBytes,
      deadline: const Duration(seconds: 90),
    );
    if (!verifyGitBlobSha(file.sha, bytes)) {
      throw const CommunityFetchException(CommunityFetchKind.integrity);
    }
    return utf8.decode(bytes, allowMalformed: true);
  }

  Future<String> _getText(
    Uri url, {
    required int maxBytes,
    required Duration deadline,
  }) async => utf8.decode(
    await _getBytes(url, maxBytes: maxBytes, deadline: deadline),
    allowMalformed: true,
  );

  Future<Uint8List> _getBytes(
    Uri url, {
    required int maxBytes,
    required Duration deadline,
  }) async {
    if (!isStoreUri(url)) {
      throw const CommunityFetchException(CommunityFetchKind.badRedirect);
    }
    final client = _clientFactory();
    final overall = Stopwatch()..start();
    try {
      var current = url;
      for (var hop = 0; hop <= 3; hop++) {
        final req = await client.openUrl('GET', current);
        req.followRedirects = false;
        req.headers.set('User-Agent', 'Monofile/$kHostVersion');
        req.headers.set('Accept', 'application/vnd.github+json');
        req.headers.set('X-GitHub-Api-Version', '2022-11-28');
        final remaining = deadline - overall.elapsed;
        if (remaining <= Duration.zero) {
          throw const CommunityFetchException(CommunityFetchKind.timeout);
        }
        final resp = await req.close().timeout(remaining);
        if (resp.statusCode >= 300 && resp.statusCode < 400) {
          final loc = resp.headers.value('location');
          await resp.drain<void>().catchError((_) {});
          if (loc == null || hop == 3) {
            throw const CommunityFetchException(CommunityFetchKind.badRedirect);
          }
          final next = current.resolve(loc);
          // Same-host only, fixed allowset, https:443 (CS-09).
          if (!isStoreUri(next) || next.host != current.host) {
            throw const CommunityFetchException(CommunityFetchKind.badRedirect);
          }
          current = next;
          continue;
        }
        if (resp.statusCode != 200) {
          throw CommunityFetchException(
            CommunityFetchKind.httpStatus,
            status: resp.statusCode,
          );
        }
        final contentType = resp.headers.value('content-type') ?? '';
        if (contentType.isNotEmpty &&
            !contentType.toLowerCase().startsWith('text/') &&
            !contentType.toLowerCase().startsWith('application/json')) {
          throw const CommunityFetchException(CommunityFetchKind.badJson);
        }
        final declaredLen = resp.contentLength;
        if (declaredLen > maxBytes) {
          throw const CommunityFetchException(CommunityFetchKind.tooLarge);
        }
        final out = BytesBuilder(copy: false);
        var total = 0;
        await for (final chunk in resp) {
          if (overall.elapsed > deadline) {
            throw const CommunityFetchException(CommunityFetchKind.timeout);
          }
          total += chunk.length;
          if (total > maxBytes) {
            throw const CommunityFetchException(CommunityFetchKind.tooLarge);
          }
          out.add(chunk);
        }
        return out.takeBytes();
      }
      throw const CommunityFetchException(CommunityFetchKind.badRedirect);
    } on CommunityFetchException {
      rethrow;
    } on TimeoutException {
      throw const CommunityFetchException(CommunityFetchKind.timeout);
    } on SocketException {
      throw const CommunityFetchException(CommunityFetchKind.offline);
    } finally {
      client.close(force: true);
    }
  }
}
