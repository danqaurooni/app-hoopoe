"""The library's titles, people, years and tags, in memory (0.44.65), for lists that answer as you type.

Until then each keystroke asked Zotero to search, which reads whole records out of its database, up to 500 of them, a
hundred at a time, inside Zotero itself; and a search no longer wanted went on, so the next waited behind it. The tags
came from a program started anew each time. This reads what the lists need once (a fraction of a second for a library
of thousands), from Zotero's database, read-only, and again in the background when the database has changed.
"""
from __future__ import annotations

import calendar
import logging
import os
import re
import sqlite3
import threading
import time
import unicodedata
from pathlib import Path

from . import loads

log = logging.getLogger("hoopoe.catalog")
AGAIN = 2.0    # seconds between two readings at least: Zotero writes in bursts
PATIENCE = 0.3   # how long a search waits for a fresh reading before it answers from the last one

TITLES = ("title", "caseName", "nameOfAct", "subject")   # a case, a statute and an email have no field called "title"
DATES = ("date", "dateDecided", "dateEnacted", "issueDate")


def fold(s: str) -> str:
    """Lower case, without accents: "Bruno Latour", "bôhme" as "bohme"."""
    return "".join(c for c in unicodedata.normalize("NFD", s.casefold()) if not unicodedata.combining(c))


def _date(v: str) -> str:
    """Zotero keeps a date as "1995-00-00 1995": what was typed is the part after the first space."""
    return v.split(" ", 1)[1] if len(v) > 11 and v[4:5] == "-" and v[10:11] == " " else v


def ranking(it: dict) -> tuple[str, str, list[str]]:
    """What library.rank compares the words with: the title's words, the people's names, their surnames in order."""
    people = it.get("creators", [])
    return (" ".join(re.findall(r"\w+", fold(it.get("title") or ""))),
            fold(" ".join(f"{c.get('firstName', '')} {c.get('lastName', '')} {c.get('name', '')}" for c in people)),
            [fold(c.get("lastName") or c.get("name") or "") for c in people])


def _when(t) -> float:
    """Zotero's times are UTC, "2026-12-01 10:00:00"."""
    try:
        return calendar.timegm(time.strptime(str(t)[:19].ljust(19, "0") if len(str(t)) > 10 else f"{t} 00:00:00", "%Y-%m-%d %H:%M:%S"))
    except ValueError:
        return 0.0


def _ids(it: dict) -> None:
    """A work's own identifiers, and those of copies it took the place of: some tools (and people) write the old copy's
    citation key in Extra ("tex.ids= smith2010a") and move that copy to the trash, which Zotero doesn't note as a merge."""
    extra = it.pop("extra", "")
    own = re.findall(r"(?im)^\s*citation key\s*:\s*(\S+)", extra)
    it["cite"] = it.pop("citationKey", "") or (own[0] if own else "")
    it["was"] = [k for line in re.findall(r"(?im)^\s*(?:tex\.)?ids\s*[=:]\s*(.+)$", extra) for k in re.split(r"[\s,;]+", line) if k]
    it["doi"] = re.sub(r"^(https?://(dx\.)?doi\.org/|doi:)", "", it.pop("DOI", "").strip().lower())


def replaced(con: sqlite3.Connection) -> set[str]:
    """The keys of items another item replaces: what Zotero writes when duplicates are merged."""
    try:
        return {str(o).rsplit("/", 1)[-1] for (o,) in con.execute(
            "SELECT r.object FROM itemRelations r JOIN relationPredicates p USING (predicateID) WHERE p.predicate = 'dc:replaces'")}
    except sqlite3.Error:
        return set()


