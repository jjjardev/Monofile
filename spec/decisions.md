# Monofile — Decisions Log

Project: Monofile
Started: 2026-12-12
Skill version: 0.6.14
Completeness history: 0% (setup), 0% (round 1), 91% (round 2 defaults), 93% (round 3 Monofile Builder + draft), 93% (review revision 2, round 4: F1-F12 + salvaged G themes addressed; trademark clearance only open area), 93% (round 5: FROZEN revision 2 with waiver for D52), 93% (round 7: revision 3 amendment adds stdlib Python CLI support; trademark still only open area), 93% (round 8: revision 4 amendment adds console copy-for-AI options), 93% (round 8: revision 5 records Python spike outcome, no normative change)
Status: REVIEW (revision 15 draft — D96 OPEN pending Oracle; rev14 remains the last frozen contract until D96 is decided or waived)
Decisions: 93 total, 1 OPEN (D52 waived at freeze gate)

## Setup (round 0)

- D1 [INFERRED] Android app built with Flutter; iOS out of scope — source: seed
- D2 [INFERRED] Fully offline core, no account, no telemetry, no Monofile server — source: seed
- D3 [INFERRED] One file is one app (.html, .py, or hybrid); format detected by content, not extension — source: seed
- D4 [INFERRED] Each app has its own private SQLite database; no app can read another's data — source: seed
- D5 [INFERRED] HTML runs in sandboxed WebView with DB bridge; Python is stdlib-only with a built-in helper module — source: seed
- D6 [INFERRED] Built-in prompt targets external AI; no model or chat embedded in Monofile — source: seed
- D7 [INFERRED] Upgrades snapshot DB, dry-run migration, integrity-check, summarise, apply, offer one-tap rollback; any data loss is a release blocker — source: seed
- D8 [INFERRED] Manifest shown as nutrition label before first run; permissions revocable; updates adding permissions re-ask — source: seed
- D9 [INFERRED] Export is one self-contained file, with or without data; backup via Android system file picker to user-owned storage — source: seed
- D10 [INFERRED] Free core (never charge for running apps, keeping data, or offline use); one-time Pro purchase; no subscriptions — source: seed
- D11 [INFERRED] Out of scope: iOS, marketplace/store, cloud sync, pip/third-party Python packages, data-science libraries — source: seed
- D12 [INFERRED] User API keys live in Android Keystore, never exported and never inside app code — source: seed
- D13 [DECIDED] Product name remains Monofile; trademark clearance remains a pre-launch gate, fallback name not yet chosen — source: Q8, round 1
- D14 [DECIDED] Built-in prompt embeds a light streamlined TAM: one single-file copy-paste block for external AI, no separate spec files — source: round 1 addendum

## Round 1-2 defaults (confirmed)

