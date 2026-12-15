# Revolution assessment: can Monofile become revolutionary? (2026-12-15)

Ten read-only design lenses (rev1 to rev10), each forced to argue
feasibility against Monofile's hard constraints. This document is the
judgment. Effort figures are the lenses' own solo-developer estimates,
kept as ranges because the lenses disagreed in places.

## Verdict in one paragraph

Yes, a genuinely revolutionary Monofile is possible, but only as a
sequence, not as a big bang. The credible revolution is a combination
no competitor ships today: an AI writes a single file, the host
verifies it before install, it runs offline forever in its own private
database, it sits on the home screen like a real app, and the whole
library moves between devices under the user's own password. That core
is rev2 (move bundle) plus rev5 (presence) plus rev7 (trust label) plus
rev1 (in-app BYOK agent with host verification). Everything else either
compounds that core after it proves demand (rev9 inclusion, rev6
studio, rev3 ecosystem, rev8 billing) or must wait for evidence
(rev4 vault, rev10 desktop). Sum of all ten lenses is 30+ solo weeks
sequential. Doing all of them in one release is fantasy; doing them in
the gated order below is a realistic 12 to 18 month path, with the
revolutionary feeling arriving after Wave A and hardening after Wave B.

## Hard constraints every lens had to respect

- D2: fully offline core, no account, no telemetry, no Monofile server.
- One portable single file runs in WebView or Pyodide after a confirm
  sheet; no downloaded native code; bundled hash-pinned Pyodide.
- Per-app private SQLite, host UUID identity, append-only migrations,
  snapshot and dry-run before upgrade applies.
- Android only, Flutter, one developer, small-memory build host.
- Play gates not yet started: closed testing clock, Data safety form
  plus privacy URL, dynamic-code declaration, target API already 36.
- Trademark: monofile.ai is a live commercial product in the same
  Classes 9 and 42 territory (TRADEMARK_RESEARCH.md). Production under
  the name Monofile stays blocked (spec 3.41, OQ-3) until a clearance
  opinion and a fallback-name decision.
- AC-2 (20 testers, 80 percent first-try, report n) has never run, so
  no creation baseline exists. Three lenses need that baseline before
  their success criteria mean anything.

## Tier ranking

### Tier 1: the revolutionary core. Build next, in this order.

| Lens | Proposal | Solo effort | Judge verdict |
|---|---|---|---|
| rev2 | Move, do not merge: one encrypted whole-library bundle (.monofilelib, chunked AES-GCM, streaming past the 32 MB cap), moved by file, user SAF folder, or LAN with QR bootstrap. Conflicts become visible forks, never silent merge or overwrite. | About 2 weeks new work reusing D101/D58/D60/D90. File transport first. | ADOPT FIRST. Cheapest trust feature, already the top handoff (1.6.0) candidate, and it unlocks scheduled backup (rev5) and the Pro feature rev8 needs. SAF watching and LAN ship only if their own device rows pass. |
| rev5 cheap lanes | Home-screen shortcuts with intent routing, per-app notification ids and channels, host-rendered widgets (one declared SELECT via RemoteViews), WorkManager host-native tasks (snapshots, backup prep, reminders, widget refresh). No new Android permissions. | Shortcuts and notifications small; widgets and task registry medium. About 3 to 5 weeks total. | ADOPT in Wave A. Presence is what stops Monofile feeling like a demo folder. Headless Python background runs stay spike-gated (19 of 20 forced-idle runs or deferred execution fallback). Exact alarms, foreground services, location: rejected. |
| rev7 | Declared / found / tried nutrition label: static mismatch checks (undeclared hosts, remote scripts, string-built SQL, destructive migrations), opt-in trial run on a throwaway database, catalog commit pinning. No risk score, no author badges. | Static pass 4 to 6 days; full ship-ready 3 to 4 weeks. | ADOPT in Wave A. This is the trust differentiator and it reuses the same verifier the rev1 agent needs, so building it once serves two lenses. Corpus gate first: 60 files with pre-registered verdicts, or the feature does not ship. |
| rev1 | BYOK in-app agent: user key in Android Keystore, one OpenAI-compatible protocol, host verification and up to 3 repair rounds, payload preview before every send, output is an ordinary Monofile file through the normal confirm sheet. Host cost zero. | 1 week falsifiable prototype, then 7 to 9 weeks to pilot grade, HTML first. | PILOT, gated. Biggest revolutionary claim (chat-to-app inside the app) and the best cost story (no server). Gates before production: NG-2/D6 amendment (embedded model is a frozen non-goal today), Play policy re-review, trademark clearance, and a measured copy-paste baseline. On-device LLM and hosted proxy: rejected. |

