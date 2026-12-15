# Handoff (Wave B): Monofile, 2026-12-15 23:10 PST

Written at Oracle instruction to stop after the VC 4025 compile.
Read this file first in the next session, then AGENTS.md and
spec/spec.md. The earlier handoff-2026-12-15.md covers everything
before the polish round; this file covers today after it.

## State right now

- Branch: revolution/wave-a @ ab10d1d plus this handoff commit.
  NOT pushed. It contains, in order: polish/slop-play-2026 (0557c90),
  revolution/assessment (revolution assessment + name research),
  then all Wave A/B work. main is still at 0bcaabb (ahead 1 by the
  first handoff, unpushed). Other local branches: polish/slop-play-2026,
  revolution/assessment (both ancestors of wave-a), feat/cli-qna-batch
  and feat/stage8-feature-batch (fully merged into main long ago,
  safe to delete).
- Phone: TECNO KL6 on signed arm64 VC 4025 (just installed, NOT yet
  device-tested for Improve/Console routes). Next test build: 4026+.
  Signer fingerprint unchanged 429af197...747473. User library intact
  plus two agent-created apps: Bacolod Daily Weather (thinking-off
  era, fetch fails offline by design) and Habits (thinking-on era,
  Add flow defect, see below).
- Gates at last commit: flutter analyze clean, flutter test 147/147,
  spec verifier 2.2/2.3 PASS with only the pre-existing documented
  2.1 baseline FAIL (D98). Spec is REVIEW rev24, 112 decisions.

## What shipped today (commits on wave-a, oldest first)

1. Polish D106 (0557c90): zero em dashes in lib and live docs,
   plain-language pass, dialog caps, backup rules root-domain fix
   plus allowBackup=false, PRIVACY.md + STORE_LISTING.md drafts,
   POLISH.md rules. 110 tests.
2. Revolution assessment + name research (82b2b06, 9cb7d86):
   REVOLUTION_ASSESSMENT.md tier ranking; TRADEMARK_RESEARCH.md
   (monofile.ai live collision, earlier use Jul 2026 vs our Dec 2026);
   NAME_RESEARCH.md shortlist. Rank 1 EntireFile.
3. D107 (faaec97): production name decided = EntireFile, rename
   execution deferred to launch gate (code/package/markers stay
   Monofile). Checklist in NAME_RESEARCH.md.
4. Wave A presence (559fb1e): pinned shortcuts with intent routing,
   per-app notification channels/ids, Add to home screen menu.
5. Wave A move bundle (55ff76d): .monofilelib v1 streaming encrypted
   whole-library bundle (1 MiB AES-GCM chunks, chained AAD), plan
   sheet import (new/replace/fork), Settings create/receive.
   Device-verified receive with a host-generated fixture.
6. Wave A trust (fa0378f + bc4b5ad): declared-vs-found confirm rows,
   catalog ref pinning plumbing (kCommunityCatalogRef, still main
   until a release pins a SHA). Device found and fixed a built-SQL
   false negative (segment-based matching).
7. Wave B agent core (d5962ef D108, a622823, 23c6cee): BYOK service
   (OpenAI-compatible transport, host verification, repair loop,
   deny-all install), prototype dialog. Live bogus-key 401 proofs
   for OpenAI (4020) and DeepSeek (4020).
8. DeepSeek + config (567d52e, 29ec7b7, 1e02fd1): DeepSeek preset
   (api.deepseek.com, deepseek-flash then later thinking
   configurable), thinking toggle/effort/maxTokens/timeout in Prefs,
   Keystore-encrypted keys (v1 format, AAD, fresh key per save,
   commit durability, fail-closed delete), strict URL validator,
   payload preview before every send, failure scrubbing.
9. Empty-reply fix (a9a3d88): thinking-on at 9999 tokens returned
   empty content on device; length finishes now stop with guidance,
   empty replies continue as repair rounds, dialog warns below
   16384 tokens with thinking on. Retry at 16384 succeeded:
   Habits app created, checks passed in 1 attempt (shot 203).
   Exercising Habits found its generated Add flow does not persist
   a visible row despite a clean console. Recorded honestly in
   VERIFICATION.md. That app is the Improve test target.
