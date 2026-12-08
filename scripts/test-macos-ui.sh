#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
BIN="$ROOT/build-macos/AliceHub.app/Contents/MacOS/AliceHubClassic"
[[ "$(uname -s)" == Darwin && -x "$BIN" ]] || { echo "Build the native app on macOS first." >&2; exit 1; }
DATA="$(mktemp -d)"
trap 'rm -rf -- "$DATA"' EXIT
export ALICEHUB_DATA_DIR="$DATA"
"$BIN" --macos-library-json > "$DATA/empty.json"
python3 - "$DATA/empty.json" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as f:
    data = json.load(f)
assert data["schema"] == 1 and data["games"] == [], data
PY
mkdir -p "$DATA/xsystem4/games/Rance X Việt"
"$BIN" --macos-library-json > "$DATA/fixture.json"
python3 - "$DATA/fixture.json" "$DATA" <<'PY'
import json, os, sys
with open(sys.argv[1], encoding="utf-8") as f:
    data = json.load(f)
assert os.path.realpath(data["root"]) == os.path.realpath(sys.argv[2]), data
assert len(data["games"]) == 1, data
game = data["games"][0]
assert game["name"] == "Rance X Việt" and game["engine"] == "xsystem4", game
assert os.path.isdir(game["path"]) and game["id"], game
PY
if "$BIN" --macos-play nonexistent; then echo "Unknown game accepted" >&2; exit 1; fi
if "$BIN" --macos-open invalid; then echo "Unknown screen accepted" >&2; exit 1; fi
"$BIN" --macos-online-catalog > "$DATA/catalog.json"
python3 - "$DATA/catalog.json" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as f:
    data = json.load(f)
assert data["enabled"] is False and isinstance(data["games"], list), data
PY
# Verify the native consent command only against this disposable library.
# These checks do not download or contact the CDN.
test -s "$ROOT/build-macos/AliceHub.app/Contents/Resources/online-download-terms.md"
if "$BIN" --macos-online-consent invalid; then echo "Invalid consent accepted" >&2; exit 1; fi
"$BIN" --macos-online-consent accept > "$DATA/enabled.json"
"$BIN" --macos-online-catalog > "$DATA/persisted.json"
"$BIN" --macos-online-consent disable > "$DATA/disabled.json"
"$BIN" --macos-online-catalog > "$DATA/revoked.json"
python3 - "$DATA" <<'PY'
import json, pathlib, sys
root = pathlib.Path(sys.argv[1])
for name, expected in (("enabled", True), ("persisted", True), ("disabled", False), ("revoked", False)):
    with (root / (name + ".json")).open(encoding="utf-8") as f:
        state = json.load(f)
    assert state["enabled"] is expected and isinstance(state["games"], list), state
assert not (root / ".online-consent-v1").exists()
PY
if "$BIN" --macos-import "$DATA"; then echo "Managed root accepted as import" >&2; exit 1; fi
if "$BIN" --macos-save nonexistent backup; then echo "Unknown game accepted for backup" >&2; exit 1; fi
echo "Native UI bridge smoke checks passed (synthetic library only; no game launched)."
