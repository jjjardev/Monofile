# Monofile: Normative Specification

| Field | Value |
|---|---|
| Artifact | Android/Flutter runner for single-file AI-generated apps (.html/.py/hybrid), offline, per-app SQLite |
| Date | 2026-12-12 |
| Status | REVIEW (revision 24: D96 pending Oracle decision; D105 to D112 decided under automode, for ratification) |
| Decisions | 112 (D1 to D112), 2 OPEN (D52 waived D68; D96 pending Oracle) |
| Completeness at draft | 93% |
| Skill version | 0.6.14 |
| Author | Jessie James Jarder (jjjardev) |

<!-- Status lifecycle: DRAFT -> REVIEW -> FROZEN. Set REVIEW at review start; the revision counter increments on each logged revision. -->

## 0. How to Read This Spec

Written for the AI Builder that will implement this artifact. The human reviewer reads to verify intent.

- Status FROZEN means this spec is the single source of truth. Implementation MUST conform or raise a spec query citing a decision number.
- Lines beginning `NOTE:` are Oracle review annotations. The Scribe enumerates every NOTE and revises; the human does not edit normative text directly.
- OPEN markers are unresolved. Do not implement affected areas while OPEN items exist unless the Oracle records a waiver.
- MUST, SHOULD, MAY follow RFC 2119.

## 1. Goals and Non-Goals

### 1.1 Goals
- G-1. A user shares or pastes an AI-generated single-file app and runs it offline on Android with its own private SQLite database. (D1) (D2) (D3) (D4)
- G-2. In the private beta, at least 80% of files generated with the built-in Monofile Builder prompt run on the first try. (D40) (D51)
- G-3. Upgrading an app file never loses user data; failed migrations leave the old version and database untouched and runnable, with one-tap rollback available. (D7) (D34)
- G-4. The built-in prompt kit works with any external AI, in one copy-paste block, so a working Monofile file is produced without needing Monofile installed first. (D6) (D14) (D46)
- G-5. HTML apps run in a hardened per-app WebView sandbox with only the permissioned Monofile bridge exposed. (D5) (D30)
- G-6. Python apps run stdlib-only via Pyodide in a worker, only after passing the cold-start spike gate. (D5) (D16) (D17)
- G-7. The free core is never paywalled for running apps, keeping data, snapshots, rollback, or export; Pro is a one-time purchase. (D10) (D41)
- G-8. The design stays inside Google Play's interpreter/VM exception: no downloaded native or dex code, and no direct Android API exposure to app files. (D18) (D30)

### 1.2 Non-Goals
- NG-1. iOS support is excluded from this artifact. (D1) (D11)
- NG-2. No embedded model, chat, marketplace, or cloud sync is included; generation stays in external AI. (D6) (D11)
- NG-3. No pip or third-party Python packages, and no data-science libraries, are supported. (D5) (D11)
- NG-4. The first release was an HTML-only MVP; Python, HTML-embedding-Python hybrid, and stdlib CLI tool support shipped in later releases after passing the spike gate (D81/D95). Python-embedding-HTML remains a later phase. (D15) (D16) (D24) (D70) (D81) (D95)
- NG-5. Camera, NFC, Bluetooth, and QR integrations are excluded from v1 and arrive one per later release. (D37)
- NG-6. Keystore secret injection into running apps is excluded from v1 implementation and reserved post-MVP. (D31) (D12)
- NG-7. An F-Droid flavour is excluded at day one; Play closed testing is the first channel. (D19)
- NG-8. A Supporter tier is excluded until traction exists; only the $19-to-$29 Pro posture is frozen. (D41) (D10)

Non-goals are decisions too. An artifact without a non-goal list has no boundary.

## 2. Data Model

A Monofile file is exactly one file holding one app; the host MUST detect HTML, Python, or hybrid format from file contents, not from the extension. (D3)

The optional manifest adopts the PWA subset (`id`, `name`, `short_name`, `display`, `icons`, `start_url`) plus Monofile extensions: app `version`, `minHost`, `runtime`, `permissions`, `network`, and `schema` with `version` and an explicit `migrations` list of SQL statements keyed by target version. The migration chain MUST be complete and contiguous from version 0 to `schema.version` and MUST define initial table creation, so a fresh install can build its database by running the full chain in one transaction. (D22) (D27) (D47) (D59)

```json
{
  "id": "com.example.tripsplit",
  "name": "Trip Split",
  "version": "1.2.0",
  "minHost": "1.0",
  "runtime": ["html", "python"],
  "permissions": ["notifications"],
  "network": { "mode": "deny", "allowlist": [] },
  "schema": {
    "version": 3,
    "migrations": [
      { "to": 3, "sql": "ALTER TABLE expenses ADD COLUMN currency TEXT DEFAULT 'USD';" }
    ]
  }
}
```

Every Monofile Builder-generated file MUST carry a header comment block stating intent, app id and version, schema version, declared permissions and network mode, and a changelog line; this header is the in-file contract the upgrade flow reads. (D43) (D45)

The host-assigned UUID is the authoritative identity, stored host-side; a manifest `id` is only a claim about identity. When an imported file's claimed id or name matches an existing app, the host MUST show provenance (source, first-seen content hash) and require explicit confirmation of upgrade-versus-install-as-copy; it MUST never silently overwrite or silently duplicate. Files without a manifest id receive a fresh host UUID. (D23) (D56)

Each app owns exactly one private SQLite database file inside host-private storage, unreachable by other Monofile apps. (D4)

Snapshots MUST prefer SQLite's online Backup API; `VACUUM INTO` MAY be used only when SQLite >= 3.27 is feature-detected, otherwise checkpoint-and-close copy is used. The host MUST never raw-copy a live WAL-mode database file as a snapshot, MUST serialize all access through one writer connection, and MUST retain the last 5 snapshots or 90 days (whichever prunes first), never pruning the newest pre-upgrade snapshot. (D7) (D27) (D60) (D64)

A file without a manifest still runs with no permissions and simple storage; absence of a manifest MUST NOT be a hard error. (D3) (D22)

Export-with-data MUST produce one file containing the code plus an embedded data block: base64-encoded SQLite snapshot between fixed versioned delimiter lines carrying the block version, SHA-256 of the decoded bytes, and decoded byte length. Import MUST verify length and checksum before use and MUST reject on mismatch. Export-without-data MUST produce the code file alone. (D28) (D9) (D58)

