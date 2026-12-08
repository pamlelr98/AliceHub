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
if "$BIN" --macos-import "$DATA"; then echo "Managed root accepted as import" >&2; exit 1; fi
if "$BIN" --macos-save nonexistent backup; then echo "Unknown game accepted for backup" >&2; exit 1; fi
echo "Native UI bridge smoke checks passed (synthetic library only; no game launched)."
