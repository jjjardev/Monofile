# Monofile

**Single-file apps, written by any AI, running on your Android phone.**

_Name status: working name, pending availability and trademark checks on Google Play, F-Droid, GitHub, domains, and the USPTO, EUIPO, and WIPO databases._

## Executive Summary

Monofile is an Android app, built with Flutter, that runs single-file apps (`.html`, `.py`, or a mix of both) offline, each with its own private SQLite database. An AI writes the app, the user shares the file into Monofile, and it runs. A built-in prompt teaches any external AI exactly what to generate, so files work on the first try.

- **Audience:** specialized micro-app makers and phone-first vibe coders.
- **Differentiators:** one file is one app, with no project, folders, or build step. Upgrades keep your data. Phone integrations (share targets, NFC, QR, Bluetooth) sit behind visible permissions.
- **Business model:** free core and a one-time Pro purchase. No subscription, no account, no servers.
- **Stage:** concept. Demand is unproven, so the first goal is validation with a working prototype and a pre-order test.
- **Realistic outlook:** a coherent niche indie product with a credible, low-cost path to sustainability and a hard path to $1M.

## The Problem

AI models now write complete small apps as a single file, but a phone has nowhere good to run them. An HTML file in a browser forgets its data and hides its errors. Python on Android usually means a terminal or an IDE app, with setup the user never wanted.

Iteration is the second break. Asking the AI for a change produces a new file, and the old data is lost or needs a hand-written migration. Hosted alternatives solve persistence by keeping the app in an AI company's cloud, which requires an account, a connection, and trust in someone else's servers.

People who want a private, offline tool they control, and who already build with AI, have no purpose-built home for it.

## Who It's For

| Group                            | Who they are                                                                                                                | What they need                                                                   | Why they would pay                                                           |
| -------------------------------- | --------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------- | ---------------------------------------------------------------------------- |
| **Specialized micro-app makers** | Professionals and hobbyists who need one narrow, personal tool: an inspection checklist, a clinic log, a workshop inventory | Persistent private data, safe edits, offline use                                 | It replaces a paid app or a spreadsheet, and the data never leaves the phone |
| **Phone-first vibe coders**      | Solo builders and indie hackers who build mostly on a phone, with their own API key or an external AI app                   | Fast run, readable errors, one-file export, a way to send a prototype to testers | It shortens the idea-to-test loop and removes setup                          |

**Out of scope:** iOS, learners who need full data-science libraries, people who want a finished app from a store, teams that need a hosted URL, a cloud sync service, a built-in model or chat, a marketplace, and subscriptions.

## How It Works

1. **Copy the prompt** (or "Improve this app") from Monofile.
2. **Ask any AI** for a tool or an MVP.
3. **Share the file** to Monofile, or paste it. It installs with an isolated database and runs offline.
4. **Iterate.** Ask again and share the new file. Monofile snapshots the database, dry-runs the migration, applies it, and offers one-tap rollback.
5. **Export** the app as one file, with or without data, or send it to a tester.

## The Product

### One file, one app

- **`.html`** runs in a sandboxed WebView with a database bridge.
- **`.py`** runs on the Python standard library only, compiled to WebAssembly. There is no pip and no third-party package. A built-in helper module adds sliders, inputs, buttons, tables, and simple charts.
- **Hybrid files** mix both. An `.html` file can embed Python in a `<script type="text/python">` block, and a `.py` file can embed HTML, CSS, and JavaScript as marked blocks. Python handles logic and data, HTML and JavaScript handle the interface, and each can call the other.
- **Format detection** uses the file's contents, not its extension. One file is always one app.
- **Optional manifest** declares the schema, version, runtime, and permissions. It sits in a JSON script block in HTML, or in a leading comment in Python. A file without one still runs, with no permissions and simple storage.

