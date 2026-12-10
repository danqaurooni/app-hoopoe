#!/bin/bash
# Installs Hoopoe into its own Python environment, using the
# same zotero-mcp and ChromaDB versions as your existing index (so the index is read,
# never migrated). Safe to re-run.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
VENV="$HOME/.local/share/hoopoe/venv"
# Until 0.32 it was in ~/.local/share/hodhod/venv (until 0.27 ~/.local/share/ibid/venv): a new one is made here (a
# venv can't be moved); Hoopoe removes the old one once nothing runs from it.
# Before 0.3 the app was Research Companion: reuse its environment instead of downloading everything again.
OLD="$HOME/.local/share/research-companion/venv"
if [ ! -x "$VENV/bin/python" ] && [ -x "$OLD/bin/python" ]; then VENV="$OLD"; echo "Reusing the existing environment in $OLD"; fi

ZM="$(command -v zotero-mcp || echo "$HOME/.local/bin/zotero-mcp")"
[ -f "$ZM" ] || { echo "zotero-mcp not found. Install it first: uv tool install 'zotero-mcp-server[semantic,pdf]' (then: hoopoe index setup)."; exit 1; }
ZPY="$(head -1 "$ZM" | sed 's/^#![[:space:]]*//' | awk '{print $1}')"
[ -x "$ZPY" ] || { echo "Can't find zotero-mcp's Python ($ZPY)."; exit 1; }
read -r ZV CV PV <<< "$("$ZPY" -c 'import importlib.metadata as m, sys; print(m.version("zotero-mcp-server"), m.version("chromadb"), "%d.%d" % sys.version_info[:2])')"
echo "Your index uses zotero-mcp-server $ZV, chromadb $CV (Python $PV)."

if [ ! -x "$VENV/bin/python" ]; then
  echo "Creating $VENV"
  mkdir -p "$(dirname "$VENV")"
  "$ZPY" -m venv "$VENV" 2>/dev/null || { command -v uv >/dev/null && uv venv --python "$ZPY" "$VENV"; } \
    || { echo "Could not create a Python environment."; exit 1; }
fi
# Reuse zotero-mcp's own packages (zotero-mcp, ChromaDB, onnxruntime, …) instead of downloading
# them again: they are exactly the versions that built your index. A .pth file adds them to this
# environment's search path, after its own packages.
ZSITE="$("$ZPY" -c 'import sysconfig; print(sysconfig.get_paths()["purelib"])')"
OSITE="$("$VENV/bin/python" -c 'import sysconfig; print(sysconfig.get_paths()["purelib"])')"
echo "$ZSITE" > "$OSITE/zotero-mcp-env.pth"
"$VENV/bin/python" -c 'import zotero_mcp, chromadb' || { echo "Can't load zotero-mcp's packages from $ZSITE"; exit 1; }

echo "Installing the app. A first install downloads the Claude Agent SDK (it includes Claude Code, so it is large);"
echo "later installs only download what changed. Progress is shown below."
if "$VENV/bin/python" -m pip --version >/dev/null 2>&1; then
  "$VENV/bin/python" -m pip install --progress-bar on --retries 10 --timeout 60 "$HERE" 2>&1 | grep -v "^Requirement already satisfied"
else
  uv pip install -q --python "$VENV/bin/python" "$HERE"
fi

mkdir -p "$HOME/.local/bin"
ln -sf "$VENV/bin/hoopoe" "$HOME/.local/bin/hoopoe"
ln -sf "$VENV/bin/hodhod" "$HOME/.local/bin/hodhod"   # the earlier names, still answering
ln -sf "$VENV/bin/ibid" "$HOME/.local/bin/ibid"
# corpus-query, the old index tool, is gone since 0.24.5 (its index is `hoopoe index …`; its agent module was dropped).
# Remove the shim earlier installs left, only if it is ours.
OLD_CQ="$HOME/.local/bin/corpus-query"
if [ -f "$OLD_CQ" ] && grep -q "ibid-shim" "$OLD_CQ" 2>/dev/null; then rm -f "$OLD_CQ"; fi
# The app was called Research Companion before 0.3; keep the old command working.
[ -L "$HOME/.local/bin/research-companion" ] && ln -sf "$VENV/bin/hoopoe" "$HOME/.local/bin/research-companion"
echo
echo "Installed: hoopoe"
"$VENV/bin/hoopoe" doctor || true
echo
echo "Next: hoopoe doctor --engine   (one short test through Claude Code)"
echo "Then: open Hoopoe from Applications (hoopoe update installs the Mac app)."
