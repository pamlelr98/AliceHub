# AliceHub for Apple Silicon (experimental)

This is a source-level port, not a verified release. Its default launcher is a native SwiftUI adaptation of the iPad interface. It reuses the desktop SDL2 backend and all three engines; the original launcher is also bundled as AliceHubClassic. System 4 uses Apple's deprecated OpenGL 4.1 core context initially, not ANGLE/Metal. No GitHub Actions are needed.

## Build locally

Install Xcode Command Line Tools (if needed: `xcode-select --install`) and native ARM64 Homebrew. Install the dependencies:

```sh
brew install cmake ninja pkgconf python bison flex sdl2 sdl2_mixer freetype libpng jpeg-turbo libwebp libffi libsndfile libarchive curl cglm
bash scripts/build-macos.sh
```

Run with `open build-macos/AliceHub.app`. The native library, search, favorites, engine filters, theme and game detail are implemented. Native SwiftUI now handles import/drag-drop, save management, MOD releases/local install/removal, and online catalog with review/install through the existing backend. Classic remains available for online consent, advanced tools and detailed download controls. Close its window to return. Run `bash scripts/test-macos-ui.sh` after building. See [NATIVE_UI.md](NATIVE_UI.md). For a developer-only DMG use `bash scripts/build-macos.sh --dmg`. The initial package depends on Homebrew libraries; ad-hoc signing is not notarization. Do not redistribute as a standalone release. The build writes the dependency audit to `build-macos/dylib-dependencies.txt`.

## First smoke test

Use a new empty data folder so the test cannot modify existing game data:

```sh
TEST_DATA="$(mktemp -d)"
ALICEHUB_DATA_DIR="$TEST_DATA" build-macos/AliceHub.app/Contents/MacOS/AliceHub 2>&1 | tee build-macos/smoke.log
```

Import a copy of a game that you have permission to use. Confirm library scan, game launch, audio, input, quit-to-hub, save/load and import/rollback. Test each engine; prioritize Rance X v1.04 and the Vietnamese font/translation on a separate copy. Do not reuse production saves until a save round-trip succeeds. For regular use the default data path is `~/Library/Application Support/AliceHub/` (unless overridden or a portable data folder is present).

The updater is disabled for this port until macOS release artifacts exist. Update by pulling this branch and rebuilding. Online services and existing MOD handling are inherited but not runtime-validated. No macOS compile or runtime test has yet been performed; capture the first compiler or runtime error and the complete build log for triage. See [PORT_PLAN.md](PORT_PLAN.md).