- D15 [DELEGATED] V1 scope: HTML-only MVP first; Python gated fast-follow API/runtime, hybrid python-embedding second — source: Q1, round 2 meta-confirmation
- D16 [DELEGATED] Python spike gate: if cold-start >=5s or memory breaks on mid-range device, Python defers rather than ships slow — source: Q2, round 2
- D17 [DELEGATED] Python engine: Pyodide CPython-to-WASM in a worker, behind spike gate — source: Q3, round 2
- D18 [DELEGATED] Python runtime bundled hash-pinned (AAB/Play Asset Delivery); no runtime download from a private CDN — source: Q4, round 2
- D19 [DELEGATED] Primary channel: Play closed testing then production; F-Droid flavour not day-one — source: Q5, round 2
- D20 [DELEGATED] License: Apache-2.0 open-core runner; Pro/Play flavour stays separate — source: Q6, round 2
- D21 [DELEGATED] minSdk 26; Python feature-detects WebView >=88/WASM module workers, HTML runs on older WebViews — source: Q7, round 2
- D22 [DELEGATED] Manifest adopts PWA subset (id/name/display/icons/start_url) plus Monofile extensions (version, permissions, network, schema/migrations) — source: Q9, round 2
- D23 [DELEGATED] App identity: manifest id if present else host-assigned UUID; name-match on re-share prompts upgrade-existing — source: Q10, round 2
- D24 [DELEGATED] Hybrid canonical form: HTML embedding text/python block; py-embedding-HTML implemented second — source: Q11, round 2
- D25 [DELEGATED] HTML DB bridge: monofile.db.query(sql, params), single statement, parameterized only, no interpolation/multi-statement DDL from JS — source: Q12, round 2
- D26 [DELEGATED] Python DB access via same bridge to native SQLite; Python owns no DB file — source: Q13, round 2
- D27 [DELEGATED] Migrations: manifest schema.version + explicit SQL list; dry-run on snapshot copy in a transaction before apply — source: Q14, round 2
- D28 [DELEGATED] Export-with-data: one file = code plus embedded SQLite snapshot data block — source: Q15, round 2
- D29 [DELEGATED] Network deny-by-default; manifest host allowlist plus per-app user approval — source: Q16, round 2
- D30 [DELEGATED] WebView isolation: per-app profile/data-dir, WebViewAssetLoader HTTPS origin, WebMessageListener origin allowlist, file/content access off, no shared storage — source: Q17, round 2
- D31 [DELEGATED] Secrets proxy (Keystore keys injected by host, opaque handles): designed now, implemented post-MVP — source: Q18, round 2
- D32 [DELEGATED] Improve-this-app prompt: schema only by default; sample rows opt-in — source: Q19, round 2
- D33 [DELEGATED] Errors/logs: local opt-in export only, nothing uploaded — source: Q20, round 2
- D34 [DELEGATED] Upgrade failure all-or-nothing: old version and DB untouched and runnable after failed migration — source: Q21, round 2
- D35 [DELEGATED] Watchdog: JS unresponsive 10s prompts kill; Python wall-clock/memory caps surface console errors — source: Q22, round 2
- D36 [DELEGATED] Intake v1: shared file/text and paste all land on a confirm-and-run sheet — source: Q23, round 2
- D37 [DELEGATED] Permissions v1: notifications, share intake, system picker only; camera/NFC/Bluetooth/QR one per later release — source: Q24, round 2
- D38 [DELEGATED] Library v1: list with search, tags, version, auto-thumbnail from first run — source: Q25, round 2
- D39 [DELEGATED] Targets: HTML cold-start <2s; Python <5s subject to spike gate — source: Q26, round 2
- D40 [DELEGATED] Validation order: HTML MVP plus 20-tester private beta before pre-order push — source: Q27, round 2
- D41 [DELEGATED] Pricing posture: $19 launch to $29 Pro; Supporter tier deferred until traction; snapshots/rollback/export free forever — source: Q28, round 2
- D42 [DELEGATED] Light-TAM prompt scope: codegen contract only (intent, manifest/schema, build one file, self-gate), no project-management interview ceremony — source: L1, round 2
- D43 [DELEGATED] Every generated file carries a mandatory header comment block: intent, id/version, schema version, permissions/network, changelog — source: L2, round 2
- D44 [DELEGATED] Prompt requires AI self-gate pass/fail lines before delivering a file (parses, no undeclared network/permissions, parameterized SQL, data-preserving migration, handled error states) — source: L3, round 2
- D45 [DELEGATED] Improve protocol: read header+manifest, plain-language diff summary, migration plus version bump, never silently drop columns/data — source: L4, round 2
- D46 [DELEGATED] Prompt length cap about 1500 words, one copy-paste block; variants share one core plus short runtime tail — source: L5, round 2
- D47 [DELEGATED] Prompt carries a version stamp; generated manifest declares minHost; host warns or blocks incompatible files — source: L6, round 2
- D48 [DELEGATED] External AI may ask at most 3 forced-choice questions before coding, and only when intent is ambiguous — source: L7, round 2
- D49 [DELEGATED] Prompt includes one tiny complete worked example (counter/todo with DB plus one migration) — source: L8, round 2
- D50 [DECIDED] Light-TAM concept is rebranded in Monofile-native user-facing language; user-facing prompt and product copy use no TAM name/jargon (term itself still to be chosen, pure preference) — source: round 2 addendum
- D51 [DECIDED] Rebranded prompt concept is named "Monofile Builder" in all user-facing copy — source: round 3
- D52 [OPEN] Trademark clearance for "Monofile" (USPTO/EUIPO/WIPO, Play/GitHub/domain collision check) unverified; production launch under this name is gated on it — source: research, round 3

## Review revision 2