```json
{
  "name": "Trip Split",
  "version": "1.2.0",
  "runtime": ["html", "python"],
  "schema": {
    "version": 3,
    "migrations": [
      {
        "to": 3,
        "sql": "ALTER TABLE expenses ADD COLUMN currency TEXT DEFAULT 'USD';"
      }
    ]
  },
  "permissions": ["notifications"],
  "network": "none"
}
```

The example is illustrative. The real format is defined by the open spec that ships with the prompt.

### The built-in prompt

Monofile carries a context prompt that any external AI can follow to produce a working file.

- **Covers:** the single-file rule, the bridge API, schema and migration conventions, the manifest, hybrid embedding, the Python helper, the standard-library-only rule, and limits such as no network by default.
- **Variants:** new HTML app, new Python app, new hybrid app, and "Improve this app," which includes the current code, the real schema, and sample rows so the AI does not break existing data.
- **One tap** copies or shares it into any AI app. It is versioned with the runtime and always matches what the bridge supports.
- **No model and no chat inside Monofile.** The prompt makes every AI better at building for it without Monofile becoming one.

### Runtime and bridge

- **Bridge:** parameterized SQL only, a simple key-value helper, file import and export through the system picker, notifications, share intake, and later Bluetooth and NFC. Illustrative calls look like `monofile.db.query()` and `monofile.notify()`.
- **Honest runtime:** errors appear in a console with line numbers, failed external resources are flagged, and a watchdog stops runaway scripts before they freeze the phone.
- **Python limits:** time and memory caps, no operating-system access, and a download on demand so the base install stays small.

### Data and safe upgrades

Each app gets its own SQLite database file, and no app can read another's data. AI-written migrations are the riskiest moment in an app's life, so upgrades follow a fixed pipeline:

1. Detect the new version and compare schemas.
2. Snapshot the database.
3. Dry-run the migration on a copy.
4. Run integrity and foreign-key checks.
5. Show a plain-language summary of what will change, such as "adds a currency column to expenses."
6. Apply the migration and keep recent snapshots for one-tap rollback.

Any data loss during an upgrade is a release blocker.

### Permissions and security

- **Sandbox:** apps run in a WebView with file access disabled and only the bridge exposed. Network requests are blocked by default and allowed only for hosts the app declares and the user approves.
- **Nutrition label:** the manifest is shown before first run, any permission can be revoked later, and an update that adds a permission asks again.
- **Secrets:** a user's own API key lives in the Android Keystore and is never exported. App code calls the bridge, and Monofile attaches the key, so the key never enters app code.
- **Provenance:** Monofile shows where a file came from and a short hash, and later supports optional signed apps so a professional can verify a vendor's file.
- **No telemetry and no account.** The same properties that make shared apps powerful make them a phishing vehicle, so visible permissions and revocation are core, not optional.

### Phone integrations

Apps reach the phone only through the permissioned bridge. They are added one at a time, in this order:

- **Custom share targets:** share text, a receipt, an email, or a file into an app that parses it and saves rows. Python's standard library (`re`, `json`, `csv`, `email`, `zipfile`) covers most parsing. This is the first feature to build.
- **Tags and links:** tap an NFC tag or scan a QR code to open an app, such as a machine's maintenance log.
- **Companion apps for gadgets:** Bluetooth apps for devices whose maker shut down.
- **Privacy proxy:** with the user's own key, an app strips names and numbers from text before it reaches an AI.
- **Store-free beta testing:** a vibe coder sends an MVP as a file, testers tap to run it, and each tester's data comes back as a file.
- **Local hosting, later:** the phone serves a live poll, scoreboard, or check-in over local Wi-Fi. This needs a native server, not Python in WebAssembly.

### Library and portability

Apps live in a library that is titled, tagged, versioned, and shown with thumbnails. Export produces one self-contained file, with or without data. Backup goes to storage the user already owns, through Android's system file picker (SD card, Drive, Dropbox, WebDAV). Device-to-device transfer runs over local Wi-Fi. Nothing requires an account or a Monofile server.

## Use Cases

**Everyday and professional**

