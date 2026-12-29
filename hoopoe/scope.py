"""A conversation's own scope (0.44.68): what `+` and `−` in the question box do, and what the ribbon's pull-down shows.

A conversation starts in a saved scope, or in the whole library and the notebooks. The first `+` or `−` gives it a copy of
those sources ("own" among its attachments), which is then its alone; the saved scope stays as it is. What was added and
removed since the last question is kept beside it ("changes"), until a question is asked: it goes with the question then.

The library's part of a copy is a list read in order: it starts from everything or from nothing ("start"), each rule adds
or removes a tag's works or one work, and the last rule that names a work decides. A saved scope from before is a set
(what it leaves out always stays out); `ordered` turns it into such a list.
"""
from __future__ import annotations

import copy
import fnmatch
import json

from .catalog import fold
from .library import LibraryError, item_summary

SOURCES = {"vault": "notebooks", "web": "the web"}
SHOWN = 8      # works named under a term


def default() -> dict:
    return {"library": {"on": True, "rules": []}, "vault": {"on": True, "rules": []}, "web": {"on": False, "rules": []},
            "folder": {"on": False, "rules": [], "path": ""}}


def ordered(lib: dict) -> dict:
    """The library's part as a list read in order."""
    if lib.get("start"):
        return copy.deepcopy(lib)
    rules = sorted((list(r) for r in lib.get("rules", [])), key=lambda r: r[0] != "+")   # stable: + first, then −
    start = "all" if lib.get("on") and not any(r[0] == "+" for r in rules) else "none"
    return {"on": bool(lib.get("on")), "start": start, "rules": rules if lib.get("on") else []}


class Works:
    """The library as the rules see it: every work's key, and each tag's."""
    def __init__(self, catalog):
        if not catalog.ready():
            raise LibraryError("The library couldn't be read.")
        self.catalog = catalog
        self.all = {i["key"] for i in catalog.items()}
        self._tags: dict[str, set] | None = None

    def tag(self, name: str) -> set:
        if self._tags is None:
            self._tags = {}
            for i in self.catalog.items():
                for t in i["tags"]:
                    self._tags.setdefault(t.lower(), set()).add(i["key"])
        name = name.lstrip("#").lower()
        if any(c in name for c in "*?"):      # a pattern, in scopes that have one
            return set().union(*(w for t, w in self._tags.items() if fnmatch.fnmatchcase(t, name)))
        return self._tags.get(name, set())

    def named(self, kind: str, value: str) -> set:
        return self.tag(value) if kind == "tag" else {value} & self.all

    def label(self, key: str) -> str:
        return self.label_of(self.catalog.get(key) or {})

    def label_of(self, item: dict) -> str:
        s = item_summary(item)
        return f"{s['authors']} {s['year']}"

    def title(self, key: str) -> str:
        return (self.catalog.get(key) or {}).get("title", "")

    def inside(self, lib: dict) -> set:
        """The works a library part takes in."""
        lib = ordered(lib)
        got = set(self.all) if lib["on"] and lib["start"] == "all" else set()
        for sign, kind, value, *_ in lib["rules"]:
            w = self.named(kind, value)
            got = got | w if sign == "+" else got - w
        return got


def manifest(lib: dict, works: Works) -> dict:
    """An ordered library part as a scope's manifest: its works, or "whole" with those left out."""
    lib = ordered(lib)
    if not lib["on"]:
        return {"tags": [], "items": {}, "off": True}
    got = works.inside(lib)
    if lib["start"] == "all":
        return {"tags": [], "items": {}, "whole": True, "out": sorted(works.all - got)}
    tags = [r[2].lstrip("#") for r in lib["rules"] if r[0] == "+" and r[1] == "tag"]
    items = {k: {**item_summary(works.catalog.get(k) or {}), "tags": list((works.catalog.get(k) or {}).get("tags", [])), "via": "tag"} for k in got}
    return {"tags": tags, "items": items, "out": []}


def plain(src: dict, works: Works) -> dict:
    """The sources as a saved scope keeps them: a set, wherever that says the same."""
    src = copy.deepcopy(src)
    lib = src["library"]
    if lib.get("start"):
        as_set = {"on": lib["on"], "rules": lib["rules"]}
        if works.inside(as_set) == works.inside(lib) and ordered(as_set)["start"] == lib["start"]:
            src["library"] = as_set
    return src


