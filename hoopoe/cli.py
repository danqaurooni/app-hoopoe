"""Command line: hoopoe serve | doctor | ask | update | rebuild-cache."""
from __future__ import annotations

import argparse
import asyncio
import importlib.metadata as md
import json
import os
import re
import secrets
import shutil
import subprocess
import sys
import time
import urllib.request
from pathlib import Path

from . import __version__
from .config import SETTINGS_PATH, Settings


def _ok(msg):
    print(f"  ✓ {msg}")


def _bad(msg, fix=""):
    print(f"  ✗ {msg}" + (f"\n      fix: {fix}" if fix else ""))
    return 1


def _zmcp_tool_versions() -> dict:
    """Versions inside the zotero-mcp installation that built the index."""
    zm = shutil.which("zotero-mcp") or str(Path.home() / ".local/bin/zotero-mcp")
    try:
        py = open(zm).readline().strip().lstrip("#!").split()[0]
        out = subprocess.run([py, "-c", "import importlib.metadata as m, json; print(json.dumps({p: m.version(p) "
                              "for p in ('zotero-mcp-server', 'chromadb')}))"], capture_output=True, text=True, timeout=30)
        return json.loads(out.stdout)
    except Exception:
        return {}


def debug_report_cmd() -> int:
    """Through the running server when there is one (it adds the status line and the last updates), else on its own."""
    from . import debug_report, paths
    try:
        info = json.loads(paths.SERVER_INFO.read_text())
        req = urllib.request.Request(f"http://127.0.0.1:{info['port']}/api/debug-report", data=b"{}", method="POST",
                                     headers={"x-hoopoe-token": info["token"], "content-type": "application/json"})
        out = json.loads(urllib.request.urlopen(req, timeout=120).read())["path"]
    except Exception:
        out = str(debug_report.build(Path.home() / "Desktop"))
    print(f"Saved: {out}")
    return 0


def doctor(settings: Settings, engine: bool) -> int:
    bad = 0
    print("Settings:", SETTINGS_PATH)
    print("Library")
    tool_v = _zmcp_tool_versions()
    for pkg in ("zotero-mcp-server", "chromadb"):
        try:
            mine = md.version(pkg)
        except md.PackageNotFoundError:
            bad |= _bad(f"{pkg} not installed here", "re-run install.sh")
            continue
        if tool_v.get(pkg) and tool_v[pkg] != mine:
            bad |= _bad(f"{pkg} {mine} here, {tool_v[pkg]} in your zotero-mcp install (the index's version)",
                        "re-run install.sh so the versions match")
        else:
            _ok(f"{pkg} {mine}" + (" (matches your zotero-mcp install)" if tool_v.get(pkg) else ""))
    for key in ("zotero_cli",):
        p = settings.tool_path(key)
        _ok(f"{key}: {p}") if Path(p).exists() else (bad := bad | _bad(f"{key} not found ({p})", f"set \"{key}\" in {SETTINGS_PATH}"))
    cfg = Path(settings["zotero_mcp_config"])
    _ok(f"zotero-mcp config: {cfg}") if cfg.exists() else (bad := bad | _bad(f"no zotero-mcp config at {cfg}", "hoopoe index setup"))
    try:
        urllib.request.urlopen("http://localhost:11434/api/tags", timeout=3)
        _ok("Ollama running")
    except Exception:
        bad |= _bad("Ollama not reachable", "brew services start ollama")
    try:
        urllib.request.urlopen("http://localhost:23119/api/users/0/items?limit=1", timeout=3)
        _ok("Zotero local API on")
    except Exception:
        bad |= _bad("Zotero local API not reachable", "open Zotero; Settings → Advanced → Allow other applications…")
    print("Sync")
    sync = Path(settings["sync_dir"])
    try:
        (sync / "records").mkdir(parents=True, exist_ok=True)
        t = sync / ".write-test"; t.write_text("x"); t.unlink()
        _ok(f"records folder writable: {sync}")
        print("      In Finder, right-click it → Keep Downloaded (on both Macs).")
    except OSError as e:
        bad |= _bad(f"can't write to {sync}: {e}", f"set \"sync_dir\" in {SETTINGS_PATH}")
    print("Engine")
    cli = settings.claude_cli
    if cli:
        v = subprocess.run([cli, "--version"], capture_output=True, text=True)
        _ok(f"Claude Code: {cli} ({(v.stdout or v.stderr).strip()})")
    else:
        bad |= _bad("Claude Code (`claude`) not found", "install Claude Code and sign in with your Claude plan")
    if os.environ.get("ANTHROPIC_API_KEY"):
        print("  ! ANTHROPIC_API_KEY is set: Claude Code may bill that API key instead of your Claude plan.")
    if engine and cli:
        print("  Testing one short request through Claude Code (uses a little of your plan)…")
        bad |= asyncio.run(_engine_test(settings))
    print()
    print("All checks passed." if not bad else "Some checks failed; see the fixes above.")
    return bad


