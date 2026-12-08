# CODEX_HANDOFF — AliceHub native macOS ARM64

> Handoff recorded 2026-12-08. This is an implementation task, not a request to produce another plan. Read the current source and git state, then implement, build, test and iterate locally. All status below is a verified snapshot, not a claim of a successful macOS build.

## 1. Goal / constraints

- Repository: https://github.com/pamlelr98/AliceHub
- Upstream: https://github.com/TomorrowX6/AliceHub
- Feature branch: `feat/macos-arm64`.
- Target: Apple Silicon MacBook Pro M1 Pro, native arm64 macOS; initial deployment target macOS 12.0 is provisional. No Wine, Android emulator, Rosetta or iOS simulator for the native app.
- User-approved update: use the iPad-inspired SwiftUI launcher on macOS, retaining the existing C/SDL2 backend, the classic launcher and all three engines: `system3`, `xsystem35`, `xsystem4`. Preserve library/import, MOD, save manager, runtime menu, controls and existing online functionality. See `NATIVE_UI.md`.
- Highest-priority real game: Rance X (System 4), including user's Vietnamese-localized copy. Use only legally obtained game files and copies, never commit game assets, saves, credentials or logs containing private paths.
- Build locally with Xcode CLI and Homebrew; do not use GitHub Actions (user has exhausted their allowance). Do not enable workflows or change workflow files to trigger CI. Do not push to main, force-push, reset a dirty tree or discard user edits. Make small reviewable local commits; only push the feature branch when requested/authorized.
- Read any existing AGENTS.md and repository conventions before editing. Keep Linux/Android/iOS/Switch behavior intact.

## 2. Current verified Git state

| Ref at handoff | SHA |
| --- | --- |
| Upstream main | 30a19cdb551f48f18f682315a7659d6bfa9cb338 |
| Fork main (fast-forwarded successfully to upstream) | 30a19cdb551f48f18f682315a7659d6bfa9cb338 |
| Feature common ancestor / old fork main | d87d2db52d614319319f2881b6004bc7ce8c263e |
| Feature head before this documentation commit | a237dbdadaca0990dd3296d9a90b71badec35787 |

Historical snapshot: the feature initially lagged main by 17 commits. UPDATE: merge commit 0b0229d018782709a3cf2917334527a4b0da90eb integrated all 25 commits through upstream 24a05ff662e9e77888362f557aa2e29a937839e9. This is already on feat/macos-arm64; do not redo the merge if that upstream SHA is an ancestor. Fetch and verify current state. No native compilation, game launch or DMG build has been verified. The original feature commits were:

- f5d9db73c95a5a60866d689b384cdc9e4c791458: port plan
- 23557744f1e5294ac87df3734388dacf10ccfe64: Darwin path/platform adaptations
- a237dbdadaca0990dd3296d9a90b71badec35787: CMake, OpenGL and local packaging implementation

Useful links:
- https://github.com/pamlelr98/AliceHub/compare/main...feat/macos-arm64
- https://github.com/pamlelr98/AliceHub/commit/a237dbdadaca0990dd3296d9a90b71badec35787
- See `cmake/macos/PORT_PLAN.md` for original milestones and `cmake/macos/README.md` for initial build directions. This handoff supersedes their old sync status.

## 3. P0 — Sync feature with fork main without losing work

Start in the existing local clone; if absent, clone the feature branch.

```bash
git clone -b feat/macos-arm64 https://github.com/pamlelr98/AliceHub.git
cd AliceHub
# For an existing checkout start here instead:
git status --short --branch
git remote -v
git fetch origin --prune
git switch feat/macos-arm64
git merge --ff-only origin/feat/macos-arm64
git log --oneline --graph --decorate -25
git rev-list --left-right --count origin/main...HEAD
# Only after checking that the working tree is clean:
git merge --no-ff --no-commit origin/main
```

If the local feature has extra commits/diverged, inspect before integrating; do not blindly reset to remote. A fresh fetch may reveal newer upstream work. Do not auto-modify remote main in this task. If main already is an ancestor, skip the merge. Resolve conflicts manually; the following five paths were modified on both sides in the verified snapshot (overlap does not prove a textual conflict):

