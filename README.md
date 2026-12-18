> **Archived: Monofile is superseded by CubbiFile.**
>
> This repository is archived and no longer receives updates. The new app is
> **CubbiFile**: https://github.com/jjjardev/CubbiFile/releases
> (application id `com.jjjardev.cubbifile`, a separate install that can sit
> beside Monofile). App files exported from Monofile can be shared into
> CubbiFile and are converted on import with their saved data; old Monofile
> libraries, agent keys, backups and move files do not migrate automatically.

<p align="center">
  <img src="assets/icon.png" alt="Monofile app icon" width="128">
</p>

<h1 align="center">Monofile</h1>

<p align="center">
  <strong>Single-file apps, written with help from an AI tool, running on your Android phone.</strong>
</p>

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-Apache_2.0-blue.svg" alt="License: Apache-2.0"></a>
  <img src="https://img.shields.io/badge/Flutter-3.41%2B-02569B?logo=flutter&logoColor=white" alt="Flutter 3.41+">
  <img src="https://img.shields.io/badge/Android-API_26%2B-green?logo=android&logoColor=white" alt="Android API 26+">
  <img src="https://img.shields.io/badge/Pyodide-314.0.8-3776AB?logo=python&logoColor=white" alt="Pyodide 314.0.8">
</p>

Monofile is an Android app (Flutter) that runs single-file apps
(`.html`, `.py` (standard library only), or hybrid files mixing both)
on the phone, each with its own private SQLite database. Apps run
offline unless they use network hosts you approve. An AI writes the
app, you share or paste the file into Monofile, and it runs. A
built-in prompt kit (**Monofile Builder**) gives an external AI the
format and rules to follow. Upgrades are snapshot-safe: the database
is snapshotted, migrations are dry-run on a copy, and one-tap
rollback is available. No account, no telemetry, and no Monofile
servers. Monofile does not upload your files, but an app you install
can contact the network hosts you approve.

## Screenshots

<table>
  <tr>
    <td><img src="docs/screenshots/library.png" alt="Monofile library with installed apps" width="260"></td>
    <td><img src="docs/screenshots/builder.png" alt="Monofile Builder prompt kit" width="260"></td>
  </tr>
  <tr>
    <td align="center">Library</td>
    <td align="center">Monofile Builder prompts</td>
  </tr>
</table>

## Features

- **One file, one app**: HTML in a per-app WebView sandbox,
  Python (Pyodide, stdlib only) in a worker, hybrid HTML+Python in one file.
- **Private SQLite per app** with a permissioned bridge (parameterized SQL
  only), migrations, snapshots, and rollback.
- **Monofile Builder prompt kit**: one copy-paste prompt per variant
  (New HTML, New Python, Hybrid, Improve this app, Convert a file) with
  a user-description slot at the end; AI output can be pasted whole.
  Monofile removes CHECK lines, the lines that mark where the file starts
  and ends, and surrounding prose automatically.
- **Convert a file**: paste an existing HTML/Python/hybrid app and the
  Convert prompt rewrites it in Monofile format: header + manifest,
  storage moved to the private bridge database, network hosts declared,
  remote assets inlined, Python kept stdlib-only.
- **Python host fetch**: `monofile.net.post/sleep` for Python tools,
  enforced host-side against the approved-host allowlist (no sockets
  inside Python).
- **Python CLI tools**: one-shot runs with argv + pre-supplied stdin,
  captured stdout/stderr, exit-code banner, output save-as-file.
- **Python UI helpers**: `monofile.ui.text_input/button/slider/table/chart`,
  `monofile.db`, `monofile.kv`, transactions and `executemany`.
- **Console with copy-for-AI**: selectable logs; copy file+prompt+log
  (fresh AI chat) or prompt+log (same AI chat) for debugging with any AI.
- **Full screen mode**, captured library thumbnails, notifications,
  system share-sheet/uri intake, export with or without embedded data.

## First use

A new install opens on an empty library with two paths in:

1. **Try an example app**: example apps live in the
   [Monofile Apps collection](https://github.com/jjjardev/monofile-apps):
   download a file there (Isekai Indexer, an offline anime catalogue,
   is there too), then open it here or share it into Monofile.
   Installation uses the same confirm sheet as any shared file.
   Nothing auto-installs, and Monofile ships no bundled apps.
2. **Build your own**: copy a Monofile Builder prompt, replace the
   idea slot at its end, paste the AI's file back (or Convert an
   existing file you already have).

## How it works

```text
AI-generated file (.html / .py / hybrid)
        │  share · paste · pick file
        ▼
Confirm sheet ── source, hash, permissions, network hosts
        │
        ├── HTML ──► per-app WebView sandbox (unique origin, strict CSP)
        ├── Python ─► Pyodide worker (stdlib only, no sockets/files)
        └── Hybrid ─► page ⇄ worker via monofile.py.call / js.call
                          │
                          ▼  bridge (token-checked, statement-allowlisted)
                private SQLite per app ── snapshots · migrations · rollback
```

- Network is **deny by default**: apps declare hosts in their manifest,
  you approve them on the confirm sheet, and the host enforces the list.
