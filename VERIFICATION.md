# Monofile: Verification Record

Device: TECNO KL6 · Android 14 · System WebView 159.0.8154.58 · 2026-12-12
Build: debug APK (sideloaded), Flutter 3.41.7. Evidence screenshots were
captured with uitap.py during the session (kept outside the repo).
*(Historical header: counts below were superseded by dated addenda.
Latest receipts: batch-2 round 2026-12-15 (see the batch-2 addendum at
the end of this file); `flutter analyze` No issues found, `flutter test`
107/107 at v1.5.0; spec rev 17 via D100 to D105, revision 18 polish via
D106, D96 pending. Polish-round receipts are appended, not rewritten.)*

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

- `flutter analyze` — No issues found; `flutter test` — 30/30 passed
  (incl. bundled-sample asset parse, converter prompt, Pyodide hash tests)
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
- Spec-gap closure (D85): Pyodide runtime SHA-256 verification wired in
  the runner (asset-hash unit test over all 5 bundled files), JS error
  line numbers via shim listeners, bridge log lines no longer include
  parameter values; `PLAY_POLICY_REVIEW.md` added (D61). PT-4 deviation
  recorded (AAB-bundled payload for closed testing, PAD deferred).
- Device tests on the gap-closure build (throwaway test-copy apps,
  deleted afterward): AC-11 minHost 9.9 blocked with plain-language
  dialog; AC-13 upgrade adding notifications re-asks on open;
  AC-4 FK-violating migration refused in dry-run ("nothing changed"),
  old version still runs; Python `ui.button/slider/chart` verified
  end-to-end (button=True, slider 42->66, chart bars, DB row read back,
  exit 0). Spec trio verifier PASS at revision 9 (85 entries).
- Still open (not code defects): AC-2 20-tester beta, Play closed
  testing + submission, PT-1 formal metering (PT-5 measured 358ms,
  see fix-all addendum), AC-8 device export receipt (unit roundtrip
  verified), Pro/Billing (staged post-traction),
  trademark clearance OQ-3 (gates production launch).

## Addendum 2026-12-13 (four-agent review fix-all, heading to 1.0.1)

- `flutter analyze` — No issues found; `flutter test` — 34/34 passed
  (incl. quoted-identifier SQL denies, WITH-write denies, IP-literal
  host rejection, sanitizer code-preservation cases)
- On-device SQL probe (throwaway app, deleted after): pre-fix,
  double-quoted `"readfile"(...)` passed the bridge allowlist and
  reached SQLite (failed only on missing function), and
  `WITH … UPDATE` was allowed; post-fix all probes rejected at the
  bridge ("Statement type not allowed")
- PT-2 fresh-session measurement: CLI Smoke fresh run — runtime ready
  in **9,550 ms** (17:44:58 asset serves → 17:45:07 ready), finished
  exit=0 in 10.1s with DB INSERT; warm reused-worker steady-state
  remains 0.2s per `spec/spike-python.md` (PT-2 first-use split, D86)
- PT-5 measurement: export-with-data snapshot of the Isekai database
  (16,527,360 bytes ≈ 15.8 MiB) in **358 ms** (logcat `monofile
  snapshot … ms=358`), under the 2s target
- AC-5 isolation evidence: throwaway Isekai test copy installed beside
  the original ran at 0 worlds while the original held 1,018
- Spec trio verifier PASS at rev 10 (D86: sandbox-mechanism
  equivalence, watchdog-enforced memory deviation, PT-2 method)

## Addendum 2026-12-13 (production-polish Stage 0 security hotfix, v1.0.3)

- `flutter analyze` — No issues found; `flutter test` — 42/42 passed
  (8 new Stage-0 groups: comment-hid denied words, forged WITH targets,
  pragma_* denial, legit comment reads, hex-IP hosts, capReadStatement,
  logSafeLine, comment-seeing migration summaries)
- Host probe (executed, Dart): pre-fix `statementAllowed` returned true
  for `SELECT "readfile"/*x*/('/etc/passwd')`, the `--` line-comment
  variant, `pragma_database_list`, and a comment-forged
  `WITH ... DELETE ... RETURNING`
