# Native macOS SwiftUI launcher (iPad-inspired)

AliceHub adapts the iPad interface for macOS and opens the SwiftUI library by default.

## Architecture and coverage
- Default executable Contents/MacOS/AliceHub: SwiftUI + AppKit.
- Existing SDL2 launcher/backend: Contents/MacOS/AliceHubClassic. All three engines remain separate processes.
- C bridge uses existing library scanner, stable game instance IDs, path/save resolution, launch routine and transaction checks. JSON schema 1. No shell execution or alternate game database.
- The native library uses responsive cover cards, a compact list, sidebar counts, favorites, search, sorting, engine filters and a cover-led detail view. The launcher and management sheets share surfaces and button styles. The library keeps artwork aspect ratios and supports built-in and custom themes in light and dark appearance.
- Native management includes a file picker and single-file or folder drag-and-drop, save import/export/backup/restore/sync, MOD releases and archive installation/removal, and online catalog review and installation. These use the C backend and a per-library process lock.
- Online catalog now has a native Download action and full bundled terms in English, Chinese and Japanese. Explicit acceptance/revocation writes the existing Classic consent marker through the locked C bridge; downloads still require separate install confirmation after size/target review. Catalog refreshes after Classic or native operations. Classic remains available for advanced game/save tools, MOD access fallback and detailed download controls.

## Local Codex next steps
1. Upstream snapshot 24a05ff662e9e77888362f557aa2e29a937839e9 is already integrated by merge commit 0b0229d018782709a3cf2917334527a4b0da90eb. Fetch and check ancestry before any further merge. Keep upstream model and launch semantics. Verify bridge APIs, cJSON link, SDK SwiftUI availability and actual C/Swift builds on M1 Pro.
2. Build scripts/build-macos.sh. The new macos_native_ui CMake target invokes xcrun swiftc. The bundle now has five arm64 executables. Verify signing and dylib checks.
3. Run bash scripts/test-macos-ui.sh (synthetic empty and UTF-8 directory JSON checks; invalid commands rejected). Then test actual native launch from Finder and Terminal, layout/resizing/Retina, theme persistence, artwork, start/quit, import and classic management round-trip using a disposable library. Verify same engine/save/font/encoding as classic. Add interprocess locking if multiple app instances can access one library; test lifecycle/termination and interrupted install recovery.
4. Validate new management screens and operations, including drag/drop, confirmation, rollback, online consent, exact review target and process lock. Add live byte progress, safe cancellation/resume, native terms UI runtime verification and advanced save editor, then accessibility and localization. Preserve classic fallback. Review custom theme contrast and image cache invalidation.
5. Finish standalone packaging, real game verification and all acceptance gates in CODEX_HANDOFF.md.

The native management build and bridge smoke tests passed on Apple M5 with macOS 26.5.1 and SDK 26.5. The bridge imported the System 3.5 scenario ZIP, prepared its save folders and returned its MOD state in an isolated library. The redesigned launcher displayed a Vietnamese and Japanese fixture title, switched from grid to list, and opened game details and the save manager. Window resizing, all themes, keyboard and VoiceOver navigation, and the MOD and catalog sheets remain to be checked against the redesign. See [CODEX_HANDOFF.md](CODEX_HANDOFF.md) for build and test results.
