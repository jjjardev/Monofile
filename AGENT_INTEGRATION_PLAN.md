# Agent integration plan: DeepSeek everywhere it belongs (2026-12-15)

Status 2026-12-15 (same day): New dialogs and Convert dialogs have
the agent route (copy route default). Improve and Console Fix agent
routes are not built yet; they follow the coh2/coh5 sequence below
(shared upgrade apply extraction, upgrade verification, then the
routes). The standalone prototype card is removed; the shared
agent runner dialog remains the engine behind the new routes until
the coh4 skeleton extraction lands with those slices.

Consolidated from six coherence lenses (coh1 config surface, coh2
flow roadmap, coh3 security spec, coh4 Builder UX, coh5 verification
architecture, coh6 docs/spec) plus the earlier rev1/rev7 designs.
This document is the single coherent plan. Older assessments stay as
historical records; where they conflict with this plan, this plan and
the decision log (D108, D110, D111) win.

## Stance in one paragraph

DeepSeek (deepseek-flash) is the default preset for the BYOK agent
prototype only, with thinking configurable (defaults on/high per
Oracle). One real-key New HTML run is device-verified (Bacolod Daily
Weather). Nothing beyond New HTML is built. No production, Play,
privacy, store, or superiority claim follows yet. Spec stays REVIEW,
D96 OPEN, EntireFile clearance gates production (D107).

## Config surface (coh1, landed)

One global last-used snapshot in Prefs: provider, model, thinking,
effort, max tokens (256 to 65536, default 8192), reply timeout
(60/120/180/300/600, default 180), custom base URL. API keys are
per-provider Keystore slots only, never in prefs. Presets carry only
base URL and default model; the request extra body is built by one
pure function (DeepSeek: thinking object plus effort; Custom:
reasoning_effort only while thinking is on; OpenAI preset: nothing).
Temperature is not exposed. Persistence happens only on the Create
tap; Cancel persists nothing.

## Security spec (coh3, landed in this slice)

Transport: pure validator (canonical loopback only for http, userinfo
and query and fragment rejected, redirect non-follow with status
catalog, body-read deadline, status-only error text). Keystore:
fresh AES-GCM key per save, AAD binds version and slot, commit()
durability, delete-alias-first Forget, slot allowlist, scrub on
corrupt get. Custom endpoints: session-only keys, never loaded,
legacy custom slot wiped on dialog entry. Payload preview before
every send (destination, model, attempt, hidden key header, counts,
exact text on request, key-in-message hard block). Failures scrubbed
at one choke point before display or repair resend. Candidate
containing the key can never install.

## Verification architecture (coh5, queued)

Layer 0+1 first: typed verification kinds and findings, manifest
basics (missing manifest fails for agent kinds), migration prefix
check (old steps byte-identical), snapshot-copy dry-run with row and
kv preservation compares, runtime-format match, executemany built-SQL
flag. Manual upgrade adopts the same prefix and preservation checks
through one shared apply path. Layer 2: Python --help smoke in a
Pyodide harness with a stub bridge (spike-gated), hybrid block
compile plus py.call target check. Layer 3: opt-in trial run on the
intake sheet (temp store, all denied), gated on the 60-file corpus
and the Play policy re-run. Rule throughout: verify on copies only,
apply re-verifies at install time, reports go stale.

## Flow roadmap (coh2 slices, dependencies hard)

- Slice 1 (next): shared shell hardening on New HTML. Payload
  preview done in this slice; remaining: placeholder refusal in the
  service, prompt size and token-tier gates, notes capture in
  extraction (diff summaries and CHECK notes shown before install),
  manifest-required and runtime-match verify hardening, config
  block extracted for reuse. 3 to 5 dev-days.
- Slice 2: Convert HTML via agent (3 to 4 days plus device QA).
  Entry inside the existing Convert dialog as a route choice;
  fresh-install verification unchanged; deny-all install; CHECK
  notes shown before install.
- Slice 3: shared upgrade apply extracted from library _upgrade
  (refactor only, 4 to 6 days). Deny-all-on-new-asks proven by test
  before any agent caller exists.
- Slice 4: Improve HTML via agent (8 to 12 days). Snapshot-copy
  dry-run, prefix and preservation compares, deny-all-declared
  reset on agent upgrades, journal and preupgrade snapshot intact.
- Slice 5: Console Fix full-context from the runner (5 to 8 days).
  Prompt byte-identical to the clipboard path; runner closes
  before install; cancel leaves the app running and unquiesced.
- Slice 6: Python spike (3 to 5 days measurement), then Python
  flows (5 to 10 days) only if real DeepSeek Python candidates pass
  verify and --help smoke at the required rate.
- Slice 7: Hybrid flows (5 to 10 days) after Python harness.
- Permanently rejected: light-context console fix via agent,
  QnA agent turns, sample rows via agent, Optimize/Restyle agent
  presets in v1, hosted proxy, on-device primary model.

## UX skeleton (coh4, lands with Slices 1 to 5)

Route choice inside each task dialog (copy route default, fields
preserved on switch), one agent verb template (Create/Convert/
Improve/Fix with AI here), provider config as a collapsed section
when a key is saved, payload preview inside the same dialog,
progress in the same dialog (no separate busy dialog), one result
state per outcome (Install app for New/Convert, Update app for
Improve family, Copy prompt instead on failure). Console sheet
gains one full-width Fix with AI here button; My prompts, guidebook
cards, and tiles stay copy-only entry points. Exact copy table is in
the coh4 lens output in-session 2026-12-15; implement verbatim when
each slice lands, starting with the shared skeleton in Slice 1.

## Docs and gates (coh6, landed as D111)

D111 qualifies D110. PRIVACY.md carries the draft agent section.
PLAY_POLICY_REVIEW.md carries the open re-run addendum. Store
listing stays generic about providers in all cases. README and
CHANGELOG prototype notes carry the qualified scope. Production
slice (before any public agent launch): close Keystore review with
device receipts, decide D96 and refreeze with a normative agent
clause, run the measured baseline with n, publish PRIVACY.md with
the named configuration note, complete the Data safety form, record
the passed Play re-run, and complete EntireFile clearance plus the
D107 rename. If Play ships without the agent, docs state disabled
and out of scope for that build.

## Order of work from here

1. This slice (landed): configurable config, DeepSeek default,
   Keystore persistence, transport security, preview, scrubbing.
2. Slice 1 shared shell hardening (coh2 Seq 0 remainder).
3. Slice 2 Convert HTML agent flow.
4. Slice 3 shared upgrade apply extraction.
5. Slice 4 Improve, Slice 5 Console Fix.
6. Python spike, then Python and Hybrid flows if gates pass.
7. Production gate closure in parallel throughout (Gate 0 items).