def change(src: dict, sign: str, kind: str, value: str, name: str, works: Works) -> tuple[dict, int]:
    """(the sources with one thing added or removed, by how many works they grew or shrank)."""
    src = copy.deepcopy(src)
    if kind in SOURCES:
        src[kind] = {**src.get(kind, {"rules": []}), "on": sign == "+"}
        return src, 0
    lib, n0 = ordered(src["library"]), len(works.inside(src["library"]))
    if kind == "all":
        lib = {"on": sign == "+", "start": "all" if sign == "+" else "none", "rules": []}
    else:
        rules = [r for r in lib["rules"] if (r[1], r[2].lstrip("#")) != (kind, value.lstrip("#"))]
        without = {**lib, "on": lib["start"] == "all" or any(r[0] == "+" for r in rules), "rules": rules}
        with_ = {**without, "on": True, "rules": rules + [[sign, kind, value, name]]}
        lib = without if works.inside(with_) == works.inside(without) else with_
        lib["on"] = lib["start"] == "all" or any(r[0] == "+" for r in lib["rules"])
    src["library"] = lib
    return src, len(works.inside(lib)) - n0


def same(a: dict, b: dict, works: Works) -> bool:
    """Whether two sources say the same."""
    def key(s):
        lib = ordered(s["library"])
        rest = {k: {x: v for x, v in (s.get(k) or {}).items() if x == "on" or v} for k in ("vault", "web", "folder")}
        return json.dumps(rest, sort_keys=True), lib["on"] and lib["start"], frozenset(works.inside(lib))
    return key(a) == key(b)


# ---------- the menus: `+` offers only what is out, `−` only what is in ----------

def menu(src: dict, sign: str, q: str, works: Works, sites: bool = True) -> list[dict]:
    """The rows, each {kind, id, name, sub, state: in|out|part, n: works it would add or remove, ok: can be picked}."""
    now = works.inside(src["library"])
    q = q.strip()
    only_tags, words = q.startswith("#"), fold(q.lstrip("#")).split()

    def row(kind, id_, name, sub, w):
        n = len(w - now) if sign == "+" else len(w & now)
        state = "in" if w and w <= now else "part" if w & now else "out"
        return {"kind": kind, "id": id_, "name": name, "sub": sub, "state": state, "n": n, "ok": n > 0}

    def fits(text):
        text = fold(text)
        return all(any(p.startswith(w) for p in text.replace("-", " ").split()) or w in text for w in words)
    out = []
    if not only_tags:
        if fits("whole library all everything"):
            out.append(row("all", "all", "Whole library", "", works.all))
        for kind, name in SOURCES.items():
            if fits(name):
                on = bool((src.get(kind) or {}).get("on"))
                out.append({"kind": kind, "id": kind, "name": "Notebooks" if kind == "vault" else "Web", "sub": "", "state": "in" if on else "out",
                            "n": 0, "ok": on != (sign == "+")})
    tags = [(t, n) for t, n in works.catalog.tags().items() if fits(t)]
    first = lambda t: not (words and fold(t).startswith(words[0]))   # noqa: E731
    rows = [row("tag", t, "#" + t, "", works.tag(t)) for t, _ in sorted(tags, key=lambda x: (first(x[0]), -x[1], x[0].lower()))[:60]]
    rows.sort(key=lambda r: not r["ok"])      # what can be picked first
    out += rows[:8 if q else 6]
    if only_tags:
        return out + rows[8:40]
    named = [r[2] for r in ordered(src["library"])["rules"] if r[1] == "item"]
    if words:
        from .library import rank
        found = [i["key"] for i in rank(works.catalog.find(" ".join(words)), " ".join(words))]
    else:
        found = named if sign == "-" else []
    items = [row("item", k, works.label(k), works.title(k), {k}) for k in found[:200] if k in works.all]
    items.sort(key=lambda r: not r["ok"])
    return out + items[:40]


# ---------- the pull-down: each work under the term that decided it ----------