- **Field tools:** an inspector's checklist with a live punch list, built in one prompt.
- **Apps for a market of one:** a symptom tracker built around your exact triggers, or a tool for a rare need no company would build.
- **Accessibility on demand:** an app built for one person's needs, such as one-handed use, huge buttons, or a caregiver flow.
- **Disposable apps:** a tracker for one trip or one party, deleted afterward.

**Phone-native**

- **Share-sheet parsers:** receipts, bank statements, and emails become rows in your own database.
- **Orphaned-gadget companions:** an app for a thermometer, e-bike, or printer whose maker shut down.
- **Software on stickers:** an NFC tag on a machine opens its maintenance log.

**Distribution and sharing**

- **Store-free beta testing:** send an MVP as a file and get data back as a file.
- **Prompts as the product:** people share the prompt that builds a sourdough tracker, and each person's AI makes a version around their own data.
- **Apps as messages:** friends pass one file back and forth as a turn-based game.
- **Serverless research:** a survey file goes to hundreds of people whose raw answers never leave their phones.

**Unconventional**

- **Executable paperwork:** a lease, bet, or barter ledger that carries its own logic, so both people run the same file and get identical totals.
- **Self-patching apps:** with the user's key, an app proposes changes to its own code, shows a diff, and updates only after approval.
- **Sneakernet software:** apps spread by QR code and Bluetooth where connectivity is poor.

## Architecture

| Layer          | Technology                                                   | Responsibility                                                    |
| -------------- | ------------------------------------------------------------ | ----------------------------------------------------------------- |
| UI shell       | Flutter (Dart)                                               | Library, runner, console, settings, prompt kit, permission sheets |
| HTML runtime   | Android System WebView                                       | Sandboxed rendering and the JavaScript bridge                     |
| Python runtime | Python standard library compiled to WebAssembly, in a worker | Execution and the helper module                                   |
| Data           | Native SQLite, one file per app                              | Storage, migrations, snapshots                                    |
| Secrets        | Android Keystore                                             | API keys and vault encryption keys                                |
| Intake         | Android share sheet, intents, file handlers, QR              | Receiving files and text                                          |
| Device access  | Flutter platform channels                                    | Notifications, camera, NFC, Bluetooth                             |
| Licensing      | Google Play Billing one-time products                        | Pro unlock, with offline verification and no account              |

Two performance targets shape the design. Python should start in under 5 seconds on a mid-range Android phone, and the base install should stay small by downloading the Python runtime on first use. If Python cannot meet the startup target, HTML ships first and Python follows.

## Competitive Landscape

These are examples from general knowledge. Features change, so verify before positioning.

| Category                    | Examples                             | Strength                         | Where Monofile differs                                                          |
| --------------------------- | ------------------------------------ | -------------------------------- | ------------------------------------------------------------------------------- |
| Android Python environments | Pydroid 3, QPython, Termux           | Full Python, often with packages | Developer-oriented setup; no AI-file intake, safe upgrades, or permission model |
| Automation tools            | Tasker, Automate                     | Deep control of Android          | Rules and flows, not AI-written apps with databases                             |
| No-code builders            | MIT App Inventor                     | Build apps without code          | Requires learning a builder; not made for AI-generated code                     |
| Hosted AI artifacts         | Claude, ChatGPT, and Gemini canvases | Instant generation and sharing   | Cloud, account, and connection required; the vendor holds the app               |
| Browser and PWA             | Chrome home-screen apps              | Runs any HTML                    | No upgrade-safe database, no Python, weak persistence guarantees                |
| Notes and spreadsheets      | Obsidian, Google Sheets              | Flexible personal data           | Documents, not apps                                                             |

The defensible edge is the combination: offline, single-file, persistent data, safe upgrades, a runtime-aware prompt, and phone integrations. Each piece alone is copyable. Polish, reliability, and the upgrade engine are the moat.

## Business Model

