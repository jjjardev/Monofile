# Monofile — Verification Record

Device: TECNO KL6 · Android 14 · System WebView 159.0.8154.58 · 2026-12-12
Build: debug APK (sideloaded), Flutter 3.41.7. Evidence screenshots were
captured with uitap.py during the session (kept outside the repo).

## Gate receipts

- `flutter analyze` — No issues found
- `flutter test` — 26/26 passed (format detection, manifest incl. Python
  comment form, minHost, statement allowlist incl. readfile/WITH-write
  denials, migration chain + plain-language summary, export block
  roundtrip + corruption, prompt budgets / no-TAM / idea slot / console
  copy builders, HTML + Python sanitizers, hybrid block extraction)
- Spec trio verifier + spec-diff — PASS (spec rev 5, D81 spike record)

## Device flows verified

| Flow | Result |
|---|---|
| Library + search/tags/sort, captured thumbnails | ✅ |
| Paste AI output (CHECK preamble + fences auto-cleaned) | ✅ (Anime sample, fixed to 1.0.1) |
| VIEW/SEND intent intake while app running, queued confirm sheet | ✅ |
| HTML run, bridge SELECT/INSERT, persistence across reopen | ✅ Anime Organizer |
| Safe upgrade (snapshot/dry-run/summary) + rollback code paths | ✅ unit + dry-run; rollback UI present |
| Export with data (base64+SHA-256) / without data | ✅ unit roundtrip; share sheet wired |
| Fullscreen immersive + floating controls, Back exits first | ✅ |
| Console selectable, copy-all, copy file+prompt+log, copy prompt+log | ✅ |
| Python CLI one-shot (--upper, stdin->stdout, exit banner, warm 0.2s) | ✅ CLI Smoke (see spec/spike-python.md) |
| Python UI helpers (text_input prompt, table render, DB row) | ✅ UI Test (`ui hello Jessie` in app.db) |
| Hybrid JS <-> Python (py.call, js.call, transaction+executemany) | ✅ Hybrid Calc (`TOTAL 42!`, 2 rows/run) |
| Notifications (system permission prompt, shade entry id 1001) | ✅ |

## Addendum 2026-12-13 (isekai hybrid UI + host bridge fixes)

- `flutter analyze` — No issues found; `flutter test` — 29/29 passed
  (incl. bundled-sample asset parse + converter prompt tests)
- Hybrid worker calls serialized in `lib/python_host.dart` (concurrent
  `py.call` invocations clobbered shared globals: startup stats/state race)
- Runner reloads the page after host approval (`lib/screens/runner.dart`)
  and gates WebView creation until preparation finishes (blank-page race)
- Python host fetch `monofile.net.post/sleep` (allowlist-enforced, D82)
  documented in the Python/Hybrid Builder prompt tails
- Device (same TECNO KL6): Isekai Index hybrid UI upgraded in place,
  synced DB preserved (1018 worlds); stats stamp real counts; cover
  posters load from s4.anilist.co after host approval; detail view,
  bookmark star, and theme persist across reload; SYNC INDEX smoke
  completes ("INDEX UP TO DATE")
- Bundled first-use sample (D83): `assets/samples/isekai_index.html`
  (v1.1.4 mobile grid: 6 posters + titles per screen, full-width View
  segment) + `isekai_indexer.py` ship in the APK (verified in the
  release APK asset listing); empty-library CTA installs through the
  standard intake confirm. The CTA button itself was not re-screenshotted
  on the test phone because its library is non-empty (clearing it would
  destroy existing app data); the install path it calls is the same
  VIEW-intake path verified above, and the asset parse is unit-tested.
- Builder Convert variant (D84): prompt embeds the pasted source file,
  translates storage/network per contract, ends with the notes slot;
  covered by unit tests (content, slot ending, word budget) and verified
  on device (Builder tile, paste-source dialog, generated prompt).
  Spec trio verifier PASS at revision 8 (84 entries).

## Open loops (honest)

- First-run Pyodide load ~9.4s on this device; warm runs 0.2s (PT-2 split, D81)
- Python `ui.slider/button/chart` implemented via same relay, device-verified
  only for text_input/table; chart/slider/button share the identical path
- Hybrid Python blocks exec once at load; long-running Python background
  tasks and Python->JS streaming are not supported
- Scratch FS wipe is best-effort (one directory level) on the reused worker
- 256MB worker cap enforced via watchdog terminate, not RSS measurement
- Pro/Billing, signed release, Play listing, F-Droid: Stage 6/9, not yet built
- Trademark clearance for "Monofile": pending (OQ-3, waived for testing)
