"""New versions of Hoopoe: each push that changes the Mac app publishes a GitHub release (v0.28.0, with Hoopoe-0.28.0.dmg).
The app asks here, when it opens and once a day (Settings → Updates), whether a newer release exists. What then
happens is a setting:

    ask       a note with Update Now (the default)
    download  the disk image is fetched first; the note offers Restart to Update
    auto      fetched, then installed by itself when Hoopoe has been idle in the background for a while, or when it quits

Installing runs `hoopoe update` (with the fetched disk image, when there is one) detached from this server: it stops the
server, reinstalls it, replaces the app in /Applications and opens it again. The repository is private, so everything
goes through GitHub's gh tool, signed in once (gh auth login), as `hoopoe update` does.
"""
from __future__ import annotations

import json
import os
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

from . import __version__

REPO = "danqaurooni/app-hoopoe"
MODES = ("ask", "download", "auto")
CACHE = Path.home() / "Library" / "Caches" / "Hoopoe" / "update"
SRC = Path.home() / ".local" / "share" / "hoopoe" / "src"

_last: dict = {}          # the last answer from GitHub, kept 10 minutes
_LAST_TTL = 600


class UpdateError(Exception):
    pass


def gh_path() -> str | None:
    return shutil.which("gh") or next((p for p in ("/opt/homebrew/bin/gh", "/usr/local/bin/gh") if os.path.exists(p)), None)


def vtuple(v: str) -> tuple:
    return tuple(int(x) for x in re.findall(r"\d+", v or "")[:4]) or (0,)


def latest(force: bool = False) -> dict:
    """The newest release: {version, published, notes, dmg}. Raises UpdateError with gh's own reason."""
    if not force and _last and time.time() - _last["at"] < _LAST_TTL:
        return _last["release"]
    gh = gh_path()
    if not gh:
        raise UpdateError("GitHub's gh tool isn't installed: brew install gh && gh auth login")
    p = subprocess.run([gh, "api", f"repos/{REPO}/releases/latest"], capture_output=True, text=True, timeout=30)
    if p.returncode != 0:
        said = (p.stderr or p.stdout).strip().splitlines()
        raise UpdateError("Couldn't ask GitHub for the newest version: " + (said[-1] if said else f"gh exited with {p.returncode}"))
    r = json.loads(p.stdout)
    dmg = next((a for a in r.get("assets", []) if re.fullmatch(r"Hoopoe-.*\.dmg", a.get("name", ""))), None)
    rel = {"version": (r.get("tag_name") or "").lstrip("v"), "published": r.get("published_at"),
           "notes": r.get("body") or "", "dmg": dmg["name"] if dmg else None}
    _last.update(at=time.time(), release=rel)
    return rel


def downloaded(version: str) -> Path | None:
    p = CACHE / f"Hoopoe-{version}.dmg"
    return p if p.exists() and p.stat().st_size > 0 else None


def check(app_version: str = "", force: bool = False) -> dict:
    """What the app shows: the running version (the older of server and app), the newest, and whether it is newer."""
    current = min([v for v in (__version__, app_version) if v], key=vtuple)
    out = {"current": current, "server": __version__, "app": app_version or None, "checked": time.time()}
    try:
        rel = latest(force)
    except (UpdateError, subprocess.TimeoutExpired, ValueError) as e:
        return {**out, "error": str(e) if isinstance(e, UpdateError) else "GitHub didn't answer in time."}
    newer = vtuple(rel["version"]) > vtuple(current)
    return {**out, "latest": rel["version"], "published": rel["published"], "notes": rel["notes"][:2000],
            "newer": newer, "downloaded": bool(newer and downloaded(rel["version"]))}


def download(version: str) -> Path:
    """Fetches the release's disk image (and the server's code, so installing is quick) into the cache."""
    gh = gh_path()
    if not gh:
        raise UpdateError("GitHub's gh tool isn't installed: brew install gh && gh auth login")
    if p := downloaded(version):
        return p
    CACHE.mkdir(parents=True, exist_ok=True)
    for old in CACHE.glob("Hoopoe-*.dmg"):          # only the newest is kept
        old.unlink(missing_ok=True)
    r = subprocess.run([gh, "release", "download", f"v{version}", "--repo", REPO, "--pattern", "Hoopoe-*.dmg",
                        "--dir", str(CACHE), "--clobber"], capture_output=True, text=True, timeout=900)
    if r.returncode != 0:
        raise UpdateError("Couldn't download the new version: " + ((r.stderr or r.stdout).strip().splitlines() or ["gh failed"])[-1])
    if (SRC / ".git").exists():
        subprocess.run(["git", "-C", str(SRC), "fetch", "-q"], capture_output=True, timeout=300)
    p = downloaded(version)
    if not p:
        raise UpdateError("The download left no disk image.")
    return p


def install(version: str | None, log_dir: Path, reopen: bool = True, background: bool = False) -> None:
    """Starts `hoopoe update` on its own (it outlives this server, which it stops), logging to logs/update.log."""
    args = [sys.executable, "-c", "import sys; from hoopoe.cli import main; sys.exit(main())", "update"]
    if version and (p := downloaded(version)):
        args += ["--dmg", str(p)]
    if not reopen:
        args.append("--no-open")
    elif background:
        args.append("--background")
    log = open(Path(log_dir) / "update.log", "a", encoding="utf-8")
    log.write(f"\n--- {time.strftime('%Y-%m-%d %H:%M:%S')} update to {version or 'the newest'} ---\n")
    log.flush()
    subprocess.Popen(args, stdout=log, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL, start_new_session=True,
                     env={**os.environ, "PATH": os.environ.get("PATH", "") + ":/opt/homebrew/bin:/usr/local/bin"})