| Path | Preserve macOS changes while integrating upstream |
| --- | --- |
| cmake/switch/hub/CMakeLists.txt | Darwin dead_strip, CoreFoundation + Iconv; retain upstream new sources, libraries and dependency logic. |
| cmake/switch/hub/platform_linux.c | _NSGetExecutablePath, bundle resources, Application Support root, macOS platform labels, no AppImage on Darwin; preserve upstream save, font, game path, launch args, environment and process changes. |
| cmake/switch/hub/update_screen.c | Keep Linux updater disabled only for macOS; preserve upstream update UI/check/install behavior for existing platforms. |
| xsystem4/CMakeLists.txt | macOS OpenGL::GL and ALICEHUB_MACOS instead of GLES on macOS only; preserve upstream dependency selection and new engine sources. |
| xsystem4/src/video.c | GL 4.1 core profile and GLSL preamble on macOS; no GLEW initialization there; keep new renderer, lifetime, performance and other platform fixes. |

Do not select --ours/--theirs for whole files. Read stage 1/2/3 versions and original commit diffs (`git show <sha> -- <path>`). Also inspect upstream changes to `cmake/linux/CMakeLists.txt`, `cmake/system3/CMakeLists.txt`, `xsystem35/CMakeLists.txt`, new font/text handling, PC save handling and updated native regression tests even if there are no merge conflicts. Verify clean diff and no conflict markers; then finish merge. Confirm `git merge-base --is-ancestor origin/main HEAD`.

## 4. Implemented source map (not runtime-verified)

| Path | Existing work |
| --- | --- |
| cmake/macos/CMakeLists.txt | Apple host + arm64 guard, Homebrew package discovery, reused desktop launcher and engine subprojects, macos_app staging target. |
| cmake/macos/Info.plist.in | Bundle metadata, app executable, initial macOS 12.0 requirement. |
| scripts/build-macos.sh | Dependency preflight, Python venv/Pillow, CMake + Ninja, architecture and dylib checks, ad-hoc signature, optional development DMG. |
| cmake/switch/hub/platform_linux.c | Darwin executable/resource path discovery, root path and label. |
| cmake/switch/hub/CMakeLists.txt | Darwin linker and framework changes. |
| cmake/switch/hub/update_screen.c | Disable Linux AppImage updater for macOS developer build. |
| xsystem4/CMakeLists.txt | Select desktop OpenGL on macOS; retain GLES elsewhere. |
| xsystem4/include/gfx/gl.h | Apple OpenGL/gl3.h. |
| xsystem4/src/video.c | OpenGL 4.1 core context, GLSL 410 core, avoid GLEW on macOS. |
| xsystem4/src/draw.c | GLSL 410 preamble for inline shaders. |

`ALICEHUB_LINUX` currently acts as a shared desktop compatibility flag; `ALICEHUB_MACOS` selects the Darwin-specific behavior. Never define `__linux__` on Darwin. Avoid a large cross-platform macro rename until working builds exist.

Expected local artifacts:
- build-macos/AliceHub.app/Contents/MacOS/{AliceHub,AliceHubClassic,xsystem4,xsystem35,system3}
- build-macos/AliceHub.app/Contents/Resources/alicehub/{artwork,fonts,soundfonts,xsystem4/shaders,system3/mda,support,...}
- build-macos/dylib-dependencies.txt
- build-macos/AliceHub-macOS-arm64-dev.dmg (optional; NOT self-contained)

## 5. P1 — Make a real build on M1 Pro

Check actual OS/SDK/toolchain first. If the Codex session is on Windows/Linux or remote without a macOS SDK, perform code review and static checks only; do not label cross-compilation or Linux tests as a verified macOS build.

```bash
uname -sm
sw_vers
xcode-select -p
xcrun --sdk macosx --show-sdk-path
clang --version
brew --prefix
git status --short
bash -n scripts/build-macos.sh
```

If CLI tools are missing, the user may need to run `xcode-select --install`. Use native /opt/homebrew, not Intel /usr/local. With user authorization install missing dependencies:

```bash
brew install cmake ninja pkgconf python bison flex sdl2 sdl2_mixer freetype libpng jpeg-turbo libwebp libffi libsndfile libarchive curl cglm
mkdir -p build-macos
# Use bash explicitly so a failed build is not hidden by tee:
bash -o pipefail -c 'bash scripts/build-macos.sh 2>&1 | tee build-macos/build.log'
```

Do not merely generate commands for the user if a local terminal is available: run them, inspect the first actionable error, patch the smallest relevant area, rebuild until successful or report the concrete blocker. Keep the build log local. Add an appropriate ignore rule for /build-macos/ and other generated outputs (the original .gitignore only covers /build/ and Android/IDE paths); never stage build artifacts. Use clean, separate build directories when diagnosing stale CMake caches.

