import 'models.dart';

/// Strict Content-Security-Policy builders (D57), extracted as pure
/// functions from the runner State so the policy is unit-testable and
/// has exactly one implementation for both host-page variants.
///
/// Only syntactically valid hosts ever reach the policy (F10).

String buildHtmlCsp(List<String> approvedHosts) {
  final hosts = approvedHosts
      .map((h) => h.toLowerCase())
      .where(isValidHost)
      .toSet()
      .toList();
  final connect = hosts.isEmpty
      ? "'none'"
      : hosts.map((h) => 'https://$h wss://$h').join(' ');
  final imgs = hosts.map((h) => 'https://$h').join(' ');
  return "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; "
      "img-src data: blob: $imgs; font-src data:; media-src data: blob:; worker-src blob:; "
      "connect-src $connect; object-src 'none'; base-uri 'none'; form-action 'self'";
}

/// CSP for the host-generated Python page (trusted code, worker + wasm).
String buildPythonCsp(List<String> approvedHosts) {
  final hosts = approvedHosts
      .map((h) => h.toLowerCase())
      .where(isValidHost)
      .toSet()
      .toList();
  final connectExtra = hosts.isEmpty
      ? ''
      : ' ${hosts.map((h) => 'https://$h wss://$h').join(' ')}';
  final imgExtra = hosts.isEmpty
      ? ''
      : ' ${hosts.map((h) => 'https://$h').join(' ')}';
  return "default-src 'none'; script-src 'self' monofile: 'unsafe-inline' 'wasm-unsafe-eval' https://appassets.androidplatform.net; "
      "style-src 'unsafe-inline'; worker-src 'self' blob: monofile: https://appassets.androidplatform.net; connect-src 'self' monofile: https://appassets.androidplatform.net$connectExtra; "
      "img-src data: blob:$imgExtra; font-src data:; object-src 'none'; base-uri 'none'; form-action 'none'";
}
