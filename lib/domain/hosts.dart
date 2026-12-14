import 'dart:io';

// Network host validation + private-range table (D29/D57; moved
// verbatim from models.dart in the Stage-8 coherence split).

/// True for addresses a manifest-approved host must never resolve to
/// from the host-mediated network path: loopback-adjacent/reserved/
/// private/multicast/unspecified ranges in both families, including
/// IPv4-mapped IPv6 (`::ffff:127.0.0.1` - rawAddress is 16 bytes with
/// the v4 tail at [12..16], which a v4-only check misses entirely).
bool isPrivateAddress(InternetAddress a) {
  final b = a.rawAddress;
  if (b.length == 16) {
    var mapped = b[10] == 0xff && b[11] == 0xff;
    if (mapped) {
      for (var k = 0; k < 10; k++) {
        if (b[k] != 0) mapped = false;
      }
    }
    if (mapped) return _isPrivateV4(b.sublist(12));
    if (b.every((x) => x == 0)) return true; // :: unspecified
    if (b.sublist(0, 15).every((x) => x == 0) && b[15] == 1) {
      return true; // ::1 loopback
    }
    if (b[0] == 0xff) return true; // multicast ff00::/8
    if ((b[0] & 0xfe) == 0xfc) return true; // fc00::/7 unique-local
    if (b[0] == 0xfe && (b[1] & 0xc0) == 0x80) return true; // fe80::/10
    if (b[0] == 0x20 && b[1] == 0x01 && b[2] == 0x0d && b[3] == 0xb8) {
      return true; // 2001:db8::/32 documentation
    }
    return false;
  }
  if (b.length == 4) return _isPrivateV4(b);
  return false;
}

bool _isPrivateV4(List<int> b) {
  if (b[0] == 0) return true; // 0.0.0.0/8 (unspecified/network)
  if (b[0] == 10) return true;
  if (b[0] == 100 && (b[1] & 0xc0) == 0x40) return true; // 100.64/10 CGNAT
  if (b[0] == 127) return true;
  if (b[0] == 169 && b[1] == 254) return true;
  if (b[0] == 172 && (b[1] & 0xf0) == 16) return true;
  if (b[0] == 192 && b[1] == 168) return true;
  if (b[0] == 192 && b[1] == 0 && b[2] == 0) return true; // 192.0.0.0/24
  if (b[0] == 198 && (b[1] & 0xfe) == 18) return true; // 198.18/15
  if (b[0] >= 224) return true; // multicast + reserved
  return false;
}

/// The ONE host-approval predicate for every enforcement path (CSP,
/// request interception, host-mediated net.post): syntactically valid
/// AND present (case-insensitively) in the approved list. The three
/// former enforcers diverged - CSP re-filtered, the others trusted
/// raw persisted values (S8-09).
/// First public address in [addrs], or null when every resolved
/// address is loopback/link-local/private/reserved. Used to pin the
/// dialed IP to the validated lookup result (S8-04 TOCTOU): the
/// connection factory dials exactly this address while TLS SNI/cert
/// verification still uses the hostname.
InternetAddress? pickPublicAddress(List<InternetAddress> addrs) {
  for (final a in addrs) {
    if (!a.isLoopback && !a.isLinkLocal && !isPrivateAddress(a)) return a;
  }
  return null;
}

/// HttpClient whose connections are DNS-pinned (S8-04): resolves,
/// keeps only public addresses via [pickPublicAddress], dials the
/// validated IP, and presents the hostname for TLS SNI/cert via
/// SecureSocket.secure(host:). Proxies refused. Shared by the bridge
/// net.post path (runner) and the community-store fetcher so the
/// pinning exists in exactly one implementation.
HttpClient pinnedHttpClient() {
  final client = HttpClient();
  client.connectionTimeout = const Duration(seconds: 15);
  client.findProxy = (_) => 'DIRECT';
  client.connectionFactory = (url, proxyHost, proxyPort) async {
    if (proxyHost != null) {
      throw SocketException('proxy not permitted for pinned hosts');
    }
    if (url.scheme != 'https') {
      throw SocketException('pinned client is https-only');
    }
    final addrs = await InternetAddress.lookup(url.host);
    final chosen = pickPublicAddress(addrs);
    if (chosen == null) {
      throw SocketException('no public address for ${url.host}');
    }
    final plain = await Socket.connect(
      chosen,
      url.port,
      timeout: const Duration(seconds: 15),
    );
    final secure = await SecureSocket.secure(plain, host: url.host);
    return ConnectionTask.fromSocket(Future<SecureSocket>.value(secure), () {
      secure.destroy();
    });
  };
  return client;
}

bool hostAllowed(String host, List<String> approved) {
  final h = host.toLowerCase();
  if (!isValidHost(h)) return false;
  return approved.any((a) => a.toLowerCase() == h);
}

/// Validates a network host from a manifest before it reaches CSP/DNS (F10).
bool isValidHost(String host) {
  final h = host.toLowerCase();
  // Reject IP literals (loopback/LAN addresses have no business in a
  // manifest allowlist; approval UI shows them verbatim, misleadingly).
  if (RegExp(r'^[\d.]+$').hasMatch(h)) return false;
  // Reject hex/numeric label forms like 0x7f.0.0.1 that some resolvers
  // accept as IP literals even though they look like hostnames.
  if (h.split('.').every((l) => RegExp(r'^(0x[0-9a-f]+|\d+)$').hasMatch(l))) {
    return false;
  }
  return RegExp(
    r'^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$',
  ).hasMatch(h);
}
