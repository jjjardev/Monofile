# Third-party notices

Monofile is licensed under Apache-2.0 (see LICENSE). Bundled components:

## Pyodide 314.0.8 (assets/pyodide/)

- License: Mozilla Public License 2.0 (MPL-2.0)
- Source: https://github.com/pyodide/pyodide
- The bundle embeds CPython, distributed under the Python Software
  Foundation License (PSF-2.0); see https://docs.python.org/3/license.html
- Files: pyodide.mjs, pyodide.asm.mjs, pyodide.asm.wasm,
  python_stdlib.zip, pyodide-lock.json (SHA-256 in SHA256SUMS.txt)

## AniList API (depository sample app, not bundled)

- The Isekai Indexer example app now lives in the separate Monofile
  Apps depository (jjjardev/monofile-apps, D92) and is NOT shipped in
  this repository or APK. When a user installs it, it syncs anime
  metadata at runtime from the AniList GraphQL API
  (graphql.anilist.co); cover images are served from s4.anilist.co at
  runtime. No AniList data is bundled with Monofile; API use is subject
  to AniList's terms.

## Flutter packages (pubspec.yaml)

- flutter_inappwebview — MIT
- sqflite — BSD-3-Clause
- path_provider, share_plus, file_picker, crypto — BSD/MIT as
  published on pub.dev
- dynamic_color 1.7.0 — MIT (Material You dynamic colour)
- encrypt 5.0.3 + pointycastle — BSD-3-Clause (AES-GCM for encrypted backups)

## Android platform

- AndroidX libraries via the Flutter embedding (Apache-2.0)