Hybrid detection follows the canonical form: an HTML file embedding a Python script block is a hybrid app; a Python file embedding marked HTML blocks is recognised but implemented in the later phase. (D24) (D3)

## 3. Normative Behavior

### 3.1 Intake and library
3.1. Shared files, shared text, and pasted content MUST all land on the same confirm-and-run sheet showing source, content hash, detected format, and any manifest nutrition label before first run. Payloads arriving via intents MUST be treated as untrusted: copied into private staging, with no URI grants retained after import. (D36) (D8) (D67)
3.2. The library MUST present apps as a list sorted by last-opened (then name), with search over name and tags, explicit tags, version, and an auto-captured thumbnail from first run. (D38) (D67)
3.3. Deleting an app MUST delete its database and snapshots only after explicit confirmation. (D4) (D7)

### 3.2 HTML runtime and sandbox
3.4. HTML apps MUST run in a per-app WebView profile with a per-app data-directory suffix and no shared cache, cookies, IndexedDB, or storage between apps; the WebView MUST be destroyed when the app closes. (D30) (D4) (D67)
3.5. App content MUST be served through request interception on a unique per-app origin (scheme/host derived from the app UUID); a single shared asset origin MUST NOT be used as a trust boundary, and `file://` loading of app content MUST NOT be used. (D30) (D53)
3.6. The JS bridge MUST use the modern WebMessageListener API with an origin allowlist tied to the per-app origin, and every bridge instance MUST carry an unforgeable per-instance token validated host-side on each message; the legacy unrestricted `JavascriptInterface` MUST NOT be used. (D30) (D53)
3.7. File access and content access in app WebViews MUST be disabled and MUST NOT be re-enableable by app content. (D30)
3.8. Navigation and subresource loads outside the app origin and the approved network allowlist MUST be blocked by default. Each app WebView MUST receive an injected strict CSP denying remote script execution and `object`/`base`, with `connect-src` limited to approved hosts (covering fetch, WebSocket, and workers); Safe Browsing MUST be enabled. (D29) (D30) (D57) (D67)

### 3.3 Bridge API
3.9. JS database access MUST go through `monofile.db.query(sql, params)` returning materialised rows, with bound parameters and exactly one statement per call. Only SELECT/INSERT/UPDATE/DELETE statements MAY reach the database through the bridge; DDL is reserved to host-run migrations, and ATTACH, PRAGMA, VACUUM, and transaction-control statements MUST be denied. The host MUST verify single-statement shape by prepare-and-tail inspection before execution. (D25) (D54)
3.10. The bridge surface is fixed by signature: `monofile.db.query(sql, params)`; `monofile.kv.get(key)` / `kv.set(key, value)` / `kv.delete(key)` in a per-app namespaced store; `monofile.notify(title, body)` when permitted; host-mediated `monofile.pickFile()` and `monofile.exportText(filename, text)` via the system picker; and, for Python/hybrid apps, the host-rendered dialog surface `monofile.ui.text_input/button/slider/table/chart` reached only through the §3.11 relay session (host-rendered dialogs, no new Android-API exposure). The host MUST NOT expose raw Android APIs beyond this surface. (D5) (D37) (D8) (D63) (D94)
3.11. Python MUST reach storage only through a page-side relay shim forwarding worker messages to the host bridge under a per-run session token; the protocol MUST include begin/commit/rollback session calls and atomic `executemany` (host transaction loop), and Python MUST NOT own a separate database file or direct window/fetch access. (D26) (D55)
3.12. Declared permissions MUST be shown before first run, MAY be revoked per app at any time, and an update adding a permission MUST re-ask before the new permission takes effect. (D8)
3.13. v1 permissions are limited to notifications, share intake, and the system file picker; any other capability request MUST be denied. (D37)

### 3.4 Network and secrets
3.14. Network access MUST default to deny; a manifest may declare a host allowlist, and the user MUST approve it per app before any network call proceeds. (D29)
3.15. User API keys MUST live in the Android Keystore, MUST never be exported, and MUST never be placed inside app files; the post-MVP secrets proxy MUST use opaque handles so plaintext keys never enter app JS/Python memory. (D12) (D31)

### 3.5 Safe upgrades
3.16. On upgrade the host MUST quiesce bridge writes, snapshot the database, dry-run the declared migrations on the copy inside a transaction, then pass both `integrity_check` and `foreign_key_check` plus a schema diff before resuming writes and applying anything. (D7) (D27) (D60)
3.17. The host MUST show a plain-language summary of schema changes before applying an upgrade, and MUST keep at least the pre-upgrade snapshot for one-tap rollback. (D7) (D45)
3.18. A failed migration MUST be all-or-nothing: the migrated copy is discarded and the old app version and database remain runnable and untouched. (D34)

### 3.6 Errors and watchdog
3.19. JS and Python errors MUST surface in an on-screen console with line numbers where available, and failed external resources MUST be flagged rather than failing silently. (D5) (D33)
3.20. Logs MUST stay local unless the user explicitly exports them, and exports MUST redact database row values by default; no log or usage data may be uploaded by the host. (D33) (D2) (D67)
3.21. A JS app unresponsive for 10 seconds MUST trigger a kill prompt. Python MUST fail a run that executes 10 seconds synchronously without yielding through the relay, and the worker MUST be terminated at a 256 MB memory cap (the spike may lower either value; raising requires a recorded decision amendment); both values MUST be documented in the prompt tail. (D35) (D64)

