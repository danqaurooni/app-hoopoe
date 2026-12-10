"""Searches limited to items with given Zotero tags, from the command line (for agents): `hoopoe tags`, `hoopoe scope`,
`hoopoe search`. Wildcards: * any characters, ? one character; a leading # is optional."""
from __future__ import annotations

import fnmatch
import json
import shutil
import subprocess
import sys

from . import HOME, prog


def _cli() -> str:
    return shutil.which("zotero-cli") or str(HOME / ".local/bin/zotero-cli")


def _json(args: list[str]):
    p = subprocess.run([_cli(), "--json", *args], capture_output=True, text=True)
    if p.returncode != 0:
        raise RuntimeError(p.stderr.strip() or f"zotero-cli {' '.join(args)} failed")
    return json.loads(p.stdout)


def normalize(raw: str) -> list[str]:
    return [t.strip().lstrip("#").strip() for t in raw.split(",") if t.strip().lstrip("#").strip()]


def all_tags() -> list[dict]:
    return _json(["get", "tags", "--limit", "1000000"])["data"]["tags"]


def tags(pattern: str = "*") -> int:
    pat = pattern if any(c in pattern for c in "*?") else f"*{pattern}*"
    try:
        hits = sorted((t for t in all_tags() if fnmatch.fnmatchcase(t.get("tag", "").lower(), pat.lower())), key=lambda t: t["tag"].lower())
    except Exception as e:
        print(f"Could not list tags: {e}", file=sys.stderr)
        return 1
    for t in hits:
        n = t.get("numItems")
        print(t["tag"] + (f"  ({n})" if n is not None else ""))
    print(f"{len(hits)} tag(s) match {pattern}", file=sys.stderr)
    return 0


def expand(patterns: list[str]) -> list[str]:
    """Wildcard patterns replaced by the tags they match (said on stderr)."""
    if not any(c in p for p in patterns for c in "*?"):
        return patterns
    names = [t.get("tag", "") for t in all_tags()]
    out = []
    for p in patterns:
        if "*" in p or "?" in p:
            hits = sorted(t for t in names if fnmatch.fnmatchcase(t.lower(), p.lower()))
            print(f"  {p} matches {len(hits)} tag(s): {', '.join(hits) if hits else 'none'}", file=sys.stderr)
            out += hits
        else:
            out.append(p)
    return list(dict.fromkeys(out))


def _who(it: dict) -> str:
    names = [c.get("last") or c.get("name") for c in it.get("creators") or [] if c.get("last") or c.get("name")]
    if not names:
        return "Anon."
    return names[0] + (" et al." if len(names) > 2 else (" & " + names[1] if len(names) == 2 else ""))


def _year(it: dict) -> str:
    d = str(it.get("date") or "")
    for i in range(len(d) - 3):
        if d[i:i + 4].isdigit():
            return d[i:i + 4]
    return "n.d."


def items(tag_list: list[str]) -> dict:
    """{key: {"item":…, "tags": {…}}} for the items with any of the tags."""
    found: dict = {}
    for t in tag_list:
        data = _json(["search", "--mode", "tag", t, "--limit", "100000", "--detail", "summary"])["data"]["items"]
        if not data:
            print(f"WARNING: no items have the tag '{t}' (check the spelling: {prog()} tags PATTERN)", file=sys.stderr)
        for it in data:
            if it.get("key"):
                found.setdefault(it["key"], {"item": it, "tags": set()})["tags"].add(t)
    return found


def prepare(raw: str):
    """(tags matched, items) or None, having said why."""
    pats = normalize(raw)
    if not pats:
        print('Give tags with --tags "tag1, tag2" (wildcards * ? allowed).', file=sys.stderr)
        return None
    try:
        tl = expand(pats)
        if not tl:
            print(f"No tags match: {', '.join(pats)}. See: {prog()} tags PATTERN", file=sys.stderr)
            return None
        found = items(tl)
    except Exception as e:
        print(f"ERROR: {e}", file=sys.stderr)
        return None
    if not found:
        print("ERROR: none of the tags matched any item.", file=sys.stderr)
        return None
    return tl, found


