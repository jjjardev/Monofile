# Changelog

## [Unreleased]

## [1.6.1] - 2026-12-16

Patch release for the 1.6.0 agent flow defects found on device
the same week.

### Fixed
- Agent result dialog now closes to the library after a
  successful Improve update (it previously stayed open with
  Update still tappable, risking a second apply).
- Agent dialog primary reads Improve app / Create fix in the
  Improve and Console Fix flows instead of Create app.
- README Builder screenshot recaptured (showed the removed
  prototype card).

## [1.6.0] - 2026-12-15

Bring-your-own-key agent routes, encrypted library move bundle,
home-screen presence, trust scan rows, and the D106 polish round.
Copy-paste remains the default route in every dialog. Not yet on
Google Play: name clearance (OQ-3), Play closed testing, and the
one-time Pro billing (D88) remain launch gates; the production
name is decided (EntireFile, D107) with the rename itself
deferred to launch.

### Added
- Agent routes (D108, D110/D111/D112): New, Convert, Improve, and
  Console Fix dialogs offer Create/Improve/Fix with AI here beside
  the copy-prompt default. OpenAI-compatible transport with
  configurable base URL, model, thinking mode and effort, token
  budget, and timeout (DeepSeek preset: deepseek-flash, thinking
  on/high by default). Payload preview before every send,
  Keystore-encrypted saved keys (Remember opt-out, Forget),
  host verification with up to 2 repair rounds, snapshot-copy
  dry-runs for updates, row and settings preservation compares,
  and deny-all permission starts on agent installs and updates.
  Console Fix sends the full console log (frozen at confirm;
  HTML apps only) and closes the runner before applying.
- Move bundle (rev2): encrypted whole-library `.monofilelib`
  export and import (streaming AES-GCM, password-protected) with
  a plan sheet (new / replace / fork); imported permissions
  arrive as proposals to confirm.
- Presence (rev5): pinned home-screen shortcuts routed by intent
  (cold and warm), per-app notification channels, and an
  Add to home screen library action.
- Trust scan (rev7): install and upgrade confirms show declared
  versus found hosts, remote scripts, built SQL, undeclared
  notifications, and destructive migrations. Community catalog
  fetches are pinned to a reviewed commit
  (8ac4be8f93a8f2ec716617f7b85df2577bf94e79).
- Polish round (D106): plain-language pass over app strings,
  Builder prompts, and public docs (POLISH.md rules); dialog
  inset caps and accessibility labels completed; PRIVACY.md and
  STORE_LISTING.md drafts; TRADEMARK_RESEARCH.md and
  NAME_RESEARCH.md (production name EntireFile picked, rename
  deferred to launch, D107).

### Changed
- Android backup rules now exclude the root domain where app
  data lives, and Auto Backup is off.

### Removed
- Template-first creation and the spoken wizard (D109): preset
  templates, their cards and picker, Listen buttons, read-aloud,
  and the text-to-speech engine are gone; New dialogs start from
  your idea, and Convert/Improve cover the old paths.

## [1.5.0] - 2026-12-15

Batch-2: guided Python CLI, Builder guidebook + QnA mode, library
grid/pin, runner Improve action, export discoverability. Deep-tested
on device with a real authored CLI app (help/usage, runs, upgrade,
history restore, encrypted-backup roundtrip); two device-found bugs
fixed (CLI page script elements/escapes, long-press menu anchoring).

### Added
- Guided Python CLI: Builder prompts require self-describing tools
  (--help first, side-effect-free, manifest "usage"); the CLI page
  shows the usage as an embedded help panel (generic Monofile CLI
  rules when absent), a Run --help button, argv quoting guidance, a
  run-header echo, and Copy output over the full untruncated buffer
  via a host clipboard bridge
- Builder guidebook ("Which builder should I pick?"): pick-when /
  avoid-when / example cards for every builder, each able to start
  that builder
- QnA mode (persisted toggle in New/Improve/Convert setup): the AI
  first gives a Monofile feasibility verdict, then asks <=4
  multiple-choice questions with marked recommendations, then stops
  for your answers instead of building straight away