def view(src: dict, works: Works) -> dict:
    lib = ordered(src["library"])
    got = works.inside(lib)
    left, terms = set(got), []
    outs = []
    for r in reversed(lib["rules"]):
        sign, kind, value = r[:3]
        w = works.named(kind, value)
        name = "#" + value.lstrip("#") if kind == "tag" else works.label(value) if w else (r[3] if len(r) > 3 and r[3] else value)
        if sign == "+":
            mine = w & left
            left -= w
            terms.append({"sign": "+", "kind": kind, "id": value, "name": name, "n": len(mine), "works": mine})
        else:
            outs.append({"sign": "-", "kind": kind, "id": value, "name": name, "n": len(w - got), "works": set()})
    if lib["on"] and lib["start"] == "all":
        terms.append({"sign": "+", "kind": "all", "id": "all", "name": "Whole library", "n": len(left), "works": left})
    terms.reverse(); outs.reverse()
    for t in terms:      # the last ones added to the library first
        ks = sorted(t["works"], key=lambda k: -(works.catalog.get(k) or {}).get("added", 0))[:SHOWN]
        t["works"] = [{"key": k, "label": works.label(k), "title": works.title(k)} for k in ks]
    for t in outs:
        t["works"] = []
    for kind in SOURCES:
        if (src.get(kind) or {}).get("on"):
            only = [r[2] for r in src[kind].get("rules", []) if r[0] == "+"]
            terms.append({"sign": "+", "kind": kind, "id": kind, "name": "Notebooks" if kind == "vault" else "Web", "n": 0,
                          "works": [{"key": "", "label": x.rstrip("/").split("/")[-1], "title": x} for x in only[:SHOWN]]})
    fo = src.get("folder") or {}
    if fo.get("on") and fo.get("path"):
        terms.append({"sign": "+", "kind": "folder", "id": "folder", "name": fo["path"].rstrip("/").split("/")[-1], "n": 0, "works": []})
    return {"n": len(got), "terms": terms + outs}


# ---------- what changed in the scope since a question was asked ----------

def news(src: dict, since: float, works: Works, notes: dict | None = None) -> list[dict]:
    """[{k: new|file|gone|note, by, title, key, tag}] since then: works that came into the library and into the scope,
    works in it that got a PDF or EPUB, works in it that were deleted, and notes edited."""
    if not since:
        return []
    out, lib = [], ordered(src["library"])
    got = works.inside(lib)
    # Two copies of a work merged into one, or one of them deleted: the work is still there, so nothing is said of the
    # copy in the trash; nor is the copy kept "new" when the other was there before (0.44.69).
    def work(i): return fold(i["title"]).strip(" ."), works.label_of(i)
    here = {work(i) for i in works.catalog.items()} if any(g["at"] > since for g in works.catalog.gone()) else set()
    before = {work(g) for g in works.catalog.gone() if g["at"] > since and g.get("added", 0) <= since}
    merged = works.catalog.merged()
    plus = [r[2].lstrip("#") for r in lib["rules"] if r[:2] == ["+", "tag"]]
    for i in works.catalog.items():
        k = i["key"]
        if k not in got:
            continue
        e = {"key": k, "by": works.label(k), "title": i["title"]}
        if i.get("added", 0) > since:
            if work(i) in before:
                continue
            tag = next((t for t in plus if any(t.lower() == x.lower() for x in i["tags"])), "")
            out.append({"k": "new", **e, "tag": tag})
        elif any(t > since for t in i.get("files", [])):
            out.append({"k": "file", **e, "tag": ""})
    for g in works.catalog.gone():
        if g["at"] > since and g["key"] not in merged and work(g) not in here:
            was = lib["on"] and lib["start"] == "all"
            for sign, kind, value, *_ in lib["rules"]:
                if value == g["key"] if kind == "item" else value.lstrip("#").lower() in [t.lower() for t in g["tags"]]:
                    was = sign == "+"
            if was:
                out.append({"k": "gone", "key": g["key"], "by": works.label_of(g), "title": g["title"], "tag": ""})
    if notes and (src.get("vault") or {}).get("on"):
        for path, at in notes.items():
            if at > since:
                out.append({"k": "note", "key": path, "by": path.rsplit("/", 1)[-1].removesuffix(".md"), "title": path, "tag": ""})
    return out[:200]
