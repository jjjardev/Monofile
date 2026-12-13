# Monofile, Agent Rules (The Artifact Method)

The specification file `spec/spec.md` is the source of truth. Read it before any
implementation work. If reality contradicts it, stop and ask, spec amendments
are deliberate and attributed, never silent.

## Non-negotiables

- **Analyzer loop.** Run the Analyze command below after every few files. Zero issues
  before continuing. Report analyzer output verbatim, never summarized away.
- **Tests before push.** Run the Test command below fully green before any push. Never
  push a red tree.
- **Never push without being asked.** Commit locally at stage completion;
  pushing, tagging, and releasing are human gates.
- **Never commit secrets.** No signing material, keys, tokens, or
  `key.properties`-style files. Verify with a secret/ignore audit before push.
- **Fix, don't feature-add.** During defect rounds, change only what the defect
  requires. Scope changes go back to the spec and the human.
- **Claims need receipts.** Every "done" or "fixed" carries evidence: command
  output, test results, screenshots, checksums. A claim about web behavior
  needs a webtap.py receipt (screenshot plus JSON receipt, or a flow step
  directory). A claim about Android behavior needs a numbered `uitap.py shot`
  plus the command's stdout (and `--log FILE` when you want an audit trail);
  single uitap.py commands have no JSON receipt writer (flow steps do).

## Commands

- Analyze: `flutter analyze`
- Test: `flutter test`
- Build: `flutter build apk --debug` · release: `flutter build apk --release` + AAB (see RELEASE.md)
- Run/lint/format: `format: `dart format .` · run: `flutter run``

## Workflow expectations

- Follow the stage order: correctness before design, design before deploy,
  deploy before device test, device test before release.
- Topology: parallel read-only subagents for audits; single context for
  sequential, stateful, or irreversible work (deployments, releases, secrets).
- Freeze the contract before Stage 2 and before release. Never build from a
  DRAFT spec or with OPEN questions outstanding unless the Oracle has recorded
  an explicit waiver. If reality contradicts a frozen spec, record a deliberate
  amendment decision; never change it silently.
- Stage 0/1 artifacts live at `spec/spec.md`, `spec/decisions.md`, and
  `spec/open-questions.md`. The decision log is append-only; never rewrite it.
- Keep prompts as pointers. Context belongs in files: this spec, this AGENTS.md,
  committed docs, not in chat.
- Prefer small, honest commits with conventional messages.

## Device/UI work (if applicable)

- Prefer black-box verification on an emulator/device (Android) or in a real
  browser via `webtap.py flow` (web) when the change is user-visible.
- Capture evidence: screenshots for each flow, raw outputs the app produced.
- Distinguish harness artifacts (driver bugs, accessibility quirks) from app
  defects before "fixing" anything.

## Target acceptance tools

- Android: `uitap.py` (needs python3 3.10+ and adb)
- Web: `webtap.py` (needs `pip install playwright` — tested with
  playwright==1.64.0 — and `playwright install chromium`)
- These live in the installed skill folder, not this repo. Resolve the path
  (e.g. `.agents/skills/the-artifact-method/scripts/`) and use it here:
  `python3 /home/jjjarder/.agents/skills/the-artifact-method/scripts/uitap.py` / `python3 /home/jjjarder/.agents/skills/the-artifact-method/scripts/webtap.py`; `/home/jjjarder/.agents/skills/the-artifact-method` is that same skill folder.
- Load the skill's references before the matching stage:
  `/home/jjjarder/.agents/skills/the-artifact-method/references/scribe-protocol.md` before Stage 0/1 work,
  `/home/jjjarder/.agents/skills/the-artifact-method/references/target-bridge.md` before Stage 6b/7
  (device/browser) work. Paths in them are relative to `/home/jjjarder/.agents/skills/the-artifact-method`.
- Confirm()-gated submits need `webtap.py --dialog accept` (or a flow
  step's `"dialog": "accept"`, that step only); dialogs are auto-dismissed
  otherwise. Never commit `"dialog": "accept"` in `.webtap.json`.
  Status-level checks (a CSRF-less POST expecting 419, a redirect) use the
  raw `webtap.py http` verb with `--expect-status`.
- Evidence receipts are release-gating artifacts, not logs. Attach them to
  releases; do not commit runtime state directories.
- `.webtap/state.json` holds cookies and localStorage: credential material.
  Gitignore `.webtap/` and `.uitap/` in the target project — and whatever
  custom state/evidence directories you configure (`--state`,
  `UITAP_EVIDENCE_DIR`, `--evidence-name` paths are operator-chosen and may
  sit outside the ignored dirs; scrub receipts before attaching them to a
  release).
- Treat flow JSON files as executable code: they can tap, type, and make
  raw HTTP requests to arbitrary URLs. Never run an untrusted flow file,
  and never commit real credentials into flow fixtures (secrets typed or
  sent by a flow are redacted from receipts, but the flow file itself
  necessarily contains them).

## Permissions (if the harness supports allowlists)

- Allow: build, test, analyze, format, read-only inspection.
- Ask: network access, installing tools, anything destructive to user files.
- Deny: writing outside the project, touching credentials or signing material.

## Open loops

Maintain a short honest list in the README or release notes: what was not
tested, not metered, or not secured yet. Do not silently drop known gaps.