async def _engine_test(settings: Settings) -> int:
    from claude_agent_sdk import ClaudeAgentOptions, ResultMessage, query
    result = None
    try:
        async for m in query(prompt="Reply with exactly: OK", options=ClaudeAgentOptions(
                tools=[], setting_sources=[], max_turns=1, cli_path=settings.claude_cli,
                model=settings["model"] or None)):
            if isinstance(m, ResultMessage):
                result = m  # keep reading to the end; leaving early makes the SDK complain
    except Exception as e:
        return _bad(f"engine failed: {e}", "run `claude` in Terminal and sign in with your Claude plan")
    if result is None:
        return _bad("engine gave no result")
    if result.is_error:
        return _bad(f"engine returned an error: {result.subtype} {result.result or ''}", "run `claude` once and sign in")
    _ok(f"engine replied: {(result.result or '').strip()[:40]}")
    return 0


def serve(settings: Settings, port: int | None) -> None:
    """Hoopoe's local server. The Mac app starts it (and stops it) by itself; run by hand, it shows why it won't start."""
    import uvicorn
    from .server import create_app
    token = secrets.token_urlsafe(24)
    app = create_app(settings, token)
    port = port or settings["port"]
    url = f"http://127.0.0.1:{port}/?t={token}"
    print(f"Hoopoe's server is running on port {port}. Open the Hoopoe app; Ctrl-C here stops the server.")
    # The native Mac app finds a running server here (port and key), or starts one.
    info = Path.home() / ".config" / "hoopoe" / "server.json"
    info.parent.mkdir(parents=True, exist_ok=True)
    info.write_text(json.dumps({"port": port, "token": token, "pid": os.getpid(), "url": url}))
    os.chmod(info, 0o600)
    try:
        uvicorn.run(app, host="127.0.0.1", port=port, log_level="warning")
    finally:
        try:
            if json.loads(info.read_text()).get("pid") == os.getpid():
                info.unlink()
        except (OSError, ValueError):
            pass


async def ask(settings: Settings, context: str, question: str, depth: str, language: str, scope: str,
              length: str = "paragraph") -> int:
    """One question from the command line, over a scope's sources (or the whole library, or with the web)."""
    from .engine import run_turn
    from .library import Library
    from .records import Store
    store = Store(settings["data_dir"], settings["sync_dir"])
    ws = next((w for w in store.workspaces() if w["title"].lower() == context.lower()), None)
    if not ws:
        print(f"No scope named {context!r}. Scopes: {', '.join(w['title'] for w in store.workspaces()) or 'none'}")
        return 1
    lib = Library(settings.tool_path("zotero_cli"), settings["zotero_mcp_config"])
    async for ev in run_turn(settings, lib, ws, [], question, depth, language, scope, length):
        t = ev["type"]
        if t == "tool":
            print(f"  · {ev['kind']} {ev.get('query') or ev.get('term') or ev.get('key') or ''} → {ev.get('results', '')}", file=sys.stderr)
        elif t in ("status", "error"):
            print(f"  ! {ev['text']}", file=sys.stderr)
        elif t == "done":
            print("\n" + (ev["answer"] or "(no answer)"))
            srcs = ev["run"].get("sources", [])
            if srcs:
                print("\nSources consulted:")
                for s in srcs:
                    print(f"  [{s['key']}] {s.get('authors', '')} ({s.get('year', '')}). {s.get('title', '')}"
                          + (f" — pp. {', '.join(map(str, s['pages']))}" if s.get("pages") else ""))
    return 0


