"""A conversation's own scope (0.44.68): what the scope menu (`\\` in the question box) does, and what the ribbon's
pull-down shows.

A conversation starts in a saved scope, or in the whole library and the notebooks. The first change gives it a copy of
those sources ("own" among its attachments), which is then its alone; the saved scope stays as it is. What was added and
removed since the last question is kept beside it ("changes"), until a question is asked: it goes with the question then.

The library's part of a copy is a list read in order: it starts from everything or from nothing ("start"), each rule adds
or removes a tag's works or one work, and the last rule that names a work decides. A saved scope from before is a set
(what it leaves out always stays out); `ordered` turns it into such a list.
"""
from __future__ import annotations

import copy
import re
import fnmatch
import json

from .catalog import fold
from .library import LibraryError, item_summary

SOURCES = {"vault": "notebooks", "web": "the web"}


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
    def __init__(self, catalog, notebooks: list[str] = ()):
        if not catalog.ready():
            raise LibraryError("The library couldn't be read.")
        self.catalog = catalog
        self.notebooks = list(notebooks)      # the ones Hoopoe reads, by name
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


# ---------- the notebooks, one by one (0.44.72) ----------

def _of(rule: list, name: str) -> bool:
    """Whether a notebooks' rule is about this one, or a folder in it."""
    return rule[1] in ("vault", "folder") and (rule[2] == name or rule[2].startswith(name + "/"))


def notebook(part: dict, name: str) -> str:
    """in, out, or part (some of its folders)."""
    rules = [r for r in part.get("rules", []) if r[1] in ("vault", "folder")]
    if not part.get("on") or ["-", "vault", name] in [r[:3] for r in rules]:
        return "out"
    mine = [r for r in rules if _of(r, name)]
    if any(r[0] == "+" for r in rules) and ["+", "vault", name] not in [r[:3] for r in mine]:
        return "part" if any(r[0] == "+" for r in mine) else "out"
    return "part" if any(r[0] == "-" for r in mine) else "in"


def _set_notebook(part: dict, sign: str, name: str, names: list[str]) -> dict:
    def lists(rs): return any(r[0] == "+" and r[1] in ("vault", "folder") for r in rs)
    rules = part.get("rules", [])
    listed = lists(rules)
    if not part.get("on"):
        rules, listed = [], True
    rules = [r for r in rules if not _of(r, name)]
    if (sign == "+") == listed:      # a list of the ones in gets it; "all of them" gets it as left out
        rules = rules + [[sign, "vault", name, name]]
    out = {**part, "on": True, "rules": rules}
    if listed and not lists(rules):
        return {**out, "on": False, "rules": []}
    states = [notebook(out, n) for n in names]
    if names and all(x == "out" for x in states):
        return {**out, "on": False, "rules": []}
    if names and all(x == "in" for x in states):
        out["rules"] = [r for r in rules if r[1] not in ("vault", "folder")]
    return out


def change(src: dict, sign: str, kind: str, value: str, name: str, works: Works) -> tuple[dict, int]:
    """(the sources with one thing added or removed, by how many works they grew or shrank)."""
    src = copy.deepcopy(src)
    if kind in SOURCES:
        src[kind] = {**src.get(kind, {"rules": []}), "on": sign == "+"}
        return src, 0
    if kind == "notebook":
        src["vault"] = _set_notebook(src.get("vault") or {}, sign, value, works.notebooks)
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


# ---------- the menu: what is in, and what is not ----------

