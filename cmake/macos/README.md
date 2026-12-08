# AliceHub for Apple Silicon (experimental)

AliceHub for Apple Silicon opens with an iPad-inspired SwiftUI launcher. It bundles the SDL2 launcher as AliceHubClassic alongside all three engines. System 4 uses Apple's OpenGL 4.1 core profile.

## Build locally

Install Xcode Command Line Tools (if needed: `xcode-select --install`) and native ARM64 Homebrew. Install the dependencies:

```sh
brew install cmake ninja pkgconf python bison flex sdl2 sdl2_mixer freetype libpng jpeg-turbo webp libffi libsndfile libarchive curl cglm
bash scripts/build-macos.sh
```

Run with `open build-macos/AliceHub.app`. The SwiftUI launcher includes the library, search, favorites, filters, themes and game details. It also handles import and drag-and-drop, save management, MOD installation and removal, and the online catalog. Classic SDL2 screens handle online consent, advanced tools and detailed download controls. Run `bash scripts/test-macos-ui.sh` after building. See [NATIVE_UI.md](NATIVE_UI.md).

For a developer DMG use `bash scripts/build-macos.sh --dmg`. The app uses Homebrew dylibs and an ad-hoc signature. The Homebrew bottles on the test machine include libraries with a macOS 26.0 minimum, so macOS 12 compatibility remains unverified. The build writes the linked library list to `build-macos/dylib-dependencies.txt`.

## First smoke test

Use a new empty data folder so the test cannot modify existing game data:

```sh
TEST_DATA="$(mktemp -d)"
ALICEHUB_DATA_DIR="$TEST_DATA" build-macos/AliceHub.app/Contents/MacOS/AliceHub 2>&1 | tee build-macos/smoke.log
```

Import a copy of a game that you have permission to use. Confirm library scan, game launch, audio, input, quit-to-hub, save/load and import/rollback. Test each engine; prioritize Rance X v1.04 and the Vietnamese font/translation on a separate copy. Do not reuse production saves until a save round-trip succeeds. For regular use the default data path is `~/Library/Application Support/AliceHub/` (unless overridden or a portable data folder is present).

The updater is disabled for this port until macOS release artifacts exist. Update by pulling this branch and rebuilding. See [CODEX_HANDOFF.md](CODEX_HANDOFF.md) for the tested flows and pending game, online and MOD checks.
