#!/bin/bash
# Hoopoe's test bench: a sample library, stand-ins for Zotero, Ollama and Obsidian, and Hoopoe's server, all in a
# sandbox home folder, so Hoopoe can be run, updated and searched without the researcher's Mac or his library.
#
#   bench/run.sh [HOME_DIR]          builds the library if it isn't there, starts the stand-ins and the server
#   BENCH_FRESH=1 bench/run.sh       rebuilds the library from scratch first
#
# Needs: python3.12 with Hoopoe's dependencies and zotero-mcp-server[semantic,pdf] (BENCH_PY, default: python3),
# reportlab and pymupdf (to make the files), and Node 22 or later (the Debug Bridge stand-in).
# The server answers at http://127.0.0.1:${BENCH_PORT:-8790}/?t=bench with the test engine (HOOPOE_FAKE_ENGINE=1):
# answers come from a stand-in, not the AI model.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(dirname "$HERE")"
BH="${1:-$HOME/hoopoe-bench}"
PY="${BENCH_PY:-python3}"
PORT="${BENCH_PORT:-8790}"
export HOME="$BH" ZOTERO_LOCAL=true BENCH_BRIDGE_TOKEN="${BENCH_BRIDGE_TOKEN:-bench-token}" HOOPOE_FAKE_ENGINE=1
export PYTHONPATH="$REPO${PYTHONPATH:+:$PYTHONPATH}"
mkdir -p "$BH/.local/bin" "$BH/Sync/Hoopoe" "$BH/Library/Logs"
if [ "${BENCH_FRESH:-}" = 1 ] || [ ! -f "$BH/Zotero/zotero.sqlite" ]; then "$PY" "$HERE/make_library.py" "$BH"; fi
# the commands Hoopoe looks for in ~/.local/bin
ln -sf "$HERE/obsidian" "$BH/.local/bin/obsidian"; chmod +x "$HERE/obsidian"
for c in zotero-cli zotero-mcp; do
  p="$(dirname "$(command -v "$PY" 2>/dev/null || echo "$PY")")/$c"; [ -x "$p" ] && ln -sf "$p" "$BH/.local/bin/$c"
done
export PATH="$BH/.local/bin:$PATH"
# Hoopoe's Corpus settings: the bench's PDF folder, tags on, the Debug Bridge token
"$PY" - <<EOF
import json, pathlib
s = pathlib.Path("$BH/.config/hoopoe/settings.json"); d = json.loads(s.read_text()) if s.exists() else {}
d.update(vault_name="Notes", sync_dir="$BH/Sync/Hoopoe", zotero_bridge_token="$BENCH_BRIDGE_TOKEN", zotero_cli="$BH/.local/bin/zotero-cli")
s.write_text(json.dumps(d, indent=2))
EOF
"$PY" -c "
from hoopoe.indexer import conf
for k, v in (('PDF_DIR', '$BH/Zotero/storage'), ('VAULT_DIR', '$BH/Notes'), ('NOTES_ENABLED', 'yes'), ('OCR_ENABLED', 'yes'), ('OCR_ENGINE', 'tesseract'), ('OCR_LANGS', 'eng')):
    print(conf.set_key(k, v)[1].splitlines()[0])"
pkill -f "bench/fakes.py" 2>/dev/null || true
"$PY" "$HERE/fakes.py" > "$BH/fakes.log" 2>&1 &
sleep 1
echo "Bench home: $BH  (stand-ins: $BH/fakes.log)"
echo "Server: http://127.0.0.1:$PORT/?t=bench"
# where the Mac app looks for a running server (its own HOME: only in a sandbox home or a test machine)
printf '{"port": %s, "token": "bench", "pid": %s}' "$PORT" "$$" > "$BH/.config/hoopoe/server.json"
exec "$PY" -c "import uvicorn; from hoopoe.server import create_app; uvicorn.run(create_app(token='bench'), host='127.0.0.1', port=$PORT, log_level='warning')"