- D53 [DECIDED] Per-app WebView isolation uses a unique per-app origin plus an unforgeable per-instance bridge token validated host-side; a shared origin is never the trust boundary; storage isolated per app profile/process — source: spec review F1, round 4
- D54 [DECIDED] Bridge SQL is statement-allowlisted (SELECT/INSERT/UPDATE/DELETE only, single statement verified, bound params); DDL is migrations-only; ATTACH/PRAGMA/VACUUM and transaction control are denied to app code — source: spec review F2, round 4
- D55 [DECIDED] Python worker reaches the bridge only via a page-side relay shim with a session token; protocol adds begin/commit/rollback session calls and atomic executemany; direct window/fetch access from the worker is denied — source: spec review F3/F10, round 4
- D56 [DECIDED] Host UUID is authoritative identity; manifest id is a claim — any identity/name match on import requires explicit user confirmation showing provenance; never a silent overwrite — source: spec review F4, round 4
- D57 [DECIDED] A strict CSP is injected per app WebView: remote script execution denied, connect-src limited to approved allowlist (covers fetch/WebSocket/workers), object/base denied — source: spec review F5, round 4
- D58 [DECIDED] Export data block is base64 SQLite snapshot with versioned delimiter lines carrying SHA-256 and byte length; import must verify both before use and reject on mismatch — source: spec review F6/G1/G9, round 4
- D59 [DECIDED] Manifest schema must define initial creation; migration chain must be complete and contiguous from version 0 to schema.version; fresh installs run the full chain in one transaction — source: spec review F7, round 4
- D60 [DECIDED] Upgrades quiesce bridge writes before snapshot/dry-run/apply; snapshot prefers the SQLite Backup API, VACUUM INTO only when SQLite >=3.27 is feature-detected, else checkpoint-and-close copy; single serialized writer connection — source: spec review F8, round 4
- D61 [DECIDED] Production release requires a documented Play dynamic-code policy review; performance gate splits first-use payload preparation (measured/reported) from steady-state Python cold-start (<5s) — source: spec review F9, round 4
- D62 [DECIDED] minHost is authoritative in the manifest, compared numerically with zero-padding; greater than host version blocks install (no warn-and-run); header mirrors manifest — source: spec review F11, round 4
- D63 [DECIDED] Bridge surface is frozen by signature: db.query, kv get/set/delete, notify, host pickFile/exportText, Python monofile helper, and hybrid js-py calls via the relay session — source: spec review F12, round 4
- D64 [DECIDED] Numeric defaults: Python synchronous slice 10s without relay yield fails the run, worker memory cap 256MB (spike may lower, never raise silently), keep last 5 snapshots or 90 days whichever prunes first, never prune the newest pre-upgrade snapshot — source: spec review G2/G6, round 4
- D65 [DECIDED] AC-2 metric defined (attempt = first import of a Builder-generated file; success = reaches first screen and completes a save+reload smoke workflow with no host edits; denominator = all logged attempts with n reported); spike gate must record exact device model/Android/WebView version in evidence — source: spec review G3/G4, round 4
- D66 [DECIDED] Error matrix gains disk-full (abort upgrade/save, old version intact) and corrupt-export-checksum (reject import) rows — source: spec review G8, round 4
- D67 [DECIDED] Performance/hardening set: Safe Browsing on, shared intents staged privately and treated untrusted, log exports redact row values, WebViews destroyed on app close, Python payload unpacked once per payload version with integrity re-verified, library sorts last-opened first then name, touch targets >=48dp with TalkBack labels — source: spec review G10 + Oracle round 4 (best/performant mandate)
- D68 [DECIDED] Freeze waiver for D52 — waived for v1 because trademark clearance gates production launch (D37), not closed testing or the Stage 2 build; source: freeze gate, round 5
- D69 [DECIDED] Author attribution corrected to Jessie James Jarder (jjjardev); metadata only, no normative change — source: round 6

## Amendment revision 3 (Python CLI)

- D70 [DECIDED] Python CLI tool support added by amendment, standard-library only; curses/TTY, subprocess, pip, sockets, threading remain unsupported — source: round 7 direction
- D71 [DELEGATED] CLI execution is one-shot per run: argv in, pre-supplied stdin, captured stdout/stderr, exit banner, no session state between runs — source: A1, round 7
- D72 [DELEGATED] CLI stdin is pre-supplied whole (paste or picker/share file) read to EOF; interactive prompts are steered to helper UI — source: A2, round 7
- D73 [DELEGATED] CLI stdout/stderr render in a scrollable console pane with ANSI stripped, plus save-output-as-file action — source: A3, round 7
- D74 [DELEGATED] CLI filesystem is a per-run in-worker scratch FS seeded only by picker/share input files; results harvested by explicit save/export; database only via bridge — source: A4, round 7
- D75 [DELEGATED] CLI argv comes from a run-options sheet (shell-split text field) plus stdin source; environment is fixed minimal with no host env leakage — source: A5, round 7
- D76 [DELEGATED] CLI exit mapping: SystemExit code drives finished banner (0 success+duration, non-zero error); uncaught exceptions show traceback; partial stdout always preserved — source: A6, round 7
- D77 [DELEGATED] CLI support joins the Python phase-2 spike gate with a CLI smoke test (argparse tool, stdin-to-stdout transform, one bridge DB row) on the named device — source: A7, round 7

## Amendment revision 4 (console copy-for-AI)

- D78 [DECIDED] Console offers copy-for-AI actions pairing the log with a prompt, in two forms: full-context and context-light — source: round 8 direction
- D79 [DELEGATED] Full-context copy = Improve prompt (current file + header + manifest + real schema, no sample rows) plus the full console log, copied on explicit user tap only — source: round 8
- D80 [DELEGATED] Context-light copy = short diagnose-and-fix prompt (app name/version/schema line only, assumes the AI already has the file in context) plus the full console log, copied on explicit user tap only — source: round 8
- D81 [DECIDED] Python spike outcome recorded: TECNO KL6 / Android 14 / WebView 159; first-load 9.4s (reported separately per PT-2), warm steady-state run 0.2s; AC-14 CLI smoke passes end-to-end including one bridge DB row per run (3 rows verified in app.db). Pyodide 314.0.8 pinned (assets/pyodide/SHA256SUMS.txt) with run_sync relay; hybrid runtime remains phase-later — source: spike, round 8

