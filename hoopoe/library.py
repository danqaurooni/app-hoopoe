"""Access to the Zotero library and its search index.

Semantic search calls zotero-mcp's Python API directly, because the command
line's JSON output drops passages and pages. Scope is applied inside the index
with an item-key filter, so nothing outside the scope can be returned.
"""
from __future__ import annotations

import fnmatch
import json
import logging
import sys
import threading
import traceback
import re
import os
import subprocess
import urllib.parse
import urllib.request
from pathlib import Path

from . import loads, paths
from .catalog import Catalog, fold, ranking
from typing import Iterable

# The index tool keeps a frozen copy of the index here after every successful update; searching
# it means an update running on the live index never slows or blocks the app.
def read_copy_dir() -> Path:
    """The read copy (looked up each time: Hoopoe may have just moved it to its new folder)."""
    return paths.read_root() / "current"


class LibraryError(Exception):
    """trace: the chain of calls that led to the failure, when there is one (to find where it happened)."""
    def __init__(self, msg: str = "", trace: str = ""):
        super().__init__(msg)
        self.trace = trace


def short_trace(tb: str, head: int = 1500, tail: int = 4500) -> str:
    """A traceback kept readable: its start (where it began) and its end (where it failed)."""
    return tb if len(tb) <= head + tail else tb[:head] + "\n  …\n" + tb[-tail:]


# zotero-mcp catches its own failures and returns only their message ("error": "…"). It logs them first, from inside
# its except block, where the exception is still at hand: this handler keeps that traceback for the thread.
_caught = threading.local()
_load_lock = threading.Lock()   # see Library._semantic


class _TraceKeeper(logging.Handler):
    def emit(self, record):
        if record.exc_info and record.exc_info[1] is not None:
            _caught.trace = "".join(traceback.format_exception(*record.exc_info))
        elif sys.exc_info()[1] is not None:
            _caught.trace = traceback.format_exc()


logging.getLogger("zotero_mcp").addHandler(_TraceKeeper(level=logging.ERROR))


def _year(date) -> str:
    d = str(date or "")
    for i in range(len(d) - 3):
        if d[i:i + 4].isdigit():
            return d[i:i + 4]
    return "n.d."


def _authors(creators) -> str:
    names = [c.get("last") or c.get("lastName") or c.get("name") or "" for c in (creators or [])]
    names = [n for n in names if n]
    if not names:
        return "Anon."
    if len(names) == 1:
        return names[0]
    if len(names) == 2:
        return f"{names[0]} & {names[1]}"
    return f"{names[0]} et al."


def item_summary(it: dict) -> dict:
    data = it.get("data", it)
    return {"title": data.get("title") or "", "authors": _authors(data.get("creators")),
            "year": _year(data.get("date"))}


def rank(raw: list, words: str) -> list:
    """Zotero's quick search matches anywhere in a word ("logic" in "sociological") and in no useful order. Best
    first (0.42.9): every word starting a word of the title or an author's name before those found only inside a word;
    then the title starting with the words, the words together in the title, a word as a whole word, a match on an
    author; ties by title."""
    import re as _re
    ws = [w for w in _re.findall(r"\w+", fold(words)) if w]
    if not ws:
        return raw
    phrase = " ".join(ws)

    starts_rx = [_re.compile(rf"\b{_re.escape(w)}") for w in ws]
    whole_rx = [_re.compile(rf"\b{_re.escape(w)}\b") for w in ws]
    article = _re.compile(r"^(the|a|an|le|la|les|l) ")

    def score(it):
        d = it.get("data", it)
        title, names, lasts = d.get("_rank") or ranking(d)
        year = (d.get("date") or "")
        s, starts = 0.0, 0
        for w, begins, whole in zip(ws, starts_rx, whole_rx):
            if w in lasts:   # someone's whole surname, the first author's most: "hu" is Hu before Human or Hughes (0.44.65)
                starts += 1; s += 14 if w == lasts[0] else 10
            elif begins.search(title):
                starts += 1; s += 3 + (1 if whole.search(title) else 0)
            elif begins.search(names):
                starts += 1; s += 4 + (1 if whole.search(names) else 0)
            elif w.isdigit() and w in year:
                starts += 1; s += 2
        if title.startswith(phrase) or article.sub("", title).startswith(phrase):
            s += 6
        elif len(ws) > 1 and phrase in title:
            s += 4
        return (starts == len(ws), s, -len(title))

    return sorted(raw, key=lambda it: score(it), reverse=True)