- Library grid showcase (persisted list/grid toggle in the search
  bar + Settings), pin-to-top apps, long-press app menu
- Copy app code (clipboard), export menu outcome subtitles,
  details-sheet copy/export action group, "Duplicate in library"
  naming
- Improve this app from inside the runner (AppBar + fullscreen
  pill): dialog over the running app, real code/schema in prompt
- Settings: Library display section, feedback share action
- Dialog keyboard-inset caps (backup/Builder setup dialogs)

### Fixed
- CLI host page could fail to load when its help elements were
  missing from the served HTML; JS string escapes in help text
- Long-press app menu anchoring (now via PopupMenuButton keys)


## [1.4.0] - 2026-12-15

Feature batch (design-swarm lenses, device-verified on TECNO KL6):
Visual Git version history, Builder design themes, encrypted
backups, community example-apps browse, onboarding, settings, and
app management. No Pro gating in this build (D101/D102 flag the
D88 interaction for the Stage-9 billing round).

### Added
- Visual Git: every install/upgrade/rollback/duplicate records a
  history node (code + verified DB snapshot + JSON commit point);
  restore appends a new node copied from the target, never deleting
  newer versions; 30 nodes / 96 MiB retention per app; legacy
  preupgrade snapshots bootstrap genesis nodes at first launch
- Duplicate app: separate copy via verified snapshot -> embedded
  restore, re-consented permissions/hosts, tags copied
- Encrypted backup (.monofile.bak): PBKDF2-HMAC-SHA256 600k +
  AES-256-GCM envelope with header AAD; unlock-then-intake restore
  with wrong-password retry; delete flow offers backup-first
- Community store: fixed-host browse of jjjardev/monofile-apps
  (pinned GitHub fetches, blob SHA-1 verified) handing off to the
  standard confirm/intake flow; no payments, nothing auto-installs
- Onboarding: 5-page welcome guide on first launch + replay from
  Settings (read-only)
- Settings screen (gear): Appearance (system/light/dark persisted),
  Builder (design theme, custom prompts), About
- Builder design themes: 16 presets (retro internet to minimalism)
  plus user custom prompts feeding the design block in New prompts;
  Optimize/Restyle flows
- App details (identity + async storage sizes), display-name rename
- Pyodide cold-start warmup: CLI page preloads the runtime in the
  background and the runner prefetches the verified assets
  (warmed runs ~0.1-0.6 s vs 9.55 s fresh-boot baseline)


## [1.3.1] - 2026-12-14

Prompt-coherence round: an 8-agent swarm audited every Builder
prompt against the runtime it describes; fixes below. Also closes
the remaining Stage-8 evidence items (device-verified).

### Fixed (prompts & runtime sync)
- Hybrid example now actually runs: positional-array args (was
  object spread = silent corruption), `js.register` documented,
  complete hybrid mini-example with both-runtime manifest
- Python prompts document `executemany`/`transaction()`, the
  RuntimeError pattern, exact `ui.*` shapes, scratch/argv contracts;
  JS-only `pickFile`/`exportText` no longer promised to Python
- One net.post signature, one limits wording, one CHECK format and
  one self-check list across all variants (were 3 divergent copies);
  honest memory-cap wording (256 MB was never enforced)
- Schema dump is typed (types/PK/NOT NULL/DEFAULT/FK/indexes/views/
  triggers) and excludes the host `_monofile_kv` table
- Hybrid ready-timeout no longer poisons the worker forever; block
  errors surface on first call; CLI watchdog exempts only pending
  blocking dialogs; slider value=0 honored
- Python paste strips trailing CHECK lines (were a SyntaxError)
- Manifest: network mode round-trips, id trimmed, non-numeric
  `minHost` refused, header first-wins; intake warns on invalid
  declared hosts and header/manifest mismatches
- Export busy dialog could hang forever when sharing into Monofile
  itself (now closes before the share sheet, bounded wait); intake
  prefers shared file streams over caption text
- `net.post` dials the DNS-validated IP (TLS SNI on the hostname),
  closing the lookup/connect rebinding gap