## Amendment revision 6 (Python host fetch bridge)

- D82 [DECIDED] Python reaches the network only through host-mediated monofile.net.post(url, body, headers, timeout, method) returning {status, headers, text}, plus monofile.net.sleep(seconds); the host enforces the per-app approved-host allowlist (D29) before any request, Python itself still has no sockets/threads (D70 stands), and response bodies are capped host-side. Ported CLI tools that poll an approved API (e.g. an AniList indexer) and any future Builder-generated Python/hybrid app may use it; the Builder prompt tails document it. Approved hosts may also serve images to HTML/hybrid pages (CSP img-src follows the same approved list). — source: isekai port + generalization review, round 9

## Amendment revision 7 (bundled first-use sample)

- D83 [DECIDED] Monofile ships one bundled first-use sample app, the Isekai Indexer (hybrid UI at assets/samples/isekai_index.html plus its CLI port isekai_indexer.py, same manifest id/schema so either upgrades the other in place preserving data), and the empty-library state offers installing it. Installation goes through the standard confirm-and-run intake (D36) with the nutrition label and explicit host approval (D8/D29) — never auto-installed, never auto-approved. The sample syncs its catalogue from the AniList GraphQL API (approved hosts graphql.anilist.co + s4.anilist.co for covers) into the app private database and then runs fully offline. — source: first-use-case wrap-up, round 10

## Amendment revision 8 (Builder Convert variant)

- D84 [DECIDED] The Monofile Builder gains a Convert variant (prompt kit screen tile with paste-source dialog): the generated prompt embeds the user's existing HTML/Python/hybrid file and instructs the external AI to convert it to Monofile format — header block and manifest with complete migration chain, storage translated from localStorage/IndexedDB/files/sqlite3-file to the per-app bridge database (kv for single settings), exactly the source network hosts declared in the allowlist with all remote scripts/styles inlined (no remote assets left), Python restricted to stdlib one-shot CLI/UI-helper contracts (servers, sockets, threads, subprocess and pip imports removed and noted), behaviour and interface preserved, and any forced trade-off stated in the CHECK notes. Like every copied prompt it ends with a user-description slot (conversion notes, collected in the dialog; placeholder when left empty). — source: converter request, round 11

## Amendment revision 9 (spec-gap closure)

- D85 [DECIDED] PT-4 deviation accepted for closed testing: the Pyodide payload ships hash-pinned inside the AAB base (not Play Asset Delivery, deferred to the production packaging decision) and is now SHA-256-verified at runtime against assets/pyodide/SHA256SUMS.txt before first serve, failing closed on mismatch (completing §3.32). The Play dynamic-code policy review required by D61 is recorded in PLAY_POLICY_REVIEW.md (interpreter/VM analysis, no downloaded executable code, bridge-only indirect API access) and must be re-run before any bridge or delivery change. Console completeness: uncaught JS errors and unhandled rejections carry line numbers where the WebView provides them (shim listeners; this plugin version exposes none on ConsoleMessage), and bridge log lines never include parameter values, completing the D67 log-redaction rule for row data. — source: spec-completeness audit, round 12
- D86 [DECIDED] Sandbox mechanism equivalence + watchdog deviation recorded after a four-agent review: per-app isolation is implemented as a unique `monofile://<uuid>` origin served by request interception with the plugin JavaScript handler (token-validated), strict CSP, and file/content access, cache, cookies and third-party cookies disabled, rather than the literal WebMessageListener/WebViewAssetLoader/per-app-profile mechanisms named in §3.2 — flutter_inappwebview 6.1.5 exposes no Safe Browsing or per-app data-directory settings (verified in plugin source), so isolation rests on origin uniqueness, disabled shared storage, and per-run token validation; AC-5 two-app isolation was device-observed (fresh test copy at 0 worlds beside the 1,018-world original). The 256 MB worker-memory cap remains watchdog-enforced indirectly (10s no-progress terminate), not RSS-measured — recorded deviation. PT-2 steady-state uses the reused-worker measurement per PT-2's first-use split, with fresh-session boot (9,550 ms measured 2026-12-13) recorded in VERIFICATION.md as first-use preparation; see VERIFICATION.md. Python `js`-module reachability remains a measured residual bounded by CSP + host allowlist (probe pending). — source: four-agent review + on-device SQL probe, 2026-12-13

## Amendment revision 11 (production-polish program, Stage 0)