from .updates import REPO
SRC = Path.home() / ".local" / "share" / "hoopoe" / "src"


APP_PATH = "/Applications/Hoopoe.app"


def update(app: bool = True, server: bool = True, dmg_path: str | None = None, reopen: bool = True, background: bool = False,
           force: bool = False) -> int:
    """Brings Hoopoe up to date from GitHub: the server (this command and its code) and the Mac app.
    dmg_path: a disk image already downloaded (fetched ahead, with "update_mode"); reopen: open the app afterwards
    (in the background with `background`)."""
    import signal
    import tempfile
    from .updates import gh_path
    gh = gh_path()
    if not gh:
        print("Hoopoe updates from its private GitHub repository through GitHub's gh tool. Install it and sign in once:\n"
              "  brew install gh && gh auth login\nthen run  hoopoe update  again.")
        return 1
    st = subprocess.run([gh, "auth", "status"], capture_output=True, text=True)
    if st.returncode != 0:
        # gh also fails here when it can't reach GitHub (a network hiccup), not only when signed out: show why.
        said = (st.stderr or st.stdout).strip()
        print("gh couldn't confirm your GitHub sign-in. What it said:\n  " + "\n  ".join(said.splitlines()[-6:]) +
              "\nIf it says you're not logged in or the token is invalid: run  gh auth login.  "
              "If it couldn't connect: check the connection and run  hoopoe update  again.")
        return 1
    subprocess.run([gh, "auth", "setup-git"], capture_output=True)  # lets git use gh's sign-in
    before = __version__
    # 0. Not while an index update runs (0.43.5): restarting the server cut the update off from it. (Since 0.43.5 a
    #    new server follows it again; still, an update half done by the old code and finished under the new is asking
    #    for trouble.) --force goes ahead anyway.
    if server and not force:
        from .library import Library
        busy = [j for j in Library.running_jobs() if j["origin"] != "terminal"] or \
               [j for j in Library.running_jobs() if "hoopoe.indexer" in j["command"]]
        if busy:
            j = busy[0]
            print(f"An index update is running (for {j['elapsed'].strip()}: {j['short']}). Updating now would restart Hoopoe "
                  "in the middle of it.\nRun  hoopoe update  when it has finished (Corpus shows it), or stop it there "
                  "first. To update anyway:  hoopoe update --force")
            return 1
    # 1. The server: a clone of the repository, refreshed, then installed as usual.
    if not server:
        pass
    elif (SRC / ".git").exists():
        r = subprocess.run(["git", "-C", str(SRC), "pull", "--ff-only", "-q"])
    else:
        SRC.parent.mkdir(parents=True, exist_ok=True)
        r = subprocess.run([gh, "repo", "clone", REPO, str(SRC), "--", "-q"])
    if server:
        if r.returncode != 0:
            print(f"Couldn't fetch {REPO} from GitHub (see above).")
            return 1
        # A running server keeps the old code; stop it (the Mac app starts the new one when it opens).
        info = Path.home() / ".config" / "hoopoe" / "server.json"
        try:
            os.kill(json.loads(info.read_text())["pid"], signal.SIGTERM)
            print("Stopped the running server.")
        except (OSError, ValueError, KeyError):
            pass
        if subprocess.run(["bash", str(SRC / "install.sh")], cwd=SRC).returncode != 0:
            print("The server's install failed (see above).")
            return 1
        new = re.search(r'version = "([^"]+)"', (SRC / "pyproject.toml").read_text())
        print(f"Server: {before} → {new.group(1) if new else '?'}")
    # 2. The Mac app: the newest disk image from the repository's releases, copied into /Applications.
    if app and sys.platform == "darwin":
        with tempfile.TemporaryDirectory() as tmp:
            # A disk image fetched ahead ("update_mode"), else the newest release's. GitHub's API sometimes
            # times out on a slow connection: try a few times before giving up.
            ok = False
            if dmg_path and Path(dmg_path).exists():
                shutil.copy(dmg_path, tmp)
                ok = True
            for attempt in range(1, 5):
                if ok:
                    break
                ok = subprocess.run([gh, "release", "download", "--repo", REPO, "--pattern", "Hoopoe-*.dmg", "--dir", tmp, "--clobber"]).returncode == 0
                if not ok and attempt < 4:
                    print(f"Download failed; trying again ({attempt + 1} of 4)…")
                    time.sleep(5 * attempt)
            if not ok:
                print("Couldn't download the Mac app (see above)." + (" The server is updated." if server else "")
                      + "\nTry again with:  hoopoe update --app-only")
                return 1
            dmg = sorted(Path(tmp).glob("Hoopoe-*.dmg"))[0]
            mnt = Path(tmp) / "mnt"
            subprocess.run(["hdiutil", "attach", str(dmg), "-nobrowse", "-quiet", "-mountpoint", str(mnt)], check=True)
            alive = lambda: subprocess.run(["pgrep", "-x", "Hoopoe"], capture_output=True).returncode == 0   # noqa: E731
            try:
                if alive():
                    subprocess.run(["osascript", "-e", 'tell application id "local.hoopoe.app" to quit'], capture_output=True)
                    # It may ask first (unsaved settings): wait for it to go, and leave it alone if it stays.
                    for _ in range(60):
                        if not alive():
                            break
                        time.sleep(1)
                    else:
                        print("Hoopoe didn't quit (it may be waiting for an answer), so the app wasn't replaced."
                              + (" The server is updated." if server else "") + " Quit it, then run:  hoopoe update --app-only")
                        return 1
                src = mnt / "Hoopoe.app"
                shutil.rmtree(APP_PATH, ignore_errors=True)
                subprocess.run(["cp", "-R", str(src), APP_PATH], check=True)
                # Downloaded by gh rather than a browser, it carries no quarantine mark; clear one just in case.
                subprocess.run(["xattr", "-dr", "com.apple.quarantine", APP_PATH], capture_output=True)
            finally:
                subprocess.run(["hdiutil", "detach", str(mnt), "-quiet"])
            print(f"Mac app: {re.sub(r'^Hoopoe-', '', dmg.stem)} installed in /Applications.")
            # The icon you chose (saved by the app), on the new copy before it opens: the Dock shows it from launch.
            # Not the default (Tips): that is the app's own icon, and a saved copy of it would be an
            # earlier version's drawing (0.44.20).
            png = Path.home() / "Library/Application Support/Hoopoe/AppIcon.png"
            try:
                from .config import Settings
                st = Settings()
                default_icon = st.get("icon_style") in (None, "tips") or st.get("icon_style") not in ("ink", "wash", "seal", "dark")
            except Exception:
                default_icon = False
            if default_icon:
                png.unlink(missing_ok=True)
            if png.exists():
                js = ("ObjC.import('AppKit');"
                      f"var img = $.NSImage.alloc.initWithContentsOfFile({json.dumps(str(png))});"
                      f"$.NSWorkspace.sharedWorkspace.setIconForFileOptions(img, {json.dumps(APP_PATH)}, 0);")
                subprocess.run(["osascript", "-l", "JavaScript", "-e", js], capture_output=True)
            # Register the fresh copy with Launch Services first: opening it at once can fail with error -609.
            subprocess.run(["/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister",
                            "-f", APP_PATH], capture_output=True)
            for attempt in range(3 if reopen else 0):
                time.sleep(1 + attempt)
                if subprocess.run(["open", *(["-g"] if background else []), APP_PATH], capture_output=True).returncode == 0:
                    break
            else:
                if reopen:
                    print("Open Hoopoe from /Applications (macOS didn't let it start straight after the install).")
    return 0