### Changed (Builder UX)
- Convert tile/dialog no longer promise host-side data migration
  (starts empty, stated plainly); picker is capped at 32 MB with
  strict UTF-8, overwrite confirmation and honest counters
- Python/Hybrid tiles state real first-load (~10 s) and stop limits;
  placeholder warnings cover all three user slots and survive
  copy/share exits; cancelled shares keep the preview
- All em dashes removed from app source

### Verification
- PT-1 formal: 5 cold runs, tap-to-interactive median 516 ms
- AC-8 device loop: export with data, share back into Monofile,
  install-as-copy restores the embedded database exactly
- S8-12/S8-13 probes executed on device (subframe handler is
  token-gated; worker fetch stub throws, urllib blocked,
  net.post https 200 / http blocked)

## [1.3.0] - 2026-12-14

Stage-8 fix round from a 10-agent TAM swarm (architecture, debloat,
design, UX, accessibility, performance, data, sandbox/security,
tests, spec/gates), device-verified on TECNO KL6.

### Fixed (data safety & sandbox)
- Quiesce now drains in-flight bridge work before snapshot/swap
  (queued writes can no longer land after the snapshot); Python
  non-transaction calls serialize with JS queries
- Migrations execute statement-by-statement (trigger/string-aware
  splitter): multi-statement migrations no longer silently truncate
  after the first statement on Android
- Failed upgrades/rollbacks restore pre-upgrade metadata, not just
  files; the upgrade journal is written atomically with sync and
  kept (not deleted) when rollback cannot complete
- Snapshots fail instead of stale-copying when the WAL checkpoint is
  busy; temp-file cleanup and a startup orphan sweep
- Export-with-data refuses outputs too large to ever re-import
  (32 MB intake cap), instead of producing a dead backup file
- WebView storage pinned off (DOM/WebSQL were plugin-defaulted ON,
  outside the bridge DB/export/delete lifecycle); Safe Browsing
  pinned on; Pyodide payload served only to the owning origin /
  asset prefix with echoed CORS origin (Chromium sends bare
  `monofile://` for worker imports — handled)
- Bridge read cap is a clamping LIMIT rewrite: `LIMIT -1`, huge
  limits, bare OFFSET fixed, and parameterized `LIMIT ?` substituted
  with the clamped literal (real apps page this way)
- Watchdogs: armed from WebView creation (head-blocking scripts),
  hybrid hung-call watchdog, net.* exemption; per-run Python session
  tokens; worker fetch/XHR/WebSocket stubbed; scratch-wipe failure
  fails the run closed

### Changed (UX, design, accessibility)
- "Install and run": the confirm sheet now opens the app on success
  (was install-then-find-the-tile); granular per-capability consent
  at install, and upgrade decides new permissions/hosts in the
  upgrade sheet itself (no third ask at next open)
- Plain-language upgrade/error wording (no "host version",
  "migration chain gaps", raw permission slugs); schema diff
  warnings for DROP COLUMN / DELETE
- Design tokens actually adopted (spacing codemod), real FAB
  geometry, harmonized Material You colour, seed-tinted splash,
  Python host page in the brand palette (light + dark)
- Accessibility: 15-second delete Undo, 48dp chips, live-region
  busy/preparing states, persistent field labels, textual "Error:"
  console prefixes, fullscreen controls never auto-hide for
  accessibility users, reduce-motion honoured
- About surface; sort choice persisted and announced as checked;
  example-apps depository opens in the browser on explicit tap

### Performance
- Export/import/Pyodide hashing off the UI isolate; export payload
  wrapping in the isolate; console badge via ValueNotifier (no
  scaffold rebuild per log flush); startup thumb checks parallel,
  exports pruning deferred; split-stamp cold-start instrumentation
  (prepared / webview-created / interactive): HTML tap→interactive
  measured 1432ms on the test device

### Removed (debloat)
- `cupertino_icons` and `uuid` dependencies (zero imports)
- iOS/web/linux/macOS/Windows scaffold (Android-only product)
- Dead code: unused store helpers, synchronous export encoder;
  runtime icon shipped at 144px instead of 1024px