### 3.7 Monofile Builder prompt kit
3.22. The in-app prompt kit MUST offer copy or share of one single copy-paste block per variant, with a shared core plus short runtime tails, word-budgeted at about 1500 words. (D14) (D46) (D42)
3.23. User-facing product copy and prompt text MUST call the concept "Monofile Builder" and MUST NOT use the name TAM or TAM jargon. (D50) (D51)
3.24. The prompt MUST require the header contract block, forbid undeclared network/permissions, interpolated SQL, pip imports, persistent `localStorage` app data, and silent data-dropping migrations. (D43) (D44) (D29) (D25)
3.25. The prompt MUST instruct the external AI to close with pass/fail self-gate lines covering: parses, no undeclared network or permissions, parameterized SQL only, data-preserving migration, handled error states. (D44)
3.26. The prompt MUST include one tiny complete worked example (counter or todo with database access plus one migration). (D49)
3.27. The prompt MUST carry a version stamp, and generated manifests MUST declare `minHost` (the manifest is authoritative; the file header mirrors it). The host MUST compare dotted versions numerically with zero-padding and MUST block installation when `minHost` exceeds the host version, with a plain-language update message. (D47) (D62)
3.28. The prompt MAY instruct the external AI to ask at most 3 forced-choice questions before coding, and only when intent is ambiguous. (D48)
3.29. The "Improve this app" variant MUST embed the current header, manifest, and real schema, and MUST default to schema-only (sample rows only on opt-in) plus the upgrade protocol of plain-language diff, migration, and version bump. (D45) (D32)
3.30. New-HTML and Improve shipped in v1. The New-Python and Hybrid tails ship with the gated Python phase; the D81 spike gate passed and the prohibition on offering them while absent is lifted (D95). They MUST be offered only while the corresponding runtime is present and passing its gate. (D15) (D46) (D81) (D95)

### 3.8 Python phase (gated)
3.31. Python MUST execute as Pyodide (CPython-to-WASM) inside a module worker, stdlib subset only, with threading/sockets/ssl-class limitations documented in the prompt tail. Stdlib CLI tools are supported in one-shot mode (section 3.8 CLI rules below); curses/TTY programs, subprocess, and network sockets remain unsupported. (D17) (D5) (D70) (D71) Host-mediated fetch for Python is provided by D82 (`monofile.net.post`/`sleep`, approved-hosts only); Python itself still has no sockets.
3.32. The Pyodide payload MUST be bundled hash-pinned in the AAB or delivered via Play Asset Delivery, unpacked once per payload version and integrity-verified (SHA-256 manifest) before first use per host version; the host MUST NOT fetch runtime code from a private CDN. (D18) (D67)
3.33. Python MUST be feature-gated on WebView WASM/module-worker support; on unsupported WebViews the file MUST fail with a plain-language console message, never a crash. (D21) (D16)
3.34. Python ships only if the spike records steady-state cold-start under 5 seconds and acceptable memory on a named mid-range Android device, with the exact device model, Android version, and WebView version recorded in the evidence bundle; first-use payload preparation time MUST be measured and reported separately. The spike MUST additionally pass a CLI smoke test (stdlib argparse tool reading stdin, writing stdout, and writing one row through the bridge) on the same device. Otherwise Python (including CLI support) defers to a later release. (D16) (D39) (D61) (D65) (D77)

### 3.9 Distribution and business rules
3.35. A CLI run MUST be one-shot: the run-options sheet supplies argv (shell-split text field) and a stdin source (pasted text or picker/share file read to EOF); the environment MUST be fixed and minimal with no host environment leakage; no terminal session state persists between runs. (D71) (D72) (D75)
3.36. CLI stdout and stderr MUST render in a scrollable console pane with ANSI escape sequences stripped, MUST offer a save-output-as-file action, and MUST preserve partial output when a run fails. (D73) (D76)
3.37. CLI tools MUST run against a per-run in-worker scratch filesystem seeded only by picker/share input files; outputs leave the scratch filesystem only through explicit save/export actions, and persistent data MUST go through the bridge database only. (D74) (D26)
3.38. On exit the host MUST map the tool's `SystemExit` code to a finished banner (0 shows success with duration, non-zero shows error), MUST show uncaught Python exceptions as tracebacks in the pane, and MUST treat stdin reads past the supplied EOF as EOF, never silently blocking forever. (D76) (D72)

3.39. Releases MUST go through Play closed testing before production, and production submission MUST include a documented Play dynamic-code policy review against the interpreter exception; the host MUST NOT charge for running apps, keeping data, snapshots, rollback, or export. (D19) (D41) (D10) (D61) Signed GitHub sideload releases (RELEASE.md, tags v1.0.0+) are the pre-production/development channel and do NOT by themselves satisfy this clause; the Play closed-testing-then-production sequence remains mandatory for the Play channel. (D97)
3.40. The runner core MUST be licensed Apache-2.0 with the Pro/Play flavour kept separate from the open core. (D20)
3.41. The host MUST NOT launch publicly under the name Monofile until trademark and collision clearance completes (see section 10). (D13)
3.42. The console MUST offer two explicit copy-for-AI actions: full-context (Improve prompt with current file, header, manifest and real schema, plus the full console log) and context-light (short diagnose-and-fix prompt plus the full console log, for an AI that already has the file in context). Both MUST copy only on explicit user tap, MUST NOT include sample row data, and MUST NOT be sent anywhere automatically. (D78) (D79) (D80)
  3.43. The host MUST NOT bundle sample apps in the APK. The empty-library state MUST point the user at example apps in the Monofile Apps depository (jjjardev/monofile-apps) with working open/paste paths in-app; example files install only through the standard confirm-and-run intake with the nutrition label shown (explicit user tap plus host approval), never silently auto-installed or auto-approved. (D92)
  3.44. The prompt kit MUST offer a Convert variant that turns an existing HTML, Python, or hybrid file into Monofile format: it embeds the user-pasted source file, requires header + manifest + migrations, translates localStorage/IndexedDB/file storage to the bridge database, declares exactly the source network hosts (remote scripts/styles inlined), restricts Python to stdlib with the one-shot CLI contract, preserves behaviour, and ends with a user conversion-notes slot. (D84)

## 4. Error-Handling Matrix