- D87 [DECIDED] Stage-0 security hotfix: bridge/migration SQL screening now runs on comment-stripped text via one lexer handling all four SQLite quoting styles ('', "", ``, []), closing the verified `"readfile"/*x*/(` bypass (executed probe pre-fix: statementAllowed returned true; same class via migrations) and comment/bracket-forged WITH targets; `pragma_*` table-valued functions denied; hex-IP host labels rejected; host log lines scrub sqflite exception text (no bound-parameter values in exportable logs, D85), flatten app-supplied newlines (no forged host entries) and log URLs without query strings; bridge reads truncate at 10,000 rows (depth-0 LIMIT appended when absent), kv values cap at 1 MB, SQL text caps at 1 MB. Notification permission result is delivered asynchronously (onRequestPermissionsResult) and posting requires the grant; channel created once; proper small icon. Share-intent intake accepts content:// only (file:// refused; no cache staging). App data excluded from Auto Backup and device transfer (dataExtractionRules cloud+transfer, fullBackupContent pre-31) so export-with-data is the sole backup path (D2). Release builds fail closed without key.properties unless MONOFILE_ALLOW_DEBUG_SIGNING=1 (CI verification artifacts). Host version single-sourced as kHostVersion (models.dart) with pubspec bump discipline. Mechanism hardening under D54/D67; no normative change. — source: eight-agent production audit + executed probes + on-device verification, 2026-12-13
- D88 [DECIDED] Production monetization confirmed per idea.md and D10/D41: free core forever (running apps, keeping data, snapshots, rollback, export never paywalled); Pro is a one-time Play Billing purchase ($19 launch price to $29) with offline verification and no account, gating only Pro features (full version history, vault encryption, scheduled backup to user-owned storage, encrypted device-to-device transfer, app diffing, widgets, theming, every future feature of the current major version). Billing implementation joins the pre-production program (Stage 4) before production submission; a free-only production launch is rejected. Supporter tier remains deferred until traction (D41). — source: owner clarification against spec/idea.md, 2026-12-13
- D89 [DECIDED] Pyodide delivery for production: the hash-pinned payload stays inside the AAB base (D85 closed-testing deviation extended to production packaging). Rationale: identical behavior for GitHub sideload APKs where Play Asset Delivery does not exist, no download step against the offline first-run promise, fail-closed SHA-256 serving retained; the ~13.5 MB base-size cost is accepted. PAD may be revisited only on install-conversion evidence, and any delivery change re-runs the D61 dynamic-code policy review. — source: production-polish program decision, 2026-12-13

## Amendment revision 14 (production-polish Stage 2: UX design system)

- D93 [DECIDED] Stage-2 UX system (presentation/mechanism under DC-1..DC-8 and §3.1/§3.7, no normative change): extracted theme (lib/theme/) with spacing/radius tokens and Material You dynamic colour via dynamic_color pinned exactly 1.7.0 (1.9.0's build script does not compile under this project's Kotlin DSL/AGP pairing — verified); branded seed 0xFF0F766E fallback. Button themes enforce 48dp minimums (DC-7). Nutrition label rebuilt as icon rows with a plain-language glossary (formatLabel/permissionLabel in models.dart), one network caveat, provenance under a File details expander, scrollable content; secondary action renamed "Install without permissions". One permission conversation: runner re-ask uses human labels, error-styled Deny, and a persisted 7-day Ask-later snooze (AppMeta.permissionsAskedAtMs); error dialogs split plain lead from collapsed Details. Builder: New variants first (HTML badged Start here), Improve last and disabled on an empty library; New prompts collect the idea in-app (builders take an optional idea replacing the placeholder, prompt still ends with user text); Improve and console-full share Manifest.toJson() (the Builder-path fabricated stub manifest is gone); console-full carries exactly one user slot (message fills the Improve change slot, log appended last) and always sends the full log regardless of the Errors-only filter (D79/D80 contracts); shared enumerated selfCheckList appended to Improve/Convert/console-light (D44 items, incl. data-preserving migration); hybrid tail gains a worked py.call snippet (D49); sample-rows opt-in resets per app. Runner: WebView Semantics wrapper removed (TalkBack sees app content), preparing screen labelled (Python first-load note), Back walks WebView history (canGoBack) before popping, fullscreen pills auto-hide after 3s idle and reappear on tap (AnimatedOpacity + IgnorePointer + translucent tap catcher), console sheet log-first with error-coloured lines and confirmed Clear, shared dialogWidth() replaces per-screen magic widths (452/492/552/592). Library: sort menu shows current mode, tag chips are toggleable FilterChips at 48dp, version/offline line shows on the empty state, SearchBar hides when empty, empty-state steps are MergeSemantics rows, primary CTA relabelled "Build my first app", delete is staged with a 5-second Undo snackbar (store.stageDelete/unstageDelete/purgeAppDir; purged dirs after a kill during the window remain an orphan-dir residual). Splash: API-31 SplashScreen styles were reverted after resource linking failed (android:style/Theme.SplashScreen + postSplashScreenTheme not found under this AGP/compileSdk 36 pairing, build-verified); launch backgrounds now draw the centred launcher icon instead. — source: production-polish Stage 2 + on-device verification, 2026-12-14