### Tier 2: compounds the core after Wave A proves demand.

| Lens | Proposal | Solo effort | Judge verdict |
|---|---|---|---|
| rev9 | Template gallery (6 starters via existing D100 intake, no D92 break) plus spoken QnA wizard (system TTS reads questions, big tap answers become QnA text). Voice input spike-gated on on-device recognition; cloud speech rejected outright. Localization framework first, one pilot language later. | Templates and wizard about 1 to 2 weeks; TalkBack hardening 5 to 8 days; voice spike 3 to 5 days. | ADOPT EARLY IN WAVE B. Cheapest inclusion win in the set, zero permissions, compounds with rev1 QnA. AC-2 must be reported by segment from now on. |
| rev6 | Creation studio: plain editor first, preview on cloned database, save through snapshot and dry-run as a new Visual Git node, host-run CHECK, read-only diff, smoke capture. Visual builder limited to one list-plus-form template family. | Phase 0 about 4 to 7 weeks. General builder, three-way merge, breakpoints, pixel goldens: cut. | CONDITIONAL. Build Phase 0 only if the rev1 agent pilot shows manual rescue is still the bottleneck. An agent plus rev7 verifier may cover most rescues. Needs a recorded decision before freezing, and the D88 diff-gating question answered first. |
| rev3 | Signed static catalog federation: maintainer-signed catalog.json with author fingerprints, GitHub Pages landing pages, monofile:// deep links with sha256 pins, update radar, offline cache, pseudonymous rating receipts, mirrors. | Full protocol about 29 days; 5 day prototype on the risky seams. | DEFER BUILD, ADOPT PROTOCOL SHAPE NOW. Revolutionary only if supply appears. Seed 10 first-party apps and decide the name before recruiting external authors. Catalog IDs and QR codes must never encode the brand word, so a rename costs nothing. |
| rev8 | Free core forever, one-time Pro for unshipped convenience only (scheduled backup, encrypted transfer, diffing, widgets, theming), country-tiered $19 to $29, client-only acknowledgement, fail-open offline entitlement. Paid packs, revenue share, hosted relay: rejected. | Billing code 40 to 70 hours plus Console setup, after rename. | ADOPT AS THE DECISION, BUILD LAST IN WAVE B. Grandfather D101 encrypted backup and D102 Visual Git as free forever by recorded decision. Pro needs shipped convenience features to sell; rev2 and rev5 supply them. Sustainability floor is about $1,000/month (roughly 41 sales/month at $29 after the Play cut), which lives or dies on install volume. |

### Tier 3: defer until evidence pulls them in.

| Lens | Proposal | Solo effort | Judge verdict |
|---|---|---|---|
| rev4 | Vault Broker: per-app silos stay, host brokers column-scoped consented slices via monofile.vault.query, plus a user-owned knowledge graph and an Ask screen. | 1 week prototype, then 4 to 6 weeks production. | DEFER. Genuinely novel, but it weakens the strongest trust sentence Monofile owns (apps cannot reach each other), needs a D4 and AC-5 amendment, and invites consent fatigue and cross-app inference. Prototype only after Wave A/B demand is proven. No merged database, no ATTACH, no cross-app writes in v1. |
| rev10 | Format standard expansion: publish format 1.0 (manifest, header, detection, migrations, bridge, export block), conformance corpus, reference web runner, then desktop as a Tauri shell. iOS through Safari web only. | Standard extraction 1 to 2 weeks; web runner 1 week prototype plus 2 to 3 weeks beta; desktop 2 to 4 weeks plus signing per OS, only after adoption metrics pass. | SEQUENCE LAST, EXTRACT EARLY. The 1 to 2 week standard extraction is cheap insurance against divergence and can happen any time. Desktop and native iOS stay killed until an outside runner passes the corpus and 10 outside files run first-try. Never mint an extension or domain under the name while OQ-3 is open. |

