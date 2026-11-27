"""The index's settings file (index.conf: shell assignments, KEY=value, as the index tool writes them)."""
from __future__ import annotations

import subprocess
from pathlib import Path

from . import paths


def read(keys: list[str], path: Path | None = None) -> dict:
    """The values of `keys` in index.conf ({} if there is none). Bash reads them, so quoting is understood exactly."""
    path = path or paths.index_conf_dir() / "index.conf"
    if not path.exists():
        return {}
    script = 'source "$1"; shift; for k in "$@"; do printf "%s\\0%s\\0" "$k" "${!k-}"; done'
    p = subprocess.run(["bash", "-c", script, "_", str(path), *keys], capture_output=True, text=True,
                       env={"HOME": str(Path.home()), "PATH": "/usr/bin:/bin"}, timeout=20)
    parts = p.stdout.split("\0")
    return {parts[i]: parts[i + 1] for i in range(0, len(parts) - 1, 2)}