Monofile never charges for running apps, keeping data, or working offline. Everything is a one-time purchase: no subscriptions, no accounts, and no servers to pay for.

| Tier                  | What you get                                                                                                                                                                                                              | Price                           |
| --------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------- |
| **Core**              | Unlimited apps, HTML and Python runtimes, the built-in prompt, share targets, snapshots and rollback, export. No account, no telemetry.                                                                                   | Free forever                    |
| **Pro**               | Full version history, vault encryption, scheduled backup to your own storage, encrypted device-to-device transfer over local Wi-Fi, app diffing, widgets, theming, and every future feature of the current major version. | $29 one-time ($19 launch price) |
| **Supporter**         | Everything in Pro, plus early builds, a vote on the roadmap, and your name in the credits.                                                                                                                                | $59 one-time                    |
| **Major upgrade**     | If a new major version ever ships, Pro owners upgrade at half price. The version you own keeps working forever.                                                                                                           | Optional, about $15             |
| **Runtime licensing** | Embedded runtime for AI platforms and tool makers, negotiated per deal and pursued only after traction.                                                                                                                   | Flat fee per deal               |

**Economics.** Costs are close to zero because there is no server: backup and sync go to storage the user owns. The main costs are the Play developer fee and Google Play's service fee (verify current rates), plus the developer's time. Pro unlocks through Play Billing with no account, and a direct APK can use an offline-signed license key.

**Planning scenarios.** These are assumptions, not forecasts. Conversion is assumed at 2% to 4% of installs.

| Scenario     | Paid licenses | Gross at $29 | Installs implied           |
| ------------ | ------------- | ------------ | -------------------------- |
| Conservative | 2,000         | $58,000      | 50,000 to 100,000          |
| Base         | 8,000         | $232,000     | 200,000 to 400,000         |
| Ambitious    | 35,000        | $1,015,000   | About 875,000 to 1,750,000 |

One-time pricing trades recurring revenue for trust. Long-term work is funded by paid major versions, Supporter purchases, licensing deals, and near-zero running costs. Python stays free because it makes hybrid apps possible.

## Go-to-Market

1. **Demo-led launch.** Short videos: share a receipt and get parsed rows, build a hybrid app in one prompt, send an MVP to a tester as a file.
2. **The prompt as a growth engine.** Publish the prompt kit so it works with or without the app, and have generated files include an "Open in Monofile" line.
3. **Communities.** Android, privacy, self-hosting, and vibe-coding communities, plus a Show HN post.
4. **Example files, not a store.** A public set of plain example files anyone can download, with no marketplace and no review queue.
5. **Launch pricing.** The $19 price for early buyers produces the reviews a niche app depends on.

## Roadmap

| Phase                | Scope                                                                                                    | Exit gate                                                           |
| -------------------- | -------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------- |
| 0. Validate          | Landing page, $29 pre-orders, 10 to 20 interviews, throwaway prototype                                   | 100 pre-orders, or 20 target users say they would use it weekly     |
| 1. MVP               | HTML runner, SQLite bridge, share intake, built-in prompt, error console, snapshots and rollback, export | 20 testers; at least 80% of AI-generated files run on the first try |
| 2. Python and hybrid | Standard-library runtime, helper module, hybrid files                                                    | Cold start under 5 seconds on a mid-range phone                     |
| 3. Pro               | Version history, encryption, backup to own storage, device transfer, widgets                             | Paid launch with measured conversion                                |
| 4. Integrations      | NFC and QR, then Bluetooth, one per release                                                              | Each integration used by real apps before the next                  |
| 5. Later             | Local hosting, signed apps, licensing deals                                                              | Only if earlier gates pass                                          |

## Success Metrics

These are hypotheses to test, not promises.

| Metric                                                             | Target          |
| ------------------------------------------------------------------ | --------------- |
| First-run success of AI-generated files, using the built-in prompt | At least 80%    |
| Upgrades completed without data loss                               | 100%            |
| Python cold start on a mid-range Android phone                     | Under 5 seconds |
| Users still opening at least one app after 30 days                 | At least 30%    |
| Free-to-paid conversion                                            | 2% to 4%        |
| Crash-free sessions                                                | At least 99.5%  |

