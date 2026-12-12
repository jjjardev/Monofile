# Stage 4/5 swarm findings (2026-12-12) — fix round

| id | class | author | gate | evidence | decision |
|---|---|---|---|---|---|
| F1 | Security | audit-swarm-1 | device flow | runner.dart:276,281,410 app-controlled filename/name unsanitised path concat (traversal) | fix |
| F2 | Security | audit-swarm-1 | device flow | models.dart:156 allowlist misses readfile/writefile; blob base64 return runner.dart:158; migration SQL unrestricted storage.dart:70 | fix |
| F3 | Security | audit-swarm-1 | device flow | auto-import on resume main.dart:47/library.dart:60, no confirm sheet §3.1; Kotlin unbounded intake + leftover cache MainActivity.kt:76,91 | fix |
| F4 | Security | audit-swarm-1 | unit test | statementAllowed models.dart:149 double-quoted identifiers hide ;/denied words; no prepare-tail; WITH writes routed as read runner.dart:231 | fix |
| F5 | Contradiction | audit-swarm-1 | device flow | upgrade applies DB before code/meta library.dart:307; rollback DB-only, no code/meta/sidecar restore library.dart:424 | fix |
| F6 | Contradiction | audit-swarm-1 | device flow | singleInstance:false storage.dart:55,103,129; snapshot raw-copy races live writer; no quiesce D60 | fix |
| F7 | Contradiction | audit-swarm-1 | unit test | library.json non-atomic write + parse-fail clears all apps storage.dart:35,41 | fix |
| F8 | Security | audit-swarm-1 | device flow | origin host constant 'app' runner.dart:459, no suffix/profile/SafeBrowsing flags, token time-derived runner.dart:34, handler not WebMessageListener, no origin check :163 | fix |
| F9 | Contradiction | audit-swarm-1 | unit test | embedded install skips chainComplete storage.dart:198 stamps target schema anyway; downgrade schema accepted library.dart:266 | fix |
| F10 | Security | audit-swarm-1 | unit test | CSP hosts unvalidated runner.dart:71, attribute breakout, first-head match in comments runner.dart:82, no CSP response header :620 | fix |
| F11 | Contradiction | audit-swarm-1 | device flow | rollback takes latest snapshot incl export snapshots; prune counts exports storage.dart:165,178 library.dart:346,398 | fix |
| F12 | Omission | audit-swarm-1 | device flow | no v1 permission allowlist runner.dart:90-124; pickFile/exportText unchecked; no revoke UI despite promise :111 | fix |
| G1 | Usability | design-swarm-1 | beta tester | prompt_kit_screen.dart:134 Python/hybrid cards dead-end phase-2 text runner.dart:538 | fix |
| G2 | Omission | design-swarm-1 | Stage 3 use | no confirm preview library.dart:195-227; nutrition only in runner | fix |
| G3 | Usability | design-swarm-1 | device flow | fullscreen exit only unlabeled translucent icons runner.dart:660; back-exit undiscoverable | fix |
| G4 | Omission | design-swarm-1 | device flow | console icon unbadged runner.dart:509; errors not surfaced until opened | fix |
| G5 | Ambiguity | design-swarm-1 | Stage 3 use | "change later in app menu" promise runner.dart:111 but no permissions UI anywhere | fix |
| G6 | Ambiguity | design-swarm-1 | beta tester | copy full vs light explained only post-copy runner.dart:373 vs buttons :424,432 | fix |
| G7 | Usability | design-swarm-1 | Stage 3 use | paste Install enabled when empty library.dart:95; CHECK jargon; fixed dialog size risks crowding | fix |
| G8 | Ambiguity | design-swarm-1 | beta tester | prompt preview Share primary vs Copy text button prompt_kit_screen.dart:34-48; trailing copy icon misleading :162 | fix |
| G9 | Usability | design-swarm-1 | device flow | bare spinner library.dart:144; raw exception in Install failed :228 | fix |
| G10 | Omission | design-swarm-1 | beta tester | overflow menu no icons/destructive distinction library.dart:572; raw schema jargon subtitle :569 | fix |
| G11 | Accessibility | design-swarm-1 | device flow | WebView no semantic label runner.dart:552; decorative thumb not excluded library.dart:471 | fix |
| G12 | Usability | design-swarm-1 | device flow | console opens oldest, no jump-to-latest runner.dart:439 | fix |