10. Rev9 removal (5469813, df1cdea): templates, wizard, TTS removed
    as scope creep per D109. Do not resurrect without a new decision.
11. D110/D111 qualification + docs (de5cccc, df75536): DeepSeek
    default preset scoped to prototype, configurable config,
    PRIVACY agent section, PLAY_POLICY open addendum, store-listing
    agent wording rules, AGENT_INTEGRATION_PLAN.md.
12. New + Convert routes (583d3d9, 356577e, 4bf1800): route choice
    inside _newApp (all variants) and _convert, copy-paste default
    every open, QnA copy-only, design picker both routes in New,
    Convert HTML-only gate with copy fallback, size gate 90000,
    CHECK notes display, deny-all install with source labels.
    Device-verified on 4024 (shots 211-215).
13. Shared upgrade apply (1e283af): planCodeUpgrade,
    resolveUpgradeApprovals (interactive replica + deny-all),
    MonofileStore.applyUpgrade (quiesce, preupgrade snapshot,
    dry-run refusal, journal swap, history in own try, in-session
    restore), dbRowCounts. Library _upgrade slimmed onto it.
14. Improve verification (8064ac0): verifyAgentImproveCandidate
    (id/format/monotonic/prefix/snapshot-copy dry-run/row+kv
    compares/trust minus historical destructive), buildAgentImproveCandidate,
    installAgentUpgradeCandidate (deny-all). 23 agent tests.
15. Shell extraction + Improve/Console (d709607, ab10d1d):
    showAgentCreationFlow/showAgentPayloadPreview/showAgentResultDialog
    top-level in prompt_kit_screen.dart, wrapper _showAgentPrototype
    kept. showImproveFlow agent route (QnA/design/sample-rows hidden
    on agent, schema-only prompt, Update app, migration summary in
    result). Runner console Fix with AI here (HTML only button,
    byte-identical prompt via buildConsoleFullPromptFor +
    consoleLogSnapshot, log frozen at confirm tap, runner closes
    before apply, watchdog suppressed while dialog open).
    147/147 tests. VC 4025 compiled and installed, NOT yet tested.

## Immediate next step: device-test VC 4025 Improve + Console

Phone already has 4025 installed. Screenshot numbering continues
at 216 in /tmp/opencode/monofile-evidence/wave-a.log (shots 163-215
exist). Suggested sequence:

1. Launch, open Habits, tap Improve (AppBar). Dialog should show
   route selector with Copy prompt default. Switch to
   Improve with AI here: QnA, design, sample rows hidden.
2. Type change request: "Fix the Add button so new habits are
   saved and shown in the Today list after adding and after
   reopening." Tap Improve with AI here.
3. Agent dialog: DeepSeek preset, key should load from Keystore
   (user saved a real key on 4022; note 4021-era keys were
   scrubbed by the v1 format upgrade, current slot is v1).
   Thinking on, maxTokens user-set 16384 from last session,
   timeout 600. Create app, preview screenshot (destination,
   attempt, counts), Send. Wait (thinking on: 1-3 min).
4. Expect Checks passed with migration summary absent (code-only
   change) and Update app. Tap Update app: runner closes via
   override, lands in library. Open Habits, add a habit, verify
   it appears and persists after reload. Screenshot each stage.
   If checks fail instead: record failures verbatim, do not retry
   more than the built-in repairs.
5. Console Fix presence check: open Habits console sheet, confirm
   Fix with AI here button exists (HTML app). Open it, cancel at
   the message dialog, verify app still running. Then open a
   Python app (Hash Chain) console: button must be absent.
6. Append VERIFICATION.md addendum with shot numbers and commit.
   If a defect is found, fix forward with a regression test, one
   rebuild (4026+), retest only the broken path.

## Decisions still needed from the Oracle (Gate 0)

- Register entirefile.com/.app and github.com/entirefile org.
  User said they would do domains themselves on 2026-12-15;
  recheck RDAP before assuming. Free at last check 2026-12-15.
- Trademark counsel on EntireFile (USPTO/EUIPO/WIPO/common law).
  Justia exact search for EntireFile errored inconclusively;
  FlatRedBall uses EntireFile as a feature concept name.
- D88 re-decision: grandfather D101/D102 free, Pro gates only
  unshipped convenience (proposed feature set in rev8 lens).
