// App content format detection + sanitizing (moved verbatim from
// models.dart in the Stage-8 coherence split; behavior unchanged).

enum AppFormat { html, python, hybrid }

AppFormat detectFormat(String content) {
  final lower = content.toLowerCase();
  final hasPythonBlock =
      lower.contains('type="text/python"') ||
      lower.contains("type='text/python'") ||
      lower.contains('type="text/py"');
  final hasHtml =
      lower.contains('<!doctype html') ||
      lower.contains('<html') ||
      lower.contains('<head') ||
      lower.contains('<body') ||
      lower.contains('<script') ||
      lower.contains('<div');
  if (hasHtml && hasPythonBlock) return AppFormat.hybrid;
  if (hasHtml) return AppFormat.html;
  return AppFormat.python;
}

/// Strips non-markup preamble (e.g. an AI's CHECK lines pasted before the
/// file) and trailing prose after the closing html tag, both of which would otherwise
/// be rendered as page text. A leading valid construct (comment header,
/// doctype, or html element) is preserved.
String sanitizeHtmlDocument(String content) {
  var out = content;
  var lower = out.toLowerCase();
  var firstMarkup = -1;
  for (final marker in ['<!--', '<!doctype', '<html']) {
    final i = lower.indexOf(marker);
    if (i >= 0 && (firstMarkup < 0 || i < firstMarkup)) firstMarkup = i;
  }
  if (firstMarkup > 0) {
    final before = out.substring(0, firstMarkup);
    if (!before.contains('<')) {
      out = out.substring(firstMarkup);
      lower = lower.substring(firstMarkup);
    }
  }
  final close = lower.lastIndexOf('</html>');
  if (close >= 0) {
    final end = close + '</html>'.length;
    if (end < out.length) out = '${out.substring(0, end)}\n';
  }
  return out;
}

/// Strips non-Python preamble lines (e.g. an AI's CHECK prose pasted
/// before the file) up to the first plausible Python line.
String sanitizePythonDocument(String content) {
  final lines = content.split('\n');
  // Find the first plausibly-code line. Anchors (imports/defs/shebang)
  // win; assignment/call/keyword lines at column 0 also count, so a
  // file that starts with statements is never silently truncated
  // (strip, don't discard real code).
  final anchor = RegExp(r'^(#|import\s|from\s+\S+\s+import\b|def\s|class\s|@)');
  final codeLike = RegExp(
    r'^(if|elif|else|for|while|return|print|with|try|except|finally|raise|pass|break|continue|global|lambda|yield|await|async)\b.*$',
  );
  var start = lines.length;
  int? pendingComment;
  for (var i = 0; i < lines.length; i++) {
    final raw = lines[i];
    final t = raw.trimLeft();
    if (t.isEmpty) continue;
    if (t.startsWith('#')) {
      pendingComment ??= i;
      continue;
    }
    final indent0 = !raw.startsWith(' ') && !raw.startsWith('\t');
    if (anchor.hasMatch(t) ||
        t.startsWith('"""') ||
        t.startsWith("'''") ||
        (indent0 &&
            (t.contains('=') || t.contains('(') || codeLike.hasMatch(t)))) {
      start = pendingComment ?? i;
      break;
    }
  }
  if (start == lines.length) start = 0;
  var body = lines.sublist(start);
  // Cut a trailing markdown fence (```) and anything after it.
  final fenceIdx = body.indexWhere((l) => l.trimLeft().startsWith('```'));
  if (fenceIdx >= 0) body = body.sublist(0, fenceIdx);
  // Strip trailing CHECK self-gate lines (bare or # comments): the
  // Builder requires them after the file, but pasted whole they are a
  // SyntaxError in Python (HTML gets the </html> strip for free).
  // P7-07/P8-13: match the library's "self-check notes removed" promise.
  final checkLine = RegExp(r'^\s*(#\s*)?CHECK\b');
  // Scan from the last non-blank line backwards over CHECK lines;
  // only when at least one is stripped do trailing blanks go too
  // (otherwise preserve the file's exact ending - R-05).
  var end = body.length;
  while (end > 0 && body[end - 1].trim().isEmpty) {
    end--;
  }
  var strippedCheck = false;
  while (end > 0 && checkLine.hasMatch(body[end - 1])) {
    end--;
    strippedCheck = true;
    while (end > 0 && body[end - 1].trim().isEmpty) {
      end--;
    }
  }
  if (strippedCheck) body = body.sublist(0, end);
  return body.join('\n');
}

final _pythonBlockRe = RegExp(
  r'''<script[^>]*type=["']text/python["'][^>]*>(.*?)</script>''',
  caseSensitive: false,
  dotAll: true,
);

/// Extracts Python blocks from a hybrid document and returns the HTML
/// with those script elements removed (D24).
({String html, List<String> blocks}) extractPythonBlocks(String html) {
  final blocks = <String>[];
  final stripped = html.replaceAllMapped(_pythonBlockRe, (m) {
    blocks.add(m.group(1) ?? '');
    return '';
  });
  return (html: stripped, blocks: blocks);
}
