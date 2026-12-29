"""Undo and redo (⌘Z ⇧⌘Z) for what the researcher does in the app and its pages, since Hoopoe opened.

Every change goes through `Store.append`. While a request that can be undone is served, the rows it touches are kept as
they were before and as they are after; undoing writes the earlier values back as a new record ("restored"), so nothing
saved is ever edited and the other Mac follows. The journal itself is only in memory.
"""
from __future__ import annotations

import json
import re
import threading
import time
import uuid
from contextlib import contextmanager
from contextvars import ContextVar

CURRENT: ContextVar = ContextVar("undo_act", default=None)
TABLES = {"workspace": "workspaces", "conversation": "conversations", "prompt": "prompts", "voice": "voices",
          "memory": "memories", "message": "messages", "comment": "comments"}
# Each field of a conversation keeps the time of its own last change (the later change wins between two Macs).
STAMP = {"title": "title_ts", "pinned": "pin_ts", "controls": "controls_ts", "context": "context_ts", "archived": "archived_ts",
         "deleted": "deleted_ts", "summary": "summary_ts", "topics": "project_ts", "project": "project_ts", "compass": "compass_ts"}
QUIET = {"updated", "created", *STAMP.values()}   # times: no change by themselves
ROUTES = [(m, re.compile(r)) for m, r in (
    ("PATCH", r"/api/conversations/[^/]+"), ("DELETE", r"/api/conversations/[^/]+/messages/[^/]+"),
    ("POST", r"/api/conversations/[^/]+/comments"), ("PATCH", r"/api/comments/[^/]+(/entries/[^/]+)?"), ("DELETE", r"/api/comments/[^/]+"),
    ("POST", r"/api/(contexts|contexts/[^/]+/keep|prompts|voices)"), ("PUT", r"/api/(contexts/[^/]+(/sources)?|prompts/[^/]+|principles)"),
    ("PATCH", r"/api/(contexts|voices|memory)/[^/]+"), ("DELETE", r"/api/(contexts|prompts|voices|memory)/[^/]+"))]


def undoable(method: str, path: str) -> bool:
    return any(m == method and r.fullmatch(path) for m, r in ROUTES)


class Act:
    """One thing the researcher did: {(table, id): [the row before, the row after]}."""
    def __init__(self, name: str = ""):
        self.id, self.name, self.t = uuid.uuid4().hex[:12], name, time.time()
        self.changes: dict = {}
        self.open = True          # changes made meanwhile are its own
        self.waiting = False      # its answer is still being written
        self.dropped = False      # undone before its answer came: the answer isn't kept

    def diff(self) -> dict:
        """{(table, id): (the fields before, the fields after)}; None for a row that wasn't there."""
        out = {}
        for k, (a, b) in self.changes.items():
            if a is None or b is None:
                if a is not b:
                    out[k] = (a, b)
                continue
            f = [c for c in b if c not in QUIET and a.get(c) != b.get(c)]
            if f:
                out[k] = ({c: a.get(c) for c in f}, {c: b.get(c) for c in f})
        return out

    def label(self) -> str:
        """What the Edit menu calls it: "Undo Rename"."""
        d = self.diff()
        if self.name or not d:
            return self.name
        (table, _), (a, b) = next(iter(d.items()))
        if table == "conversations":
            def flag(c): return bool(b.get(c))
            if "deleted" in b: return "Move to Trash" if flag("deleted") else "Restore"
            if "archived" in b: return "Archive" if flag("archived") else "Unarchive"
            if "title" in b: return "Rename"
            if "pinned" in b: return "Pin" if flag("pinned") else "Unpin"
            if "context" in b: return "Scope Change"
            if "controls" in b:
                was, now = (json.loads(x or "{}") or {} for x in (a["controls"], b["controls"]))
                return "Voice Change" if was.get("voice") != now.get("voice") else "Answer Settings"
            return "Change"
        if table == "messages":
            return "Regenerate" if b is None else "Question"
        one = {"workspaces": "Scope", "prompts": "Skill", "voices": "Voice", "memories": "Memory", "comments": "Comment", "principles": "Principles"}[table]
        if table == "principles":
            return "Principles Change"
        if a is None: return f"New {one}"
        if "deleted" in b: return f"Delete {one}" if b["deleted"] else f"Restore {one}"
        if table == "workspaces" and "rule" not in b and "title" in b: return "Rename Scope"
        if table == "comments":
            was, now = json.loads(a["data"]), json.loads(b["data"])
            if was.get("resolved") != now.get("resolved"): return "Resolve Comment" if now.get("resolved") else "Reopen Comment"
            return "Edit Comment"
        return f"{one} Change"

    def typing(self) -> tuple | None:
        """What it changes, if it only changed the words of one thing: a page saves those as they're typed, and all of
        it is one undo."""
        d = self.diff()
        if len(d) != 1:
            return None
        (key, (a, b)), = d.items()
        if a is None or b is None or "deleted" in b:
            return None
        if key[0] == "workspaces":
            return key if set(b) == {"title"} else None
        if key[0] == "voices":
            was, now = json.loads(a["data"]), json.loads(b["data"])
            return key if all(was.get(k) == now.get(k) for k in ("authors", "include", "exclude")) else None
        if key[0] == "principles":   # reworded; not one added, removed or moved
            return key if [p["id"] for p in a["v"]] == [p["id"] for p in b["v"]] else None
        return key if key[0] == "prompts" else None


