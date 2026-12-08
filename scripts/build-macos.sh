#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
BUILD="$ROOT/build-macos"
DMG=0
case "${1:-}" in
  "") ;;
  --dmg) DMG=1 ;;
  *) echo "Usage: bash scripts/build-macos.sh [--dmg]" >&2; exit 2 ;;
esac
if [[ "$(uname -s)" != Darwin || "$(uname -m)" != arm64 ]]; then
  echo "Build on a native Apple Silicon macOS terminal (not Rosetta)." >&2
  exit 1
fi
command -v brew >/dev/null || { echo "Install ARM64 Homebrew first." >&2; exit 1; }
xcrun --sdk macosx --show-sdk-path >/dev/null
BREW_PREFIX="$(brew --prefix)"
if [[ "$BREW_PREFIX" != /opt/homebrew ]]; then
  echo "Expected native Apple Silicon Homebrew under /opt/homebrew." >&2
  exit 1
fi

deps=(cmake ninja pkgconf python bison flex sdl2 sdl2_mixer freetype libpng jpeg-turbo libwebp libffi libsndfile libarchive curl cglm)
missing=()
for dep in "${deps[@]}"; do
  if ! brew list --versions "$dep" >/dev/null 2>&1; then missing+=("$dep"); fi
done
if (( ${#missing[@]} )); then
  printf 'Missing dependencies. Run: brew install'
  printf ' %s' "${missing[@]}"
  printf '\n'
  exit 1
fi

export PATH="$BREW_PREFIX/opt/bison/bin:$BREW_PREFIX/opt/flex/bin:$BREW_PREFIX/bin:$PATH"
prefixes="$BREW_PREFIX"
for dep in sdl2 sdl2_mixer freetype libpng jpeg-turbo libwebp libffi libsndfile libarchive curl cglm; do
  prefix="$(brew --prefix "$dep")"
  prefixes="$prefixes;$prefix"
  export PKG_CONFIG_PATH="$prefix/lib/pkgconfig:$prefix/share/pkgconfig:${PKG_CONFIG_PATH:-}"
done

mkdir -p "$BUILD"
python3 -m venv "$BUILD/venv"
"$BUILD/venv/bin/python" -m pip install --disable-pip-version-check 'Pillow>=10,<13'
cmake -G Ninja -S "$ROOT/cmake/macos" -B "$BUILD" \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=12.0 \
  -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
  "-DCMAKE_PREFIX_PATH=$prefixes" \
  "-DPython3_EXECUTABLE=$BUILD/venv/bin/python"
cmake --build "$BUILD" --target macos_app --parallel "${JOBS:-4}"

APP="$BUILD/AliceHub.app"
plutil -lint "$APP/Contents/Info.plist"
: > "$BUILD/dylib-dependencies.txt"
for name in AliceHub AliceHubClassic xsystem4 xsystem35 system3; do
  executable="$APP/Contents/MacOS/$name"
  test -x "$executable"
  [[ "$(lipo -archs "$executable")" == arm64 ]] || { echo "Not arm64: $name" >&2; exit 1; }
  otool -L "$executable" >> "$BUILD/dylib-dependencies.txt"
  codesign --force --sign - "$executable"
done
for item in alicehub.png artwork fonts soundfonts xsystem4/shaders system3/mda support; do
  test -e "$APP/Contents/Resources/alicehub/$item"
done
codesign --force --sign - "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"

if (( DMG )); then
  # Developer-only image: dynamic libraries still require local Homebrew.
  stage="$(mktemp -d "$BUILD/dmg-stage.XXXXXX")"
  trap 'rm -rf -- "$stage"' EXIT
  ditto "$APP" "$stage/AliceHub.app"
  ln -s /Applications "$stage/Applications"
  hdiutil create -ov -format UDZO -volname "AliceHub macOS Dev" \
    -srcfolder "$stage" "$BUILD/AliceHub-macOS-arm64-dev.dmg"
fi
printf '\nApp: %s\nDependency audit: %s\n' "$APP" "$BUILD/dylib-dependencies.txt"
echo "Experimental build: requires Homebrew libraries on this Mac. Test with an isolated library first."
