# Play dynamic-code policy review (D61): Monofile

Internal review prepared before any Play submission, per spec §3.39/D61.
This document records the analysis; the final determination rests with
the Google Play review team. No part of Google's policy text is quoted
verbatim here. Section references are to the Device and Network Abuse
policy area covering downloadable executable code and the interpreter /
virtual-machine exception.

## What Monofile is

Monofile is a runner for single-file apps (.html, .py, hybrid) that the
device owner obtains from an external AI or another person and shares or
pastes into the app by their own action. Each file runs in a
per-app sandbox with a private SQLite database. The host app itself
ships no app content.

## Analysis against the downloadable-code rules

1. **The host downloads no executable code.**
   - No downloaded dex, native (.so) code, JAR, or WASM is ever loaded.
   - The only runtime code beyond the platform WebView is Pyodide
     (CPython-to-WASM), bundled inside the signed AAB, hash-pinned in
     `assets/pyodide/SHA256SUMS.txt`, and SHA-256-verified in-app before
     first use; a mismatch fails closed (D85). Identical bytes on every
     install; the runtime is never fetched (D18). Example-app files from
     the linked collection are downloaded only when the user taps one in
     the in-app browse list, are verified against the listing hash, and
     are handed to the standard intake confirm flow. The host fetch path
     never executes downloaded bytes.
2. **User files run inside interpreters, with indirect API access only**:
   the shape the interpreter/VM exception describes:
   - HTML/JS executes in the Android WebView JavaScript engine.
   - Python executes inside the Pyodide CPython-to-WASM interpreter in
     a Web Worker. Python cannot open sockets, threads, subprocesses,
     or files; persistent data goes through the bridge only.
   - Neither side can call Android APIs directly. The sole host
     surface is a fixed bridge (`db.query`, `kv`, `notify`, file
     picker/export, allowlisted fetch for Python, host-rendered
     `ui.*` dialogs for Python, host clipboard copy capped at
     1M chars (`py.copyText`), and CLI source read for the help panel
     (`py.getSource`), delivered over a
     token-validated message channel from a unique per-app origin,
     with a strict CSP (no remote scripts, network deny-by-default).
3. **User files are device-owner-supplied content**, imported only via
   explicit user action (share sheet, file picker, paste, VIEW intent,
   or the in-app example browse list) through a confirm sheet that shows
   source, hash, format, declared permissions and network hosts before
   first run (D36/D8). Nothing executes before that confirm, including
   files downloaded through the browse list.
4. **No self-modifying host behaviour.** The host never downloads,
   installs, or prompts to update executable code. Updates ship only
   through the store/signed APK channel.

## Risks considered

- A malicious user file could misuse the bridge. Mitigations: per-app
  origin/profile isolation, statement-allowlisted SQL (single
  SELECT/INSERT/UPDATE/DELETE, bound parameters, DDL only via signed-off
  migrations), permission nutrition labels with per-app revocation,
  network deny-by-default with per-host approval, Safe Browsing on,
  file/content access disabled in app WebViews, 10-second watchdogs.
- Interpreter exception boundaries: bridge surface is frozen by
  signature (D63, extended by D82 for approved-host fetch and D94
  for `ui.*`). Any future
  bridge addition must re-run this review.

## Submission checklist

- [ ] Attach/quote this review in the Play Console dynamic-code
      declaration, describing the WebView + Pyodide interpreter design.
- [ ] Data safety form completed from the PRIVACY.md inventory:
      no account, no ads or tracking SDKs; transmissions to user-approved
      hosts and normal HTTPS connection details disclosed; logs stay
      on-device unless the user exports them. Privacy policy URL live.
- [ ] Confirm interpreter-exception framing in the store listing text
      (runner for user-generated single-file apps; no code downloads).
- [ ] Re-run this review before adding any bridge method, permission,
      or runtime delivery change. Play Asset Delivery for the Pyodide
      payload is governed by PT-4/D89 (base module unless
      install-conversion evidence says otherwise).

## Open items

- Production submission is additionally gated on trademark clearance
  (OQ-3/D52). Closed testing may proceed first (D68 waiver).
- PT-4 (D89, superseding D85's deferral): Pyodide ships hash-pinned
  in the AAB base for production; Play Asset Delivery only on
  install-conversion evidence, with a D61 re-review.
- Name collision (D106 research, TRADEMARK_RESEARCH.md): a live
  commercial product uses the name Monofile for an AI-agent cloud
  filesystem (monofile.ai). Production launch under this name stays
  gated on a legal clearance opinion (OQ-3/spec 3.41).

## Addendum (D108/D111, 2026-12-15): re-run scope for user-directed model output

Status: OPEN. This addendum scopes the re-run. It is not a passed
re-run, and no Play submission with the agent enabled may quote it as
approval.

Trigger: D108 authorizes a BYOK in-app agent pilot and requires this
review to be re-run before any public agent launch. D111 limits the
built prototype to New HTML, with Keystore persistence being wired
and reviewed as its own slice.

Path under review: at explicit user tap, with the user's own API
key, the host sends the previewed prompt payload over HTTPS to the
user-chosen provider endpoint and receives text back. Host checks run
on the phone. Up to 2 repair rounds may resend the prompt plus check
errors to the same provider. A passing candidate is presented through
the standard confirm sheet. Nothing auto-installs.

Questions the re-run must answer and record:

1. No downloaded executable code: the reply is text received at user
   direction, not host-fetched code, and no dex, native code, JAR, or
   WASM is downloaded or loaded. The generated file, if the user
   confirms it, runs only in the WebView or Pyodide interpreter after
   confirm, per sections above.
2. Bridge surface unchanged: the agent is a host-initiated network
   client outside the app WebView. D111 adds no bridge method and no
   Android API exposure to app files. Any future agent bridge or
   delivery change re-runs this review again.
3. User direction and preview: production UI shows provider, model,
   and exact payload before every send, per D108. The re-run must
   verify the shipping build enforces this, including the schema-only
   default for any future Improve or Convert agent flow.
4. No silent execution or update: the host never installs a
   candidate, an update, or executable code on provider instruction.
   Repair rounds produce candidates only.
5. Key and payload handling: key storage matches the PRIVACY.md
   agent section once the Keystore slice closes. Until then the
   re-run cannot pass for a remembering build.
6. Scope limit: flows beyond New HTML are out of scope for this
   addendum. Each additional agent flow needs its own privacy and
   policy pass before it ships.

Checklist additions: record the determination for items 1 to 6 with
device receipts; update the Data safety form from the PRIVACY.md
agent section; confirm store listing text stays generic about
providers; if the Play build ships with the agent disabled, state
disabled and out of scope instead of quoting this addendum.