class Journal:
    def __init__(self, store, principles=None):
        self.store, self.done, self.undone = store, [], []
        self.principles = principles      # sets the principles, which aren't rows but a setting
        self.lock = threading.RLock()
        store.journal = self

    # ---------- noting ----------

    @contextmanager
    def within(self, act: Act):
        token = CURRENT.set(act)
        try:
            yield act
        finally:
            CURRENT.reset(token)

    def row(self, table: str, rid: str) -> dict | None:
        r = self.store.db.execute(f"SELECT * FROM {table} WHERE id=?", (rid,)).fetchone()
        return dict(r) if r else None

    def key(self, rtype: str, d: dict) -> tuple | None:
        table = TABLES.get(rtype.split(".")[0])
        rid = d.get("comment_id") or d.get("id")
        return (table, rid) if table and rid else None

    def note(self, act: Act, rtype: str, d: dict, after: bool) -> None:
        """Called by Store.append before and after a record is applied."""
        key = self.key(rtype, d)
        if key and act.open:
            now = self.row(*key)
            if after:
                act.changes[key][1] = now
            else:
                act.changes.setdefault(key, [now, now])

    def value(self, before: list, after: list) -> None:
        act = CURRENT.get()
        if act is not None and act.open:
            act.changes[("principles", "")] = [{"v": before}, {"v": after}]

    def push(self, act: Act) -> None:
        with self.lock:
            if not act.diff():
                return
            last = self.done[-1] if self.done else None
            k = act.typing()
            if last and k and last.typing() == k and act.t - last.t < 5:
                last.changes[k][1], last.t = act.changes[k][1], act.t
                if not last.diff():       # typed back to what it was
                    self.done.pop()
            else:
                self.done = [*self.done, act][-200:]
            self.undone = []

    def forget(self, cid: str) -> None:
        """A conversation deleted for good: nothing about it can come back."""
        def about(a): return any((t == "conversations" and i == cid) or cid in ((x or y or {}).get("conversation_id"),)
                                 for (t, i), (x, y) in a.changes.items())
        with self.lock:
            self.done, self.undone = ([a for a in s if not about(a)] for s in (self.done, self.undone))

    def waiting(self, cid: str, mid: str) -> Act | None:
        """The act a question asked again belongs to: its Regenerate, or the question itself, still unanswered."""
        for a in reversed(self.done):
            for (t, i), (x, y) in a.changes.items():
                if t == "messages" and ((y is None and x and x["conversation_id"] == cid) or i == mid):
                    return a
        return None

    # ---------- undoing ----------

    def state(self) -> dict:
        def top(s): return {"id": s[-1].id, "name": s[-1].label()} if s else None
        with self.lock:
            return {"undo": top(self.done), "redo": top(self.undone)}

    def step(self, redo: bool = False, aid: str | None = None) -> dict | None:
        """Undoes (or does again) the last act, or the one named: what it was, or None when there's none."""
        with self.lock:
            here, there = (self.undone, self.done) if redo else (self.done, self.undone)
            act = next((a for a in reversed(here) if aid in (None, a.id)), None)
            if not act:
                return None
            here.remove(act)
            did = {"id": act.id, "name": act.label(), "changed": [], "conversation": None, "text": None}
            changes = act.diff()
            act.open = False
            # A row's own act comes last when undoing: an answer goes before its question.
            for (table, rid), (a, b) in (changes.items() if redo else reversed(changes.items())):
                self.put(table, rid, b if redo else a, gone=(b if redo else a) is None)
                did["changed"].append({"table": table, "id": rid, "fields": sorted((a or b or {}).keys()) if a and b else ["deleted"]})
                full = act.changes[(table, rid)][0] or act.changes[(table, rid)][1] or {}
                did["conversation"] = did["conversation"] or (rid if table == "conversations" else full.get("conversation_id"))
                if table == "messages" and a is None and b["role"] == "user":
                    did["text"] = b["content"]
            if act.waiting:
                act.dropped, act.waiting = True, False   # half done: it can't be done again
            else:
                there.append(act)
            return did

    def put(self, table: str, rid: str, to: dict | None, gone: bool) -> None:
        if table == "principles":
            self.principles(to["v"])
        elif table == "messages" and gone:
            self.store.append("message.removed", {"id": rid})
        elif gone:
            self.store.append("restored", {"id": rid, "table": table, "row": {"deleted": 1}})
        else:
            now = self.row(table, rid)
            if table == "comments" and "data" in to and now:   # replies written since stay
                data, was = json.loads(now["data"]), json.loads(to["data"])
                data["resolved"] = was.get("resolved")
                words = {e["id"]: e["text"] for e in was["thread"]}
                for e in data["thread"]:
                    e["text"] = words.get(e["id"], e["text"])
                to = {**to, "data": json.dumps(data)}
            if "deleted" in to and "id" in to:                  # the whole row, made again: it's there, only marked
                to = {"deleted": to["deleted"]}
            self.store.append("restored", {"id": rid, "table": table, "row": to})
