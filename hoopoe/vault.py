"""The Obsidian vault, reached through Obsidian's own command line (`obsidian`, Settings → General → Command line
interface in Obsidian 1.12.7 or later; see https://obsidian.md/help/cli and the obsidian-cli skill in
https://github.com/obsidianmd/obsidian-skills).

Hoopoe no longer reads the vault folder itself: it asks Obsidian, which knows the vault, its links and its
settings. The CLI needs the Obsidian app running; the first command starts it."""

from __future__ import annotations

import json
import os
import shutil
import subprocess
from pathlib import Path

PLACES = ["/usr/local/bin/obsidian", "/opt/homebrew/bin/obsidian", str(Path.home() / ".local/bin/obsidian"),
          "/Applications/Obsidian.app/Contents/MacOS/obsidian-cli", "/Applications/Obsidian.app/Contents/Resources/obsidian"]


class VaultError(Exception):
    pass


def cli() -> str | None:
    """The `obsidian` command, or None when Obsidian's command line isn't turned on."""
    found = shutil.which("obsidian")
    if found:
        return found
    return next((p for p in PLACES if os.access(p, os.X_OK)), None)


def _run(args: list[str], vault: str = "", timeout: int = 25) -> str:
    exe = cli()
    if not exe:
        raise VaultError("Obsidian's command line isn't on. In Obsidian: Settings → General → Command line interface "
                         "(Obsidian 1.12.7 or later), then restart Hoopoe.")
    argv = [exe] + ([f"vault={vault}"] if vault else []) + args   # vault= must come first
    try:
        p = subprocess.run(argv, capture_output=True, text=True, timeout=timeout)
    except subprocess.TimeoutExpired:
        raise VaultError("Obsidian didn't answer in time (is it starting up?). Try again in a moment.")
    if p.returncode != 0:
        raise VaultError((p.stderr or p.stdout).strip()[:300] or f"obsidian {args[0]} failed")
    return p.stdout


def all_folders() -> list[str]:
    """Every vault Obsidian knows, as folders on disk, from Obsidian's own list (obsidian.json): whether or not it's
    running, and whichever vaults the notes index reads."""
    import json
    from pathlib import Path
    f = Path.home() / "Library/Application Support/obsidian/obsidian.json"
    try:
        d = json.loads(f.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return []
    out = []
    for v in (d.get("vaults") or {}).values():
        p = (v or {}).get("path") if isinstance(v, dict) else None
        if p and Path(p).is_dir() and p not in out:
            out.append(p)
    return out


def vaults() -> list[str]:
    """The vaults Obsidian knows, by name."""
    out = _run(["vaults"])
    names = []
    for line in out.splitlines():
        line = line.strip()
        if not line:
            continue
        # One per line; some versions add the path after a tab or two spaces: keep the name.
        names.append(line.split("\t")[0].split("  ")[0].strip())
    return names


def _path_of(x) -> str:
    if isinstance(x, str):
        return x
    if isinstance(x, dict):
        for k in ("path", "file", "filename", "name"):
            if isinstance(x.get(k), str):
                return x[k]
    return ""


def path(vault: str = "") -> str:
    """Where the vault lives on disk, as Obsidian reports it ("" if it doesn't say). Only the notes index uses this:
    it reads every note to embed it, which the command line isn't made for."""
    try:
        out = _run(["vault", "info=path"], vault).strip()
    except VaultError:
        return ""
    for line in [out] + out.splitlines():
        cand = line.split("\t")[-1].strip()
        if cand.startswith("/") and os.path.isdir(cand):
            return cand
    return ""


def search(query: str, vault: str = "", limit: int = 20) -> list[dict]:
    """Notes whose text matches, each with a line of context: [{path, title, text}]."""
    out = _run(["search:context", f"query={query}", f"limit={limit}", "format=json"], vault)
    hits: list[dict] = []
    try:
        data = json.loads(out)
    except json.JSONDecodeError:
        data = None
    if isinstance(data, dict):
        data = data.get("results") or data.get("files") or list(data.values())
    if isinstance(data, list):
        for x in data:
            path = _path_of(x)
            if not path:
                continue
            text = ""
            if isinstance(x, dict):
                m = x.get("matches") or x.get("context") or x.get("lines") or x.get("text") or ""
                if isinstance(m, list):
                    text = " … ".join(str(_path_of(y) if not isinstance(y, dict) else (y.get("text") or y.get("line") or y.get("content") or "")) for y in m[:3])
                else:
                    text = str(m)
            hits.append({"path": path, "title": Path(path).stem, "text": " ".join(text.split())[:600]})
    else:  # plain text: "path:line: text" or a path per line
        for line in out.splitlines():
            if not line.strip():
                continue
            path, _, rest = line.partition(":")
            text = rest.partition(":")[2] if rest[:1].isdigit() else rest
            hits.append({"path": path.strip(), "title": Path(path.strip()).stem, "text": text.strip()[:600]})
    seen, unique = set(), []
    for h in hits:
        if h["path"] not in seen:
            seen.add(h["path"]); unique.append(h)
    return unique[:limit]


def read(path: str, vault: str = "") -> str:
    return _run(["read", f"path={path}"], vault)