- Upgrades are designed to keep your data: snapshot → dry-run migrations on a copy →
  integrity checks → plain-language summary → apply, with one-tap rollback.
- The design stays inside Google Play's interpreter exception: no
  downloaded native/dex code, bundled hash-verified runtime, indirect
  bridge-only API access. See [`PLAY_POLICY_REVIEW.md`](PLAY_POLICY_REVIEW.md).

## Build

Requires Flutter 3.41.7, JDK 17, and the Android SDK (platform
android-36, build-tools 36.1.0, NDK 28.2.13676358; licenses accepted).

```sh
flutter pub get
flutter analyze
flutter test
flutter build apk --debug
flutter build appbundle        # signed release when android/key.properties exists
```

On small-memory hosts cap Gradle: set
`org.gradle.jvmargs=-Xmx1536m` in `android/gradle.properties`.

Release signing reads `android/key.properties` (gitignored, never commit
it): `storePassword`, `keyPassword`, `keyAlias`, `storeFile`.

## Layout

- `spec/spec.md`: normative specification (status line inside the file)
- `spec/decisions.md`: append-only decision log (D1…)
- `lib/`: Flutter app (library, sandboxed runner, bridge, prompt kit)
- `assets/pyodide/`: pinned Pyodide 314.0.8 minimal core (MPL-2.0,
  hashes in `SHA256SUMS.txt`)
- Example apps (incl. Isekai Indexer) live in the separate
  [monofile-apps](https://github.com/jjjardev/monofile-apps)
  collection; the empty library points there
- `docs/screenshots/`: README screenshots (real device captures)
- `examples/anime-organizer.html`: worked example app
- `VERIFICATION.md`: on-device acceptance record and open loops
- `PLAY_POLICY_REVIEW.md`: Play dynamic-code policy review (D61)

## Status

Verified on a real device (TECNO KL6, Android 14): HTML, Python
CLI/UI, and hybrid apps all run offline with private databases and safe
upgrades. Tagged releases are on GitHub (signed sideloads, v1.0.0–v1.6.1);
v1.6.0 adds the optional bring-your-own-key agent routes (New, Convert,
Improve, and Console Fix; copy-paste stays the default everywhere),
an encrypted whole-library move bundle, home-screen shortcuts with
per-app notifications, and trust scan rows on the install confirm,
on top of v1.5.0's guided Python CLI with embedded help, Builder
guidebook + QnA mode, library grid/pin, runner Improve action, and
export discoverability, and v1.4.0's feature batch
(Visual Git version history, Builder design themes, encrypted
backups, community example-apps browse, onboarding, settings, app
management, Pyodide preload warmup) and v1.3.1's hardening and
prompt fixes. Example apps live in the separate Monofile Apps collection
(jjjardev/monofile-apps). Nothing is bundled in the APK (D92). Not yet
on Google Play: name clearance (OQ-3), Play closed testing, and the
one-time Pro billing (D88) are the remaining launch gates. See
[`VERIFICATION.md`](VERIFICATION.md) for the acceptance record.

Agent note (v1.6.0, D108 with D110/D111/D112): every Builder flow
offers an optional Create with AI here /
Improve with AI here route beside the copy-prompt default. You
bring your own provider key (DeepSeek preset: deepseek-flash,
thinking configurable with defaults on/high; API docs checked
2026-12-15); keys are encrypted in the Android Keystore
(Remember opt-out, Forget), sent only to the provider you choose,
and shown to you in a payload preview before every send. The host
verifies and dry-runs each candidate, and agent installs and
updates start with no permissions or network granted. Live runs
on the TECNO KL6 created Bacolod Daily Weather v1.0.0 and Habits,
and an agent Improve updated Habits to v1.0.1 with data preserved
(same-day receipts in VERIFICATION.md). Production Play use stays
gated on the Play policy re-run, the Data safety update,
EntireFile trademark clearance, and a measured baseline, so no
measured advantage over the copy-paste flow is claimed yet.

## Open loops

- AC-2 (20-tester beta, ≥80% first-try): not yet run; no `n` to report.
  (PT-1 receipt recorded 2026-12-14: 5 cold runs, tap-to-interactive
  median 516 ms, max 702 ms. AC-8 device loop recorded: export with
  data, share back into Monofile, install-as-copy restores the
  embedded database. S8-12/S8-13 device probes executed: bridge
  handler reaches own-origin subframes but stays token-gated (remote
  frames CSP-blocked); worker fetch/XHR/WebSocket stubs verified,
  `js` module still importable (residual under D96).)
- PT-2 fresh-process Python cold start is ~9.5s first-load (WASM
  compile dominates; asset load+hash now off-isolate and stamped;
  steady-state reused-worker definition per D86).
- Sandbox equivalence restatement (D96): normative text still names
  plugin mechanisms the pinned plugin does not expose; Oracle decision
  pending (see spec/open-questions.md).
- Trademark clearance (OQ-3/D52): blocks production launch under the
  Monofile name, not closed testing (D68 waiver).
- Performance metering for this swarm round: not metered (token/time
  spend of the audit itself is likewise unrecorded).

## License

Apache-2.0 (see [`LICENSE`](LICENSE)). Third-party notices in
[`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md).

---

Developed by Jessie James Jarder (jjjardev).
