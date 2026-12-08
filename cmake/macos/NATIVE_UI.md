# Native macOS SwiftUI launcher (iPad-inspired)

User decision: adapt the iPad interface for macOS instead of retaining the Switch-style SDL grid as default. This is source implementation, not a verified build.

## Architecture and coverage
- Default executable Contents/MacOS/AliceHub: SwiftUI + AppKit.
- Existing SDL2 launcher/backend: Contents/MacOS/AliceHubClassic. All three engines remain separate processes.
- C bridge uses existing library scanner, stable game instance IDs, path/save resolution, launch routine and transaction checks. JSON schema 1. No shell execution or alternate game database.
- The redesigned native library uses responsive 196-point cover cards, a compact list mode, sidebar counts, artwork, search, sort, favorites, engine filters and a cover-led detail page. A shared surface/button style connects the launcher and management sheets. Artwork preserves aspect ratio; colors support light/dark and custom accent contrast. Six built-in iPad theme palettes, custom accent, and system/light/dark appearance. Native preferences are separate from classic settings.
- Classic screens are still used for advanced options, online consent and detailed task controls. Close the classic window to return; the native UI refreshes after the child exits. Do not run independent managers against the same library concurrently.
- Follow-up implementation: native NSOpenPanel and single-file/folder drag-and-drop, save manager with backend import/export/backup/restore/sync, MOD categories/local archive/online release/install/remove, and online catalog with review/install. These use existing C services and a per-library process lock. Online consent is still managed in the original screen. Native transfer status is indeterminate; detailed pause/retry/cancel controls remain in classic. No local build or runtime verification yet. UIKit-dependent services are not compiled.

## Local Codex next steps
1. Upstream snapshot 24a05ff662e9e77888362f557aa2e29a937839e9 is already integrated by merge commit 0b0229d018782709a3cf2917334527a4b0da90eb. Fetch and check ancestry before any further merge. Keep upstream model and launch semantics. Verify bridge APIs, cJSON link, SDK SwiftUI availability and actual C/Swift builds on M1 Pro.
2. Build scripts/build-macos.sh. The new macos_native_ui CMake target invokes xcrun swiftc. The bundle now has five arm64 executables. Verify signing and dylib checks.
3. Run bash scripts/test-macos-ui.sh (synthetic empty and UTF-8 directory JSON checks; invalid commands rejected). Then test actual native launch from Finder and Terminal, layout/resizing/Retina, theme persistence, artwork, start/quit, import and classic management round-trip using a disposable library. Verify same engine/save/font/encoding as classic. Add interprocess locking if multiple app instances can access one library; test lifecycle/termination and interrupted install recovery.
4. Validate new management screens and operations, including drag/drop, confirmation, rollback, online consent, exact review target and process lock. Add live byte progress, safe cancellation/resume, native terms screen and advanced save editor, then accessibility and localization. Preserve classic fallback. Review custom theme contrast and image cache invalidation.
5. Finish standalone packaging, real game verification and all acceptance gates in CODEX_HANDOFF.md.

No macOS compile, UI screenshot, real game run or smoke-test execution was available when this was authored. Verify the redesigned cover/list layouts at narrow and wide window sizes, long Japanese/Vietnamese titles, all appearance palettes, keyboard and VoiceOver navigation, and the save/MOD/catalog sheets. Report actual test results, not assumptions.