## Amendment revision 13 (sample transfer to the depository)

- D92 [DECIDED] Sample transfer (owner-directed): the bundled Isekai Indexer first-use sample (D83) is removed from the Monofile APK and repo (`assets/samples/` deleted, pubspec asset entry removed, empty-library install CTA replaced) and transferred byte-identical to the Monofile Apps depository (jjjardev/monofile-apps `apps/isekai-indexer/`, published as monofile-apps v1.1.0; hybrid UI v1.1.4 + CLI port v1.0, shared app id `com.jjjardev.isekaiindexer`, schema v12; SHA-256 app.html d062828c…, app.py 7419cbc1…). §3.43 rewritten: the host ships no bundled sample apps; the empty-library state points at the depository (with a copy-link action) and offers in-app open/paste paths; depository files install only through the standard confirm-and-run intake with nutrition label. Supersedes D83. — source: owner direction, 2026-12-13

## Amendment revision 12 (production-polish Stage 1: data safety + performance)

- D90 [DECIDED] Crash-safe upgrade mechanism (mechanism under D7/D34/D60): pre-upgrade snapshot is pruned-first, created via temp+rename for both db and code companion, and integrity-verified (integrity_check + foreign_key_check) before it counts as a snapshot. Migrations run on a copy of that snapshot and are verified there; the apply swaps db (temp+rename over live file) -> code (temp+rename) -> metadata (atomic save), bracketed by a per-app intent journal (upgrade-intent.json) written before the swap and cleared after the save. Startup reconciliation rolls back any leftover journal from its recorded snapshot. A store-level quiesce refuses bridge calls for the app while upgrade/rollback runs, and rollback pre-validates its snapshot and uses the same journal. Approvals are intersected with the new manifest's declarations at apply. No normative change. — source: production-polish Stage 1, 2026-12-13
- D91 [DECIDED] Unified 32 MB intake cap across picker, paste and share intents, counted during the read on every path; overflow surfaces a plain-language dialog (native sticky flag + live event), never a silent drop. Export-with-data above 32 MB needs a future streaming decode and is a documented limit until then. Present-but-incomplete embedded data blocks reject the import (sentinel detection, D58/D66); embedded databases are validated (SQLite magic, integrity, schema bounds) before any schema stamp. Python transaction honesty (commit errors surface, kv rides the transaction, 120s stale rollback) and CLI contract completions (full ANSI strip with cross-chunk carry, recursive scratch wipe, sys.modules cleanup, /scratch seeding from picker files, per-file harvest saves) under D55/D70-D77. — source: production-polish Stage 1, 2026-12-13

## Amendment revision 15 (Stage-8 swarm fix round, automode)

Recorded under the Oracle's automode instruction of 2026-12-14 (proceed
without per-step guidance; stop only where guidance is required). D96
is deliberately left OPEN below — it changes normative MUSTs and needs
explicit Oracle acceptance.