## Conflicts between lenses, resolved

- **rev3 signing vs rev7 anti-signing:** both right at different
  scopes. Signing is adopted only inside the catalog protocol, where
  it proves continuity (same author fingerprint, same file hash),
  never as a safety verdict on pasted or shared files. No verified
  author badge anywhere.
- **rev1 agent verification vs rev7 label checks:** same engine,
  build once. The static pass and trial-run machinery serve the
  install label and the agent repair loop.
- **rev5 Pro split vs rev8 grandfathering:** consistent after rev8's
  rule. Shortcuts and presence needed to run an app stay free; only
  unshipped convenience (scheduled interpreter tasks, multiple
  widgets, scheduled backup) may be Pro, by recorded D88 amendment.
- **rev7 trial run vs "nothing executes before confirm":** the trial
  is an explicit user tap on the confirm sheet running a throwaway
  copy with zero approvals. That preserves the policy claim in
  substance, but PLAY_POLICY_REVIEW.md must be re-run and rewritten
  before it ships.
- **rev6 studio vs rev1 agent:** both rescue broken generations.
  The agent prevents more failures; the studio fixes what remains
  offline. Build the agent pilot first, measure residual failure,
  then decide the studio scope from that number.
- **rev2 move vs rev8 relay rejection:** no conflict. The bundle
  moves by file, user folder, or LAN. Monofile operates no server.

## Rejected outright (all lenses converged)

Hosted model proxy or sync relay; on-device LLM as primary generator;
automatic SQLite merge or git-style replication; one merged database
or ATTACH; author signing badges for arbitrary files; numeric risk
scores and green safe verdicts; Merkle transparency log; three-way
merge in history; general visual builder with lossless round-trip;
breakpoint debugger and pixel-diff goldens; exact alarms, foreground
services, unused location and battery-exemption permissions; cloud
speech recognition; paid app packs and creator revenue share at solo
scale; Electron desktop and native iOS app.

## Sequence with gates

**Gate 0 (Oracle decisions, zero code, start now):** trademark
clearance opinion plus fallback name (blocks rev1 marketing, rev3
protocol branding, rev8 billing SKUs, rev10 standard title); D88
re-decision grandfathering D101/D102; D96 spec freeze path; Play
closed testing paperwork started (longest wall-clock gate, runs itself
in parallel); AC-2 baseline run (every creation claim needs it).

**Wave A (next release, about 6 to 8 solo weeks):** rev2 bundle with
file transport, rev5 shortcuts plus per-app notifications plus
host-native tasks, rev7 static label rows plus catalog pinning.
Ship gates: rev2 fork and hostile-bundle device tests, rev5 shortcut
tap-to-frame timing, rev7 corpus numbers. Device receipts required.

**Wave B (about 8 to 12 solo weeks, overlapping where independent):**
rev1 one-week prototype, then pilot only if it beats the measured
copy-paste baseline on time and first-install success; rev9 templates
and spoken wizard; rev5 widget lane and headless Python spike verdict;
rev3 five-day protocol prototype once seed apps exist.

**Wave C (evidence-gated):** rev6 studio Phase 0 if residual rescue
load justifies it; rev8 billing code only after rename and after Pro
features from Waves A and B exist; rev3 full catalog build only if
external authors appear; rev4 vault prototype only if users ask to
combine apps; rev10 web reference runner after the name decision,
desktop only after an outside runner passes the corpus.

## Final judgment

Revolutionary is possible. The unfair advantage is not any single
feature; it is the combination of constraints Monofile already chose:
one portable file, host verification instead of trust, private data
that never needs an account, and history that makes every change
reversible. rev2, rev5, rev7, and rev1 turn those properties into
things a user can feel in one session (move everything safely, tap the
app from the home screen, see what the host caught, create the app
without leaving). The failure mode to avoid is building all ten
surfaces at once and finishing none. Judged strictly: fund Gate 0 and
Wave A now, pilot rev1 against a measured baseline, and let demand
pull Tiers 2 and 3 forward. If AC-2, the trademark decision, and Play
closed testing remain unstarted, no feature sequence makes Monofile
revolutionary in the market, only in the repository.
