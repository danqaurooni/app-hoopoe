"""Command line: ibid serve | doctor | ask | rebuild-cache."""
from __future__ import annotations

import argparse
import asyncio
import importlib.metadata as md
import json
import os
import secrets
import shutil
import subprocess
import sys
import urllib.request
import webbrowser
from pathlib import Path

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
    for key in ("zotero_cli", "corpus_query"):
        p = settings.tool_path(key)
        _ok(f"{key}: {p}") if Path(p).exists() else (bad := bad | _bad(f"{key} not found ({p})", f"set \"{key}\" in {SETTINGS_PATH}"))
    cfg = Path(settings["zotero_mcp_config"])
    _ok(f"zotero-mcp config: {cfg}") if cfg.exists() else (bad := bad | _bad(f"no zotero-mcp config at {cfg}", "corpus-query index setup"))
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


def serve(settings: Settings, port: int | None, open_browser: bool) -> None:
    import uvicorn
    from .server import create_app
    token = secrets.token_urlsafe(24)
    app = create_app(settings, token)
    port = port or settings["port"]
    url = f"http://127.0.0.1:{port}/?t={token}"
    print(f"Ibid.: {url}\n(Keep this window open; Ctrl-C to stop.)")
    # The native Mac app finds a running server here (port and key), or starts one.
    info = Path.home() / ".config" / "ibid" / "server.json"
    info.parent.mkdir(parents=True, exist_ok=True)
    info.write_text(json.dumps({"port": port, "token": token, "pid": os.getpid(), "url": url}))
    os.chmod(info, 0o600)
    if open_browser:
        webbrowser.open(url)
    try:
        uvicorn.run(app, host="127.0.0.1", port=port, log_level="warning")
    finally:
        try:
            if json.loads(info.read_text()).get("pid") == os.getpid():
                info.unlink()
        except (OSError, ValueError):
            pass


async def ask(settings: Settings, workspace: str, question: str, depth: str, language: str, scope: str,
              length: str = "paragraph") -> int:
    from .engine import run_turn
    from .library import Library
    from .records import Store
    store = Store(settings["data_dir"], settings["sync_dir"])
    ws = next((w for w in store.workspaces() if w["title"].lower() == workspace.lower()), None)
    if not ws:
        print(f"No workspace named {workspace!r}. Workspaces: {', '.join(w['title'] for w in store.workspaces()) or 'none'}")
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


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(prog="ibid")
    sub = ap.add_subparsers(dest="cmd")
    s = sub.add_parser("serve", help="start the app (opens the browser)")
    s.add_argument("--port", type=int)
    s.add_argument("--no-browser", action="store_true")
    d = sub.add_parser("doctor", help="check the setup")
    d.add_argument("--engine", action="store_true", help="also send one short test request through Claude Code")
    a = sub.add_parser("ask", help="ask one question from the command line")
    a.add_argument("workspace")
    a.add_argument("question")
    a.add_argument("--depth", default="standard", choices=["fast", "standard", "deep"])
    a.add_argument("--language", default="standard", choices=["simple", "standard", "technical"])
    a.add_argument("--scope", default="workspace", choices=["workspace", "library", "web"])
    a.add_argument("--length", default="paragraph", choices=["sentence", "paragraph", "multi"])
    sub.add_parser("rebuild-cache", help="rebuild the local database from the synced records")
    args = ap.parse_args(argv)
    settings = Settings()
    if args.cmd == "serve":
        serve(settings, args.port, not args.no_browser)
    elif args.cmd == "doctor":
        return doctor(settings, args.engine)
    elif args.cmd == "ask":
        return asyncio.run(ask(settings, args.workspace, args.question, args.depth, args.language, args.scope,
                                 args.length))
    elif args.cmd == "rebuild-cache":
        from .records import Store
        n = Store(settings["data_dir"], settings["sync_dir"]).rebuild()
        print(f"Rebuilt from {n} record(s).")
    else:
        ap.print_help()
    return 0


if __name__ == "__main__":
    sys.exit(main())
