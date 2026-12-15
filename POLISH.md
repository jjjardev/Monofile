# Polish rules: slop removal and Play readiness (2026-12-15)

Source of truth for this polish round. Researched 2026-12-15 via FlareSolverr
(localhost:8191) fetching: GOV.UK "Use clear language", PlainLanguage.gov
guidelines (via Digital.gov), Wikipedia "Dash" (usage in AI-generated text),
ProofreaderPro and MacroToolkit em-dash guides, Google Play target API level
requirement, Play Data safety form help, and Android accessibility guidance.
Full fetched text snapshot: /tmp/opencode/polish-research.txt (not committed).

## 1. Em dash rule (all user-facing text: zero)

The em dash (U+2014) is legitimate punctuation, but AI text uses it at
3 to 5 times the human rate, and readers now read dense em dashes as a sign
of generated text. Human formal writing uses them rarely (about 0.3 to 1.1
per 1,000 words). Rule for Monofile: no em dashes at all in app UI strings,
Builder prompts, store listing, README, or new docs. Replace by function,
never by blind symbol swap:

- Colon-like (introduces a list or explanation): use a colon.
- Parenthesis-like aside: use commas, parentheses, or split the sentence.
- Appositive renaming: use a comma.
- Abrupt contrast: split into two sentences, or use "but".
- Ranges (2025-2026, pages 38-55): en dash is correct there and may stay
  in docs; in UI copy prefer the word "to" when it reads clearly.
- Compounds: hyphen-minus stays (single-file, AI-powered).

## 2. Plain language rule (GOV.UK and PlainLanguage.gov)

- Short common words: buy not purchase, help not assist, use not utilize,
  about not approximately. Cut buzzwords and jargon unless the term is
  explained in plain words at first use.
- Prefer active voice and verbs over nouns ending in -tion or -ment
  ("we check" not "verification is performed").
- Short sentences. One idea per sentence where the reader must act.
- Say what happens, then why. No throat-clearing ("It is important to note",
  "Furthermore", "Moreover", "In conclusion") unless it carries information.
- Be specific: name the button, the file, the outcome. Vague praise words
  (robust, seamless, powerful, unlock, elevate, leverage, delve, tapestry,
  landscape as a metaphor) are slop. Delete or replace with the concrete fact.
- Watch negative constructions readers misread: "not just X but Y",
  double negatives. State the positive claim directly.
- Contractions are fine ("you'll"), except where a missed "not" flips the
  meaning on a safety instruction. Keep safety steps uncontracted.

## 3. Other AI tells to remove on sight

- Rule-of-three padding where a real list is shorter or longer.
- "Whether you are X or Y" filler framing in UI copy.
- Superlative inflation ("best possible", "game-changer", "revolutionary")
  without a measurable claim next to it.
- Curly quotes in UI strings: use straight quotes or rewrite without them;
  keep the text copy-paste safe for prompts and filenames.
- "Simply", "just", "easily", "effortlessly" minimizers in help copy.
- Heading and label synonyms that drift (the same action named three ways).

## 4. Play readiness baseline (verified in the app today)

- targetSdk 36, compileSdk 36, minSdk 26: already at the current Play
  target API requirement. Keep pinned explicitly (do not delegate).
- Data safety form: required for every published app, even apps that
  collect nothing. A privacy policy URL is required to complete it.
  Third-party SDK data handling must be declared too (WebView defaults here).
- Permissions are already minimal: INTERNET, ACCESS_NETWORK_STATE,
  POST_NOTIFICATIONS. Any new permission needs a Play declaration reason.
- Agent triggers (D108/D111): any build with create-with-AI enabled
  needs the PLAY_POLICY_REVIEW.md re-run and the PRIVACY.md agent
  disclosure before submission, and all public wording stays generic
  about providers with no default, live, or quality claim until the
  D111 gates close.
- Personal-data apps that run downloaded code need the dynamic code
  position re-checked (PLAY_POLICY_REVIEW.md) before the first submission.

## 5. Scope and history rule

Historical records stay as written: spec/decisions.md entries (their
source suffix is structural and checked by the spec verifier),
VERIFICATION.md receipts, CHANGELOG history, and the dated handoff.
Polish applies to live text: lib/ strings and comments, prompts, tests
asserting live strings, README, the store listing, and new docs.
New decision entries are written without em dashes from now on, in a form
the verifier still accepts; if that conflicts, record it as a decision.

## 6. Process (The Artifact Method)

Swarm first (10 read-only lenses), then build-first implementation in the
main context, analyzer after every few files, full tests before any claim.
No APK this round (user instruction: build first, test later, no apk).
No push without the user asking. Every fix cites the finding id it closes.