# The index's commands (indexer): `hoopoe index update`, `hoopoe snapshot export FOLDER`, `hoopoe notes status`…
INDEX_COMMANDS = {
    "index": "the full-text index: setup, test, status, update, ocr, failed, retry-failed, rebuild, config, set KEY VALUE",
    "snapshot": "the index as one versioned file: info, export FOLDER, inspect FILE, import FILE, publish",
    "notes": "the Obsidian notes index: update, status, search QUERY",
    "web": "the websites index: update, status, search QUERY",
    "search": "search the library: hoopoe search \"QUERY\" --tags \"t1, t*\" [--limit N] [--keyword]",
    "scope": "the items some tags cover: hoopoe scope --tags \"…\"",
    "tags": "list Zotero tags: hoopoe tags [PATTERN]",
}


def index_tool(args: list[str]) -> int:
    """The index's commands, run here (see indexer)."""
    from .indexer.cli import main as run_index
    return run_index(args)


def repeat_check(settings: Settings) -> int:
    """Run by the LaunchAgent every 10 minutes and at login: start an index update if the Repeat rule says one is due."""
    from . import repeat
    from datetime import datetime
    rule = settings.get("repeat") or {"kind": "never"}
    hist = Path(settings["data_dir"]) / "maintenance" / "history.jsonl"
    last = None
    try:
        for line in hist.read_text(encoding="utf-8").splitlines():
            r = json.loads(line)
            if r.get("kind") == "update" and r.get("finished"):
                last = datetime.fromtimestamp(r["finished"])
    except (OSError, ValueError):
        pass
    running = subprocess.run(["pgrep", "-f", "zotero-mcp update-db|hoopoe.indexer index (update|scheduled)"],
                             capture_output=True).returncode == 0

    def start() -> str:
        via = repeat.start_via_server()
        if via:
            return via
        # A paused update waits for Continue; an interrupted one is continued (the index tool picks up its place).
        try:
            stopped = json.loads((Path(os.path.expanduser(settings["data_dir"])) / "maintenance" / "unfinished.json").read_text())
        except (OSError, ValueError):
            stopped = None
        if stopped and stopped.get("state") == "paused":
            return "due, but the last update is paused: waiting for Continue"
        awake = ["/usr/bin/caffeinate", "-i"] if os.path.exists("/usr/bin/caffeinate") else []   # no idle sleep meanwhile
        from . import paths
        paths.INDEX_LOG.parent.mkdir(parents=True, exist_ok=True)
        log = open(paths.INDEX_LOG, "a")   # what it does goes into the index log (the Corpus → Log reads Hoopoe's own runs)
        subprocess.Popen([*awake, sys.executable, "-m", "hoopoe.indexer", "index", "scheduled"],
                         env={**os.environ, "HOOPOE_ASSUME_YES": "1", **({"HOOPOE_CONTINUE": "1"} if stopped else {})},
                         stdout=log, stderr=subprocess.STDOUT, start_new_session=True)
        return "started by itself (Hoopoe isn't running)"

    msg = repeat.check(rule, last, running, start)
    if msg not in ("never", "not due"):
        print(f"{datetime.now():%Y-%m-%d %H:%M} {msg}")
    return 0