| Condition | Required behavior | Decision |
|---|---|---|
| Shared file is unparseable or has no manifest | Run with no permissions and simple storage, or refuse with a plain-language reason on the confirm sheet; never crash | (D3) (D22) |
| Migration dry-run fails integrity or foreign-key checks | Discard migrated copy, keep old version and DB runnable, show what failed | (D7) (D27) (D34) |
| Upgrade adds a permission | Block until user re-approves the nutrition label | (D8) |
| Network call to undeclared host | Block the request and flag it in the console | (D29) (D30) |
| JS unresponsive 10 seconds | Prompt to kill the app; killing loses only unsaved in-page state, never committed DB rows | (D35) (D4) |
| WebView renderer process dies | Report the crash in-app with the app's data intact; restart only on user action | (D30) |
| File's `minHost` exceeds host version | Block installation with a plain-language update message; never warn-and-run | (D47) (D62) |
| Python on unsupported WebView or failed spike | Plain-language unavailable message; HTML apps unaffected | (D21) (D16) |
| Database snapshot cannot be produced | Abort the upgrade before any change; old version keeps running | (D7) (D27) |
| CLI tool reads stdin past supplied EOF | Reads behave as EOF (`EOFError` surface in pane); the finished banner still reports the exit outcome | (D72) (D76) |
| Empty library / no apps yet | Show the empty state with the copy-prompt call to action | (D38) (D6) |
| Disk full during snapshot, migration, or save | Abort the operation before any change commits, show a plain-language out-of-space message; old version and database remain intact | (D66) (D34) |
| Exported data block fails length or SHA-256 verification | Reject the import with a corrupt-data message; existing apps untouched | (D66) (D58) |

## 5. Architecture

Component boundaries are normative; internal package layout is the Builder's choice within these boundaries.

```
Flutter shell (library / runner / console / settings / prompt kit / permission sheets)
  |
  +-- WebView host -- WebViewAssetLoader origin --> per-app profile WebView (HTML apps)
  |       +-- WebMessageListener bridge (origin allowlist) --+
  +-- Native SQLite service (single writer, one DB file per app) <+
  |       +-- snapshot / dry-run / apply / rollback engine
  +-- Prompt kit (static versioned text assets: core + runtime tails)
  +-- Phase 2: Pyodide worker inside WebView, payload from AAB / Play Asset Delivery
```

- The Flutter shell MUST own library, runner, console, settings, prompt kit, and permission-sheet UI. (D1) (D38)
- The WebView host MUST serve each app from its own unique intercepted origin and profile, MUST validate the per-instance bridge token, MUST inject the strict CSP, and MUST own navigation/network blocking. (D30) (D29) (D53) (D57)
- The native SQLite service MUST be the single writer for every app database and MUST own snapshots, dry-runs, and rollback. (D4) (D27) (D7)
- The prompt kit MUST ship as versioned static text bundled with the host so the in-app copy always matches the supported bridge. (D46) (D47)
- The Python worker MUST run Pyodide off the UI thread inside the WebView, MUST talk to storage only through the relayed bridge, and MUST power the CLI run-options/capture surface (argv, pre-supplied stdin, pane output). (D17) (D26) (D70) (D75)

## 6. Locked Decisions Log

Full entries live in `decisions.md`; this index is what reviewers quote when annotating: "NOTE on D14: ..."