def menu(src: dict, q: str, works: Works, of: list | None = None) -> list[dict]:
    """The rows, each {kind, id, name, sub, state: in|out|part}: the notebooks, the web, the whole library, its tags, its
    works. `of`: only these [kind, id], as they are now (the list keeps its rows while it changes the scope)."""
    lib = ordered(src["library"])
    now = works.inside(lib)
    q = q.strip()
    only_tags, words = q.startswith("#"), fold(q.lstrip("#")).split()

    def row(kind, id_):
        name, sub = id_, ""
        if kind == "notebook":
            state = notebook(src.get("vault") or {}, id_)
        elif kind == "web":
            name, state = "Web", "in" if (src.get("web") or {}).get("on") else "out"
        else:
            w = works.all if kind == "all" else works.named(kind, id_)
            state = "in" if w and w <= now else "part" if w & now else "out"
            if kind == "item":
                name, sub = works.label(id_), works.title(id_)
            else:
                name = "Whole library" if kind == "all" else "#" + id_
        return {"kind": kind, "id": id_, "name": name, "sub": sub, "state": state}

    if of is not None:
        return [row(k, i) for k, i in of]

    def fits(text):
        text = fold(text)
        return all(any(p.startswith(w) for p in text.replace("-", " ").split()) or w in text for w in words)
    out = []
    if not only_tags:
        out += [("notebook", n) for n in works.notebooks if fits(n + " notebooks")]
        out += [("web", "web")] if fits("web") else []
        out += [("all", "all")] if fits("whole library") else []
    tags = [(t, n) for t, n in works.catalog.tags().items() if fits(t)]
    first = lambda t: not (words and fold(t).startswith(words[0]))   # noqa: E731
    tags.sort(key=lambda x: (first(x[0]), -x[1], x[0].lower()))
    out += [("tag", t) for t, _ in tags[:60 if only_tags else 12]]
    if only_tags:
        return [row(*r) for r in out]
    if words:
        from .library import rank
        found = [i["key"] for i in rank(works.catalog.find(" ".join(words)), " ".join(words))]
    else:      # those named one by one, then the others in it, unless everything is
        found = [r[2] for r in lib["rules"] if r[1] == "item"]
        if lib["start"] != "all":
            found += sorted(now, key=lambda k: (fold(works.label(k)), k))
    return [row(*r) for r in out + [("item", k) for k in list(dict.fromkeys(k for k in found if k in works.all))[:40]]]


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
    for t in terms:      # every one, by name; the whole library is only counted: it leaves nothing out
        ks = [] if t["kind"] == "all" else sorted(t["works"], key=lambda k: (fold(works.label(k)), k))
        t["works"] = [{"key": k, "label": works.label(k), "title": works.title(k)} for k in ks]
    for t in outs:
        t["works"] = []
    for kind in SOURCES:
        if (src.get(kind) or {}).get("on"):
            only = [r[2] for r in src[kind].get("rules", []) if r[0] == "+"]
            if kind == "vault":      # every notebook in it, by name
                only = list(dict.fromkeys([n for n in works.notebooks if notebook(src[kind], n) == "in"] + only))
            terms.append({"sign": "+", "kind": kind, "id": kind, "name": "Notebooks" if kind == "vault" else "Web", "n": 0,
                          "works": [{"key": "", "label": x.rstrip("/").split("/")[-1], "title": x} for x in only]})
    fo = src.get("folder") or {}
    if fo.get("on") and fo.get("path"):
        terms.append({"sign": "+", "kind": "folder", "id": "folder", "name": fo["path"].rstrip("/").split("/")[-1], "n": 0, "works": []})
    return {"n": len(got), "terms": terms + outs}


# ---------- what changed in the scope since a question was asked ----------

def twins(works: Works, since: float) -> dict[str, str]:
    """{a work trashed since then: the copy of it still in the library}. The same work by Zotero's own note of a merge, by
    a citation key the kept copy took over, by DOI, or by its first name and title (subtitles, years and spelling of the
    other names differ between copies) (0.44.73)."""
    gone = [g for g in works.catalog.gone() if g["at"] > since]
    if not gone:
        return {}

    def named(i):
        people = i.get("creators") or [{}]
        title = " ".join(re.findall(r"\w+", fold(re.split(r"[:?.] ", i["title"] or "")[0])))
        return (fold(people[0].get("lastName") or people[0].get("name") or ""), title) if title else None
    by: dict = {}
    for i in works.catalog.items():
        for k in [("cite", c) for c in [i.get("cite"), *i.get("was", [])] if c] + [("doi", i.get("doi"))] * bool(i.get("doi")) + [("named", named(i))]:
            by.setdefault(k, i["key"])
    merged, out = works.catalog.merged(), {}
    for g in gone:
        n = named(g)
        kept = by.get(("cite", g.get("cite"))) or by.get(("doi", g.get("doi"))) or (by.get(("named", n)) if n else None)
        if kept or g["key"] in merged:
            out[g["key"]] = kept or ""
    return out


