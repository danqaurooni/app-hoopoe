"""The index's commands: `ibid index …`, `ibid snapshot …`, `ibid notes …`, `ibid web …`, `ibid search …`,
`ibid scope …`, `ibid tags …` (and `python -m ibid.indexer …`, as Ibid.'s server runs them)."""
from __future__ import annotations

import sys

from . import VERSION, prepare_env, prog

USAGE = """The index:
  ibid index setup | test | status | config | log [-f]
  ibid index set KEY VALUE                one setting (ibid index config lists them)
  ibid index update                       incremental update (also re-reads changed PDFs)
  ibid index scheduled                    what Update Index runs: OCR (if on), the update, notes, websites
  ibid index ocr [--dry-run] [--limit N]
  ibid index failed | retry-failed        items whose text extraction failed
  ibid index rebuild                      the whole index again (slow)
  ibid index job remove                   remove the old tool's own scheduled job
  ibid snapshot info [--json] | export FOLDER | inspect FILE [--json] | import FILE [--force] | publish | stamp
  ibid notes update | status [--json] | search "QUERY"
  ibid web update | status [--json] | search "QUERY"
  ibid search "QUERY" --tags "t1, t*" [--limit N] [--keyword]
  ibid scope --tags "…"
  ibid tags [PATTERN]
  ibid index scope-skill                  print the zotero-scope skill (for an agent's skills folder)"""


def _opt(args: list[str], name: str, default: str = "") -> str:
    return args[args.index(name) + 1] if name in args and args.index(name) + 1 < len(args) else default


def main(argv: list[str] | None = None) -> int:
    prepare_env()
    a = list(sys.argv[1:] if argv is None else argv)
    if not a or a[0] in ("-h", "--help", "help"):
        print(USAGE)
        return 0
    cmd, rest = a[0], a[1:]
    sub = rest[0] if rest else ""
    args = rest[1:]
    from . import check, notes, scope, snapshot, update, web, zmcp
    from .conf import set_key
    if cmd == "agent":   # the old tool's agent module, not ported (AGENDA "To do" 2): run from the old script
        import os
        from pathlib import Path
        old = Path(__file__).resolve().parent.parent / "legacy" / "corpus-query"
        os.execve("/bin/bash", ["/bin/bash", str(old), *a], {**os.environ, "CQ_PROG": "corpus-query"})
    if cmd == "version":
        print(VERSION)
        return 0
    if cmd == "index":
        if sub == "setup":
            return check.setup()
        if sub == "test":
            return check.test()
        if sub == "status":
            return check.status()
        if sub == "config":
            return check.config()
        if sub == "log":
            return check.log("-f" in args)
        if sub == "set":
            if len(args) < 2:
                print("Usage: set KEY VALUE")
                check.config()
                return 1
            ok, msg = set_key(args[0], " ".join(args[1:]))
            print(msg)
            return 0 if ok else 1
        if sub == "ocr":
            return update.ocr("--dry-run" in args, int(_opt(args, "--limit", "0") or 0))
        if sub == "update":
            return update.update()
        if sub in ("scheduled", "daily"):
            return update.scheduled()
        if sub == "rebuild":
            return update.rebuild("--yes" in args)
        if sub == "retry-failed":
            return update.retry_failed("--yes" in args)
        if sub == "failed":
            return update.list_failed()
        if sub in ("failed-count", "notext-keys"):
            try:
                print(zmcp.count_failed() if sub == "failed-count" else "\n".join(zmcp.notext_keys()))
                return 0
            except Exception as e:
                print(f"  error: {e}", file=sys.stderr)
                return 1
        if sub == "job":
            if args[:1] == ["remove"]:
                return check.job_remove()
            print(f"The old tool's scheduled job can only be removed now ({prog()} index job remove): Settings → Index → Repeat schedules updates.")
            return 1
        if sub == "scope-skill":
            print(scope.SKILL)
            return 0
    elif cmd == "snapshot":
        sub = sub or "info"
        if sub == "info":
            return snapshot.info("--json" in args)
        if sub == "export":
            return snapshot.export(args[0] if args else "")
        if sub == "inspect":
            return snapshot.inspect(args[0] if args else "", "--json" in args)
        if sub == "import":
            files = [x for x in args if x != "--force"]
            return snapshot.import_(files[0] if files else "", "--force" in args)
        if sub == "publish":
            return snapshot.publish()
        if sub == "stamp":
            return snapshot.stamp()
    elif cmd in ("notes", "web"):
        m = notes if cmd == "notes" else web
        sub = sub or "status"
        if sub == "update":
            return m.update()
        if sub == "status":
            return m.status("--json" in args)
        if sub == "search" and args:
            return m.search(args[0])
    elif cmd == "search":
        q = next((x for i, x in enumerate(rest) if not x.startswith("--") and (i == 0 or rest[i - 1] not in ("--tags", "--limit"))), "")
        return scope.search(q, _opt(rest, "--tags"), int(_opt(rest, "--limit", "10") or 10), "--keyword" in rest)
    elif cmd == "scope":
        return scope.scope(_opt(rest, "--tags") or (rest[0] if rest else ""))
    elif cmd == "tags":
        return scope.tags(rest[0] if rest else "*")
    print(USAGE)
    return 1