Likely integration risks to investigate (hypotheses, not observed errors):
- CMake version and SDK/package discovery; newer CMake policies, Homebrew keg-only libffi/libarchive/curl, pkg-config include/library search, Bison/Flex, SDL2_mixer, libsndfile/Opus, Python Pillow, FetchContent hashes. Preserve upstream dependency checks. Review upstream changes before deciding whether to share new SDL2 FetchContent setup or keep Homebrew discovery.
- Mach-O vs ELF: GNU linker flags (--gc-sections etc.), iconv/CoreFoundation symbols, platform-specific C functions/types, architecture of linked libs. Use Darwin flags only in macOS branches.
- SDL main entry point: ensure actual executable has main (SDL may map it to SDL_main on Apple). Inspect every target before choosing SDL2main linkage or SDL_MAIN_HANDLED + SDL_SetMainReady; keep engine startup order correct. Check process launch from Finder as well as terminal.
- Re-check CMake target scope and generated assets. System3 FetchContent and patched source generation, font files, artwork index, soundfont, shaders, license assets, source checkout completeness and generated paths. Confirm targets AliceHub, xsystem4, xsystem35 and system3 all build.
- macOS system frameworks and library link ordering; review SDL, iconv and all directly compiled libsys4 sources. Validate with otool/lipo rather than assuming a successful link means launch will work.
- Bash compatibility: macOS default Bash is 3.2; inspect empty array handling under set -u, venv/python selection, failure propagation and repeated builds.
- Deployment target 12.0 is tentative; Homebrew libraries may require a newer OS. Inspect actual linked libraries and minimum version metadata before claiming OS support.

## 6. P2 — Launcher and runtime correctness

Start with a disposable library, not the user's real saves. After first build:

```bash
APP="$PWD/build-macos/AliceHub.app"
plutil -lint "$APP/Contents/Info.plist"
for name in AliceHub AliceHubClassic xsystem4 xsystem35 system3; do
  file "$APP/Contents/MacOS/$name"
  lipo -archs "$APP/Contents/MacOS/$name"
  otool -L "$APP/Contents/MacOS/$name"
done
codesign --verify --deep --strict --verbose=2 "$APP"
TEST_DATA="$(mktemp -d)"
printf 'Test library: %s\n' "$TEST_DATA"
# Run binary directly to capture logs; do not use production data.
ALICEHUB_DATA_DIR="$TEST_DATA" "$APP/Contents/MacOS/AliceHub" 2>&1 | tee build-macos/smoke.log
```

Then test a separate Finder launch (`open "$APP"` after confirming which data root it will use; do not allow accidental modification of real games). If tests cannot be performed interactively, report them as pending.

Validate:
- Writable data outside signed app bundle. Default ~/Library/Application Support/AliceHub, explicit ALICEHUB_DATA_DIR / ALICEHUB_ROOT overrides, Unicode and spaces in paths, custom / external disk paths. Current code also honors XDG_DATA_HOME and portable data directory; decide Darwin precedence intentionally, never silently move/delete saves.
- Resolve _NSGetExecutablePath/realpath reliably; children next to launcher in Contents/MacOS; assets in Contents/Resources/alicehub; engine env and save paths passed correctly; no Linux /proc assumption, no CWD dependence. Audit fork/exec and error propagation on Darwin; if needed use safe posix_spawn design preserving existing child arguments, working directory, environment and wait/quit behavior.
- Retain existing UI/menu/controller, archive import (ZIP/7z/RAR/ISO and Japanese filenames), library refresh, import rollback, MOD install and uninstall, save manager, offline local behavior. Verify linked/external paths and font options against current upstream support; do not assume Android-only features exist on desktop.
- HTTPS works with valid CA trust (Homebrew curl or system trust as appropriate). Do not disable certificate or hostname verification. Keep macOS app updater disabled until a real compatible release channel exists. No downloading/replacing Linux AppImage on Mac.
- Test resize/fullscreen, Retina coordinate mapping and keyboard/mouse/trackpad/controller. Handle Finder environment differences; no reliance on user PATH or shell startup.

## 7. P3 — System 4 renderer and Vietnamese games

