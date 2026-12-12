# Spec review findings — round 1 (2026-12-12)

| id | class | author | gate | evidence | decision |
|---|---|---|---|---|---|
| F1 | Security | spec-audit-1 | device spike | spec §3.4-3.6 and §5 (D30)(D4): fixed shared appassets origin contradicts per-app origin; setDataDirectorySuffix is once-per-process so same-process WebViews share storage, origin allowlist cannot distinguish apps | fix |
| F2 | Security | spec-audit-1 | verifier script | spec §3.9 (D25): host cannot distinguish interpolated SQL from literals; no statement-type or ATTACH/PRAGMA denial, single DROP/ATTACH can reach other DB files | fix |
| F3 | Infeasible | spec-audit-1 | device spike | spec §3.11, §3.31, §5 (D26)(D17): Pyodide gives Python window/fetch access and stdlib sqlite3 uses in-worker MEMFS unless replaced; no shim/JS-access removal specified | fix |
| F4 | Security | spec-audit-1 | verifier script | spec §2 (D23): manifest id attacker-controlled, no provenance binding; cloned id can hijack upgrade; id-less files spoofable name matching | fix |
| F5 | Security | spec-audit-1 | device spike | spec §3.8, §3.14 (D29)(D30): interception misses WebSocket/WebRTC/worker fetch; allowlisted remote scripts execute in app origin, can invoke bridge/exfiltrate DB; no CSP/socket block | fix |
| F6 | Security | spec-audit-1 | verifier script | spec §2, AC-8 (D28)(D9): no encoding/checksum/identity binding for binary SQLite in text file; delimiter bytes inside DB or forged delimiter corrupt/substitute data | fix |
| F7 | Contradiction | spec-audit-1 | verifier script | spec §2, §3.16 (D27): schema has version+migrations only, no base CREATE or complete-chain rule; fresh install cannot create initial tables | fix |
| F8 | Infeasible | spec-audit-1 | device spike | spec §2, §3.16 (D7)(D27)(D21): VACUUM INTO needs SQLite 3.27+ not guaranteed at minSdk 26, not checkpoint-and-close; no quiesce rule vs live writes | fix |
| F9 | Contradiction | spec-audit-1 | Play review | spec G-8, §3.32, §3.35, PT-2 (D18)(D19)(D16): Play compliance asserted with no policy-review gate; PT-2 excludes first payload fetch vs AC-12 | fix |
| F10 | Infeasible | spec-audit-1 | device spike | spec §3.9-3.11, §3.31, §5 (D25)(D26)(D17): worker has no window WebMessageListener; stateless one-statement calls cannot map sqlite3 transactions/cursors/executemany; no relay/session protocol | fix |
| F11 | Contradiction | spec-audit-1 | verifier script | spec §3.27, §4, AC-11 (D47): warn-or-block permits incompatible files to run; no numeric comparison or authoritative version source (manifest vs header) | fix |
| F12 | Omission | spec-audit-1 | verifier script | spec §3.10, §2, §5 (D5)(D24)(D37): only db.query named; KV/notify/picker signatures, Python helper, hybrid call contract undefined; prompt kit unverifiable vs bridge | fix |
| G1 | Ambiguity | spec-design-1 | builder spike | (as filed: §13 Export Formats, CSV/TOML/YAML — sections not in this spec; underlying theme = export delimiter unspecified, overlaps F6) | fix |
| G2 | Ambiguity | spec-design-1 | builder spike | (as filed: MAX_FILES caps not in this spec; underlying theme = Python cap numbers unspecified, cf §3.21) | fix |
| G3 | Untestable | spec-design-1 | beta metric | (as filed cites prompt_variant; underlying theme = AC-2 denominator/attempt definition unspecified) | fix |
| G4 | Ambiguity | spec-design-1 | Stage 3 use | (as filed: PT-1 real-device definition; underlying theme = named mid-range device not yet named in PT-1/PT-2) | fix |
| G5 | Omission | spec-design-1 | builder spike | intake duplicates/path traversal — largely N/A to single-file spec; name-match partly covered §2 (D23) | defer |
| G6 | Ambiguity | spec-design-1 | builder spike | (as filed §4 retention windows of another artifact; underlying theme = snapshot retention count unspecified, cf §3.17) | fix |
| G7 | Usability | spec-design-1 | Stage 3 use | (as filed ~1500/3000 tokens not in this spec; underlying theme = word-count measurement method for §3.22/PT-3) | defer |
| G8 | Omission | spec-design-1 | Stage 3 use | error matrix gaps (disk-full, corrupt import) — partially valid vs §4 | fix |
| G9 | Ambiguity | spec-design-1 | builder spike | bundle schema/checksum refs not in this spec; underlying theme overlaps F6 (checksum) | fix |
| G10 | Usability | spec-design-1 | Stage 3 use | library search/sort details unspecified beyond §3.2/DC-1 — partially valid | defer |
| G11 | Ambiguity | spec-design-1 | builder spike | dossier/N-files refs do not exist in this spec | defer |
| G12 | Omission | spec-design-1 | Stage 3 use | merge-conflict editing refs do not exist in this spec (single-file, no editing surface) | defer |