def read(con: sqlite3.Connection) -> tuple[list[dict], dict[str, int], list[dict]]:
    """([an item: key, title, date, itemType, creators, tags (as Zotero's API names them), and _hay, what is searched],
    {tag: how many items have it}, [the same for each item in the trash, with "at": when it went there]) for the
    researcher's own library, top-level items. "added": when an item came in; "files": when each of its files did."""
    items: dict[int, dict] = {}
    trash = {iid: _when(t) for iid, t in con.execute("SELECT itemID, dateDeleted FROM deletedItems")}
    for iid, key, typ, came in con.execute(
            "SELECT i.itemID, i.key, t.typeName, i.dateAdded FROM items i JOIN itemTypes t ON t.itemTypeID = i.itemTypeID "
            "JOIN libraries l ON l.libraryID = i.libraryID AND l.type = 'user' "
            "WHERE t.typeName NOT IN ('attachment', 'note', 'annotation')"):
        items[iid] = {"key": key, "itemType": typ, "title": "", "date": "", "creators": [], "tags": [], "added": _when(came), "files": []}
    for iid, came, child in con.execute(
            "SELECT a.parentItemID, i.dateAdded, i.itemID FROM itemAttachments a JOIN items i ON i.itemID = a.itemID "
            "WHERE a.parentItemID IS NOT NULL AND a.contentType IN ('application/pdf', 'application/epub+zip')"):
        if iid in items and child not in trash:
            items[iid]["files"].append(_when(came))
    more = ("extra", "DOI", "citationKey")
    names = TITLES + DATES + more
    for iid, field, value in con.execute(
            "SELECT d.itemID, f.fieldName, v.value FROM itemData d JOIN fields f ON f.fieldID = d.fieldID "
            f"JOIN itemDataValues v ON v.valueID = d.valueID WHERE f.fieldName IN ({','.join('?' * len(names))})", names):
        it = items.get(iid)
        if it is None:
            continue
        if field in more:
            it[field] = str(value)
            continue
        what = "title" if field in TITLES else "date"
        if not it[what] or field == what:
            it[what] = _date(str(value)) if what == "date" else str(value)
    for iid, first, last, mode, role in con.execute(
            "SELECT ic.itemID, c.firstName, c.lastName, c.fieldMode, ct.creatorType FROM itemCreators ic "
            "JOIN creators c ON c.creatorID = ic.creatorID JOIN creatorTypes ct ON ct.creatorTypeID = ic.creatorTypeID "
            "ORDER BY ic.itemID, ic.orderIndex"):
        if iid in items:
            items[iid]["creators"].append({"creatorType": role, "name": last or ""} if mode == 1 else
                                          {"creatorType": role, "firstName": first or "", "lastName": last or ""})
    tags: dict[str, int] = {}
    for iid, name in con.execute("SELECT it.itemID, t.name FROM itemTags it JOIN tags t ON t.tagID = it.tagID"):
        if iid in items:
            items[iid]["tags"].append(name)
            if iid not in trash:
                tags[name] = tags.get(name, 0) + 1
    for it in items.values():
        _ids(it)
    gone = [{**items.pop(iid), "at": at} for iid, at in trash.items() if iid in items]
    out = list(items.values())
    for it in out:
        it["_rank"] = r = ranking(it)
        it["_hay"] = f"{fold(it['title'])} {it['date']} {r[1]}"
    return out, tags, gone


class Catalog:
    def __init__(self):
        self._lock = threading.Lock()
        self._fresh = threading.Event()
        self._items: list[dict] | None = None
        self._tags: dict[str, int] = {}
        self._by_key: dict[str, dict] = {}
        self._gone: list[dict] = []
        self._merged: set[str] = set()
        self._sig = None
        self._read_at = 0.0
        self._reading = False
        self.error = ""

    @staticmethod
    def _signature(db: str):
        def sig(p):
            try:
                s = os.stat(p); return s.st_mtime_ns, s.st_size
            except OSError:
                return None
        return sig(db), sig(db + "-wal")

    def _load(self) -> None:
        t = time.time()
        try:
            loads.reader()
            from zotero_mcp.local_db import LocalZoteroReader
            with LocalZoteroReader() as r:   # reads past Zotero's lock, with its latest writes
                sig = self._signature(str(r.db_path))
                items, tags, gone = read(r._get_connection())
                merged = replaced(r._get_connection())
            self._items, self._tags, self._by_key, self._gone = items, tags, {i["key"]: i for i in items}, gone
            self._merged = merged
            self._sig, self._db, self.error = sig, str(r.db_path), ""
            log.info("catalog: %d items, %d tags in %.2f s", len(items), len(tags), time.time() - t)
        except Exception as e:   # no database here, or another shape: the caller asks Zotero instead
            self.error = f"{type(e).__name__}: {e}"
            log.warning("catalog: the library's database couldn't be read: %s", self.error)
        finally:
            self._read_at = time.time()
            with self._lock:
                self._reading = False
            self._fresh.set()

    def refresh(self) -> None:
        """Read it again in the background, unless it is being read."""
        with self._lock:
            if self._reading:
                return
            self._reading = True
            self._fresh.clear()
        threading.Thread(target=self._load, daemon=True, name="catalog").start()

    def ready(self) -> bool:
        """Whether there is something to search. Reads the library first if it hasn't been read, or again if it changed."""
        if self._items is None:
            if not self._reading and time.time() - self._read_at < 30 and self.error:
                return False
            self.refresh()
            self._fresh.wait(10)
            return self._items is not None
        if self._signature(self._db) != self._sig and time.time() - self._read_at > AGAIN:
            self.refresh()
            self._fresh.wait(PATIENCE)
        return True

    def items(self) -> list[dict]:
        return self._items or []

    def get(self, key: str) -> dict | None:
        return self._by_key.get(key)

    def gone(self) -> list[dict]:
        """What is in the library's trash."""
        return self._gone

    def merged(self) -> set[str]:
        """The copies merged into another item, by Zotero's own note of it ("replaces")."""
        return self._merged

    def tags(self) -> dict[str, int]:
        return self._tags

    def find(self, words: str) -> list[dict]:
        """The items with every word somewhere in the title, a name or the year."""
        ws = [w for w in fold(words).split() if w]
        return [i for i in self.items() if all(w in i["_hay"] for w in ws)]