- D94 [DECIDED] Python bridge surface completion. The shipped `monofile.ui.text_input/button/slider/table/chart` host-rendered dialog surface (lib/python_host.dart, documented in prompt_kit) is enumerated in spec §3.10 alongside D82 net.*, under the D63 helper umbrella and D55 relay session, with no new Android-API exposure. PLAY_POLICY_REVIEW.md bridge list updated to match (D85 re-run trigger discharged for this surface). — source: lens-10 audit (G10-05), Stage-8 swarm round.
- D95 [DECIDED] Python/Hybrid shipped status. The D81 spike gate passed (TECNO KL6 recorded device, steady-state <5s per D86 definition, CLI smoke AC-14 device-verified), so the §3.30 prohibition on offering New-Python/Hybrid tails is lifted and NG-4/D81 are restated in spec.md: HTML-embedding-Python hybrid is shipped; py-embedding-HTML remains the later phase (D24). — source: lens-10 audit (G10-04).
- D96 [OPEN] Sandbox equivalence promotion to normative text. §§3.4–3.8/§5 still name literal mechanisms (per-app profile/data-dir, WebMessageListener, WebViewAssetLoader, "Safe Browsing MUST be enabled") that the pinned flutter_inappwebview 6.1.5 does not expose as such (D86 equivalence: unique monofile://<uuid> origin + interception + token-validated JS handler). Stage-8 code fixes pinned the equivalent controls explicitly (domStorage/database off — plugin defaults were ON; safeBrowsingEnabled:true — D86's "not exposed" was wrong for 6.1.5; file-access pins; fail-closed interception; payload origin gate). Restating the normative MUSTs as outcome requirements with residuals (256MB watchdog-not-RSS deviation, js-module probe S8-13) requires explicit Oracle acceptance of the relaxed MUSTs. PENDING ORACLE. — source: lens-8/lens-10 audits (S8-01/02/13, G10-03).
- D97 [DECIDED] Distribution channel semantics. Signed GitHub sideload releases (RELEASE.md process; tags v1.0.0–v1.2.0 already cut) are defined as the pre-production/development channel. They do not satisfy §3.39: Play closed testing before production, the D61 dynamic-code policy review, trademark gate (D52/§3.41), and D88 billing remain mandatory for the Play channel. No retroactive waiver is recorded or implied for Play production. — source: lens-10 audit (G10-09).
- D98 [DECIDED] Decision-log errata (append-only; history not rewritten). (a) D83 is superseded by D92. (b) D85's "PAD deferred to production packaging decision" is superseded by D89 for production. (c) D50's "term still to be chosen" was resolved by D51. (d) D68's "(D37)" gate reference is corrected to D52/D13 (D37 is the permissions decision). (e) Heading order in this log runs Rev9 → Rev11 (D87) → Rev14 (D93) → Rev13 (D92) → Rev12 (D90/D91) because later-stage entries were inserted before earlier-stage ones during the production-polish program; Rev5 (D81) sits under the Rev4 heading and Rev10 (D86) under Rev9. This entry is the revision map. (f) spec.md §6 index restored to numeric order at rev15 (editorial). — source: lens-10 audit (G10-02/12).
- D99 [DECIDED] Staged-delete undo window 5s → 15s (purge at 16s), mechanism under DC-7/D93, amending D93's timing only: a 5-second SnackBar window is not operable by TalkBack/switch scanning (a11y lens A5-2). Recorded under the Oracle automode instruction of 2026-12-14; presented for Oracle ratification with the round. — source: Stage-8 swarm (lens 5).
- Stage-8 mechanism record (no normative change, under D34/D54/D60/D67/D90/D91): quiesce is now a draining barrier (in-flight bridge counter + execution-time re-check + disposed gate; py non-transaction ops serialize with JS); migrations execute statement-by-statement via a trigger/string-aware splitter (Android sqflite compiles one statement — multi-statement strings previously truncated after statement 1 while FFI tests passed); bridge read cap is a clamping LIMIT rewrite (LIMIT -1/huge/bare-OFFSET/param forms); upgrade/rollback restore pre-mutation metadata on failure; the intent journal is written atomically with flush-sync and pre-upgrade metadata, and reconcile deletes it only after a verified rollback (kept on any failure); snapshot checkpoint-busy now fails instead of stale-copying, with temp cleanup and an init orphan sweep; intake cap is one const (33,554,432) counted during streamed reads on picker/paste/Convert/pickFile paths; export-with-data refuses projected-unimportable outputs before snapshotting; bridge resource caps cover params/executemany bytes, kv keys, exportText, notify rate/length, net.post body; hybrid gained a hung-call watchdog and per-init Python session tokens, worker JS globals (fetch/XHR/WebSocket) are stubbed post-load, and scratch-wipe failure fails the run closed. Codebase coherence: models.dart split into lib/domain/ behind a barrel, pure CSP builders extracted, one atomic code-write primitive, one synthetic-manifest fallback. Debloat: cupertino_icons + uuid cut, non-Android platform scaffolds deleted, dead public code removed. — source: Stage-8 swarm round, commits 1c552cd..HEAD.

## Amendment revision 16 (Stage-8 feature batch, automode)

Recorded under the Oracle's automode instruction (proceed without
per-step guidance; stop only where guidance is required) and the
Oracle's 2026-12-14 feature direction ("just make this application
the best possible... i just want everything work, commit only no
push"). D96 remains OPEN; spec stays REVIEW. These decisions need
Oracle ratification with the round, in particular the D88 interaction
in D101/D102.

- D100 [DECIDED] Community example-apps browse (amends the NG-2
  "no marketplace" reading): a fixed-host, payment-free browse of
  jjjardev/monofile-apps only (api.github.com Contents listing ->
  raw.githubusercontent.com download), reached from the empty-library
  state and the FAB menu. There is no store backend, no account, no
  payment, and nothing installs from the browse screen: tapping a
  file hands its bytes to the standard intake queue, so the nutrition
  label, identity/duplicate resolution, permission consent, and
  embedded-data rules all apply unchanged. Fetches are pinned-host
  (exact repo paths), same-host redirects only, 20s listing deadline,
  streamed intake-capped reads, and git-blob SHA-1 verification of
  downloads against the listing when a sha is present. Offline and
  producer-rate-limit states are plain-language with retry; the
  browser link to the collection remains. — source: feature-design
  swarm lens 6, 2026-12-14.