## [1.2.0] - 2026-12-14

### Changed
- The bundled Isekai Indexer sample is removed from the app (APK
  shrinks by ~128 KB of sample code) and now lives in the Monofile
  Apps depository (jjjardev/monofile-apps, apps/isekai-indexer/).
  The empty-library state points there with a copy-link action and
  gains an Open a file path (D92, supersedes D83)
- Design system (Stage 2): one extracted theme with tokens and
  Material You dynamic colour (branded-seed fallback); every button
  type meets 48dp (DC-7); splash shows the launcher icon
- Nutrition label rewritten as plain icon rows (human permission and
  host sentences, one network caveat, provenance under File details,
  scrollable at large fonts); "Install without permissions" replaces
  the ambiguous offline-only wording
- One permission conversation: runner re-ask uses human labels and an
  "Ask later" that snoozes 7 days instead of nagging every open;
  error dialogs lead with plain language and collapse raw details
- Builder restructured: New apps first ("Start here"), Improve last
  and disabled on an empty library; New prompts collect your app
  idea inside Monofile so the copied prompt ends with your words,
  not a placeholder; Improve embeds the real manifest (one canonical
  serialization shared with console copy); sample-rows opt-in resets
  per app; every added prompt variant now carries the enumerated
  self-check list and the hybrid contract gained a worked snippet
- Console sheet is log-first (filters, log, then copy actions);
  Copy-for-AI always sends the full log (the Errors-only filter no
  longer silently truncates it) with a single user slot; error lines
  are coloured; Clear asks first
- Back walks the WebView's own history before leaving the app;
  the WebView semantics wrapper that collapsed app content into one
  TalkBack node is removed; fullscreen controls auto-hide after 3s
  idle and reappear on tap; Python first-load explains itself on the
  preparing screen
- Library: sort menu shows the current mode, tag chips are toggleable
  FilterChips at 48dp, delete is staged with a 5-second Undo, version
  line shows on the empty state too, search bar hides when empty

## [1.1.0] - 2026-12-13

### Changed (data safety + performance, production-polish Stage 1)
- Crash-safe upgrades: migrations now run on a verified copy of the
  snapshot and swap in atomically (db -> code -> metadata) behind a
  persistent intent journal, so a kill or power loss mid-upgrade rolls
  back automatically on next launch instead of leaving a mixed state.
  A store-level quiesce lock refuses bridge writes while an
  upgrade/rollback runs (D34/D60 now hold under crashes, not just
  handled errors)
- Snapshots are created atomically (temp + rename for db and code),
  integrity-verified before they count, and pruned before creation to
  free space first; rollback validates its snapshot before touching
  anything. Retention: newest 5 pre-upgrade / 3 export, all age out
  at 90 days, newest always kept
- Intake unified at a 32 MB cap across picker, paste and share with
  streamed counting and a plain-language overflow dialog (the old
  split caps made export-with-data files unimportable at real sizes).
  A truncated embedded-data block now rejects the import instead of
  silently installing code with an empty database, and embedded
  databases are integrity-validated before their schema is stamped
- Approvals for permissions/hosts an upgrade no longer declares are
  pruned (and disclosed in the upgrade summary); identity matching
  prefers an app-id match over a name-only match; manifest parsing
  is coercive instead of all-or-nothing; library.json parsing keeps
  good entries when one is corrupt
- Python transactions are honest: commit failures surface to Python
  instead of a false ok, kv rides the active transaction, stale
  transactions roll back after 120s. CLI output strips full ANSI
  escape sequences across chunk boundaries, scratch wipe is
  recursive, modules added by a run are unloaded after it, picked
  files seed the tool workspace and output files can be saved
  individually; pane output is capped
- Performance: Pyodide payload verified once per process (not per
  app open), metadata save off the runner critical path, thumbnails
  captured once at 512px and decoded at tile size, log rebuilds
  coalesced to 10/sec, progress ticks no longer rebuild the screen,
  kv DDL once per database, executemany via one native batch,
  export hashing/encoding on a background isolate, 2s liveness
  ping. New `monofile coldstart ms=` logcat receipt per HTML run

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
