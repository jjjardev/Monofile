# Python spike record (AC-12 / D77) — 2026-12-12

Device: TECNO KL6 · Android 14 (SDK 34) · System WebView 159.0.8154.58
Runtime: Pyodide 314.0.8 minimal core, bundled hash-pinned in assets/pyodide/ (SHA256SUMS.txt), MPL-2.0.
Relay: worker -> page shim -> MonofileBridge (token), sync facade via pyodide.ffi.run_sync over async protocol (D55 fallback = async-only, not needed).

## Results
- First run (cold load): 9.2-9.5s total incl. worker boot + Pyodide load + exec. Reported separately per PT-2 split.
- Warm steady-state run (same worker/session): 0.2s. Under the 5s gate.
- AC-14 CLI smoke: PASS. argv `--upper`, stdin `hello mundo` -> stdout `HELLO MUNDO`, plus `wrote 1 row`; exit 0 banner; output pane + save-as-file present.
- DB proof: app.db pulled via run-as; `log` table has 3 rows (`ran: tool.py,--upper`) from 3 successful runs.
- Watchdog: 10s no-progress terminate works (observed during bring-up failures).

## Bring-up defects fixed en route
1. Shim did not expose `_rawCall` (page stuck on "Loading tool...").
2. CSP worker-src needed `monofile:` scheme-source, then asset host for Pyodide's nested worker.
3. Fetch API rejects custom scheme -> payload served from https://appassets.androidplatform.net/... via interception (never leaves device).
4. instantiateStreaming MIME rejection -> ArrayBuffer-backed wrapper.
5. JsProxy args uncloneable in postMessage -> py.toJs deep-convert in relay.

## Open loops
- Hybrid (HTML+Python) runtime not implemented; placeholder pane remains.
- Python UI helpers beyond db/kv/notify/transaction not yet exercised (CLI contract is the proven path).
- Scratch FS is per-run wiped best-effort (one level deep) on the reused worker.
- 256MB worker memory cap is watchdog-enforced indirectly (terminate), not RSS-measured.
- First-load 9.4s exceeds 5s if interpreted as cold-start gate; spec PT-2 split (first-use reported separately, steady-state gated) is the basis for D81.