class Library:
    def __init__(self, zotero_cli: str, zotero_mcp_config: str):
        self.zotero_cli = zotero_cli
        self.zotero_mcp_config = zotero_mcp_config
        self._search = None
        self._read_path = None
        self._pdf_cache: dict = {}
        self._pdf_at = None
        self.catalog = Catalog()   # titles, people, years and tags in memory, for the lists that answer as you type
        # Optional reranking (Settings → Corpus): rerank_on says whether it's on; reranker does it;
        # on_rerank_error hears (once per error) why it couldn't, and the search goes on in the index's order.
        self.rerank_on = lambda: False
        self.reranker = None
        self.on_rerank_error = lambda msg: None
        # on_search_error hears each failed search with its traceback, for the activity log.
        self.on_search_error = lambda tool, msg, trace: None

    # ---------- zotero-cli ----------

    def _cli(self, *args: str, timeout: int = 120) -> str:
        try:
            p = subprocess.run([self.zotero_cli, *args], capture_output=True, text=True, timeout=timeout)
        except FileNotFoundError:
            raise LibraryError(f"zotero-cli not found at {self.zotero_cli}")
        except subprocess.TimeoutExpired:
            raise LibraryError(f"zotero-cli timed out: {' '.join(args[:3])}")
        if p.returncode != 0:
            raise LibraryError((p.stderr or p.stdout).strip()[:500] or f"zotero-cli failed ({p.returncode})")
        return p.stdout

    def _cli_json(self, *args: str) -> dict:
        out = self._cli("--json", *args)
        try:
            env = json.loads(out)
        except json.JSONDecodeError:
            raise LibraryError("zotero-cli returned output that isn't JSON")
        if not env.get("ok", True):
            raise LibraryError(str(env.get("error") or env)[:500])
        return env.get("data", {})

    # ---------- tags and scope ----------

    def list_tags(self, pattern: str = "*") -> list[dict]:
        if not any(c in pattern for c in "*?"):
            pattern = f"*{pattern}*"
        tags = [{"tag": t, "numItems": n, "count": n} for t, n in self.catalog.tags().items()] if self.catalog.ready() \
            else self._cli_json("get", "tags", "--limit", "1000000").get("tags", [])
        pat = pattern.lower()
        hits = [t for t in tags if fnmatch.fnmatchcase(t.get("tag", "").lower(), pat)]
        return sorted(hits, key=lambda t: t["tag"].lower())

    def expand_tags(self, patterns: Iterable[str]) -> list[str]:
        """Exact tags pass through; patterns with * or ? become the matching tags."""
        out: list[str] = []
        pats = [p.strip().lstrip("#").strip() for p in patterns if p.strip().lstrip("#").strip()]
        if any(any(c in p for c in "*?") for p in pats):
            all_tags = [t["tag"] for t in self.list_tags("*")]
        for p in pats:
            if any(c in p for c in "*?"):
                out += sorted(t for t in all_tags if fnmatch.fnmatchcase(t.lower(), p.lower()))
            else:
                out.append(p)
        return list(dict.fromkeys(out))

    # ---------- single items (Zotero's local API) ----------

    @staticmethod
    def _local(path: str, timeout: int = 15):
        try:
            with urllib.request.urlopen("http://localhost:23119/api/users/0/" + path, timeout=timeout) as r:
                return json.loads(r.read().decode("utf-8"))
        except Exception as e:
            raise LibraryError(f"Zotero's local API didn't answer ({e}). Is Zotero open?")

    FILTERS = ("author", "title", "year", "collection", "context", "scope", "type")

    @classmethod
    def parse_query(cls, q: str) -> tuple[str, dict]:
        """“/author: guattari /year: 1980 rhizome” → ("rhizome", {"author": "guattari", "year": "1980"}).
        A filter's value runs to the next /filter; plain words before any filter are free text."""
        parts = re.split(r"(?:^|\s)/(%s)\s*:\s*" % "|".join(cls.FILTERS), " " + q, flags=re.I)
        free, f = parts[0].strip(), {}
        for i in range(1, len(parts) - 1, 2):
            f[parts[i].lower()] = parts[i + 1].strip()
        for old in ("context", "scope"):  # /scope: is the name shown in the app (0.44.44); /context: and /collection: older
            if old in f:
                f["collection"] = f.pop(old)
        return free, f

    def search_items(self, q: str, limit: int = 25, filters: dict | None = None) -> list[dict]:
        """Top-level items matching Zotero's quick search, narrowed by metadata filters:
        author (any creator, first or last name), title (substring), year (1980 or 1975-1985),
        collection (a Zotero tag), type (book, journalArticle…; prefix match)."""
        f = {k: v for k, v in (filters or {}).items() if v}
        keys = f.pop("keys", None)  # a context's items: search only among these
        words = " ".join(x for x in (q, f.get("author", ""), f.get("title", "")) if x).strip()
        years: list[str] = []
        if f.get("year"):
            rng = f["year"].replace("–", "-").split("-")
            try:
                lo, hi = int(rng[0]), int(rng[-1] or rng[0])
                years = [str(y) for y in range(lo, hi + 1)][:40]
            except ValueError:
                years = [f["year"]]
        # Zotero's quick search also matches the year, so a year alone (or a range, year by year) can drive it.
        raw: list = []
        if keys is not None:
            # Within a known set (a context): read those items and filter here, words included.
            raw = [i for i in map(self.catalog.get, keys) if i] if self.catalog.ready() else \
                [{"key": k, "data": d} for k, d in self._local_items(keys)]
            limit = max(limit, 300)
        elif self.catalog.ready():
            tag = (f.get("collection") or "").lower()
            raw = [] if not (words or years or tag) else self.catalog.find(words)
            if tag:
                raw = [i for i in raw if any(t.lower() == tag for t in i["tags"])]
        else:
            queries = [words] if words else years if years and not f.get("collection") else [""]
            for qq in queries:
                params = {"limit": 100, "format": "json"}
                if qq:
                    params.update(q=qq, qmode="titleCreatorYear")
                if f.get("collection"):
                    params["tag"] = f["collection"]
                if not qq and not f.get("collection"):
                    continue
                # Every match, not Zotero's first 100 (0.42.9: "logic" found "sociological" and missed The Logic of
                # Sense): a page at a time, up to 500; they're ranked below.
                for start in range(0, 500, 100):
                    page = self._local("items/top?" + urllib.parse.urlencode({**params, "start": start}))
                    raw += page
                    if len(page) < 100:
                        break
        if words and keys is None:
            raw = rank(raw, words)
        seen, out = set(), []
        for it in raw:
            data = it.get("data", it)
            if data.get("itemType") in ("attachment", "note", "annotation"):
                continue
            if keys is not None and words:
                hay = fold(" ".join([data.get("title") or "", data.get("date") or ""] + [f"{c.get('firstName', '')} {c.get('lastName', '')} {c.get('name', '')}" for c in data.get("creators", [])]))
                if not all(w in hay for w in fold(words).split()):
                    continue
            if f.get("author"):
                names = fold(" ".join(f"{c.get('firstName', '')} {c.get('lastName', '')} {c.get('name', '')}" for c in data.get("creators", [])))
                if not all(w in names for w in fold(f["author"]).split()):
                    continue
            if f.get("title") and fold(f["title"]) not in fold(data.get("title") or ""):
                continue
            if f.get("type") and not data.get("itemType", "").lower().startswith(f["type"].lower().replace(" ", "")):
                continue
            s = item_summary(it)
            if f.get("year"):
                y, rng = str(s.get("year") or ""), f["year"].replace("–", "-").split("-")
                try:
                    lo, hi = int(rng[0]), int(rng[-1] or rng[0])
                    if not (y.isdigit() and lo <= int(y) <= hi):
                        continue
                except ValueError:
                    if f["year"] not in y:
                        continue
            k = data.get("key") or it.get("key")
            if k in seen or (keys is not None and k not in keys):
                continue
            seen.add(k)
            out.append({"key": k, **s, "type": data.get("itemType", "")})
            if len(out) >= limit:
                break
        return out

    def _local_items(self, keys) -> list:
        """Full records for some item keys, 50 at a time."""
        keys, out = list(keys), []
        for i in range(0, len(keys), 50):
            for it in self._local("items?" + urllib.parse.urlencode({"itemKey": ",".join(keys[i:i + 50]), "format": "json"})):
                out.append(((it.get("data") or it).get("key") or it.get("key"), it.get("data", it)))
        return out

    def by_creator(self, names: Iterable[str], roles: tuple = ("author",)) -> dict:
        """Items with any of these people among their creators (last name, or "Last, First"), keyed by item key."""
        found: dict = {}
        for raw in names:
            name = raw.strip()
            if not name:
                continue
            last, first = (name.split(",", 1) + [""])[:2] if "," in name else (name.split()[-1], " ".join(name.split()[:-1]))
            last, first = last.strip().lower(), first.strip().lower()
            start, known = 0, self.catalog.ready()
            while start < 2000:
                qs = urllib.parse.urlencode({"q": last, "qmode": "titleCreatorYear", "limit": 100, "start": start,
                                             "format": "json"})
                page = self.catalog.find(last) if known else self._local(f"items/top?{qs}")
                for it in page:
                    data = it.get("data", it)
                    hit = False
                    for c in data.get("creators", []):
                        cl = (c.get("lastName") or c.get("name") or "").lower()
                        cf = (c.get("firstName") or "").lower()
                        if (cl == last or cl.endswith(" " + last)) and (not first or cf.startswith(first[:1])) \
                                and c.get("creatorType", "author") in roles:
                            hit = True
                    if hit:
                        found[data.get("key") or it.get("key")] = {**item_summary(it), "type": data.get("itemType", "")}
                if known or len(page) < 100:
                    break
                start += 100
        return found

    def creators(self, q: str, limit: int = 12) -> list[dict]:
        """People in the library whose name starts with (or contains) q, with how many items name them."""
        ql = q.lower()
        seen: dict = {}
        known = self.catalog.ready()
        for start in (0, 100, 200):
            qs = urllib.parse.urlencode({"q": q, "qmode": "titleCreatorYear", "limit": 100, "start": start, "format": "json"})
            page = self.catalog.find(q) if known else self._local(f"items/top?{qs}")
            for it in page:
                for c in it.get("data", it).get("creators", []):
                    last, first = c.get("lastName") or c.get("name") or "", c.get("firstName") or ""
                    full = f"{last}, {first}" if first else last
                    if ql not in full.lower():
                        continue
                    e = seen.setdefault(full.lower(), {"name": full, "last": last, "first": first, "count": 0, "roles": set()})
                    e["count"] += 1
                    e["roles"].add(c.get("creatorType", "author"))
            if known or len(page) < 100:
                break
        out = sorted(seen.values(), key=lambda e: (not e["last"].lower().startswith(ql), -e["count"]))[:limit]
        return [{**e, "roles": sorted(e["roles"])} for e in out]

    def items_meta(self, keys: Iterable[str]) -> dict:
        keys = [k for k in dict.fromkeys(keys) if k]
        have = {k: self.catalog.get(k) for k in keys} if keys and self.catalog.ready() else {}
        out = {k: item_summary(i) for k, i in have.items() if i}
        keys = [k for k in keys if k not in out]
        for i in range(0, len(keys), 50):
            chunk = keys[i:i + 50]
            for it in self._local("items?" + urllib.parse.urlencode({"itemKey": ",".join(chunk), "format": "json"})):
                data = it.get("data", it)
                out[data.get("key") or it.get("key")] = item_summary(it)
        return out

    def resolve(self, rule: dict) -> dict:
        """A scope's items: those with any of its tags, plus items added one by one, minus items removed."""
        include = [k for k in rule.get("include", []) if k]
        exclude = set(rule.get("exclude", []))
        m = self.resolve_tags(rule.get("tags", [])) if rule.get("tags") else {"tags": [], "unmatched_tags": [], "items": {}}
        for v in m["items"].values():
            v["via"] = "tag"
        missing = [k for k in include if k not in m["items"]]
        meta = self.items_meta(missing) if missing else {}
        for k in include:
            if k in m["items"]:
                m["items"][k]["added"] = True
            else:
                m["items"][k] = {**meta.get(k, {"title": "(not found in Zotero)", "authors": "", "year": ""}),
                                 "tags": [], "via": "added"}
        m["excluded"] = {k: m["items"].pop(k) for k in list(m["items"]) if k in exclude}
        m["include"], m["exclude"] = include, sorted(exclude)
        return m

    # ---------- Obsidian notes (the index's notes index: indexer.notes_index) ----------

    def notes_dir(self) -> str | None:
        for p in (read_copy_dir() / "notes_db", paths.index_conf_dir() / "notes_db"):
            if (p / "chroma.sqlite3").exists():
                return os.path.realpath(p)
        return None

    def notes_info(self) -> dict | None:
        meta = read_copy_dir() / "snapshot.json"
        try:
            n = json.loads(meta.read_text()).get("notes") if meta.exists() else None
        except (OSError, json.JSONDecodeError):
            n = None
        if not self.notes_dir():
            return None
        n = n or {}
        vault = n.get("vault") or ""
        return {"notes": n.get("notes"), "passages": n.get("passages"), "vault": vault,
                "vault_name": ", ".join(os.path.basename(v.rstrip("/")) for v in vault.split("|") if v)}

    # ---------- websites (the index tool's websites index: the sites in the Corpus → Sources) ----------

    def web_dir(self) -> str | None:
        for p in (read_copy_dir() / "web_db", paths.index_conf_dir() / "web_db"):
            if (p / "chroma.sqlite3").exists():
                return os.path.realpath(p)
        return None

    def web_search(self, query: str, limit: int = 8) -> list[dict]:
        path = self.web_dir()
        if not path:
            raise LibraryError("No websites index yet. List a site in the Corpus → Sources, then Update.")
        if getattr(self, "_web_path", None) != path:
            loads.search()
            import chromadb
            self._web_col = chromadb.PersistentClient(path=path).get_collection("web_pages")
            self._web_path = path
        col = self._web_col
        if not col.count():
            return []
        model = (col.metadata or {}).get("embedding_model", "bge-m3")
        body = json.dumps({"model": model, "input": [query]}).encode()
        req = urllib.request.Request("http://localhost:11434/api/embed", body, {"Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(req, timeout=60) as r:
                emb = json.loads(r.read())["embeddings"][0]
        except Exception as e:
            raise LibraryError(f"Ollama didn't answer ({e}). Is it running?")
        res = col.query(query_embeddings=[emb], n_results=min(limit, col.count()))
        return [{"url": m.get("url"), "site": m.get("site") or "", "title": m.get("title") or m.get("url"),
                 "author": m.get("author") or "", "heading": m.get("heading") or "", "text": d, "score": round(1 - dist, 3)}
                for d, m, dist in zip(res["documents"][0], res["metadatas"][0], res["distances"][0])]

    def notes_search(self, query: str, limit: int = 8) -> list[dict]:
        path = self.notes_dir()
        if not path:
            raise LibraryError("No notebooks index yet. Tick a notebook in the Corpus → Sources, then Update.")
        if getattr(self, "_notes_path", None) != path:
            loads.search()
            import chromadb
            self._notes_col = chromadb.PersistentClient(path=path).get_collection("obsidian_notes")
            self._notes_path = path
        col = self._notes_col
        model = (col.metadata or {}).get("embedding_model", "bge-m3")
        body = json.dumps({"model": model, "input": [query]}).encode()
        req = urllib.request.Request("http://localhost:11434/api/embed", body, {"Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(req, timeout=60) as r:
                emb = json.loads(r.read())["embeddings"][0]
        except Exception as e:
            raise LibraryError(f"Ollama didn't answer ({e}). Is it running?")
        res = col.query(query_embeddings=[emb], n_results=limit)
        out = []
        for d, m, dist in zip(res["documents"][0], res["metadatas"][0], res["distances"][0]):
            out.append({"path": m.get("path"), "vault": m.get("vault") or "", "title": m.get("title"), "heading": m.get("heading") or "",
                        "text": d, "score": round(1 - dist, 3)})
        return out

    # ---------- PDF pages ----------

    def pdf_attachment(self, key: str) -> tuple[str, str] | None:
        """(attachment key, file path) of an item's first PDF on disk, or None."""
        if self._pdf_at != self.catalog._sig:      # the library changed: a work may have another file now (0.44.74)
            self._pdf_cache, self._pdf_at = {}, self.catalog._sig
        known = self._pdf_cache.get(key)
        if known and os.path.exists(known[1]):
            return known
        found = None
        try:
            loads.reader()
            from zotero_mcp.local_db import LocalZoteroReader
            with LocalZoteroReader() as reader:
                for a in reader.get_attachment_paths(key):
                    if a.get("exists") and (a.get("content_type") == "application/pdf"
                                            or str(a.get("resolved_path", "")).lower().endswith(".pdf")):
                        found = (a["key"], str(a["resolved_path"]))
                        break
        except Exception:
            found = None
        self._pdf_cache[key] = found
        return found

    def attachment(self, key: str) -> dict | None:
        """An item's file to open: its first PDF, else its first EPUB, on disk. {key, path, kind}."""
        pdf = self.pdf_attachment(key)
        if pdf:
            return {"key": pdf[0], "path": pdf[1], "kind": "pdf"}
        try:
            loads.reader()
            from zotero_mcp.local_db import LocalZoteroReader
            with LocalZoteroReader() as reader:
                for a in reader.get_attachment_paths(key):
                    p = str(a.get("resolved_path", ""))
                    if a.get("exists") and (a.get("content_type") == "application/epub+zip" or p.lower().endswith(".epub")):
                        return {"key": a["key"], "path": p, "kind": "epub"}
        except Exception:
            pass
        return None

    @staticmethod
    def epub_cfi(path: str, passage: str) -> str | None:
        """An EPUB CFI for the element of the book where `passage` begins, so Zotero's reader can open there
        (zotero://open-pdf/...?cfi=). Finds the passage by its opening words in the book's spine documents."""
        import html.entities
        import posixpath
        import re as _re
        import xml.etree.ElementTree as ET
        import zipfile

        def norm(t: str) -> str:
            return " ".join(_re.sub(r"[^\w]+", " ", t.lower()).split())

        words = norm(passage).split()
        if len(words) < 4:
            return None
        probes = [" ".join(words[i:i + 8]) for i in range(0, min(len(words) - 7, 40), 6)] or [" ".join(words)]

        def parse(raw: bytes):
            text = raw.decode("utf-8", "replace")
            # XHTML may use HTML entity names (&nbsp;) that plain XML doesn't know
            text = _re.sub(r"&([A-Za-z][A-Za-z0-9]*);", lambda m: m.group(0) if m.group(1) in ("amp", "lt", "gt", "quot", "apos")
                           else (f"&#{html.entities.name2codepoint[m.group(1)]};" if m.group(1) in html.entities.name2codepoint else " "), text)
            text = _re.sub(r"<!DOCTYPE[^>]*>", "", text, flags=_re.S)
            return ET.fromstring(text)

        def kids(e):
            return [c for c in e if isinstance(c.tag, str)]

        try:
            z = zipfile.ZipFile(path)
            container = parse(z.read("META-INF/container.xml"))
            opf_path = next(e.get("full-path") for e in container.iter() if e.tag.endswith("rootfile"))
            opf = parse(z.read(opf_path))
            opf_children = kids(opf)
            spine = next(e for e in opf_children if e.tag.endswith("spine"))
            spine_step = 2 * (opf_children.index(spine) + 1)
            manifest = {e.get("id"): e.get("href") for e in opf.iter() if e.tag.endswith("item")}
            base = posixpath.dirname(opf_path)
            for si, ref in enumerate(e for e in kids(spine) if e.tag.endswith("itemref")):
                href = manifest.get(ref.get("idref"))
                if not href:
                    continue
                try:
                    doc = parse(z.read(posixpath.normpath(posixpath.join(base, href.split("#")[0]))))
                except Exception:
                    continue
                if not any(p in norm("".join(doc.itertext())) for p in probes):
                    continue
                # the deepest element whose text still holds a probe
                parents = {c: par for par in doc.iter() for c in kids(par)}
                best = None
                for el in doc.iter():
                    if isinstance(el.tag, str) and any(p in norm("".join(el.itertext())) for p in probes):
                        best = el
                if best is None:
                    continue
                steps, el = [], best
                while el in parents:
                    par = parents[el]
                    steps.append(2 * (kids(par).index(el) + 1))
                    el = par
                inner = "".join(f"/{n}" for n in reversed(steps))
                return f"epubcfi(/{spine_step}/{2 * (si + 1)}[{ref.get('idref')}]!{inner})"
        except Exception:
            return None
        return None

    _epub_cache: dict = {}
    LOCATION = 2500   # characters in an EPUB "location" (a book has no pages: its text, cut at paragraphs)

    @classmethod
    def epub_locations(cls, path: str) -> list[str]:
        """An EPUB's text in reading order (its spine), as locations of about LOCATION characters, cut between
        paragraphs (0.42.4). zotero-cli reads PDFs only, so the citation preview had nothing to show for a book."""
        import html as _html
        import posixpath
        import re as _re
        import zipfile
        st = os.stat(path)
        sig = (st.st_mtime, st.st_size)
        hit = cls._epub_cache.get(path)
        if hit and hit[0] == sig:
            return hit[1]
        z = zipfile.ZipFile(path)
        container = z.read("META-INF/container.xml").decode("utf-8", "replace")
        opf_path = _re.search(r'full-path="([^"]+)"', container).group(1)
        opf = z.read(opf_path).decode("utf-8", "replace")
        manifest = {m.group(1): m.group(2) for m in _re.finditer(r'<item\b[^>]*\bid="([^"]+)"[^>]*\bhref="([^"]+)"', opf)}
        manifest.update({m.group(2): m.group(1) for m in _re.finditer(r'<item\b[^>]*\bhref="([^"]+)"[^>]*\bid="([^"]+)"', opf)})
        base = posixpath.dirname(opf_path)
        paras: list[str] = []
        for idref in _re.findall(r'<itemref\b[^>]*\bidref="([^"]+)"', opf):
            href = manifest.get(idref)
            if not href:
                continue
            try:
                raw = z.read(posixpath.normpath(posixpath.join(base, href.split("#")[0]))).decode("utf-8", "replace")
            except KeyError:
                continue
            raw = _re.sub(r"(?is)<(head|script|style)\b.*?</\1>", " ", raw)
            raw = _re.sub(r"(?i)<br\s*/?>", "\n", raw)
            raw = _re.sub(r"(?i)</(p|div|h[1-6]|li|blockquote|tr|section|figcaption)>", "\n\n", raw)
            text = _html.unescape(_re.sub(r"<[^>]+>", "", raw))
            paras += [" ".join(t.split()) for t in _re.split(r"\n\s*\n", text) if t.strip()]
        locs, cur = [], ""
        for t in paras:
            if cur and len(cur) + len(t) > cls.LOCATION:
                locs.append(cur); cur = ""
            cur = (cur + "\n\n" + t) if cur else t
        if cur:
            locs.append(cur)
        cls._epub_cache[path] = (sig, locs)
        return locs

    def epub_passage(self, key: str, loc: int, quote: str = "") -> dict | None:
        """{text, loc, of}: an item's EPUB at location `loc` (1-based); with a quotation, the location holding it."""
        a = self.attachment(key)
        if not a or a["kind"] != "epub":
            return None
        locs = self.epub_locations(a["path"])
        if not locs:
            return {"text": "", "loc": 1, "of": 0}
        if quote.strip():
            norm = lambda t: " ".join(re.sub(r"[^\w]+", " ", t.lower()).split())
            words = norm(quote).split()
            probes = [" ".join(words[i:i + 6]) for i in range(0, max(1, len(words) - 5), 4)] or [" ".join(words)]
            for i, t in enumerate(locs):
                nt = norm(t)
                if any(p in nt for p in probes):
                    loc = i + 1
                    break
        loc = min(max(1, loc), len(locs))
        return {"text": locs[loc - 1], "loc": loc, "of": len(locs)}

    _read_cache: tuple = (0.0, "", frozenset())

    def read_keys(self, tag: str) -> frozenset:
        """The items you have read: those carrying the read tag ("read" unless renamed: added by each index update to
        what the vaults cite with a zotero:// link, and by you by hand). Kept 10 minutes."""
        import time as _t
        t, was, keys = self._read_cache
        if was == tag and _t.time() - t < 600:
            return keys
        try:
            keys = frozenset(self.resolve_tags([tag])["items"].keys())
        except Exception:
            keys = keys if was == tag else frozenset()
        self._read_cache = (_t.time(), tag, keys)
        return keys

    def resolve_tags(self, patterns: Iterable[str]) -> dict:
        """Items carrying any of the tags. Returns a scope's manifest."""
        tags = self.expand_tags(patterns)
        items: dict[str, dict] = {}
        empty = []
        with_tag: dict[str, list] | None = None
        if self.catalog.ready():      # from memory; else zotero-cli, started once for each tag
            with_tag = {}
            for it in self.catalog.items():
                for t in {t.lower() for t in it["tags"]}:
                    with_tag.setdefault(t, []).append(it)
        for tag in tags:
            found = with_tag.get(tag.lower(), []) if with_tag is not None else \
                self._cli_json("search", "--mode", "tag", tag, "--limit", "100000", "--detail", "summary").get("items", [])
            if not found:
                empty.append(tag)
            for it in found:
                key = it.get("key")
                if not key:
                    continue
                rec = items.setdefault(key, {**item_summary(it), "tags": []})
                rec["tags"].append(tag)
        return {"tags": tags, "unmatched_tags": empty, "items": items}

    # ---------- search ----------

    def read_copy(self) -> str | None:
        """The read copy's chroma_db folder, or None (then the live index is used)."""
        p = read_copy_dir() / "chroma_db"
        return os.path.realpath(p) if p.exists() else None

    def _config_for(self, chroma_dir: str | None) -> str:
        if not chroma_dir:
            return self.zotero_mcp_config
        try:
            cfg = json.loads(Path(self.zotero_mcp_config).read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError):
            cfg = {}
        cfg.setdefault("semantic_search", {})["persist_directory"] = chroma_dir
        out = Path.home() / ".local/share/hoopoe/zotero-mcp-read-config.json"
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_text(json.dumps(cfg, indent=2), encoding="utf-8")
        return str(out)

    def _semantic(self):
        # One thread at a time: a question's first searches run side by side (the libraries themselves: loads.py).
        loads.search()
        with _load_lock:
            target = self.read_copy()
            if self._search is None or target != self._read_path:  # a newer read copy was published
                os.environ.setdefault("ZOTERO_LOCAL", "true")
                try:
                    from zotero_mcp.semantic_search import create_semantic_search
                except ImportError as e:
                    raise LibraryError(f"zotero-mcp isn't installed in this environment: {e}")
                self._search = create_semantic_search(self._config_for(target))
                self._read_path = target
            return self._search

    def semantic(self, query: str, limit: int, keys: list[str] | None, rerank: bool = True,
                 prefer: frozenset | None = None) -> list[dict]:
        """Passages by meaning. With `prefer` (the sources you've read): among passages about as relevant, theirs come
        first: each moves up two and a half places, so a read source passes the few just above it, never one far more
        relevant (a tie-breaker; "search them first" is the engine's, a search of them alone before this one)."""
        out = self._semantic_ranked(query, limit, keys, rerank)
        if prefer and len(out) > 1:
            out = [o for _, o in sorted(enumerate(out), key=lambda io: io[0] - (2.5 if io[1]["key"] in prefer else 0))]
            for o in out:
                o["read"] = o["key"] in prefer
        return out[:limit]

    def _semantic_ranked(self, query: str, limit: int, keys: list[str] | None, rerank: bool = True) -> list[dict]:
        if keys is not None and not keys:
            return []
        filters = {"item_key": {"$in": list(keys)}} if keys is not None else None
        rerank = rerank and self.reranker is not None and self.rerank_on()
        if rerank and not self.reranker.ready():
            # Never make a question wait for the model to download or load: this search goes in the index's order,
            # the next ones are reranked once it's ready.
            self.reranker.warm()
            rerank = False
        # Reranking reads more candidates than it keeps: the index's top 40–100, reordered, cut to the limit.
        _caught.trace = ""
        res = self._semantic().search(query=query, limit=min(max(limit * 4, 40), 100) if rerank else limit, filters=filters)
        if res.get("error"):
            raise LibraryError(res["error"], getattr(_caught, "trace", ""))
        out = []
        for r in res.get("results", []):
            key = r.get("item_key")
            if keys is not None and key not in keys:  # defence in depth: never leak out-of-scope items
                continue
            zi = r.get("zotero_item") or {}
            meta = item_summary(zi) if zi else {"title": (r.get("metadata") or {}).get("title", ""),
                                                 "authors": "", "year": ""}
            out.append({"key": key, **meta, "page": r.get("page"), "score": round(r.get("similarity_score") or 0, 3),
                        "text": r.get("matched_text") or "", "snippet": r.get("matched_passage") or ""})
        if rerank and len(out) > 1:
            from .rerank import RerankError
            try:
                scores = self.reranker.rerank(query, [o["text"] or o["snippet"] or o["title"] for o in out])
                for o, sc in zip(out, scores):
                    o["rerank"] = round(sc, 3)
                out.sort(key=lambda o: o["rerank"], reverse=True)
            except Exception as e:   # never fails the search: it stays in the index's order
                self.on_rerank_error(str(e) if isinstance(e, RerankError) else f"reranking failed: {type(e).__name__}: {e}"[:400])
        return out[:limit + 3]   # a few more than asked: room for a read source just below the cut (semantic)

    def exact_in_index(self, term: str, limit: int, keys: list[str] | None) -> list[dict]:
        """Items whose indexed text contains `term` word for word: Hoopoe's own index, which holds whole books (Zotero's
        word index stops at its character limit and skips files it never indexed). Each with how many passages
        contain it and the pages of the first few. Case: as typed, and with a capital or in lower case."""
        if keys is not None and not keys:
            return []
        coll = self._semantic().chroma_client.collection
        variants = list(dict.fromkeys([term, term.lower(), term[:1].upper() + term[1:]]))
        where = {"item_key": {"$in": list(keys)}} if keys is not None else None
        found: dict[str, dict] = {}
        for v in variants:
            r = coll.get(where_document={"$contains": v}, where=where, include=["metadatas", "documents"], limit=400)
            for meta, doc in zip(r.get("metadatas") or [], r.get("documents") or []):
                meta = meta or {}
                k = meta.get("item_key")
                if not k:
                    continue
                f = found.setdefault(k, {"key": k, "passages": 0, "pages": [], "snippet": ""})
                f["passages"] += 1
                if meta.get("page") is not None and meta["page"] not in f["pages"] and len(f["pages"]) < 8:
                    f["pages"].append(meta["page"])
                if not f["snippet"] and doc:
                    i = doc.find(v)
                    f["snippet"] = doc[max(0, i - 160): i + 200].replace("\n", " ")
        hits = sorted(found.values(), key=lambda f: -f["passages"])[:limit]
        try:
            meta = self.items_meta([h["key"] for h in hits])
        except LibraryError:
            meta = {}
        return [{**h, **meta.get(h["key"], {"title": "", "authors": "", "year": ""})} for h in hits]

    def exact(self, term: str, limit: int, keys: list[str] | None) -> list[dict]:
        items = self._cli_json("search", term, "--qmode", "everything", "--limit", "100000",
                               "--detail", "summary").get("items", [])
        keyset = set(keys) if keys is not None else None
        hits = [it for it in items if keyset is None or it.get("key") in keyset][:limit]
        return [{"key": it["key"], **item_summary(it)} for it in hits]

    def _pdfium_pages(self, key: str, start: int, end: int) -> dict[int, str] | None:
        """An item's PDF pages (1-based) as pdfium reads them, or None (no PDF here)."""
        pdf = self.pdf_attachment(key)
        if not pdf:
            return None
        try:
            from .indexer import pdf_text
            got = pdf_text._pdfium_pages(pdf[1], list(range(max(0, start - 1), max(0, end))))
            return {n + 1: t for n, t in got.items()}
        except Exception:
            return None

    def find_in_item(self, key: str, term: str) -> str:
        """Where a word or phrase is in an item, page by page. Found in the PDF's text as pdfium reads it, which
        doesn't break lines into tables or run words together (0.41.2); else zotero-cli's search."""
        pages = self._pdfium_pages(key, 1, 10_000) if term.strip() else None
        if not pages:
            return self._cli("read", key, "--find", term)
        pat = re.compile(r"\s+".join(map(re.escape, term.split())), re.I)
        hits = []
        for n, t in sorted(pages.items()):
            flat = " ".join(t.split())
            for m in pat.finditer(flat):
                hits.append(f"p. {n}: …{flat[max(0, m.start() - 300):m.end() + 300]}…")
                if len(hits) >= 25:
                    break
            if len(hits) >= 25:
                break
        if not hits:
            return self._cli("read", key, "--find", term)
        return f"“{term}” in this item ({len(hits)} place{'s' if len(hits) != 1 else ''}, PDF pages):\n\n" + "\n\n".join(hits)

    def read_pages(self, key: str, start: int, end: int) -> str:
        """An item's pages. pdf-inspector (zotero-cli) misreads many scanned articles (tables of single words, words
        run together); pdfium's reading of the same PDF replaces it when it reads clearly better (0.41.2)."""
        cli = self._cli("read", key, "--start-page", str(start), "--end-page", str(end))
        pages = self._pdfium_pages(key, start, end)
        if not pages:
            return cli
        from .indexer import pdf_text
        alt = "\n\n".join(f"--- page {n} ---\n{t.strip()}" for n, t in sorted(pages.items()))
        qa, qc = pdf_text.page_quality(alt), pdf_text.page_quality(cli)
        if qa is not None and (qc is None or qa > qc + pdf_text.MARGIN):
            return alt
        return cli

    def metadata(self, key: str) -> str:
        return self._cli("get", "metadata", key)

    def index_busy(self) -> bool:
        """True only when an update is running AND the app has no read copy to fall back on."""
        return self.read_copy() is None and self.update_running()

    @staticmethod
    def running_jobs(own: set[int] | None = None) -> list[dict]:
        """Index updates and OCR running on this Mac: pid, how long, the command (in full and in short), and who
        started it: "hoopoe" (the Corpus), "scheduled" (the scheduled update) or "terminal" (anything else)."""
        own = own or set()
        table = subprocess.run(["ps", "-A", "-o", "pid=,ppid=,etime=,args="], capture_output=True, text=True).stdout
        procs = {}
        for line in table.splitlines():
            parts = line.split(None, 3)
            if len(parts) == 4 and parts[0].isdigit() and parts[1].isdigit():
                procs[int(parts[0])] = (int(parts[1]), parts[2], parts[3])
        def chain_pids(pid: int) -> list[int]:
            up, p = [], procs[pid][0]
            while p in procs and p > 1 and len(up) < 12:
                up.append(p); p = procs[p][0]
            return up

        out = []
        for pid, (ppid, elapsed, args) in procs.items():
            if not re.search(r"zotero-mcp update-db|ocrmypdf|hoopoe\.indexer (index )?(scheduled|update|compact|ocr)", args) or "pgrep" in args:
                continue
            chain, p = [], ppid
            while p in procs and p > 1 and len(chain) < 12:
                chain.append(procs[p][2]); p = procs[p][0]
            # (Hoopoe's own updates, scheduled or not, run "index scheduled" under the server: one not under this
            # server is from a server since stopped, cut off by a restart; 0.43.5: it was called "scheduled")
            mine = any("index scheduled" in a or "hoopoe.update" in a for a in [args, *chain])
            origin = "hoopoe" if pid in own else "orphan" if mine else "terminal"
            out.append({"pid": pid, "elapsed": elapsed, "command": args[:1000], "short": short_command(args),
                        "origin": origin, "_up": chain_pids(pid)})
        found = {j["pid"] for j in out}
        # one entry per run: a process started by another one listed (the index tool under Hoopoe's) is left out
        return [{k: v for k, v in j.items() if k != "_up"} for j in out if not (set(j["_up"]) & found)]

    @staticmethod
    def update_running() -> bool:
        p = subprocess.run(["pgrep", "-f", "zotero-mcp update-db"], capture_output=True)
        return p.returncode == 0


def short_command(args: str) -> str:
    """"/opt/homebrew/Cellar/python@3.14/…/Python /Users/me/.local/bin/zotero-mcp update-db --fulltext" →
    "zotero-mcp update-db --fulltext": the program by name, without the interpreter or folders before it."""
    words = args.split()
    for i, w in enumerate(words):
        if w == "-m" and i + 1 < len(words) and words[i + 1].startswith("hoopoe.indexer"):   # Hoopoe's index, run as a module
            return " ".join(["hoopoe", *[x for x in words[i + 2:] if x not in ("zotero-mcp",)]]) if words[i + 1] == "hoopoe.indexer" \
                else " ".join(["zotero-mcp", *words[i + 3:]])
        name = w.rsplit("/", 1)[-1]
        if name in ("zotero-mcp", "ocrmypdf"):
            return " ".join([name, *words[i + 1:]])
    return " ".join([words[0].rsplit("/", 1)[-1], *words[1:]]) if words else args