## Risks and Mitigations

| Risk                                         | Impact         | Mitigation                                                                                      |
| -------------------------------------------- | -------------- | ----------------------------------------------------------------------------------------------- |
| Demand is unproven                           | High           | Validate before building; stop at Pro if the gates fail                                         |
| AI platforms add persistent offline apps     | Medium to high | Lean on privacy, hybrid files, phone integrations, and the prompt kit                           |
| Python or WebView performance disappoints    | High           | Benchmark early, download on demand, ship HTML first if needed                                  |
| Malicious or buggy files                     | High           | Sandbox, permission label, source display, snapshots, rollback                                  |
| Play policy on downloaded code               | High           | Keep all code inside an interpreter or VM with indirect access; review policy before submission |
| Native-bridge scope creep                    | Medium         | One integration per release; share targets first                                                |
| One-time pricing cannot fund long-term work  | Medium         | Paid majors, Supporter tier, licensing, near-zero costs                                         |
| Thin moat: plain files and a copyable prompt | Medium         | Polish, reliability, the upgrade engine, community                                              |
| Name collisions                              | Low to medium  | Complete the clearance checks before launch                                                     |

## Platform, Legal, and Policy

- **Play policy:** Google Play restricts apps that download executable code, with an exception for code that runs in an interpreter or virtual machine with only indirect access to Android APIs. Monofile's WebView and WebAssembly design aims to stay inside that exception, and this should be confirmed with a policy review before submission.
- **Privacy:** no account, no telemetry, and no data collected. Crash reports, if any, are opt-in and local.
- **Permissions:** use the system file picker rather than broad storage access, and request Bluetooth, NFC, and camera only when an app first needs them.
- **F-Droid:** it requires open-source software. Either open-core the free runtime or skip F-Droid. This is an open decision.
- **Content responsibility:** Monofile runs files users bring it, hosts nothing, and runs no store. The terms of use should say so.
- **Licensing without accounts:** Play Billing for Play installs, and offline-signed license keys for direct APKs.

## Honest Assessment

Monofile is a coherent niche tool with a clear identity and a cheap path to a first test. It is not yet a proven business.

- **Strengths:** a clear format, a runtime-aware prompt, safe upgrades, and no servers to fund.
- **Weaknesses:** a small audience, an Android-only market that spends less per user than iOS, and no numpy or pandas for serious data work.
- **Likely outcome:** a few thousand to tens of thousands of users and roughly $15,000 to $80,000 a year. $1M needs about 35,000 Pro licenses or a licensing deal.
- **What would raise confidence:** 20 real users from the two groups return the next week, Python starts in under 5 seconds, and strangers pay for Pro before it is finished.
- **Cheapest decisive test:** a prototype with one hybrid file that does a Python calculation, shows an HTML interface, and keeps data across an upgrade.

## Open Questions

- Open-core or closed source, given F-Droid's requirements?
- What are the real size and startup time of the Python runtime on target devices?
- Will a Google Play review accept the interpreter design without changes?
- Is $29 the right Pro price, and how long should the $19 launch price last?
- Which integration follows share targets: NFC and QR, or Bluetooth?
- Does the name clear Google Play, F-Droid, GitHub, domains, and trademark databases?

## The Line We Don't Cross

Monofile will not embed a model as its core, require an account for the core, hold your data hostage, read your files, or charge a subscription for anything that runs on your device.

## Store Listing (Short)

**Monofile: run single-file apps on your Android phone.** Made a tool or an MVP with AI? Send it to testers with no app store. Share the `.html` or `.py` file to Monofile and it runs offline with its own private database. Copy Monofile's built-in prompt into any AI so it writes files that work first time. Update by asking again, and your data survives. Free to run and keep, with a one-time Pro upgrade.
