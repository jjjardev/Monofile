import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'app_meta.dart';

/// Community example-apps catalog parsing: pure functions
/// over GitHub Contents API shapes. The store is a fixed-repo,
/// payment-free listing of jjjardev/monofile-apps only: downloads
/// always hand off to the standard intake (nutrition label, confirm,
/// identity dialog); nothing here installs or approves anything.

const String kCommunityRepo = 'jjjardev/monofile-apps';
const String kCommunityApiBase =
    'https://api.github.com/repos/jjjardev/monofile-apps/contents/apps';

/// Catalog pin (rev7): fetch by this ref instead of the mutable
/// default branch. At release time, set it to the exact commit SHA
/// of jjjardev/monofile-apps that was reviewed for that release
/// (see RELEASE.md). Pinned for 1.6.0 to monofile-apps main at
/// 2026-12-13 (content unchanged since); bump per release.
const String kCommunityCatalogRef = '8ac4be8f93a8f2ec716617f7b85df2577bf94e79';
const String kCommunityRawBase =
    'https://raw.githubusercontent.com/jjjardev/monofile-apps/$kCommunityCatalogRef/apps';
const String kCommunityRepoUrl = 'https://github.com/jjjardev/monofile-apps';

bool isValidCommunitySlug(String s) =>
    RegExp(r'^[a-z0-9][a-z0-9-]*$').hasMatch(s);

String communityAppsUrl() =>
    '$kCommunityApiBase?ref=${Uri.encodeComponent(kCommunityCatalogRef)}';

String communityFilesUrl(String slug) =>
    '$kCommunityApiBase/${Uri.encodeComponent(slug)}?ref=${Uri.encodeComponent(kCommunityCatalogRef)}';

String communityRawUrl(String slug, String file) =>
    '$kCommunityRawBase/${Uri.encodeComponent(slug)}/${Uri.encodeComponent(file)}';

/// Fixed-host gate for every URL the store dials (defense in depth:
/// server-supplied URLs are never trusted without this check).
bool isStoreUri(Uri u) {
  if (u.scheme != 'https' || u.port != 443) return false;
  if (u.host == 'api.github.com') {
    const base = '/repos/jjjardev/monofile-apps/contents/apps';
    return u.path == base || u.path.startsWith('$base/');
  }
  if (u.host == 'raw.githubusercontent.com') {
    // Path shape: /<owner>/<repo>/<ref>/apps/<slug>/<file>. The ref
    // is one segment (branch name or commit SHA), never a redirect.
    final parts = u.path.split('/').where((s) => s.isNotEmpty).toList();
    return parts.length >= 5 &&
        parts[0] == 'jjjardev' &&
        parts[1] == 'monofile-apps' &&
        parts[3] == 'apps';
  }
  return false;
}

class CommunityApp {
  final String slug;
  const CommunityApp(this.slug);
}

class CommunityFile {
  final String name;
  final int size; // -1 when the listing omitted it
  final String sha;
  const CommunityFile({
    required this.name,
    required this.size,
    required this.sha,
  });

  bool get oversized => size > kMaxIntakeBytes;
}

/// Parses the apps directory listing. Returns null on an error
/// object / non-list / bad JSON (caller maps to plain-language copy).
List<CommunityApp>? parseCommunityApps(String jsonText) {
  final dynamic j;
  try {
    j = jsonDecode(jsonText);
  } catch (_) {
    return null;
  }
  if (j is! List) return null;
  final out = <CommunityApp>[];
  for (final e in j) {
    if (e is! Map) continue;
    final name = e['name']?.toString() ?? '';
    if (e['type']?.toString() != 'dir') continue;
    if (!isValidCommunitySlug(name)) continue;
    final path = e['path']?.toString();
    if (path != null && path != 'apps/$name') continue;
    out.add(CommunityApp(name));
  }
  out.sort((a, b) => a.slug.compareTo(b.slug));
  return out;
}

/// Parses one app's file listing: installable files only
/// (.html/.htm/.py, flat names). Null on error-object/bad JSON.
List<CommunityFile>? parseCommunityFiles(String jsonText) {
  final dynamic j;
  try {
    j = jsonDecode(jsonText);
  } catch (_) {
    return null;
  }
  if (j is! List) return null;
  final out = <CommunityFile>[];
  for (final e in j) {
    if (e is! Map) continue;
    if (e['type']?.toString() != 'file') continue;
    final name = e['name']?.toString() ?? '';
    if (name.isEmpty || name.contains('/')) continue;
    final lower = name.toLowerCase();
    if (!lower.endsWith('.html') &&
        !lower.endsWith('.htm') &&
        !lower.endsWith('.py')) {
      continue;
    }
    final sizeRaw = e['size'];
    out.add(
      CommunityFile(
        name: name,
        size: sizeRaw is num ? sizeRaw.toInt() : -1,
        sha: e['sha']?.toString() ?? '',
      ),
    );
  }
  out.sort((a, b) => a.name.compareTo(b.name));
  return out;
}

/// Git blob SHA-1 verification (blob header plus bytes hashing to
/// the listing sha): closes list-to-download TOCTOU on the mutable branch.
bool verifyGitBlobSha(String listingSha, List<int> bytes) {
  if (listingSha.isEmpty) return true; // listing omitted it: advisory
  final header = utf8.encode('blob ${bytes.length}\x00');
  final digest = sha1.convert([...header, ...bytes]).toString();
  return digest == listingSha.toLowerCase();
}