- D101 [DECIDED] Encrypted backup (.monofile.bak): export-with-data
  plaintext (D28/D58, SHA-256-verified on restore as before) wrapped
  in a UTF-8 JSON envelope {magic "monofile-bak", version 1, appName,
  createdAt, kdf PBKDF2-HMAC-SHA256 (16-byte salt, 600,000
  iterations), cipher AES-256-GCM (12-byte nonce, 16-byte tag)} with
  the header fields bound as GCM AAD. The KDF is hand-rolled
  PBKDF2-HMAC-SHA256 (encrypt 5.0.3's Key.stretch is SHA1/100 and is
  deliberately not used); wrong password and tampering are
  indistinguishable and both fail closed. Restore sniffs the magic
  before the intake busy dialog, unlocks with a retry loop, and then
  falls through the unchanged confirm/intake flow. The create dialog
  warns that a forgotten password is unrecoverable (Monofile keeps
  no copy). Shipped ungated in this build per the Oracle's
  disregard-Pro-gating direction; D88's vault-encryption Pro gating
  is therefore in tension and is flagged for Oracle re-decision at
  the Stage-9 billing round — D88 is not silently rewritten here.
  — source: feature-design swarm lens 5 + Oracle direction.
- D102 [DECIDED] Visual Git version history: every install, upgrade,
  rollback, duplicate and history-restore records a per-app node
  (code blob + verified DB snapshot blob + JSON record as commit
  point under <uuid>/history/, head.json pointer). Restore is
  append-only — it copies the target state in as a NEW node
  (parentId = target, restoredFromId recorded) and never deletes or
  rewinds newer nodes, so newer versions stay restorable below.
  Retention per app: newest 30 nodes and at most 96 MiB, pruning
  oldest non-protected nodes first (head, genesis and head's
  ancestors are protected while others remain). Restore is journaled
  (upgrade-intent v2, kind=restore) and rolls FORWARD to the verified
  target on reconcile, falling back to the safety snapshot; legacy
  preupgrade snapshots bootstrap genesis nodes by copy (never moved).
  Shipped ungated per the same direction as D101, with the same
  D88-ratification flag. — source: feature-design swarm lens 2.
- D103 [DECIDED] Duplicate app: creates a separate library entry in
  a fresh uuid directory via a verified snapshot -> embedded-restore
  path (integrity/migration rules identical to import), shares the
  source manifestId (install-as-copy precedent), copies tags, does
  not copy safety snapshots or history, re-consents
  permissions/hosts chosen in the dialog (defaulting to the source's
  current approvals), and records a duplicate genesis history node.
  In-page-only storage is disclosed as not copied. — source:
  feature-design swarm lens 8.
- D104 [DECIDED] Pyodide cold-start warmup (mechanism under D86,
  no normative change): the Python CLI host page, immediately after
  py.getSource resolves, posts a preload init (empty code) to its
  worker, which loads Pyodide and posts "warmed" without running user
  code or touching scratch/globals; a Run tap during warmup queues
  its real init behind the warmed message instead of racing a second
  init handler. The runner additionally prefetches the five verified
  Pyodide assets during _prepare for python/hybrid apps, overlapping
  asset load+hash (~600ms of the measured 9.5s fresh boot) with page
  render. Hybrid pages are not preloaded (their blocks execute at
  page load anyway, so the same total work occurs; the asset
  prefetch still applies). Destroy-on-close and per-app origin
  isolation are unchanged; a hidden warm library WebView was
  considered and rejected (realm-bound workers cannot move between
  pages; it would also weaken the destroy-on-close rule). Fresh-boot
  device metering of the warmed path is pending a device (no device
  attached at record time, 2026-12-14). — source: Pyodide swarm
  lenses PY2/PY4 + implementation.
- Stage-8 feature mechanism record (under D93/D94/D95, DC-1..DC-8):
  settings screen replaces the About icon (gear in the library app
  bar; the _showAbout dialog is deleted) with Appearance
  (system/light/dark persisted in Prefs v2, applied at startup via
  themeModeNotifier), Builder (design theme + custom prompts), and
  About sections; 16 design-theme presets plus user custom prompts
  feed the Builder design block, and Optimize/Restyle share one
  _improveFlow; first-launch onboarding (5 pages) gates the library
  on Prefs.onboardingSeen with pause-drain/replay (replay is
  read-only: no intake replay, no auto-run). App management: App
  details (identity rows + async storage sizes; exports estimate by
  filename excluded from the total), display-name rename (manifestId
  untouched; no-manifestId apps warn that future updates match by
  name), and the pure findImportMatch extraction (manifest id wins,
  then exact name, case-insensitive). — source: feature-design swarm
  lenses 1/3/4/8.