def concerns(src: dict, used: set):
    """Whether a change to a work or note is this conversation's business: anything in a scope that was narrowed; in the
    whole library, or whole notebooks, only what the conversation has used, or was given by name (0.44.73)."""
    lib = ordered(src["library"])
    given = {r[2] for r in lib["rules"] if r[:2] == ["+", "item"]}
    folders = [r[2].strip("/") + "/" for r in (src.get("vault") or {}).get("rules", []) if r[:2] == ["+", "folder"]]

    def yes(kind: str, key: str, book: str = "") -> bool:
        if key in used:
            return True
        if kind == "note":
            return any(f"{book}/{key}".startswith(f) for f in folders)
        return lib["start"] != "all" or key in given
    return yes


def news(src: dict, since: float, works: Works, notes: dict | None = None, used: set = frozenset()) -> list[dict]:
    """[{k: new|file|gone|note, by, title, key, tag}] since then, of what concerns the conversation (see concerns): works
    that came into the library and into the scope, works that got a PDF or EPUB, works deleted, and notes edited."""
    if not since:
        return []
    out, lib, mine = [], ordered(src["library"]), concerns(src, used)
    got = works.inside(lib)
    twin = twins(works, since)     # one of two copies gone: the work is still there, and the copy kept isn't new
    before = {twin[g["key"]] for g in works.catalog.gone() if g["key"] in twin and g.get("added", 0) <= since}
    plus = [r[2].lstrip("#") for r in lib["rules"] if r[:2] == ["+", "tag"]]
    for i in works.catalog.items():
        k = i["key"]
        if k not in got or not mine("work", k):
            continue
        e = {"key": k, "by": works.label(k), "title": i["title"]}
        if i.get("added", 0) > since:
            if k in before:
                continue
            tag = next((t for t in plus if any(t.lower() == x.lower() for x in i["tags"])), "")
            out.append({"k": "new", **e, "tag": tag})
        elif any(t > since for t in i.get("files", [])):
            out.append({"k": "file", **e, "tag": ""})
    for g in works.catalog.gone():
        if g["at"] > since and g["key"] not in twin and mine("work", g["key"]):
            was = lib["on"] and lib["start"] == "all"
            for sign, kind, value, *_ in lib["rules"]:
                if value == g["key"] if kind == "item" else value.lstrip("#").lower() in [t.lower() for t in g["tags"]]:
                    was = sign == "+"
            if was:
                out.append({"k": "gone", "key": g["key"], "by": works.label_of(g), "title": g["title"], "tag": ""})
    if notes and (src.get("vault") or {}).get("on"):
        for name, at in notes.items():
            book, _, path = name.rpartition("\t")
            if at > since and not (book and notebook(src["vault"], book) == "out") and mine("note", path, book):
                out.append({"k": "note", "key": path, "by": path.rsplit("/", 1)[-1].removesuffix(".md"), "title": path, "tag": ""})
    return out


def still(said: list[dict], src: dict, works: Works, used: set) -> list[dict]:
    """What an earlier question reported (before 0.44.73, everything that had changed), as it would be reported now."""
    mine, twin = concerns(src, used), twins(works, 0)
    return [n for n in said if mine("note" if n["k"] == "note" else "work", n["key"]) and not (n["k"] == "gone" and n["key"] in twin)]
