# Changelog

## [Unreleased]

## [1.0.3] - 2026-12-13

### Fixed
- Security hotfix (Stage 0 of the production-polish program): SQL
  comments can no longer hide filesystem functions from the bridge
  allowlist (`"readfile"/*x*/(...)` executed pre-fix; now rejected,
  verified on-device). One comment/quoting lexer now feeds the
  allowlist, migration check, CTE target scan and summary text;
  `pragma_*` table functions denied; hex-IP hosts rejected
- Host logs no longer leak SQL parameter values (sqflite exception
  text is scrubbed before logging), app-supplied log lines are
  newline-flattened, URLs are logged without query strings
- Bridge reads capped (10,000-row truncation), kv values capped at
  1 MB, SQL text capped at 1 MB: a runaway query can no longer OOM
  the host process
- Notification permission is now awaited properly (the OS answer is
  delivered to Dart; posting proceeds only when granted) with a
  proper notification icon and a once-created channel
- Share intake accepts content:// only (file:// intents can no
  longer stage Monofile-private files); temp staging removed
- App data excluded from Android Auto Backup / device transfer
  (dataExtractionRules + fullBackupContent); export-with-data is
  the only backup path, matching the offline promise
- Release builds without key.properties now fail closed unless the
  explicit CI verification opt-in is set (no silent debug-signed
  releases); host version is single-sourced (kHostVersion)

## [1.0.2] - 2026-12-13

### Fixed
- Python watchdog: first Pyodide load now gets a 30-second grace window
  before the 10-second no-progress stop applies (found by a JWT Tool
  device run: fresh loads take ~9.5s with the worker thread blocked in
  WASM compilation, racing the old 10s stop)

## [1.0.1] - 2026-12-13

### Fixed
- Builder screen now exposes the New HTML prompt (tile was missing; the
  prompt existed but was unreachable in v1.0.0)
- Security hardening: Python host fetch no longer follows redirects
  automatically (HTTPS + approved-host + public-IP revalidation per
  hop), quoted-identifier filesystem SQL functions denied, `WITH`
  writes denied, intake size caps enforced while reading
- Console sheet updates live while open; unified error classification;
  load progress and load/http error logging; fullscreen Reload action
- Manual signed-release checklist (`RELEASE.md`); CI pins JDK 17 + SDK
  components, enforces pubspec.lock, and renames CI artifacts to
  `monofile-ci-verify` (debug-signed verification builds only)

## 1.0.0 - 2026-12-13

First packaged candidate. Highlights:

- Library with search, tags, captured thumbnails, and last-opened sorting
- Sandboxed WebView runner (per-app origin, strict CSP, bridge token),
  immersive full-screen mode, error console with copy-for-AI actions
- Per-app private SQLite, parameterized bridge, kv store, notifications,
  picker/share export
- Safe upgrades: snapshot, dry-run migrations, plain-language summary,
  one-tap rollback of database + code
- Monofile Builder prompt kit (New HTML/Python/Hybrid, Improve) with
  idea slot; paste-anything intake that cleans AI preambles/fences
- Python via bundled Pyodide 314.0.8: CLI one-shot runs, UI helpers,
  transactions/executemany; hybrid HTML+Python via py.call/js.call relay
- Stage 4/5 audit + design fix round integrated (traversal hardening,
  atomic metadata, permission revocation UI, error badge)
- Python host fetch bridge: `monofile.net.post/sleep`, approved-host
  allowlist enforced host-side (D82); hybrid worker calls serialized
  (concurrent py.call race fix); runner reloads after host approval
- Bundled first-use sample: Isekai Indexer hybrid UI + CLI port in
  `assets/samples/`, offered from the empty library through the standard
  intake confirm (D83); mobile-native catalogue grid (6-9 posters per
  screen) in the sample UI
- Builder Convert variant: paste an existing HTML/Python/hybrid file to
  get a prompt that converts it to Monofile format (D84)
