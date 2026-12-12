# Changelog

## Unreleased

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