def table(found: dict) -> str:
    rows = sorted(found.items(), key=lambda kv: (_who(kv[1]["item"]).lower(), _year(kv[1]["item"])))
    out = ["| Key | Author | Year | Title | Tags |", "|---|---|---|---|---|"]
    for k, r in rows:
        it = r["item"]
        out.append(f"| {k} | {_who(it)} | {_year(it)} | {(it.get('title') or '').replace('|', '/')} | {', '.join(sorted(r['tags']))} |")
    return "\n".join(out)


def scope(raw: str) -> int:
    got = prepare(raw)
    if not got:
        return 1
    tl, found = got
    print(f"Scope: {len(found)} items with any of: {', '.join(tl)}\n")
    print(table(found))
    return 0


def search(q: str, raw: str, limit: int = 10, keyword: bool = False) -> int:
    if not q:
        print(f'Usage: {prog()} search "QUERY" --tags "tag1, tag2" [--limit N] [--keyword]')
        return 1
    got = prepare(raw)
    if not got:
        return 1
    tl, found = got
    print(f"Scope: {len(found)} items with any of: {', '.join(tl)}\n", flush=True)
    keys = list(found)
    if not keyword:
        return subprocess.call([_cli(), "search", "--mode", "semantic", q, "--limit", str(limit),
                                "--filters", json.dumps({"item_key": {"$in": keys}})])
    try:
        res = _json(["search", q, "--qmode", "everything", "--limit", "100000", "--detail", "summary"])["data"]["items"]
    except Exception as e:
        print(f"Keyword search failed: {e}")
        return 1
    hits = [i for i in res if i.get("key") in found][:limit]
    for i in hits:
        cr = i.get("creators") or []
        who = (cr[0].get("last") or cr[0].get("name") or "") if cr else ""
        print(f"- {i.get('key', '')}  {who} ({str(i.get('date') or '')[:4]}). {i.get('title', '')}")
    print(f"{len(hits)} item(s) in scope match. For pages and snippets: zotero-cli read KEY --find TERM")
    return 0


SKILL = """---
name: zotero-scope
description: "Search only part of the Zotero library: the items carrying tags the user names. Use when the user asks to limit a question or search to one or more Zotero tags, e.g. 'only in items tagged X', 'within #lineage_atp*', 'search my hci and sts tags'."
---

# Zotero search limited to tags

Use this when the user names tags to restrict the search. Answer only from items carrying any of those tags.

## 1. Turn the request into tags

- Comma-separated; a leading `#` is optional; `*` matches any characters, `?` one character (case-insensitive). "Anything with lineage_atp in it" is `*lineage_atp*`.
- Not sure which tags exist? List them:

  ```bash
  hoopoe tags "PATTERN"
  ```

  If the user's wording could mean several tags, show the candidates and ask.

## 2. Check the scope

```bash
hoopoe scope --tags "TAGS"
```

Shows which tags matched and the items in scope (key, author, year, title). If nothing matches, tell the user; don't widen the scope yourself.

## 3. Search inside the scope

Meaning (default; restricted inside the index, so every result is in scope):

```bash
hoopoe search "QUERY" --tags "TAGS" --limit 10
```

Exact words, names or phrases:

```bash
hoopoe search "TERM" --tags "TAGS" --keyword
zotero-cli read KEY --find "TERM"
```

Try two or three phrasings. Queries in other languages also work.

## 4. Read around a passage

- Pages: `zotero-cli read KEY --start-page P --end-page Q`
- Metadata: `zotero-cli get metadata KEY`

## 5. Answer

Use only items in the scope. Don't draw on other library items, web search or general knowledge unless the user asks. Cite author, year, page and item key for every claim; quote exactly and cite every quote. Say which tags the answer covered and what the scope doesn't cover.
"""
