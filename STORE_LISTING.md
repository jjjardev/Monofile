# Play store listing drafts (D106 polish round, lens 10)

Status: drafts only. Production launch is gated on EntireFile
trademark clearance (D107, OQ-3), the Data safety form plus a live
privacy policy URL (PRIVACY.md), the dynamic-code declaration quoting
PLAY_POLICY_REVIEW.md, and, if the agent ships in the submitted build,
the Play policy re-run and Data safety update for provider-bound
payloads and keys (D108, D111). Closed testing may use these drafts.
All listing text below carries zero em dashes and no superlative
without evidence. The Monofile title in these drafts is pre-rename
placeholder text and changes only with the D107 launch-gate rename.

## Title (29 of 30 characters)

```text
Monofile: single-file AI apps
```

## Short description (79 of 80 characters)

```text
Run single-file HTML and Python apps from any AI offline, with private storage.
```

## Full description (2243 of 4000 characters)

```text
Monofile runs single-file apps on your Android phone.

You bring the file. An AI tool writes a .html file, a .py file, or one hybrid file that mixes both. You share the file to Monofile, paste it, or pick it from your phone. A confirm sheet shows where the file came from, its hash, its format, its declared permissions, and any network hosts it declares. Nothing runs until you confirm.

Monofile does not fetch app code in the background. HTML runs in the Android WebView. Python runs in a bundled Python interpreter (Pyodide, standard library only). Data goes through a fixed bridge to a private SQLite database for that one app. Python cannot open sockets or files on your phone.

Monofile Builder prompt kit
Monofile includes copy-and-paste prompts for a new HTML app, a new Python app, a hybrid app, an improved app, and converting an existing file. You describe your idea in Monofile, paste the prompt into an AI tool you already use, then paste the file it writes back into Monofile. A file may still need a fix. If a run fails, the Console lets you copy the prompt and log back to your AI tool.

Your data and upgrades
Each app has its own private database. Before an upgrade, Monofile saves a snapshot and checks the database changes on a copy first. You then see a plain-language summary before you apply the change. Saved history lets you go back to an earlier version of an app, within the retention limits shown in the app.

Network access is off unless you allow it
Apps declare network hosts in their file. Hosts are blocked by default. You approve hosts on the confirm sheet and can change app permissions later. Only run files from sources you trust.

Limits to know before you start
- Android 8.0 (API 26) or later is required.
- A file can be up to 32 MB at import.
- Python uses the standard library only. There is no pip, and Python has no direct socket or file access.
- The first Python run on a phone can take several seconds while the interpreter loads.
- Monofile ships with no apps inside it. Example apps live in a separate linked collection, and any file from there still goes through the same confirm sheet.
- No account is needed to run apps in this build.

Monofile is open source under the Apache-2.0 license.
```

## Release notes draft (redo at the actual version bump)

For the first Play upload of the 1.5.0 code (333 of 500 characters):

```text
First Play release. Run single-file HTML, Python, and hybrid apps offline, each in its own private database. Use Monofile Builder prompts with any AI, open example apps from the linked collection, and check upgrades on a copy before you apply them. Python tools now show embedded help, and the library adds grid view and pinned apps.
```

## Category and audience

- Primary category: Productivity. No second category.
- Target audience: 18 and over. Exclude Designed for Families.
  Grounds: unrestricted user files, user-approved network hosts, and
  the external-AI workflow.

## Content rating questionnaire answers

Reasoning: the rating must describe two layers. Layer one is Monofile
itself: its screens, icon, screenshots, and settings contain no
violence, no sexual content, no gambling, and no profanity. Layer two
is user files: a person can import any HTML or Python file, and
Monofile does not screen file content for themes. Those files stay on
that one phone unless the user shares the file out. Do not predict or
promise an Everyone rating from layer one alone; submit the
questionnaire, attach the review notes, and accept the issued rating.

- Violence: No for Monofile-provided content. Review note: "The app
  provides no violent content. Users can run files they supply
  themselves; files are not screened for violent themes."
- Sexual content: No for Monofile-provided content. Review note: "The
  app provides no sexual content. Users can run files they supply
  themselves; files are not screened for sexual themes."
- Gambling: No. The host has no gambling, no simulated gambling, no
  real-money play, and no purchase of chance items. Review note: "A
  user-supplied file could implement a card game for points on the
  device; the app itself offers no gambling and handles no wagers or
  prizes."
- User-generated content: Yes, unrestricted by content theme. Users
  create files with an external AI tool, import by share, paste, or
  file pick, run them, export them, and can share them outside the app.
  The app does not moderate imported files. The built-in example browse
  reaches one fixed developer repository only, and every file from it
  still passes the confirm sheet.

## Screenshots and feature graphic (to capture before submission)

Existing docs/screenshots are 540 by 1230. Recapture real screens at
1080 by 1920. No APK was built in the D106 round, so capture happens
with the first Play-track build.

1. Library in grid view with a pinned app and search bar.
2. Monofile Builder home with the New HTML, New Python, and Hybrid tiles.
   Crop the prototype card out; no provider dialog visible.
3. Confirm sheet for one example file (source, hash, format,
   permissions, network hosts).
4. Runner with a real example app open in full screen.
5. Python CLI page showing the embedded help panel, a run, and output.
6. Console sheet with log lines and the Copy for AI actions.
7. History screen showing saved versions and the restore action.
8. Community example browse list with the fixed repository name visible.

Feature graphic (1024 by 500, none exists yet): app icon on the left, a
crop of the real library screen on the right, headline "Single-file
apps on your phone", sub-line "HTML and Python files from any AI". No
stars, no ratings, no download counts, no device claims.

## Keyword and claims rules for the listing

- Do not stack generic maker or runner terms (app maker, no-code
  builder, AI app generator, HTML runner, offline app maker, free app
  maker). Use each idea once. Do not name third-party AI products; say
  "any AI tool you already use".
- Do not put FREE in the title; a future paid tier decision (D88) is
  open.
- Banned guarantee wording, with the replacements used above:
  "works on the first try" (unproven until AC-2 runs), "never lose
  data", "rollback always available" (retention limits exist),
  "completely offline" (approved hosts and the example browse exist),
  "files never leave the phone" (export, share, and approved hosts
  exist), blanket "safe" or "hardened" promises, and any best, top,
  number-one, download-count, or rating claim (no Play history yet).
- No price or Pro claims until Play Billing ships and the price is set.

- Agent wording: never name an AI provider, model, preset, or thinking
  mode in listing text, screenshots, or the feature graphic. No
  provider dialog, key field, model picker, or token or price screen
  may appear in screenshots.
- If the submitted build has no production agent, the listing describes
  the Builder prompt workflow only, in the generic wording already
  used: paste the prompt into any AI tool you already use.
- If a production agent has passed every D111 gate and ships in the
  submitted build, the only agent sentence permitted is generic and
  claim-free, for example: "Optional create-with-AI: use your own
  provider key, preview what is sent, and review the result before
  anything installs." No quality, speed, first-try, or superiority
  wording may be attached to it without a measured baseline.