- D1 [INFERRED] Android app built with Flutter; iOS out of scope
- D2 [INFERRED] Fully offline core, no account, no telemetry, no Monofile server
- D3 [INFERRED] One file is one app (.html, .py, or hybrid); format detected by content, not extension
- D4 [INFERRED] Each app has its own private SQLite database; no app can read another's data
- D5 [INFERRED] HTML runs in sandboxed WebView with DB bridge; Python is stdlib-only with a built-in helper module
- D6 [INFERRED] Built-in prompt targets external AI; no model or chat embedded in Monofile
- D7 [INFERRED] Upgrades snapshot DB, dry-run migration, integrity-check, summarise, apply, offer one-tap rollback; any data loss is a release blocker
- D8 [INFERRED] Manifest shown as nutrition label before first run; permissions revocable; updates adding permissions re-ask
- D9 [INFERRED] Export is one self-contained file, with or without data; backup via Android system file picker to user-owned storage
- D10 [INFERRED] Free core (never charge for running apps, keeping data, or offline use); one-time Pro purchase; no subscriptions
- D11 [INFERRED] Out of scope: iOS, marketplace/store, cloud sync, pip/third-party Python packages, data-science libraries
- D12 [INFERRED] User API keys live in Android Keystore, never exported and never inside app code
- D13 [DECIDED] Product name remains Monofile; trademark clearance remains a pre-launch gate, fallback name not yet chosen
- D14 [DECIDED] Built-in prompt embeds a light streamlined TAM: one single-file copy-paste block for external AI, no separate spec files
- D15 [DELEGATED] V1 scope: HTML-only MVP first; Python gated fast-follow API/runtime, hybrid python-embedding second
- D16 [DELEGATED] Python spike gate: if cold-start >=5s or memory breaks on mid-range device, Python defers rather than ships slow
- D17 [DELEGATED] Python engine: Pyodide CPython-to-WASM in a worker, behind spike gate
- D18 [DELEGATED] Python runtime bundled hash-pinned (AAB/Play Asset Delivery); no runtime download from a private CDN
- D19 [DELEGATED] Primary channel: Play closed testing then production; F-Droid flavour not day-one
- D20 [DELEGATED] License: Apache-2.0 open-core runner; Pro/Play flavour stays separate
- D21 [DELEGATED] minSdk 26; Python feature-detects WebView >=88/WASM module workers, HTML runs on older WebViews
- D22 [DELEGATED] Manifest adopts PWA subset (id/name/display/icons/start_url) plus Monofile extensions (version, permissions, network, schema/migrations)
- D23 [DELEGATED] App identity: manifest id if present else host-assigned UUID; name-match on re-share prompts upgrade-existing
- D24 [DELEGATED] Hybrid canonical form: HTML embedding text/python block; py-embedding-HTML implemented second
- D25 [DELEGATED] HTML DB bridge: monofile.db.query(sql, params), single statement, parameterized only, no interpolation/multi-statement DDL from JS
- D26 [DELEGATED] Python DB access via same bridge to native SQLite; Python owns no DB file
- D27 [DELEGATED] Migrations: manifest schema.version + explicit SQL list; dry-run on snapshot copy in a transaction before apply
- D28 [DELEGATED] Export-with-data: one file = code plus embedded SQLite snapshot data block
- D29 [DELEGATED] Network deny-by-default; manifest host allowlist plus per-app user approval
- D30 [DELEGATED] WebView isolation: per-app profile/data-dir, WebViewAssetLoader HTTPS origin, WebMessageListener origin allowlist, file/content access off, no shared storage
- D31 [DELEGATED] Secrets proxy (Keystore keys injected by host, opaque handles): designed now, implemented post-MVP
- D32 [DELEGATED] Improve-this-app prompt: schema only by default; sample rows opt-in
- D33 [DELEGATED] Errors/logs: local opt-in export only, nothing uploaded
- D34 [DELEGATED] Upgrade failure all-or-nothing: old version and DB untouched and runnable after failed migration
- D35 [DELEGATED] Watchdog: JS unresponsive 10s prompts kill; Python wall-clock/memory caps surface console errors
- D36 [DELEGATED] Intake v1: shared file/text and paste all land on a confirm-and-run sheet
- D37 [DELEGATED] Permissions v1: notifications, share intake, system picker only; camera/NFC/Bluetooth/QR one per later release
- D38 [DELEGATED] Library v1: list with search, tags, version, auto-thumbnail from first run
- D39 [DELEGATED] Targets: HTML cold-start <2s; Python <5s subject to spike gate
- D40 [DELEGATED] Validation order: HTML MVP plus 20-tester private beta before pre-order push
- D41 [DELEGATED] Pricing posture: $19 launch to $29 Pro; Supporter tier deferred until traction; snapshots/rollback/export free forever
- D42 [DELEGATED] Light-TAM prompt scope: codegen contract only (intent, manifest/schema, build one file, self-gate), no project-management interview ceremony
- D43 [DELEGATED] Every generated file carries a mandatory header comment block: intent, id/version, schema version, permissions/network, changelog
- D44 [DELEGATED] Prompt requires AI self-gate pass/fail lines before delivering a file (parses, no undeclared network/permissions, parameterized SQL, data-preserving migration, handled error states)
- D45 [DELEGATED] Improve protocol: read header+manifest, plain-language diff summary, migration plus version bump, never silently drop columns/data
- D46 [DELEGATED] Prompt length cap about 1500 words, one copy-paste block; variants share one core plus short runtime tail
- D47 [DELEGATED] Prompt carries a version stamp; generated manifest declares minHost; host warns or blocks incompatible files
- D48 [DELEGATED] External AI may ask at most 3 forced-choice questions before coding, and only when intent is ambiguous
- D49 [DELEGATED] Prompt includes one tiny complete worked example (counter/todo with DB plus one migration)
- D50 [DECIDED] Light-TAM concept is rebranded in Monofile-native user-facing language; user-facing prompt and product copy use no TAM name/jargon (term itself still to be chosen, pure preference)
- D51 [DECIDED] Rebranded prompt concept is named "Monofile Builder" in all user-facing copy
- D52 [OPEN] Trademark clearance for "Monofile" (USPTO/EUIPO/WIPO, Play/GitHub/domain collision check) unverified; production launch under this name is gated on it
- D53 [DECIDED] Per-app WebView isolation uses a unique per-app origin plus an unforgeable per-instance bridge token validated host-side; a shared origin is never the trust boundary; storage isolated per app profile/process
- D54 [DECIDED] Bridge SQL is statement-allowlisted (SELECT/INSERT/UPDATE/DELETE only, single statement verified, bound params); DDL is migrations-only; ATTACH/PRAGMA/VACUUM and transaction control are denied to app code
- D55 [DECIDED] Python worker reaches the bridge only via a page-side relay shim with a session token; protocol adds begin/commit/rollback session calls and atomic executemany; direct window/fetch access from the worker is denied
- D56 [DECIDED] Host UUID is authoritative identity; manifest id is a claim: any identity/name match on import requires explicit user confirmation showing provenance; never a silent overwrite
- D57 [DECIDED] A strict CSP is injected per app WebView: remote script execution denied, connect-src limited to approved allowlist (covers fetch/WebSocket/workers), object/base denied
- D58 [DECIDED] Export data block is base64 SQLite snapshot with versioned delimiter lines carrying SHA-256 and byte length; import must verify both before use and reject on mismatch
- D59 [DECIDED] Manifest schema must define initial creation; migration chain must be complete and contiguous from version 0 to schema.version; fresh installs run the full chain in one transaction
- D60 [DECIDED] Upgrades quiesce bridge writes before snapshot/dry-run/apply; snapshot prefers the SQLite Backup API, VACUUM INTO only when SQLite >=3.27 is feature-detected, else checkpoint-and-close copy; single serialized writer connection
- D61 [DECIDED] Production release requires a documented Play dynamic-code policy review; performance gate splits first-use payload preparation (measured/reported) from steady-state Python cold-start (<5s)
- D62 [DECIDED] minHost is authoritative in the manifest, compared numerically with zero-padding; greater than host version blocks install (no warn-and-run); header mirrors manifest
- D63 [DECIDED] Bridge surface is frozen by signature: db.query, kv get/set/delete, notify, host pickFile/exportText, Python monofile helper, and hybrid js-py calls via the relay session
- D64 [DECIDED] Numeric defaults: Python synchronous slice 10s without relay yield fails the run, worker memory cap 256MB (spike may lower, never raise silently), keep last 5 snapshots or 90 days whichever prunes first, never prune the newest pre-upgrade snapshot
- D65 [DECIDED] AC-2 metric defined (attempt = first import of a Builder-generated file; success = reaches first screen and completes a save+reload smoke workflow with no host edits; denominator = all logged attempts with n reported); spike gate must record exact device model/Android/WebView version in evidence
- D66 [DECIDED] Error matrix gains disk-full (abort upgrade/save, old version intact) and corrupt-export-checksum (reject import) rows
- D67 [DECIDED] Performance/hardening set: Safe Browsing on, shared intents staged privately and treated untrusted, log exports redact row values, WebViews destroyed on app close, Python payload unpacked once per payload version with integrity re-verified, library sorts last-opened first then name, touch targets >=48dp with TalkBack labels
- D68 [DECIDED] Freeze waiver for D52: waived for v1 because trademark clearance gates production launch (D52/D13; cross-ref corrected rev15/D98), not closed testing or the Stage 2 build
- D69 [DECIDED] Author attribution corrected to Jessie James Jarder (jjjardev); metadata only, no normative change
- D70 [DECIDED] Python CLI tool support added by amendment, standard-library only; curses/TTY, subprocess, pip, sockets, threading remain unsupported
- D71 [DELEGATED] CLI execution is one-shot per run: argv in, pre-supplied stdin, captured stdout/stderr, exit banner, no session state between runs
- D72 [DELEGATED] CLI stdin is pre-supplied whole (paste or picker/share file) read to EOF; interactive prompts are steered to helper UI
- D73 [DELEGATED] CLI stdout/stderr render in a scrollable console pane with ANSI stripped, plus save-output-as-file action
- D74 [DELEGATED] CLI filesystem is a per-run in-worker scratch FS seeded only by picker/share input files; results harvested by explicit save/export; database only via bridge
- D75 [DELEGATED] CLI argv comes from a run-options sheet (shell-split text field) plus stdin source; environment is fixed minimal with no host env leakage
- D76 [DELEGATED] CLI exit mapping: SystemExit code drives finished banner (0 success+duration, non-zero error); uncaught exceptions show traceback; partial stdout always preserved
- D77 [DELEGATED] CLI support joins the Python phase-2 spike gate with a CLI smoke test (argparse tool, stdin-to-stdout transform, one bridge DB row) on the named device
- D78 [DECIDED] Console offers copy-for-AI actions pairing the log with a prompt, in two forms: full-context and context-light
- D79 [DELEGATED] Full-context copy = Improve prompt (current file + header + manifest + real schema, no sample rows) plus the full console log, copied on explicit user tap only
- D80 [DELEGATED] Context-light copy = short diagnose-and-fix prompt (app name/version/schema line only, assumes the AI already has the file in context) plus the full console log, copied on explicit user tap only

