# Changelog

## Unreleased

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