- D96 sandbox restatement: blocks spec freeze, still OPEN.
- Start Play closed testing paperwork (longest wall-clock gate).
- AC-2 beta (20 testers) never run; recruitment via GitHub
  sideload channel. Agent-vs-copy-paste baseline also unmeasured;
  generation count so far is anecdotal (Bacolod, Habits).

## Queued build slices after the device test

- Coh4 skeleton remainder: progress inside the same dialog instead
  of the separate busy dialog, unified result states, Copy prompt
  rename in runner dialog (currently still Copy for AI).
- Rev5 remainders: widgets (RemoteViews, one declared SELECT),
  WorkManager host-native tasks, headless Python spike verdict.
- Rev2 remainders: SAF folder transport, LAN+QR transport,
  device-verify create-move share completion (receive verified).
- Rev7 trial run on the intake sheet (needs PLAY_POLICY re-run;
  addendum already scoped and OPEN in PLAY_POLICY_REVIEW.md).
- Python smoke harness (coh5 Layer 2 spike) before any Python
  agent execution claims; hybrid compile checks after that.
- Catalog pin: set kCommunityCatalogRef to the reviewed
  monofile-apps commit SHA at the first release that ships it.
- README builder.png is stale again (shows the deleted prototype
  card, shot 182 era). Recapture after the agent routes settle.
- Small: AppMeta.exportedWithData still never persisted (backup
  health indicator idea from handoff 3a, now partly superseded
  by the move bundle).

## Hard-won facts (do not rediscover)

- versionCode: phone at 4025 after this build (4024 previous,
  4023/4022/4021/4020/4016/4017/4018/4019 all burned on test builds).
  Next test build 4026 minimum. Universal release = pubspec build,
  published arm64 = build+2000 (unchanged scheme).
- Builds: GRADLE_OPTS=-Xmx1536m, kill daemons after EVERY compile
  (./gradlew --stop + pkill bracket patterns, verify with ps).
  One build at a time, nothing parallel. The host OOMed once when
  a build shared a command with other work. flutter analyze/test
  are light (Dart VM) and safe alongside uitap.
- DeepSeek: base https://api.deepseek.com, current models
  deepseek-flash and deepseek-v4-pro (docs checked 2026-12-15).
  Thinking on by default; toggle via thinking type enabled/disabled
  plus reasoning_effort low/high/max. Thinking-on replies can
  return empty content if max_tokens is consumed by reasoning:
  dialog warns below 16384 with thinking on. Live success at
  16384 took about a minute and passed in 1 attempt.
- Keystore format v1: "v1:<b64 iv>:<b64 ciphertext>", AAD
  monofile-agent-key|v1|<slot>, fresh AES-256 key per put,
  commit() durability. Pre-v1 ciphertext (4021 dev builds only)
  is scrubbed on first get. Slots: agent_deepseek, agent_openai.
  Custom endpoints never persist keys.
- Device quirks: uitap text into WebView inputs needs the field
  focused first (check focused=true in uiautomator dump), then
  adb input text with %s for spaces works where uitap text lost
  focus. Back key pops runner WebViews straight to library when
  no page history exists. ESC (111) dismisses Flutter dialogs,
  it does NOT just close the keyboard; Back (4) closes keyboard
  first. Grid library needs search filtering to find apps by name
  reliably (scroll-to misses). Picker remembers batchtest folder;
  it was emptied after Wave A tests.
- Spec verifier: only the documented 2.1 baseline FAIL (D98).
  New decision entries: single line, no em dash in entry text,
  structural em dash before source: is required by the verifier.
  Header counts in spec.md and decisions.md must move together.
- Evidence: /tmp/opencode/monofile-evidence/ (shots numbered,
  wave-a.log), VERIFICATION.md addenda are the in-repo receipts.
  Fixture generation for bundle tests used temporary test files
  that were deleted uncommitted; regenerate the same way if needed.

## Working conventions (unchanged)

Automode, build first test later within a slice but analyze after
every few files and full tests green before claiming done. No push
without the Oracle asking. Commit locally per slice with evidence
in the message. Live text carries zero em dashes (POLISH.md);
historical receipts stay as written. Claims need receipts: command
output, test counts, uitap shots with stdout.