- D81 [DECIDED] Python spike outcome recorded: TECNO KL6 / Android 14 / WebView 159; first-load 9.4s (reported separately per PT-2), warm steady-state run 0.2s; AC-14 CLI smoke passes end-to-end including one bridge DB row per run (3 rows verified in app.db). Pyodide 314.0.8 pinned (assets/pyodide/SHA256SUMS.txt) with run_sync relay; hybrid runtime remains phase-later
- D82 [DECIDED] Python network via host-mediated monofile.net.post/sleep only, approved-host allowlist enforced host-side (no Python sockets); approved hosts may also serve images (CSP img-src follows the approved list)
- D83 [DECIDED] Bundled first-use sample: Isekai Indexer (hybrid UI + CLI port) ships in assets/samples; empty-library state offers install through the standard intake confirm (tap + nutrition-label approval), never auto-installed (superseded by D92)
- D84 [DECIDED] Builder Convert variant: paste an existing HTML/Python/hybrid file and get a prompt that converts it to Monofile format (header, manifest, bridge storage, declared hosts, stdlib-only Python), ending with a user notes slot
- D85 [DECIDED] PT-4 deviation accepted for closed testing: Pyodide ships hash-pinned inside the AAB base and is SHA-256-verified at runtime before first serve (fail-closed), instead of Play Asset Delivery; PAD deferred to production packaging. Play dynamic-code policy review documented in PLAY_POLICY_REVIEW.md before production submission (D61). Console JS errors carry line numbers via shim error listeners; bridge log lines never include parameter values (D67 redaction)
- D86 [DECIDED] Sandbox mechanism equivalence recorded (unique per-app origin + interception + token-validated handler + disabled shared storage, in lieu of the literal §3.2 mechanisms the plugin does not expose); 256 MB worker cap remains watchdog-enforced (deviation); PT-2 steady-state uses the reused-worker measurement with fresh-session boot recorded as first-use preparation
- D87 [DECIDED] Stage-0 security hotfix (production-polish program): bridge/migration SQL screening runs on comment-stripped text via one lexer handling all four SQLite quoting styles, closing the verified `"readfile"/*x*/(` bypass (allowlist returned true pre-fix; rejected on-device post-fix) and comment-forged WITH targets; `pragma_*` functions denied; hex-IP hosts rejected; host logs scrub bound-parameter values (D85), flatten app-supplied newlines, drop URL query strings; reads truncate at 10,000 rows, kv caps at 1 MB, SQL caps at 1 MB. Notification permission awaited before posting. Intake accepts content:// only. App data excluded from Auto Backup/device transfer (export is the sole backup path, D2). Release builds fail closed without key.properties absent the CI opt-in. Mechanism hardening under D54/D67, no normative change
- D88 [DECIDED] Production monetization confirmed per idea.md and D10/D41: free core forever (running apps, data, snapshots, rollback, export never paywalled); Pro is a one-time Play Billing purchase ($19 launch to $29), offline-verified, no account, gating only Pro features (full version history, vault encryption, scheduled backup, encrypted device transfer, app diffing, widgets, theming). Billing implementation joins the pre-production program; free-only production launch rejected. Supporter tier deferred until traction (D41)
- D89 [DECIDED] Pyodide delivery for production: hash-pinned payload stays in the AAB base (D85 deviation extended to production). Identical behavior for GitHub sideloads, no download step against the offline first-run promise, fail-closed SHA-256 serving retained; ~13.5 MB accepted. PAD revisited only on install-conversion evidence; any move re-runs the D61 policy review
- D90 [DECIDED] Crash-safe upgrade mechanism (Stage-1, under D7/D34/D60): migrations run on a copy of the integrity-verified snapshot; the swap (db file via temp+rename, code via temp+rename, then metadata) is bracketed by a per-app intent journal file written before the swap and cleared after the metadata save; startup reconciliation rolls back any leftover journal from its snapshot. A store-level quiesce refuses bridge calls for the app while upgrade/rollback runs. Snapshots are created via temp+rename for both files and integrity-verified before counting; rollback pre-validates its snapshot. Mechanism only, no normative change
- D91 [DECIDED] Unified intake cap 32 MB across picker, paste and share intents, counted during the read on every path, with overflow surfaced as a plain-language dialog (never a silent drop). Export-with-data files above the cap require a future streaming decode; the cap is a documented product limit until then. Embedded-data blocks that are present but incomplete reject the import (D58/D66); embedded databases are magic+integrity validated and schema-bounded before stamping
- D92 [DECIDED] Sample transfer (production-polish, owner-directed): the bundled Isekai Indexer sample is removed from the Monofile APK/repo and transferred byte-identical to the Monofile Apps depository (jjjardev/monofile-apps, apps/isekai-indexer/, paired hybrid UI + CLI sharing id/schema v12). §3.43 is rewritten: no bundled samples; the empty-library state points at the depository and offers in-app open/paste paths; depository files install only via the standard confirm intake. Supersedes D83
- D93 [DECIDED] Stage-2 UX system recorded (mechanism/presentation under DC-1..DC-8, no normative change): extracted theme with design tokens and Material You dynamic colour (branded-seed fallback, dynamic_color pinned 1.7.0 for this toolchain); 48dp minimums enforced in button themes; nutrition label as icon rows with human glossary labels (formatLabel/permissionLabel) and collapsed provenance; one permission conversation with persisted 7-day Ask-later snooze (permissionsAskedAtMs); error dialogs lead plain and collapse raw details; Builder reordered New-first with an in-app idea dialog (idea replaces the placeholder, prompt still ends with the user's text), real Manifest.toJson() serialization shared by Improve and console copy (single user slot in full-context copy, always-full log regardless of the Errors-only filter), shared enumerated self-check list across variants, hybrid worked snippet; console sheet is log-first with coloured error lines and confirmed Clear; Back walks WebView history before popping; WebView Semantics wrapper removed; fullscreen chrome auto-hides (3s) and reappears on tap; staged delete with 5s Undo; empty state shows version line, hideable search, semantic step rows. Splash uses bitmap launch backgrounds (API-31 SplashScreen styles reverted: resource linking fails on android:style/Theme.SplashScreen under this AGP/compileSdk pairing, verified on-device build)
- D94 [DECIDED] Python bridge surface completion: monofile.ui.text_input/button/slider/table/chart enumerated in §3.10 as host-rendered dialogs under the D63/D55 relay umbrella; PLAY_POLICY_REVIEW re-run recorded (rev15)
- D95 [DECIDED] Python spike gate passed (D81): §3.30 prohibition lifted, NG-4/D81 restated: HTML-embedding-Python hybrid shipped; py-embedding-HTML remains later phase (rev15)
- D96 [OPEN] Sandbox equivalence promotion to normative text (§§3.4–3.8/§5 outcome restatement, Safe Browsing disposition, watchdog-not-RSS cap, js-module residual): mechanism fixes landed (pinned dom/database storage off, safeBrowsing pinned on), normative restatement awaits explicit Oracle acceptance of relaxed MUSTs
- D97 [DECIDED] Distribution channel semantics: signed GitHub sideload tags v1.0.0+ are the pre-production/development channel (RELEASE.md process); Play closed testing → production (§3.39) remains the mandatory Play sequence and is not satisfied by sideload tags
- D98 [DECIDED] Decision-log errata (append-only): D83 superseded by D92; D85 production deferral superseded by D89; D50 term resolved by D51; D68 gate ref corrected to D52/D13; revision-heading map Rev11→Rev14→Rev13→Rev12 with Rev5/Rev10 headings folded into neighbours; §6 index restored to numeric order at rev15
- D99 [DECIDED] Staged-delete undo window extended 5s→15s (purge at 16s) so TalkBack/switch users can operate Undo (mechanism under DC-7/D93; amends D93 timing only). Recorded under Oracle automode instruction 2026-12-14, for Oracle ratification
- D100 [DECIDED] Community example-apps browse: fixed-host, payment-free browse of jjjardev/monofile-apps through the standard intake confirm flow; nothing auto-installs (amends the NG-2 reading)
- D101 [DECIDED] Encrypted backup (.monofile.bak): PBKDF2-HMAC-SHA256 plus AES-256-GCM envelope; wrong password and tampering are indistinguishable; shipped ungated with the D88 tension flagged for the Stage-9 billing round
- D102 [DECIDED] Visual Git version history: append-only restore nodes (newest 30 and at most 96 MiB per app), journaled restore that rolls forward; shipped ungated with the same D88 flag
- D103 [DECIDED] Duplicate app: separate library entry via verified snapshot restore, shared manifestId, re-consented permissions and hosts, duplicate genesis node
- D104 [DECIDED] Pyodide cold-start warmup: CLI host page preloads an empty init and queues the first real run behind it; runner prefetches verified assets during prepare; hidden warm WebView rejected
- D105 [DECIDED] Batch-2 feature set: guided Python CLI with embedded help and Copy output, Builder guidebook, QnA mode, library grid and pin, runner Improve action, export discoverability, dialog inset caps (rev17)
- D106 [DECIDED] Polish-round punctuation: new decision entries carry no em dash in entry text; the structural source suffix keeps the em dash form the spec verifier requires; live text (app strings, prompts, public docs) carries zero em dashes. Entries D1 to D105 unchanged.
- D107 [DECIDED] Production name decided: EntireFile (Oracle, 2026-12-15). Rename execution deferred to the launch gate (code, package, markers unchanged until then; checklist in NAME_RESEARCH.md). Trademark clearance for EntireFile remains required before production launch.
- D108 [DECIDED] BYOK in-app agent pilot authorized (amends NG-2/D6 for the host only): user key at user direction, prompt kit assembly reused verbatim, host verification with up to 2 repair rounds, no server or proxy, nothing auto-installs. Production gates: Keystore persistence review, Play re-review, Data safety update, EntireFile clearance, measured baseline. Prototype keys stay in memory only.
- D109 [DECIDED] Template-first creation and spoken wizard removed as scope creep (Oracle, 2026-12-15): template presets, wizard, Listen buttons, and the TextToSpeech engine are deleted; the agent prototype and all other Wave A and Wave B features stay.
- D110 [DECIDED] BYOK agent prototype preset, qualified by D111: the prototype create dialog is intended to open on the DeepSeek preset (deepseek-flash) with thinking configurable, defaults on/high; one real-key New HTML generation was device verified (Bacolod Daily Weather v1.0.0, installed deny-all); Keystore persistence is wired in the prototype, not production reviewed; agent flows beyond New HTML are not built; D108 production gates stand.
- D111 [DECIDED] D110 qualification plus configurable API configuration: thinking toggle and effort, max tokens (256 to 65536, default 8192), reply timeout (60 to 600, default 180), and custom URL persist as one non-secret snapshot; presets carry only base URL and default model; temperature not exposed; custom endpoint keys stay session-only.
- D112 [DECIDED] Agent route authorized inside New HTML, New Python, and New Hybrid dialogs only (copy-paste remains the default route on every open): agent route forces QnA off, design picker stays on both routes, Python and hybrid candidates are not executed during checks and the result dialog says so. Improve, Convert, and Console Fix agent routes remain copy-paste until their own slices.

## 7. Acceptance Criteria

- AC-1. Given a Monofile Builder-generated HTML todo file shared into the app, when the user confirms on the intake sheet, then it runs offline and rows persist across app restarts. (D36) (D4) (D2)
- AC-2. Given the 20-tester beta, an attempt is the first import of a Monofile Builder-generated file; it succeeds only if the app reaches its first screen and completes a save-plus-reload smoke workflow with no host edits or regeneration. At least 80% of all logged attempts MUST succeed, reported with the attempt count n. (D40) (D65)
- AC-3. Given an app at schema version 3, when a v4 file with a column-adding migration is shared, then the snapshot, dry-run, checks, plain-language summary, apply, and rollback path all execute and zero rows are lost. (D27) (D7) (D34)
- AC-4. Given a migration that violates a foreign key, when the dry-run executes, then the upgrade is refused and the old version still opens with data intact. (D27) (D34)
- AC-5. Given two installed apps, when app A queries through the bridge, then app B's tables and rows are unreachable and per-app storage/cache do not leak across apps. (D4) (D30)
- AC-6. Given app JS attempting an interpolated multi-statement SQL string, when it reaches the bridge, then it is rejected and no statement executes. (D25)
- AC-7. Given an app with no network declaration, when its code calls `fetch()` to any host, then the request is blocked and flagged in the console. (D29)
- AC-8. Given an exported file with data, when it is imported on a clean install, then length and SHA-256 are verified and code and rows are restored from the single file; a corrupted block is rejected intact; without-data export restores code only. (D28) (D9) (D58) (D66)
- AC-9. Given the in-app prompt kit, when the user copies the New-HTML variant, then the text is one block, names Monofile Builder (never TAM), and contains the header requirement, self-gate list, and worked example. (D51) (D50) (D44) (D49)
- AC-10. Given the Improve variant with sample rows left off, when copied, then it contains the real schema and no sample row data. (D32) (D45)
- AC-11. Given a file whose manifest `minHost` exceeds the host version (numeric dotted comparison), when installed, then installation is blocked with a plain-language message, not a crash and never a silent run. (D47) (D62)
- AC-12. Given the Python spike with device model, Android, and WebView versions recorded, when Pyodide cold-starts steady-state, the recorded time is under 5 seconds and first-use preparation time is separately reported; otherwise Python is deferred by decision record. (D16) (D39) (D61) (D65)
- AC-13. Given an app update adding the notifications permission, when the nutrition label is shown, then the app does not gain the permission until the user approves. (D8)
- AC-14. Given a stdlib Python CLI tool (argparse, reads stdin, writes a transformed line to stdout and one row via the bridge) run from the run-options sheet with supplied stdin, when it exits 0, then the pane shows the transformed output, the banner shows success, the row is in the app database, and the output can be saved as a file. (D71) (D72) (D77) (D73)
- AC-15. Given an app with console output, when the user taps Copy for AI (full), the clipboard contains the current file, schema, and every console line; when the user taps Copy for AI (light), the clipboard contains the short prompt and every console line but not the file body; neither action includes sample row data. (D78) (D79) (D80)

## 8. Performance Targets

- PT-1. HTML app cold-start to interactive MUST be under 2 seconds on the named mid-range test device. (D39)
- PT-2. Python steady-state cold-start (worker boot, payload already unpacked) MUST be under 5 seconds on the spike-recorded device, or the spike gate defers Python; first-use payload preparation MUST be measured and reported with no gate value until the spike records a baseline. (D39) (D16) (D61) Per D86, steady-state uses the reused-worker measurement with fresh-session boot recorded in VERIFICATION.md as first-use preparation.
- PT-5. A snapshot of a 10 MB app database MUST complete in under 2 seconds on the spike-recorded device without blocking the UI. (D60) (D67)
- PT-3. The Monofile Builder core-plus-tail prompt text SHOULD stay at about 1500 whitespace-separated words or fewer per variant block, counted mechanically over the shipped prompt asset. (D46) (D65)
- PT-4. The Python payload MUST ship via AAB asset delivery rather than inflating the base install beyond the bundled core. (D18) Amended by D85: for closed testing the payload ships hash-pinned in the AAB base with runtime SHA-256 verification; asset delivery is deferred to the production packaging decision.

## 9. Design Conventions

- DC-1. The library is a list with search, tags, versions, and auto-thumbnails; no grid-only or icon-only presentation. (D38)
- DC-2. Every intake, permission, upgrade, and error surface uses plain language a non-developer can act on; raw stack traces stay behind the console. (D36) (D7) (D33)
- DC-3. The manifest nutrition label MUST be visible before first run of any app declaring permissions or network hosts. (D8) (D29)
- DC-4. Migration summaries MUST be written as user-visible effects ("adds a currency column to expenses"), not raw SQL. (D7) (D45)
- DC-5. User-facing naming of the prompt concept is "Monofile Builder" everywhere; internal planning terms MUST NOT leak into product copy. (D51) (D50)
- DC-6. The console MUST show errors with line numbers where the runtime provides them and MUST offer local log export. (D33)
- DC-7. Library and runner surfaces MUST use touch targets of at least 48dp and TalkBack labels on every primary action. (D67)
- DC-8. The library MUST sort most-recently-opened first (then name A-Z) and search MUST match name and tags case-insensitively. (D38) (D67)

## 10. Open Questions

- OQ-3 (D52/D107): EntireFile clearance (USPTO/EUIPO/WIPO, Play/GitHub/domain checks, common-law web use) is pending, and no fallback name is recorded if EntireFile does not clear. It blocks production launch under the EntireFile name, not closed testing or the Stage 2 build. Verified free at check time on 2026-12-15: entirefile.com and entirefile.app unregistered, GitHub handle free (NAME_RESEARCH.md). The launch gate in section 3.41 applies to EntireFile at rename execution.
- OQ-4 (D96): Restate §§3.4–3.8/§5 sandbox MUSTs as outcome requirements with the D86 equivalence (unique per-app origin + interception + token-validated handler; Safe Browsing pinned on for plugin 6.1.5; 256 MB cap watchdog-enforced; js-module probe S8-13 pending). Explicit Oracle acceptance of the relaxed MUSTs is required before re-freezing those clauses at the next frozen revision.

---
