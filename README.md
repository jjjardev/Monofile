# Monofile

**Single-file apps, written by any AI, running on your Android phone.**

Monofile is an Android app (Flutter) that runs single-file apps — `.html`,
`.py` (standard library only), or hybrid files mixing both — completely
offline, each with its own private SQLite database. An AI writes the app,
you share or paste the file into Monofile, and it runs. A built-in prompt
kit (**Monofile Builder**) teaches any external AI exactly what to
generate, so files work on the first try. Upgrades are snapshot-safe:
the database is snapshotted, migrations are dry-run on a copy, and
one-tap rollback is always available. No account, no telemetry, no
servers — your files never leave the phone.

Built by Jessie James Jarder (jjjardev).

## Features

- **One file, one app** — HTML in a hardened per-app WebView sandbox,
  Python (Pyodide, stdlib only) in a worker, hybrid HTML+Python in one file.
- **Private SQLite per app** with a permissioned bridge (parameterized SQL
  only), migrations, snapshots, and rollback.
- **Monofile Builder prompt kit** — one copy-paste prompt per variant
  (New HTML, New Python, Hybrid, Improve this app, Convert a file) with
  a user-description slot at the end; AI output can be pasted whole —
  Monofile cleans CHECK lines, markdown fences, and surrounding prose
  automatically.
- **Convert a file** — paste an existing HTML/Python/hybrid app and the
  Convert prompt rewrites it in Monofile format: header + manifest,
  storage moved to the private bridge database, network hosts declared,
  remote assets inlined, Python kept stdlib-only.
- **Python host fetch** — `monofile.net.post/sleep` for Python tools,
  enforced host-side against the approved-host allowlist (no sockets
  inside Python).
- **Python CLI tools** — one-shot runs with argv + pre-supplied stdin,
  captured stdout/stderr, exit-code banner, output save-as-file.
- **Python UI helpers** — `monofile.ui.text_input/button/slider/table/chart`,
  `monofile.db`, `monofile.kv`, transactions and `executemany`.
- **Console with copy-for-AI** — selectable logs; copy file+prompt+log
  (fresh AI chat) or prompt+log (same AI chat) for debugging with any AI.
- **Full screen mode**, captured library thumbnails, real notifications,
  system share-sheet/uri intake, export with or without embedded data.

## First use

A new install opens on an empty library with two paths in:

1. **Try the bundled sample** — Isekai Indexer (`assets/samples/`, also
   ships as a CLI port): 1000+ isekai anime from the AniList API in a
   private offline database, with posters, bookmarks and themes. It
   asks to contact `graphql.anilist.co` (sync) and `s4.anilist.co`
   (cover posters) on the install sheet; after syncing it runs fully
   offline. Installation uses the same confirm sheet as any shared
   file — nothing auto-installs.
2. **Build your own** — copy a Monofile Builder prompt, replace the
   idea slot at its end, paste the AI's file back (or Convert an
   existing file you already have).

## Build

Requires Flutter 3.41+ and the Android SDK (licenses accepted).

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

- `spec/spec.md` — frozen normative specification (source of truth)
- `spec/decisions.md` — append-only decision log (D1…)
- `lib/` — Flutter app (library, sandboxed runner, bridge, prompt kit)
- `assets/pyodide/` — pinned Pyodide 314.0.8 minimal core (MPL-2.0,
  hashes in `SHA256SUMS.txt`)
- `assets/samples/` — bundled first-use sample apps (Isekai Indexer
  hybrid UI + CLI port), offered from the empty library
- `examples/anime-organizer.html` — worked example app
- `VERIFICATION.md` — on-device acceptance record and open loops

## License

Apache-2.0 (see `LICENSE`). Third-party notices in `THIRD_PARTY_NOTICES.md`.

## Status

Working prototype verified on a real device (TECNO KL6, Android 14):
HTML, Python CLI/UI, and hybrid apps all run with private databases and
safe upgrades; a signed release build (v1.0.0+2002) is installed and the
bundled Isekai Indexer sample is the first-use showcase. Not yet on
Google Play; name clearance (OQ-3) and the store listing are the
remaining launch gates. See `VERIFICATION.md`.