Existing approach is Apple's OpenGL 4.1 core + GLSL 410 (deprecated but a minimal native first attempt). The iOS/Linux path normally uses OpenGL ES 3; existing source has a desktop OpenGL branch. Validate GL context creation and log vendor/renderer/version. Review actual shader sources plus dynamically generated shader fragments; GLSL layout qualifiers, integer samplers, precision statements, framebuffer formats, blending, readbacks, texture swizzles and GLES-only calls can differ. Verify the full renderer and effects, not just a window opening.

- First try the existing desktop backend with minimal fixes. Preserve newer upstream video/PartsEngine changes and shader behavior on other platforms.
- If genuine Apple OpenGL incompatibilities remain, document reproducible errors and then evaluate ANGLE (GLES over Metal): actual EGL context + macOS window/surface integration, ANGLE libs and headers, backend selection, shader tests, packaging/licensing. Do not claim ANGLE has been implemented or switch without evidence.
- Rance X: test owned base v1.04 then a backed-up Vietnamese copy, or current actual version if different; never overwrite AIN/EX/font to force compatibility. Check text encoding, Vietnamese Unicode with diacritics, font fallback and custom font selection, dialog/UI and card/menu layouts, effects, audio, save/load and quit/relaunch. Test old save compatibility separately. Keep translation/game patch issues distinct from engine-port bugs.
- Test at least one supported System 1–3 game and one System 3.5–3.9 game using lawful fixtures or owned copies. Without available game data, test synthetic fixtures and label real-game coverage missing.
- Run applicable existing regression tests in xsystem4/test/native after reading their requirements (some require Linux/GLES/toolchain or fixtures). Add small Darwin-specific tests for data root, bundle resources, UTF-8/space paths, executable discovery and architecture checks. Do not rewrite unrelated tests or delete failing tests. Record actual commands, passes, failures and skipped reasons.

## 8. P4 — Packaging and distribution after native build is stable

The current build script produces a developer .app and optional DMG:

```bash
bash -o pipefail -c 'bash scripts/build-macos.sh --dmg 2>&1 | tee build-macos/build-dmg.log'
```

This package can still reference /opt/homebrew and is not redistributable as-is. For a real standalone app:
1. Recursively inspect Mach-O LC_LOAD_DYLIB / LC_RPATH dependencies (including transitive and runtime-loaded libraries).
2. Bundle permitted non-system dylibs/frameworks under Contents/Frameworks and retain their required license texts. Do not copy macOS system libraries.
3. Rewrite IDs/dependencies/rpaths with install_name_tool to bundle-relative @rpath/@loader_path/@executable_path as appropriate. Reject missing libs, accidental absolute Homebrew paths and mixed x86_64 architecture. Audit runtime-loaded codecs/plugins and CA trust.
4. Sign nested libraries and engines before outer app; verify with codesign. Ad-hoc signature is local development only. Developer ID signing and notarization require an authorized identity; do not request secrets in chat or bypass Gatekeeper.
5. Create portable DMG, test on a clean Apple Silicon Mac without Homebrew (or a documented equivalent clean test environment); only then claim standalone.
6. Preserve external game/save data when app updates. Add platform-specific release/update handling only after a compatible release exists.

## 9. Acceptance criteria / deliverable

- [ ] Feature integrates current origin/main with previous port work preserved and no unresolved conflicts.
- [ ] Local configure/build succeeds for all five arm64 executables; report actual macOS/SDK versions.
- [ ] Bundle has all runtime resources and valid signature; launches from terminal and Finder.
- [ ] Game library import, child start/quit, controls, audio, render, and save/load work on disposable library.
- [ ] Rance X with Vietnamese text/font verified (or report exact missing game data/blocker).
- [ ] System3 and System3.5 smoke tests completed or explicitly pending.
- [ ] Existing platform regressions checked where possible; no CI consumed.
- [ ] Developer DMG tested; portable DMG separate milestone, no false claim.
- [ ] Update this handoff with test commands, actual results, unresolved bugs, changed files and next steps. Keep source commits small and local until push is explicitly authorized.

The required next action is **run the native local build and fix concrete errors** after checking git ancestry. The feature already includes upstream through 24a05ff6. Run `bash scripts/test-macos-ui.sh` after compilation and follow `NATIVE_UI.md` for the redesigned cover-grid/list UI, management screens and visual validation. Keep existing backend behavior and do not claim a working build until verified. If blocked, leave the feature in a coherent state, identify exact failing command and error, and give a reproducible next action.