- On-device probe (throwaway app, deleted after; uitap shot 84): plain
  readfile, comment bypass, line-comment bypass, pragma_database_list
  and WITH-delete all rejected ("Statement type not allowed through the
  bridge"); legit `SELECT 1` returned `[{"one":1}]`. First probe run
  caught a host regression (shim version interpolated as bare JS
  identifier broke window.monofile injection); fixed and re-verified
- In-place upgrade install preserved the full library (Isekai Indexer
  v1.1.4 hybrid loads, mypass generates; banner reads Monofile 1.0.3
  from single-sourced kHostVersion); shots 81-86 outside repo
- Spec rev 11 (D87-D89): Stage-0 hardening (no normative change), Pro
  one-time Play Billing confirmed for production (D88, per idea.md),
  Pyodide stays in AAB base for production (D89, D85 extended)

## Addendum 2026-12-13 (production-polish Stage 1: data safety + performance, v1.1.0)

- `flutter analyze` — No issues found; `flutter test` — 50/50 passed
  (45 unit incl. Stage-1 sentinel/ENOSPC/coercion + 5 new sqflite-FFI
  storage integration tests: snapshot verify, apply-on-copy FK refusal,
  embedded rejection/roundtrip, prune retention)
- Device (TECNO KL6, uitap shots 87-105 outside repo, audit log kept):
  crash-safe upgrade executed end-to-end on a throwaway probe —
  v1 seeded 1 row, v2 (schema 2, ADD COLUMN) applied via the new
  copy+swap+journal path, row preserved (`seed-row/none`); rollback
  then restored v1 code+data (`rows=1 names=seed-row`). Probe deleted
  after. Library intact across in-place install (banner 1.1.0)
- Python perf: CLI Smoke fresh run exit 0, runtime ready in 9,059 ms
  (shot 92; static per-process asset cache saves the ~0.5s re-hash vs
  the 9,550 ms pre-Stage-1 figure). WASM streaming A/B (shot 93):
  removing the ArrayBuffer polyfill fails on-device with "Incorrect
  response MIME type. Expected 'application/wasm'" despite the wasm
  being served with that mime type — polyfill retained as required on
  this WebView/plugin stack (PERF-02 closed won't-fix here)
- JWT Tool verify run via uitap flow (evidence flow-20261213-221059):
  signature VALID (HS256), exit 0 (shot 105)
- Honest residuals: AC-8 full device export-to-import receipt still
  open (FFI roundtrip covered; device receipt with a debug build is
  Stage 4); PT-1 formal metering still open (`monofile coldstart ms=`
  logcat instrumentation now emitted per HTML run for the Stage 4
  receipt); >32 MB exports need a future streaming decode (D91);
  thumbnail downscale and log throttling shipped without dedicated
  device receipts this stage (code-reviewed, covered by Stage 7
  passes later)

## Addendum 2026-12-13 (sample transfer to the depository, D92)

- Isekai Indexer transferred byte-identical (SHA-256 app.html
  `d062828c…`, app.py `7419cbc1…`, verified against the source files)
  to jjjardev/monofile-apps `apps/isekai-indexer/`, published as
  monofile-apps v1.1.0 (tag, release zip, catalogue row, paired-file
  README noting the shared id/schema v12)
- Monofile side: `assets/samples/` deleted, pubspec asset entry
  removed, `_installBundledSample` and the empty-state sample card
  removed (replaced by a depository pointer card with copy-link plus
  an Open a file button), D83 sample test group removed, README and
  spec §3.43 updated (rev 13, D92 supersedes D83). Empty-state CTA
  itself not device-screenshotted this change (phone library is
  non-empty; receipt deferred to the Stage-2 empty-state pass)

## Addendum 2026-12-14 (production-polish Stage 2: UX design system, v1.2.0)

- `flutter analyze` — No issues found; `flutter test` — 53/53 passed
  (new theme_test.dart: glossary labels, 48dp button heights, empty
  library first-run paths widget test, idea-filled prompt endings;
  slot-contract test updated to the single-slot console-full shape)
- Device (uitap flows + shots 106-112 outside repo, audit log kept):
  Builder opens New-first with container icons and new step copy;
  idea dialog typed flow produces a prompt ending
  "...YOUR APP IDEA ... A workshop checklist app with saved jobs"
  (flow-20261213-235441, 11/11 steps — after fixing a real defect the
  flow exposed: dialog actions overlapped the field with the keyboard
  up; content is now scrollable); nutrition sheet shows icon rows,
  human labels, one caveat, File details expander and "Install
  without permissions" (shot 110); delete-with-Undo restored the
  probe app from the snackbar (shot 111); console sheet is log-first
  with copy actions at the bottom (shot 112); Material You dynamic
  colour active on device (wallpaper blue theme)
- Honest incidents: during delete-undo cleanup the throwaway CLI
  Smoke fixture was deleted by mistake (wrong-row tap after sort
  reorder) and restored as a functionally equivalent fixture rebuilt
  from the spike record (same name/version/argv/stdin/DB-row
  behaviour); Perm Probe removed for good. Back-history walking is
  code-verified only (single-page fixtures have no history to walk);
  empty-state widget coverage is by widget test, not device shot
  (phone library non-empty by design)
- Build notes: dynamic_color pinned exactly 1.7.0 (1.9.0 build script
  fails under this Kotlin DSL/AGP pairing); API-31 SplashScreen
  styles reverted after resource-link failure (Theme.SplashScreen
  not found at compileSdk 36 under this AGP), splash now draws the
  centred launcher icon via launch backgrounds

## Open loops (honest)

- First-run Pyodide load ~9.4s on this device; warm runs 0.2s (PT-2 split, D81)
- Python `ui.button/slider/chart` device-verified 2026-12-13 (button tap,
  slider drag 42->66, chart bars, DB row read back); text_input/table earlier
- Hybrid Python blocks exec once at load; long-running Python background
  tasks and Python->JS streaming are not supported
- Scratch FS wipe is best-effort (one directory level) on the reused worker
- 256MB worker cap enforced via watchdog terminate, not RSS measurement
- Pro/Billing and Play listing: not yet built/submitted (signed release
  AAB/APK built and installed; closed testing is the next gate)
- Trademark clearance for "Monofile": pending (OQ-3, waived for testing)

---

## Stage-8 addendum — 10-lens swarm fix round (2026-12-14)

Read-only 10-agent TAM swarm (architecture, debloat, design, UX,
accessibility, runtime perf, data layer, sandbox/security, tests,
spec/gates) → findings implemented under Oracle automode instruction
(stop-only-for-guidance). Local commits (not pushed, not tagged):
1c552cd data-safety+sandbox blockers · cd6f280 characterization tests ·
0bfb15d models→lib/domain split · 8ba1869 CSP/atomic-code/synthetic
manifest · debloat (dead deps/scaffold/code) · 22e2992 design/UX/a11y ·
perf batch (off-isolate decode/hash, console notifier).

Gate receipts (main context, each batch):
- `flutter analyze` — No issues found (every batch)
- `flutter test` — 68/68 passed (53 pre-round + 15 new: LIMIT clamps,
  splitSqlStatements, summary warnings, declared-capability filter,
  private ranges incl ::ffff:v4, CSP builders, synthetic manifest,
  kHostVersion↔pubspec, migrated-copy contents, multi-statement +
  trigger migrations, journal reconcile keep-on-failure)
- Device receipts (signed release APK installed over the existing
  install, data preserved; uitap.py shots in the session evidence dir):
  - Library: per-app menu labels ("App options for X"), About surface,
    square FAB, persisted sort — all present in accessibility tree.
  - HTML (Focus Board): tap→prepared 47ms, webview-created 797ms,
    interactive (first rAF) 1432ms, onLoadStop 1491ms — single sample,
    PT-1 <2s met on this run/device (formal multi-run metering still
    owed per open loops).
  - Python (CLI Smoke, fresh process): py-asset loadhash stamps
    wasm 399ms / stdlib.zip 111ms (off-isolate SHA-256), run finished
    exit 0 in 9.5s with bridge DB row written — first-load path;
    steady-state remains the D86 reused-worker definition.
  - Hybrid (Isekai Indexer): Python search through relay loads index
    (24 entries, posters served from approved hosts); 1018-world DB
    intact. Regression found+fixed during this pass: Chromium sends
    Origin `monofile://` for worker module imports (gate widened,
    URL check still binds uuid), and parameterized `LIMIT ?` is now
    substituted with the clamped literal instead of rejected
    (both device-verified; unit tests added).
  - Intake: SEND-text intent → nutrition confirm sheet → "Install and
    run" opens the app directly; delete flow shows Undo (15s window)
    and purges after it (smoke app removed, library restored).

Known residuals carried forward (see README Open loops): AC-2 beta,
D96 Oracle decision, fresh-process PT-2 split (hash now off-isolate
+ stamped; WASM compile segment still un-split).

Prompt-swarm addendum (2026-12-14, later same day): 8-lens prompt
coherence audit (127 findings) implemented across prompt_kit.dart
(single-sourced net/limits/self-check rules, complete hybrid
example, exact runtime contracts), runtime sync fixes (typed schema
dump, hybrid ready/block-error handling, manifest mode/id/minHost,
intake notes) and Builder UX honesty (Convert cap/feedback, tile
truth-tuning). 74 tests green (new cross-variant contract tests).
Device re-verification (release arm64 over existing install):
- PT-1 formal: 5 cold-process runs, Focus Board tap-to-interactive
  702/654/516/500/474 ms (median 516, max 702 < 2000 gate);
  prepared ~20 ms each (compute-isolate deferral justified).
- S8-13 probe (Lockdown Probe fixture): JSIMPORT available but
  JSFETCH throws (stub), urllib fetch blocked (URLError),
  NETPOST https://example.com status 200, NETPOSTHTTP blocked.
- S8-12 probe (Frame Probe fixture): bridge handler IS exposed in
  own-origin srcdoc subframes (FRAMEHANDLER=function); token still
  gates every call and CSP default-src blocks remote framing.
- AC-8 loop: Focus Board export-with-data (snapshot 92 ms stamp) ->
  share sheet -> share back into Monofile -> Install as copy ->
  restored copy shows identical data (1 session, Doing 1).
  Two device-only bugs found+fixed in this pass: export busy dialog
  hung when sharing into Monofile itself, and ACTION_SEND preferring
  the caption EXTRA_TEXT over EXTRA_STREAM (stream now wins).
- DNS pinning (S8-04): HttpClient connectionFactory dials the
  validated public IP with TLS SNI/cert on the hostname
  (SecureSocket.secure host:); probe NETPOST re-verified 200.
- All em dashes removed from app source (lib/, android main, tests).
- Large-file prepare meter (PERF6-03 decision): 6 MB HTML fixture
  installed via picker - prepared 289 ms, interactive 730 ms total.
  Linear extrapolation puts a 32 MB file near the PT-1 boundary on
  prepare alone; the compute-isolate refactor stays deferred until
  a >16 MB fixture shows it matters (normal files prepare in ~20 ms).
- DNS pinning re-verified after implementation: Lockdown Probe
  NETPOST https://example.com still status 200 (validated-IP dial,
  TLS SNI on hostname) and http still blocked.

## Addendum 2026-12-15 (Stage-8 feature batch device acceptance, uitap, TECNO KL6)

Signed release arm64 build (build-number 4009 to match the installed
v1.3.1 signature/versionCode) installed with `adb install -r` over the
existing install; all pre-existing library data intact throughout
(Focus Board reopened with Doing 1 and its 60-minute session length).
Evidence screenshots 40-84 in the operator evidence dir; audit log
batch.log. Flows driven end-to-end on device:

- Launch/library: existing apps present, Settings gear replaces the
  former About icon, FAB menu gains "Browse example apps".
- Settings: Appearance System/Light/Dark applies live (Dark selected
  and screenshot-verified, then restored to System); Builder section
  rows (Design theme picker with the 16 presets + default, Custom
  prompts) open correctly; About text covers backups/history.
- Onboarding: "Show the welcome guide" replay runs all 5 pages
  (Welcome -> ... -> "Examples, updates, and backups") and exits via
  Done; first-launch gating does not block the existing library.
- Pyodide warmup (D104): fresh process (force-stop), Python app opened,
  Run tapped while preload still in flight -> queued init completed
  with no race/hang (tap-to-finished ~2.8 s incl. harness latency;
  page-reported run 0.6 s). Warmed idle run finished in 0.1 s. The
  five verified assets prefetch during prepare (~600 ms parallel
  load+hash stamps). Baseline fresh boot was 9,550 ms (D86).
  Note: the pre-existing "Untitled app" fixture itself contains a
  broken import (its manifest header lines execute as Python and
  SyntaxError) - pre-existing content, unrelated to these changes.
- App management: Duplicate (host-consent switches preselected from
  the source's approvals) created "Counter + Post (copy)" with
  snackbar + Open action; Rename persisted "Batch Test Copy"
  (manifestId note shown); App details showed identity rows (First
  imported from "Duplicated from Counter + Post", App ID, first-file
  hash) and async storage sizes (Database 20 KB, Thumbnail 30.2 KB,
  Version history 25.7 KB, Total 80.9 KB).
- Visual Git (D102): sandbox copy's history showed the duplicate
  genesis node; restore code+data appended a "Restored copy" node
  ("Copied from", parent preserved) without deleting newer nodes.
  Focus Board history bootstrapped at first launch of this build:
  legacy preupgrade snapshots became "Saved before an upgrade" nodes
  plus "Current version when history began" (Current v2.1.0, schema 5).
- Encrypted backup (D101): create dialog (forgotten-password warning,
  length hints "Good length.", eye toggles) -> encrypt -> share sheet
  showing Batch_Test_Copy-<ts>.monofile.bak -> share-to-self ->
  unlock dialog ("Unlock Batch Test Copy backup", created stamp;
  success snackbar on the library) -> wrong password rejected inline
  ("...didn't unlock this backup... Nothing was installed.") with
  retry -> correct password -> identity dialog (existing vs new file
  hashes identical) -> Install as copy -> nutrition label ("Includes
  saved data from the sender") -> restored app runs with its saved
  counter value (24) intact. Full roundtrip on device.
- Community store (D100): FAB "Browse example apps" loads the live
  jjjardev/monofile-apps catalog (ascii-art-paint, hash-tool,
  isekai-indexer, jwt-tool, mccabe, password-generator, pycodestyle);
  hash-tool expands to app.py 2.4 KB; Install downloads via the
  pinned fetcher (blob SHA verified) into the standard intake
  (identity dialog, nutrition label "No permissions requested / No
  network access (fully offline)") -> installed and ran exit 0 in
  0.2 s on the warmed runtime.
- Builder: home renders (How-to-use steps, New HTML/Python/hybrid
  tiles); New HTML setup dialog opens with idea field.
- Cleanup: all sandbox copies created by this round (Batch Test
  Copy, restored Counter copy, store Hash Tool copy) deleted via the
  staged-delete flow and verified absent after relaunch; every
  original app (Counter + Post, Hash Tool, Hash Chain, Focus Board)
  intact.

Findings (minor, not fixed in this round):
- Backup-password dialog: with the keyboard open on this device the
  Confirm field sits partly behind the action-button row (dialog
  content is not scrollable); still operable, but cramped. The
  Builder setup dialog has the same keyboard-overlap behavior for
  its lower rows. Suggest a scrollable dialog content fix.
- Builder tile copy still says first Python opening takes ~10 s;
  with D104 preload the load now happens in the background during
  setup, so the copy slightly understates the improvement.

## Addendum 2026-12-15 (batch-2 device acceptance, uitap, TECNO KL6)

Signed arm64 builds (build-numbers 4011-4013) installed with
`adb install -r` over the published v1.3.1/v1.4.0 installs; library
data intact throughout. Evidence shots 86-113 + batch2.log in the
operator evidence dir:

- Library grid: SearchBar toggle switches list<->grid (persisted);
  grid cards show real thumbnails, name, version/format, per-card
  menu. Settings "Library display" segmented control mirrors it.
- Pin-to-top: Focus Board pinned via its menu jumped to first with
  a "Pinned ·" subtitle cue in both views; unpinned after the test
  (user state restored).
- Menu discoverability: export entries carry outcome subtitles;
  "Duplicate in library" and "Copy app code" present; long-press
  opens the same menu anchored at the tile.
- Settings: Library display section works; "Send feedback" opens
  the share sheet (prefilled text only) and cancels cleanly.
- Builder guidebook: all 8 cards render under "Which builder should
  I pick?"; expanding "Improve this app" shows Avoid-when, Example,
  and a working Start button.
- QnA mode: New HTML setup dialog toggle ON (persisted pref) ->
  Create prompt -> preview contains the full QnA protocol
  (FEASIBILITY FIRST / Verdict / STOP / defaults) with the user's
  idea as the final slot (1364 words). Toggled back off after.
- Python CLI page (D105): "How to use this tool" panel (generic
  Monofile CLI rules for Hash Chain, which declares no manifest
  usage), argv quoting hint, Run --help button sets argv and runs
  (output begins with the `$ --help` run-header echo; exit 0 in
  0.3 s on the warmed runtime), Copy output copies the full buffer
  via the new py.copyText bridge ("Output copied to clipboard.").
- Runner Improve: "Improve Focus Board" AppBar action opens the
  Improve dialog over the running app; Cancel leaves the runner
  untouched.
- App details export group: Duplicate / Code only / With data /
  Encrypted backup buttons dispatch the existing flows (With data
  verified to the share sheet, cancelled).
- Bug found and fixed in this round (device-caught): the first
  batch-2 build shipped a CLI page whose inserted JS referenced
  #usage/#helpbtn/#copyout elements the HTML never emitted (silent
  anchor miss), and its help strings carried single-backslash \n
  escapes that became literal newlines in the served JS
  (SyntaxError, page stuck at "Loading tool..."). Fixed in
  60cc40b with a regression test pinning the element ids and the
  two-char escapes; re-verified on device (this addendum).
- Cleanup: pin removed, grid restored to list, QnA restored off,
  no sandbox apps created this round beyond the pre-existing ones.

## Addendum 2026-12-15 (batch-2 deep test with inserted real apps)

Authored a contract-conforming Python CLI app (Batch Counter,
com.batchtest.counter: manifest "usage" field, --help-first argv
handling, DB counter) and installed it on device through the real
picker intake, then exercised the new surfaces end-to-end
(signed arm64 builds 4011-4014, `adb install -r` over v1.4.0;
evidence shots 86-160 + batch2.log):

- Manifest usage renders in the CLI page's "How to use this tool"
  panel, auto-opened, ahead of the generic rules (apps without a
  usage field see the generic Monofile CLI rules text).
- Run --help sets argv, echoes `$ --help` as the output header,
  prints the tool's usage, exit 0 - and does NOT increment the
  counter (side-effect-free help, verified by the next count).
- Increment runs persist in the bridge DB across runs (count=1,
  count=2, ...), `--show` prints without incrementing, bad args
  print "Error: ..." + usage hint to stderr with exit code 2.
- Copy output copies the full buffered output (toast confirmed).
- Upgrade v1.0.0 -> v1.1.0 via picker + identity dialog preserves
  the DB (count2=6, new output format immediately live).
- Visual Git on the real upgrade chain: timeline shows Current
  v1.1.0, "Upgraded to v1.1.0" (After: First installed), and the
  "First version / First installed" v1.0.0 node. Restore code-only
  to First installed appended a "Restored copy" node (Copied from
  First installed); the restored v1 code then printed count=7 -
  code rolled back, saved data untouched.
- Encrypted backup roundtrip on the inserted app: password dialog
  (scrollable under keyboard, disambiguated eye-toggle tooltips)
  -> share-to-self -> unlock -> Install as copy -> restored copy
  ran and printed count=8 (7 carried across the backup).
- Long-press app menu: first implementation (manual rect math)
  silently failed on device; replaced with per-tile
  PopupMenuButton GlobalKeys (showButtonMenu) - menu now opens
  anchored at the tile in list and grid. Found+fixed in fe71d23.
- Grid persistence: grid survives force-stop relaunch; restored
  to list afterwards. Pin/unpin verified both ways.
- Runner Improve deep path: typed a real change request
  ("Add a --reset option...") in the dialog over the running app;
  the created prompt embeds the real file + schema and ends with
  the WHAT TO CHANGE slot carrying the typed request.
- Details-sheet export group dispatches all flows (verified
  With-data to the share sheet, cancelled).
- Cleanup: both Batch Counter apps deleted (staged-delete purge
  waited out, absence re-verified after cold relaunch), device
  test files removed; Focus Board (Doing 1, 60 min) and all other
  original apps verified intact at the end.

## Addendum 2026-12-15 (D106 polish round, no device run)

Ten-lens read-only swarm (POLISH.md rules from GOV.UK plain English,
PlainLanguage.gov, and em-dash usage research via FlareSolverr), then
build-first implementation, no APK this round per Oracle instruction.

- lib/ carries zero U+2014 em dashes and zero curly double quotes
  (pinned by test/polish_guard_test.dart, incl. backup-rules guard).
- Builder prompt cuts per lens 2: guidebook em dashes removed, filler
  and duplicate instructions cut, theme vibe clauses reduced to their
  concrete prohibitions; word budgets re-verified by tests (New
  variants, QnA 1750 incl. Improve and Converter pins added).
- UI copy: negative contractions expanded on safety text, minimizers
  and jargon removed ("intake cap" to "32 MB limit", "Node:" to
  "Saved version ID:"), inconsistent action names aligned, README
  overclaims corrected (first-try, always rollback, never lose data,
  completely offline).
- Accessibility (lens 9): dialog inset caps completed (paste, design
  theme, idea ask, custom prompt, rename, permissions, duplicate,
  tags, console copy dialog, app/theme pickers), autofocus and input
  actions, heading semantics, per-item button labels in history and
  community lists, 48dp segmented buttons, text-scale-safe grid,
  chip strip, and Wrap rows.
- Play technical (lens 7): backup rules corrected. App data lives in
  the root domain (app_flutter/monofile/), so data_extraction_rules
  now excludes domain root path "." for cloud backup and device
  transfer, and the manifest sets allowBackup=false. Previous file
  domain exclusion (files/monofile/) was a no-op for the real path.
  SDK pins (36/36/26), 3 permissions, fail-closed signing: unchanged,
  clean. 16 KB page-size alignment of shipped .so files still needs
  an AAB check before submission (no build this round).
- New artifacts: PRIVACY.md (draft, placeholders for date and contact
  email; Data safety answers inventoried from code), STORE_LISTING.md
  (title/short/full drafts at 29/79/2243 chars, category, rating
  answers, screenshot shot list), TRADEMARK_RESEARCH.md (no US federal
  MONOFILE registration found in the Justia index; live commercial
  collision at monofile.ai; production name gate stands per OQ-3).
- Spec: live em dashes removed from spec.md (now zero), section 6
  index completed D100 to D106, D106 appended (new entries carry no
  em dash in entry text; structural source suffix kept for the
  verifier). Decisions D1 to D105 byte-identical. Verifier: 2.2/2.3
  PASS, sole FAIL is the pre-existing documented 2.1 baseline (D98).
- Gates at commit: flutter analyze No issues found; flutter test
  110/110 passed (107 baseline, 2 pins synced, QnA/CLI/guide pins
  added, 3 new guard tests). Device verification NOT run this round
  (no APK per Oracle instruction); dialog and semantics changes need
  a uitap pass before release.

## Addendum 2026-12-15 (Wave A device test, VC 4016 and 4017)

Signed arm64 test builds on TECNO KL6 (fingerprint unchanged
429af197...747473), installed with adb install -r over VC 4015,
data intact. Screenshots 163 to 180 and wave-a.log in
/tmp/opencode/monofile-evidence/.

- Rev7 trust rows: badapp.html (undeclared tracker host, built SQL)
  picked through the batchtest folder trick. VC 4016 showed only
  the host row: device-found false negative in the SQL matcher
  (quote-inside-quote concatenation). Fixed to segment-based
  matching with a regression test; VC 4017 confirm sheet shows
  both rows (shots 165, 166). No code ran: cancelled at confirm.
- Rev2 move receive: host-generated .monofilelib fixture (1 app,
  password testmove123) pushed to the batchtest folder. Settings
  Receive flow: plan sheet showed New app plus Asks for:
  notifications (shot 167), confirm moved it, snackbar Moved 1 app
  (shot 171). App opened and rendered its moved database row
  moved-row-42 (shots 175, 176). Earlier receive attempts in this
  session had ambiguous capture (snackbar missed, tile below the
  grid fold); final verified state was exactly one Move Test app,
  no duplicates.
- Rev5 notifications: Move Test Notify button posted a heads-up
  notification (shot 176). dumpsys notification shows channel
  monofile_app_-501969852 named Move Test, notification id equal
  to uuid hashCode -501969852, title MoveTest, text hello from
  wave test. OS permission was already granted on this device.
- Rev5 shortcuts: Add to home screen from the app menu raised the
  launcher Add to Desktop prompt for Move Test (shot 177).
  Shortcut placed on home screen (shot 178); tapping it opened
  Move Test directly in the runner with data (shot 179).
- Cleanup: Move Test deleted through the staged-delete flow,
  purge waited out, cold relaunch search returns zero matches
  (shot 180). batchtest folder emptied on device. Temporary host
  fixture tests deleted, never committed.
- Gates: flutter analyze clean; flutter test green (121 before
  the segment fix, trust corpus now 9 tests). Debug/release
  builds used VC 4016 and 4017 (4016 burned on the false-negative
  build). Next test build starts at 4018.
- Open loop (Oracle noted): README and docs screenshots are
  stale relative to current UI; recapture deferred to a later
  pass. Not yet device-verified: WorkManager host tasks and
  widgets (not built), opt-in trial run (deferred slice),
  create-move share-sheet completion (receive side verified;
  create verified on host plus bundle format identical).

## Addendum 2026-12-15 (Wave B test, VC 4018)

Signed arm64 VC 4018 on TECNO KL6 (4017 before it; next test build
4019). Screenshots 183 to 187, wave-a.log.

- Rev9 templates: Builder shows Start from a template with six
  cards (shot 183). Job checklist wizard answered all three
  questions with large buttons (shot 184); Listen button tapped
  with no crash (audio output not verifiable in this harness).
  Start with this template opened New HTML app with the composed
  idea prefilled, choices visible in the field (shot 185).
  Cancelled without creating a prompt.
- Rev1 agent prototype: dialog renders provider preset, model
  prefilled gpt-4o-mini, memory-only key warning (shot 186).
  Bogus key submitted live: real HTTPS call to api.openai.com
  returned HTTP 401 Incorrect API key (provider masked the key),
  surfaced as the plain Could not reach the provider dialog
  (shot 187). No app installed. A live success run still needs a
  real key typed on the device by the Oracle; never in chat.
- README screenshots recaptured on this build before Wave B
  (shots 181, 182) and committed at 540x1230; the stale-screenshot
  open loop from the Wave A addendum is closed.
- Gates: flutter analyze clean; flutter test 127/127 (agent
  service fake-transport corpus included). Temporary host fixture
  tests for the earlier move receive were deleted uncommitted.

## Addendum 2026-12-15 (rev9 removal, VC 4019)

Per Oracle direction (scope creep), the template-first creation
feature and spoken wizard added earlier the same day are removed:
template presets and cards, forced-choice wizard, Listen buttons,
Dart speech helper, Kotlin TextToSpeech engine, and the _newApp
idea prefill parameter. Recorded as D109. Signed arm64 VC 4019
installed over 4018 (next test build 4020). Builder screen dump
shows zero template or speech labels; the D108 agent prototype
card remains (shot 188). Analyzer clean, flutter test 127/127.
The Wave B addendum above stands as the receipt for VC 4018;
D109 supersedes that scope.

## Addendum 2026-12-15 (DeepSeek preset, VC 4020)

Researched current DeepSeek API docs via FlareSolverr: OpenAI
compatible format at https://api.deepseek.com/chat/completions,
current models deepseek-flash (V4.1-Flash-1214) and
deepseek-v4-pro, thinking mode on by default with a disabled
toggle, pricing per 1M tokens (flash input cache-miss 0.15 to 0.30
USD, output 0.6 to 1.2 USD). Agent presets now live in
agent_service.dart; DeepSeek preset defaults deepseek-flash and
sends thinking disabled so replies are the file only. Signed
arm64 VC 4020 (next test build 4021).

Device: prototype dialog Provider DeepSeek selected, model auto
filled deepseek-flash, thinking-off note shown (shot 189).
Bogus key submitted live: api.deepseek.com returned HTTP 401
Authentication Fails with our key masked (shot 190). No app
installed. A live success run still needs a real DeepSeek key
typed on the device by the Oracle. Gates: analyze clean,
flutter test 129/129 incl. preset and extraBody threading tests.

## Addendum 2026-12-15 (configurable API config + Keystore, VC 4021)

First 4021 build attempt was lost to a host OOM (server restart);
rebuilt alone with the Gradle heap cap, daemons stopped after.
Signed arm64 VC 4021 on TECNO KL6, fingerprint unchanged.

- Config dialog: opens on DeepSeek preset, model deepseek-flash,
  thinking switch on with high effort, max tokens 8192, timeout
  180 seconds (default), DeepSeek model helper text (shot 193).
- Payload preview: bogus key plus idea submitted, preview sheet
  showed destination https://api.deepseek.com, model, Attempt 1
  of 3, hidden Bearer header, extra settings thinking and
  reasoning_effort, exact message counts (shot 194). Send reached
  api.deepseek.com and returned the catalog HTTP 401 message with
  no provider body echo (shot 195).
- Key persistence: reopening the dialog showed the saved key as
  masked dots (shot 196). Forget saved key cleared the field and
  it stayed empty after reopen, proving the Keystore delete
  (shot 197). Earlier real-key success (Bacolod Daily Weather,
  thinking disabled build) stands from the VC 4020 addendum;
  thinking-on quality is unmeasured until a real-key run on this
  build, which needs the Oracle's key typed on device again
  (4020 keys were memory-only and are gone).
- Gates: flutter analyze clean; flutter test 135/135 at commit.
  Next test build starts at 4022.

## Addendum 2026-12-15 (live DeepSeek thinking-on run + general smoke, VC 4022)

Oracle entered a real DeepSeek key on device (saved by the new
Keystore Remember path; loaded masked on dialog open, shot 198).
Signed arm64 VC 4022 (next test build 4023).

- First live attempt on VC 4021 (thinking on, 9999 max tokens)
  returned an empty answer after about a minute: reasoning
  consumed the output budget. Device-caught defect, fixed in
  a9a3d88: length finishes stop with raise-max-tokens guidance,
  empty replies continue as repair rounds, dialog warns when
  thinking is on below 16384 max tokens. Regression tests added.
- Retry on VC 4022 with max tokens raised to 16384 for this run:
  preview showed thinking and reasoning_effort extra settings
  (shot 202), generation passed host checks in 1 attempt
  (shot 203), installed deny-all as Habits v1.0.0 (shot 204).
- Generated-app defect found by exercise: adding a habit cleared
  the input but no row appeared, including after page reload;
  console clean with no bridge errors (shots 205 to 209). The
  host pipeline (generate, verify, install, run) worked; the
  model's Add logic does not persist visibly. This is the class
  of first-try failure AC-2 measures; recorded honestly, not a
  host bridge failure.
- General smoke: Counter + Post opens with saved count 24 and
  remote post content intact (shot 210); Settings opens and
  backs out cleanly; library, search, and navigation normal.
- Gates: flutter analyze clean; flutter test 137/137 at fix
  commit. Bacolod Daily Weather (earlier thinking-off run) and
  Habits (thinking-on run) both remain in the library as
  evidence; neither was deleted by this test.

## Addendum 2026-12-15 (New + Convert agent routes, VC 4024)

Signed arm64 VC 4024 on TECNO KL6 (next test build 4025).

- New HTML dialog opens on the copy route with the route selector
  visible (shot 211; earlier VC 4023 autofocus hid it, fixed by
  removing autofocus). Switching to Create with AI here swaps the
  destination text and primary label and hides QnA plus Write it
  in the AI instead (shot 213).
- Convert dialog: python one-line source typed in, agent route
  selected, QnA disabled with the new subtitle (shot 215).
  Proceeding showed the HTML-only gate dialog with
  Use copy-prompt Convert; tapping it flipped the primary back
  to Create prompt (shot 215 retry).
- Gates at commits: flutter analyze clean; flutter test 141/141
  before the Convert slice, guard subtitle fix after. Live
  agent success on this build not re-run (prior thinking-on
  success on VC 4022 stands; Convert success paths are covered
  by service tests, device gate behavior verified here).

## Addendum 2026-12-15 (Improve + Console Fix agent routes, VC 4026)

Signed arm64 VC 4026 on TECNO KL6 (4025 first; 4026 adds the
autofocus fix below). Shots 216 to 247 in
/tmp/opencode/monofile-evidence/ (wave-a.log). Assessment only
per Oracle instruction: no new fixes beyond the autofocus item
this round.

- DEFECT found on VC 4025 and fixed in VC 4026: the Improve
  dialog autofocused its change field, scrolling the route
  selector out of view on open (shot 218). Same defect class
  as the earlier _newApp fix. Autofocus removed; polish guard
  test pins zero autofocus before the Change label inside
  showImproveFlow. On VC 4026 the selector is visible on open
  with Copy prompt default (shot 220). flutter test 148/148.
- Improve agent route, live end to end: switching to
  Improve with AI here hides QnA, design picker, and sample
  rows, and disables the primary until text is entered
  (shot 221). Change request asked to fix the Habits Add
  flow (shot 222). Agent dialog carried DeepSeek,
  deepseek-flash, thinking on at high effort, 16384 max
  tokens, 600s timeout, and the Keystore key masked
  (shot 223). Payload preview: api.deepseek.com, Attempt 1
  of 3, Bearer REDACTED, thinking plus reasoning_effort,
  10563 characters (shot 224). Checks passed in 1 attempt;
  notes describe bridge write plus re-render, no schema
  change (shot 225). Below the notes fold: What will change
  with the data-preservation and deny-all lines, plus the
  scoped-checks text (shot 226).
- Update applied: library card shows Habits v1.0.1
  (shot 231). On the updated code the Add flow now persists:
  Meditate added (shot 233) and still listed after page
  reload (shot 234). Earlier same-session empty result
  (shot 230) was the runner still holding pre-update code
  in memory before its reload settled; from-library reopen
  confirmed the fix. The original generated-app defect is
  closed by the agent-improved file, with data preserved.
- DEFECT found, not fixed this round (assessment scope):
  after a successful Update through the Improve install
  override, the result dialog stays open with Update app
  still tappable (shot 227); the user must tap Cancel.
  A second tap would re-apply the same upgrade. Console
  Fix is unaffected because its override pops to the
  library itself. Proposed fix: after override success in
  showAgentResultDialog, pop to root when the dialog
  context is still mounted (Console context is unmounted
  by then, so it stays safe), plus a widget test.
- Console Fix presence: HTML app (Habits) console sheet
  shows Fix with AI here below the copy buttons (shot 235).
  Its dialog states file plus prompt plus full log go to
  the provider and checks run before update (shot 236).
  Cancel dismisses and leaves the app running with data
  intact (shot 238). Python app (Hash Chain) console sheet
  has no Fix button; copy buttons unchanged (shot 239,
  button count 0 in dump).
- Extracted shell regressions checked on VC 4026: New HTML
  dialog route selector opens, agent switch works, cancel
  clean (shots 241, 242). Convert dialog opens source-first
  with Create prompt disabled until source exists, as on
  VC 4024 (shots 243 to 245); live Convert success still
  rests on the VC 4024 device checks plus service tests.
- Smoke: Counter + Post opens with saved count 24 and post
  content intact (shot 247). Library and navigation normal.
- Not run this round: live Console Fix generation to
  update (cancel path only on device; prompt assembly and
  apply covered by unit tests plus the live Improve run
  through the same shell); Improve from the Builder list
  entry (same dialog function; runner entry tested live);
  Python and Hybrid agent execution (gated by design).

## Addendum 2026-12-16 (1.6.1 fix slice, VC 4028)

Signed arm64 VC 4028 on TECNO KL6. Shots 248 to 258 in
/tmp/opencode/monofile-evidence/ (wave-a.log). Fixes the three
items recorded after the 1.6.0 assessment:

- Result dialog dismissal: showAgentResultDialog now pops to
  the library root after every successful apply when its
  context is still mounted. Widget tests pin both shapes
  (Improve-style override pops here; Console-style override
  that pre-popped stays safe). flutter test 150/150.
- Live re-verification: agent Improve on Bacolod Daily
  Weather (heading larger, nothing else) passed checks,
  viewable preview at 29138 characters (shot 255), and
  tapping Update app popped straight to the library with
  the card at v1.0.1 and no dialog remaining (shots 256,
  257). The dialog-stays-open defect from shots 227 is gone.
- Agent dialog primary labels: Create app (New/Convert,
  unchanged), Improve app in the Improve flow (shot 254),
  Create fix in the Console Fix flow (shot 258). Cancel from
  the Console Fix agent dialog leaves Habits running with
  its data intact.
- docs/screenshots/builder.png recaptured from the current
  Builder screen (guidebook cards, no prototype card;
  shot 251), resized to the established 540x1230.
- Catalog pin unchanged (8ac4be8); pinned browse already
  verified on the 1.6.0 release build (shot 250).
