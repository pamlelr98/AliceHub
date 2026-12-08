# AliceHub macOS ARM64 port

Status: experimental, first native desktop port; no macOS build or game run has been verified yet.

## Scope and decisions

- Target Apple Silicon (arm64), macOS 12+ initially; test on MacBook Pro M1 Pro.
- Keep upstream's existing SDL2 desktop launcher and independent engine processes (system3, xsystem35, xsystem4). Reuse the existing desktop launcher, library, import, save and MOD code rather than fork the UI.
- Retain ALICEHUB_LINUX as the shared desktop compatibility flag for now; add a Darwin-specific build flag and conditional code. No changes to Android/iOS/Switch behavior intended.
- System 4: try its existing desktop OpenGL core path on the Apple OpenGL 4.1 implementation. ANGLE/Metal is a separate fallback/long-term milestone if shader or driver incompatibilities justify it. Apple's OpenGL is deprecated.
- Use Homebrew dependencies and a local developer .app first. A developer DMG is not a redistributable, notarized release. Never disable TLS verification or Gatekeeper.
- No GitHub Actions required; build/test locally. Keep main unchanged.

## Milestones

1. Native build: Darwin linker flags, CMake discovery, platform executable/resource paths, App Support data root and safe manual update handling. Compile launcher and all three engines as arm64.
2. Package: stage the existing artwork, shaders, fonts and support resources into Contents/Resources/alicehub; place engine executables alongside launcher in Contents/MacOS. Build a local .app and optional developer DMG; validate architecture/signature and record dylib dependencies.
3. Verify on real hardware: launch hub, create isolated test library, import a legally owned game, start/quit each engine, check audio/input, resize/fullscreen/Retina and save round trip. Rance X v1.04 and a separately backed-up Vietnamese patch are the priority for System 4.
4. Resolve real compiler/runtime errors (including shaders and graphics), validate translated text/font, MOD overlays, archive import and save compatibility. Use synthetic test resources for regression tests.
5. Distribution: bundle transitive non-system dylibs and licenses, rewrite install names/rpaths, test on a clean Mac without Homebrew, sign/notarize with an authorized developer identity. Add a macOS-specific release/update channel only after artifacts exist.
6. Maintenance: keep changes minimal, rebase/merge upstream on this branch, rerun smoke/regression checks before any PR or release.

## Acceptance gates

- All four binaries are arm64; no Rosetta or iOS simulator required.
- App launches from Finder and Terminal, with writable data outside the bundle.
- User assets and existing saves are not changed by build/packaging.
- Rance X launches and plays, saves can be loaded, Vietnamese font and menus work; no claim until tested.
- Linux/Android/iOS/Switch build behavior remains unchanged (regression tests).
- A portable DMG is accepted only when tested on a clean Mac; the initial development DMG requires matching local Homebrew libraries.

## Test log

- Source audit: desktop CMake, launcher platform, System 4 video/shader setup, System 3.5 native build and platform packaging reviewed against fork base d87d2db52d614319319f2881b6004bc7ce8c263e.
- Native compile/runtime: pending macOS host. Linux analysis environment cannot execute macOS SDK builds.
