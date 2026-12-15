# Monofile name research: trademark and copyright (2026-12-15)

Web research via FlareSolverr (local, localhost:8191) on 2026-12-15.
This is a search snapshot, not a legal opinion and not a clearance.
A trademark attorney search of USPTO, EUIPO, and WIPO records is still
required before any production launch under this name (spec 3.41, OQ-3).

## Verdict in one paragraph

No United States federal registration for the exact word mark MONOFILE
was found in the Justia federal index. That is not the main risk. The
main risk is an active, commercial product already using the name
Monofile in a closely related field: monofile.ai, "Monofile: the
agentic filesystem", a cloud workspace where people and AI agents
create, share, and version files and apps, with a free plan, API keys,
docs, and a desktop app (v0.1.0, released 2026-07-30). Overlapping
words (Monofile, AI agents, files, versioned history) in software
(Play Classes 9 and 42 territory) is exactly the fact pattern that
creates confusion and opposition risk, registered mark or not.
Production launch under the name Monofile stays blocked until a legal
clearance opinion weighs the monofile.ai use and a fallback name is
chosen (D13 left the fallback open; this research makes it urgent).

## What was checked

### USPTO federal records (via Justia Trademarks index)

Search text "Monofile" returned 2 results, neither is a MONOFILE mark:

- ISALON (Serial 78239247, filed 2003-04-17, owner AMANN NAHGARNE
  GMBH and CO. KG): the word monofile appears only inside the goods
  description ("monofile spun and non spun machine embroidery
  threads"). Yarn class. Not a software conflict.
- TROFIL (Serial 72155399, filed 1962-10-18, owner MONOFIL-TECHNIK
  GESELLSCHAFT FUR SYNTHESE MONOFILE MBH, Germany): filaments and
  synthetic materials (Class 1). The owner name contains Monofile.
  The same owner holds PLATIL (EUIPO filing 1998-09-02, no. 000922112)
  and a WIPO Trofil registration (filed 1962-11-29). Industrial
  filaments, not software. Low confusion risk with an Android app.

No MONOFILE word mark in the US federal index as indexed by Justia.
Caveat: Justia is a secondary index. The USPTO search interface
(tmsearch.uspto.gov) is a JavaScript app and could not be queried by
fetch on this date. EUIPO eSearch and the WIPO Global Brand Database
also returned only their JavaScript shells, so EU and international
records are inconclusive from this pass and need a manual search.

### Live use on the web (common law)

- monofile.ai: live product, "Monofile: the agentic filesystem.
  Built for humans and their agents." Cloud workspace: files, docs,
  diagrams, code; share links, version history, changesets, scoped
  API keys, MCP and CLI access, teams, free plan with unlimited
  files. Copyright line on site: "2026 Monofile". Docs at
  docs.monofile.ai describe accounts, workspaces, sharing, and
  agents. This is concurrent use of the identical name for AI-era
  file software.
- GitHub ilgaribaldi/monofile-releases: "Monofile Desktop v0.1.0",
  first public desktop build (macOS and Windows), released
  2026-07-30. Builds not yet code-signed. Same operator as the
  website, on the evidence of matching product naming and docs.
- GitHub issue discussion referenced an older open-source project
  under the name monofile with a GPL relicensing thread
  (mollersuite/monofile issue 71; the repo itself returned not
  found when fetched, so it may be renamed or removed). Treat as
  a third, smaller use of the name in software.
- Google Play search for "monofile" (2026-12-15): no app named
  Monofile appears. Closest results are unrelated ("MoFile: Photo
  and File Manager", "Mono Files: All-in-One Cloud", Fossify File
  Manager). Our package name com.jjjardev.monofile does not collide
  with a listed Play app found in this pass.

### Domains

- monofile.ai: operated by the agentic filesystem product above.
- monofile.com: parked, registered to a third party (INWX parking).
- monofile.org: parked, registered to a third party (INWX parking).
Our project has no claim on the .com, .org, or .ai domains from this
pass. Any future domain plan needs a fresh availability check.

## Copyright (separate from trademark)

- A name or short phrase is not protected by copyright. The word
  Monofile itself is a trademark question, not a copyright question.
- This repository's code is under the Apache License 2.0 (LICENSE
  file in the repo root). Bundled third-party code keeps its own
  licenses (Pyodide under MPL-2.0, and the packages listed in
  THIRD_PARTY_NOTICES.md). Copyright protection for original code
  arises automatically on creation; US registration is an enforcement
  advantage, not a condition of protection. No copyright registration
  for this project was searched or is claimed here.
- The monofile.ai site carries a 2026 copyright line for its own
  content. Nothing in this project copies that content; the overlap
  is the name and the general concept area only.

## Risk read and recommended next steps

1. Do not treat "no US federal MONOFILE registration found" as a
   clearance. The live monofile.ai product is the controlling fact.
2. Commission a full clearance search (USPTO, EUIPO, WIPO, plus
   common-law web and app-store use) from a trademark attorney, with
   the monofile.ai facts above put to them directly. Ask specifically
   about Class 9 (downloadable software) and Class 42 (SaaS) confusion
   with our offline Android runtime.
3. Pick the D13 fallback name in the same step. Options: rename
   before Play closed testing grows a user base around the name, or
   accept the risk in a recorded Oracle decision with the monofile.ai
   facts stated. Closed testing under the current name remains
   allowed by D68; production does not (spec 3.41).
4. Check first-use dates on both sides before any filing. Our first
   public sideload releases predate the monofile.ai desktop release
   found here (2026-07-30), but the website's own launch date was not
   established in this pass.
5. Re-run this search before production submission. Databases change,
   and the EUIPO and WIPO checks above still need a manual pass.

Raw fetch snapshot: /tmp/opencode/trademark-research.txt (not committed).