def main(argv=None) -> int:
    argv = sys.argv[1:] if argv is None else argv
    if argv and argv[0] in INDEX_COMMANDS:
        return index_tool(argv)
    ap = argparse.ArgumentParser(prog="hoopoe", epilog="The index:\n" + "\n".join(f"  hoopoe {k:<9} {v}" for k, v in INDEX_COMMANDS.items()),
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    from . import __version__
    ap.add_argument("--version", action="version", version=f"Hoopoe {__version__}")
    sub = ap.add_subparsers(dest="cmd")
    s = sub.add_parser("serve", help="run Hoopoe's server (the Mac app does this by itself)")
    s.add_argument("--port", type=int)
    s.add_argument("--no-browser", action="store_true", help=argparse.SUPPRESS)   # what the Mac app passes; there's no other way to run now
    d = sub.add_parser("doctor", help="check the setup")
    d.add_argument("--engine", action="store_true", help="also send one short test request through Claude Code")
    a = sub.add_parser("ask", help="ask one question from the command line, over a scope")
    a.add_argument("context", metavar="SCOPE", help="the scope's name")
    a.add_argument("question")
    a.add_argument("--depth", default="standard", choices=["fast", "standard", "deep"])
    a.add_argument("--language", default="standard", choices=["simple", "standard", "technical"])
    a.add_argument("--scope", default="context", choices=["context", "library", "web"])
    a.add_argument("--length", default="paragraph", choices=["sentence", "paragraph", "multi"])
    sub.add_parser("rebuild-cache", help="rebuild the local database from the synced records")
    sub.add_parser("fix-epubs", help="fix the EPUBs Zotero can't open (XML 1.1), keeping the originals; the Corpus's Update does it too")
    sub.add_parser("debug-report", help="save a debug report (logs, settings without keys, the Corpus's counts) on the Desktop")
    sub.add_parser("repeat-check", help=argparse.SUPPRESS)   # run by the Repeat LaunchAgent
    u = sub.add_parser("update", help="update the server and the Mac app from GitHub")
    u.add_argument("--server-only", action="store_true", help="leave the Mac app as it is")
    u.add_argument("--app-only", action="store_true", help="only download and install the Mac app")
    u.add_argument("--force", action="store_true", help="update even while an index update is running")
    u.add_argument("--dmg", help=argparse.SUPPRESS)              # a disk image already downloaded ("update_mode")
    u.add_argument("--no-open", action="store_true", help=argparse.SUPPRESS)      # installed as Hoopoe quits
    u.add_argument("--background", action="store_true", help=argparse.SUPPRESS)   # reopened without taking the screen
    args = ap.parse_args(argv)
    settings = Settings()
    if args.cmd == "serve":
        serve(settings, args.port)
    elif args.cmd == "doctor":
        return doctor(settings, args.engine)
    elif args.cmd == "ask":
        return asyncio.run(ask(settings, args.context, args.question, args.depth, args.language,
                               "workspace" if args.scope == "context" else args.scope, args.length))
    elif args.cmd == "debug-report":
        return debug_report_cmd()
    elif args.cmd == "repeat-check":
        return repeat_check(settings)
    elif args.cmd == "update":
        return update(app=not args.server_only, server=not args.app_only, dmg_path=args.dmg,
                      reopen=not args.no_open, background=args.background, force=args.force)
    elif args.cmd == "fix-epubs":
        from . import epubs, indexconf
        st = Settings()
        src = indexconf.read(["PDF_DIR"]).get("PDF_DIR") or ""
        folders = [Path.home() / "Zotero/storage"] + ([Path(os.path.expanduser(src))] if src else [])
        r = epubs.fix_all(folders, Path(os.path.expanduser(st["data_dir"])))
        print(f"{r['epubs']} EPUBs; {r['checked']} new or changed checked; {r['fixed']} fixed; {r['failed']} couldn't be read."
              + (f"\nOriginals: {Path(os.path.expanduser(st['data_dir'])) / 'epub-originals'}" if r["fixed"] else ""))
        return 0
    elif args.cmd == "rebuild-cache":
        from .records import Store
        n = Store(settings["data_dir"], settings["sync_dir"]).rebuild()
        print(f"Rebuilt from {n} record(s).")
    else:
        ap.print_help()
    return 0


if __name__ == "__main__":
    sys.exit(main())
