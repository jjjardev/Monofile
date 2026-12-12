# Stage 5 design/UX swarm findings (2026-12-13)

| id | class | author | gate | evidence | decision |
|---|---|---|---|---|---|
| V1 | Color | visual-swarm-1 | device screenshot | main.dart:81-90 stock fromSeed teal only, no component themes | fix |
| V2 | Typography | visual-swarm-1 | device screenshot | library.dart:739 subtitle wraps 2 lines, orphan date | fix |
| V3 | Visual | visual-swarm-1 | device screenshot | library.dart:610 full-page screenshot in 52dp cover crop illegible; rainbow hash fallback | fix |
| V4 | Consistency | visual-swarm-1 | device screenshot | prompt_kit_screen.dart:193 bare Cards, switch outside rhythm, open_in_new trailing | fix |
| V5 | Typography | visual-swarm-1 | device screenshot | prompt_kit instructions one unstyled blob | fix |
| V6 | Color | visual-swarm-1 | device screenshot | hardcoded Colors.teal/white/red/grey/black54 bypass scheme | fix |
| V7 | Spacing | visual-swarm-1 | device screenshot | library.dart:653 plain AppBar + oversized SearchBar + stray hint line | fix |
| V8 | Visual | visual-swarm-1 | device screenshot | unthemed AlertDialogs, destructive uses primary button | fix |
| V9 | Visual | visual-swarm-1 | device screenshot | runner chrome plain, nested AppBar in sheet, black54 pills | fix |
| V10 | Typography | visual-swarm-1 | device screenshot | empty states default icon/text, search-empty bare text | defer |
| U1 | Usability | ux-swarm-1 | Stage 3 use | double permission ask (install sheet not persisted); revoke sheet cannot re-grant | fix |
| U2 | Accessibility | ux-swarm-1 | device flow | Semantics container swallows WebView; badge visual-only; python_host labels/aria gaps | fix |
| U3 | Discoverability | ux-swarm-1 | device flow | power features only in overflow; no long-press; Builder icon-only | fix |
| U4 | Feedback | ux-swarm-1 | device flow | silent mutations: upgrade/export/tags/permissions no stage labels or confirmations | fix |
| U5 | Omission | ux-swarm-1 | device flow | no settings/about/host-version surface | defer |
| U6 | Usability | ux-swarm-1 | device flow | sample-rows switch below Improve; 3-dialog chain; hybrid tile stale text; copy closes preview | fix |
| U7 | Usability | ux-swarm-1 | device flow | console sheet closes for copy dialogs; badge substring counting; no filter/clear/jump | fix |
| U8 | Discoverability | ux-swarm-1 | device flow | fullscreen exit only transient snackbar + small pills | fix |
| U9 | Usability | ux-swarm-1 | device flow | CLI page: no file stdin source, Run silent before load, Save always enabled/no feedback | fix |
| U10 | Usability | ux-swarm-1 | device flow | delete under-signalled, no export-first escape; rollback dialog lacks snapshot date/schema | fix |
