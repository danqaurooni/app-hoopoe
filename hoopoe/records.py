"""Durable state as append-only record files, with a local SQLite cache.

Every change is one small immutable JSON file in the sync folder (iCloud Drive).
Files are never edited, so sync never has to merge them. Each Mac's SQLite
database is only a cache: `rebuild()` recreates it from the records.
"""
from __future__ import annotations

import json
import sys
import subprocess
import re
import os
import socket
import sqlite3
import threading
import time
import uuid
from pathlib import Path

from . import undo

SCHEMA = """
CREATE TABLE IF NOT EXISTS workspaces (
  id TEXT PRIMARY KEY, title TEXT NOT NULL, rule TEXT NOT NULL, manifest TEXT NOT NULL,
  defaults TEXT NOT NULL, created REAL NOT NULL, updated REAL NOT NULL, deleted INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE IF NOT EXISTS conversations (
  id TEXT PRIMARY KEY, workspace_id TEXT NOT NULL, title TEXT NOT NULL, created REAL NOT NULL,
  pinned INTEGER NOT NULL DEFAULT 0, title_ts REAL NOT NULL DEFAULT 0, pin_ts REAL NOT NULL DEFAULT 0
);
CREATE TABLE IF NOT EXISTS messages (
  id TEXT PRIMARY KEY, conversation_id TEXT NOT NULL, role TEXT NOT NULL, content TEXT NOT NULL,
  created REAL NOT NULL, run TEXT
);
CREATE INDEX IF NOT EXISTS messages_conv ON messages(conversation_id, created);
CREATE TABLE IF NOT EXISTS memories (
  id TEXT PRIMARY KEY, workspace_id TEXT NOT NULL, kind TEXT NOT NULL, provenance TEXT NOT NULL, text TEXT NOT NULL,
  origin TEXT NOT NULL, state TEXT NOT NULL, evidence TEXT NOT NULL, pinned INTEGER NOT NULL DEFAULT 0,
  flagged INTEGER NOT NULL DEFAULT 0, flag_reason TEXT NOT NULL DEFAULT '', created REAL NOT NULL,
  updated REAL NOT NULL, deleted INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX IF NOT EXISTS memories_ws ON memories(workspace_id, deleted);
CREATE TABLE IF NOT EXISTS voices (
  id TEXT PRIMARY KEY, data TEXT NOT NULL, created REAL NOT NULL, updated REAL NOT NULL, deleted INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE IF NOT EXISTS prompts (
  id TEXT PRIMARY KEY, data TEXT NOT NULL, created REAL NOT NULL, updated REAL NOT NULL, deleted INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE IF NOT EXISTS projects (
  id TEXT PRIMARY KEY, data TEXT NOT NULL, created REAL NOT NULL, updated REAL NOT NULL, deleted INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE IF NOT EXISTS ingested (record_id TEXT PRIMARY KEY);
CREATE TABLE IF NOT EXISTS prefs (key TEXT PRIMARY KEY, value TEXT NOT NULL, ts REAL NOT NULL);
CREATE TABLE IF NOT EXISTS comments (
  id TEXT PRIMARY KEY, conversation_id TEXT NOT NULL, data TEXT NOT NULL, created REAL NOT NULL,
  updated REAL NOT NULL, deleted INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX IF NOT EXISTS comments_conv ON comments(conversation_id, deleted);
"""

DEVICE = socket.gethostname().split(".")[0] or "mac"


class Store:
    journal = None   # undo and redo (undo.py), once the server runs

    def __init__(self, data_dir: str, sync_dir: str):
        self.data_dir = Path(data_dir)
        self.records_dir = Path(sync_dir) / "records"
        self.data_dir.mkdir(parents=True, exist_ok=True)
        self.records_dir.mkdir(parents=True, exist_ok=True)
        self._lock = threading.RLock()
        self.db = sqlite3.connect(self.data_dir / "cache.sqlite", check_same_thread=False)
        self.db.row_factory = sqlite3.Row
        self.db.executescript(SCHEMA)
        cols = {r[1] for r in self.db.execute("PRAGMA table_info(conversations)")}
        for col, decl in (("pinned", "INTEGER NOT NULL DEFAULT 0"), ("title_ts", "REAL NOT NULL DEFAULT 0"),
                          ("pin_ts", "REAL NOT NULL DEFAULT 0"), ("controls", "TEXT"),
                          ("controls_ts", "REAL NOT NULL DEFAULT 0"), ("context", "TEXT"),
                          ("context_ts", "REAL NOT NULL DEFAULT 0"), ("archived", "INTEGER NOT NULL DEFAULT 0"), ("deleted", "REAL NOT NULL DEFAULT 0"),
                          ("deleted_ts", "REAL NOT NULL DEFAULT 0"), ("project", "TEXT"), ("project_ts", "REAL NOT NULL DEFAULT 0"),
                          ("archived_ts", "REAL NOT NULL DEFAULT 0"), ("summary", "TEXT"), ("summary_ts", "REAL NOT NULL DEFAULT 0"),
                          ("compass", "TEXT"), ("compass_ts", "REAL NOT NULL DEFAULT 0"), ("topics", "TEXT")):
            if col not in cols:  # cache made by 0.1.4 or earlier
                self.db.execute(f"ALTER TABLE conversations ADD COLUMN {col} {decl}")
        self.pending_downloads = 0
        self.ingest()

    # ---------- writing ----------

    def append(self, rtype: str, data: dict, ts: float | None = None) -> dict:
        ts = ts or time.time()
        rec = {"id": str(uuid.uuid4()), "type": rtype, "ts": ts, "device": DEVICE, "data": data}
        month = time.strftime("%Y-%m", time.gmtime(ts))
        folder = self.records_dir / month
        folder.mkdir(parents=True, exist_ok=True)
        name = f"{ts:017.6f}_{DEVICE}_{rec['id']}.json"
        tmp = folder / (".tmp-" + name)
        tmp.write_text(json.dumps(rec, ensure_ascii=False), encoding="utf-8")
        os.replace(tmp, folder / name)
        with self._lock:
            act = undo.CURRENT.get() if self.journal else None
            if act:
                self.journal.note(act, rtype, data, after=False)
            self._apply(rec)
            if act:
                self.journal.note(act, rtype, data, after=True)
            self.db.commit()
        if rtype == "conversation.purged" and self.journal:
            self.journal.forget(data["id"])
        return rec

    def prefs(self) -> dict:
        """The synced preferences: {key: (value, time)}."""
        with self._lock:
            return {r["key"]: (json.loads(r["value"]), r["ts"]) for r in self.db.execute("SELECT key, value, ts FROM prefs")}

    # ---------- reading records ----------

    def ingest(self) -> int:
        """Apply record files not yet in the cache (e.g. synced from the other Mac)."""
        with self._lock:
            done = {r[0] for r in self.db.execute("SELECT record_id FROM ingested")}
            todo, pending, waiting = [], 0, []
            for f in self.records_dir.rglob("*"):
                if f.name.endswith(".icloud"):
                    pending += 1  # iCloud placeholder: not downloaded yet
                    waiting.append(f.parent / f.name[1:-len(".icloud")])   # ".x.json.icloud" stands for "x.json"
                    continue
                if f.suffix != ".json" or f.name.startswith(".tmp-"):
                    continue
                rid = f.stem.rsplit("_", 1)[-1]
                if rid in done:
                    continue
                try:
                    todo.append(json.loads(f.read_text(encoding="utf-8")))
                except (OSError, json.JSONDecodeError):
                    pending += 1  # partially synced; picked up next time
            self.pending_downloads = pending
            self._download(waiting)
            for rec in sorted(todo, key=lambda r: (r["ts"], r["id"])):
                self._apply(rec)
            if done:
                self._catch_up(todo, done)
            self.db.commit()
            return len(todo)

    def _catch_up(self, late: list, done: set) -> None:
        """A thing's first record can arrive after later ones about it (iCloud keeps no order). Those had nothing to act
        on, so a conversation renamed, trashed or purged on one Mac came back on the other as it first was (0.44.58).
        The later records about whatever `late` creates are applied again; each keeps its own time, so none undoes a
        newer change."""
        born = {}
        for r in late:
            if r["type"].endswith((".created", ".added")):
                for i in (r["data"].get("id"), r["data"].get("conversation_id")):
                    if i:
                        born[i] = min(born.get(i, r["ts"]), r["ts"])
        if not born:
            return
        since, again = min(born.values()), []
        for f in self.records_dir.rglob("*.json"):
            try:
                if f.name.startswith(".tmp-") or float(f.name.split("_", 1)[0]) < since or f.stem.rsplit("_", 1)[-1] not in done:
                    continue
                r = json.loads(f.read_text(encoding="utf-8"))
            except (OSError, ValueError):
                continue
            if r["data"].get("id") in born:
                again.append(r)
        for r in sorted(again, key=lambda r: (r["ts"], r["id"])):
            self._apply(r)

    def verify(self) -> dict:
        """Whether the cache holds what the saved records say: every conversation and message added, and not removed or
        purged since; and nothing shown that was trashed, purged or deleted (stale: conversations and scopes). Reads every record (a second or so); run once after launch. The cache is made from the records,
        so where they differ the records are right."""
        added, gone, convs, purged = {}, {}, set(), set()   # gone: {message: (time, whether it was removed then)}
        binned, scopes = {}, {}   # scopes likewise; a conversation's latest move to or from the trash: {id: (time, when trashed)}
        for f in self.records_dir.rglob("*.json"):
            if f.name.startswith(".tmp-"):
                continue
            try:
                rec = json.loads(f.read_text(encoding="utf-8"))
            except (OSError, json.JSONDecodeError):
                continue
            t, d = rec.get("type"), rec.get("data") or {}
            if t == "message.added":
                added[d.get("id")] = d.get("conversation_id")
            elif t == "message.removed":
                gone[d.get("id")] = max(gone.get(d.get("id"), (0, False)), (rec["ts"], True))
            elif t == "conversation.created":
                convs.add(d.get("id"))
            elif t == "conversation.purged":
                purged.add(d.get("id"))
            elif t == "conversation.updated" and "deleted" in d:
                binned[d.get("id")] = max(binned.get(d.get("id"), (0, 0)), (rec["ts"], float(d["deleted"] or 0)))
            elif t == "workspace.deleted":
                scopes[d.get("id")] = max(scopes.get(d.get("id"), (0, 0)), (rec["ts"], 1))
            elif t == "restored" and d.get("table") == "messages":
                gone[d.get("id")] = max(gone.get(d.get("id"), (0, False)), (rec["ts"], False))
            elif t == "restored" and "deleted" in d["row"] and d["table"] in ("conversations", "workspaces"):
                last = binned if d["table"] == "conversations" else scopes
                last[d["id"]] = max(last.get(d["id"], (0, 0)), (rec["ts"], float(d["row"]["deleted"] or 0)))
        want_msgs = {m for m, c in added.items() if not gone.get(m, (0, False))[1] and c not in purged}
        want_convs = convs - purged
        with self._lock:
            have_msgs = {r[0] for r in self.db.execute("SELECT id FROM messages")}
            shown = {r[0]: r[1] for r in self.db.execute("SELECT id, deleted FROM conversations")}
            shown_scopes = {r[0] for r in self.db.execute("SELECT id FROM workspaces WHERE deleted=0")}
        have_convs = set(shown)
        stale = {c for c in shown if c in purged or (c in binned and (binned[c][1] > 0) != ((shown[c] or 0) > 0))} | {w for w in shown_scopes if scopes.get(w, (0, 0))[1]}
        return {"messages_missing": len(want_msgs - have_msgs), "conversations_missing": len(want_convs - have_convs),
                "stale": len(stale), "messages": len(want_msgs), "conversations": len(want_convs)}

    _asked: dict = {}

    def _download(self, paths: list) -> None:
        """Ask iCloud for records it hasn't downloaded. With "Optimize Mac Storage" on, a record from the other Mac can
        stay a placeholder until something opens it, and Hoopoe only counted them: a conversation could arrive without
        its messages and look empty for good. Each is asked for again after 10 minutes if it still hasn't come."""
        if sys.platform != "darwin" or not paths:
            return
        now = time.time()
        todo = [str(p) for p in paths if now - self._asked.get(str(p), 0) > 600]
        for i in range(0, len(todo), 50):
            chunk = todo[i:i + 50]
            try:
                subprocess.Popen(["brctl", "download", *chunk], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            except OSError:
                return
            for p in chunk:
                self._asked[p] = now

    def rebuild(self) -> int:
        """The cache made again from the saved records, in one go: nothing reads it half made (the lock is held
        throughout), and nothing saved changes."""
        with self._lock:
            for t in ("workspaces", "conversations", "messages", "memories", "voices", "prompts", "projects", "prefs", "ingested"):
                self.db.execute(f"DELETE FROM {t}")
            return self.ingest()

    def _apply(self, rec: dict) -> None:
        t, d, ts = rec["type"], rec["data"], rec["ts"]
        x = self.db.execute
        if t == "workspace.created":
            x("INSERT OR IGNORE INTO workspaces VALUES (?,?,?,?,?,?,?,0)",
              (d["id"], d["title"], json.dumps(d["rule"]), json.dumps(d["manifest"]),
               json.dumps(d.get("defaults", {})), ts, ts))
        elif t == "workspace.updated":
            row = x("SELECT updated FROM workspaces WHERE id=?", (d["id"],)).fetchone()
            if row and ts >= row["updated"]:
                for field in ("title", "rule", "manifest", "defaults"):
                    if field in d:
                        val = d[field] if field == "title" else json.dumps(d[field])
                        x(f"UPDATE workspaces SET {field}=? WHERE id=?", (val, d["id"]))
                x("UPDATE workspaces SET updated=? WHERE id=?", (ts, d["id"]))
        elif t == "workspace.deleted":
            x("UPDATE workspaces SET deleted=1, updated=? WHERE id=?", (ts, d["id"]))
        elif t == "conversation.created":
            x("INSERT OR IGNORE INTO conversations (id, workspace_id, title, created, title_ts) VALUES (?,?,?,?,?)",
              (d["id"], d["workspace_id"], d["title"], ts, ts))
        elif t == "conversation.updated":
            # last writer wins, per field, by record time
            if "title" in d:
                x("UPDATE conversations SET title=?, title_ts=? WHERE id=? AND title_ts<=?",
                  (d["title"], ts, d["id"], ts))
            if "pinned" in d:
                x("UPDATE conversations SET pinned=?, pin_ts=? WHERE id=? AND pin_ts<=?",
                  (1 if d["pinned"] else 0, ts, d["id"], ts))
            if "controls" in d:
                x("UPDATE conversations SET controls=?, controls_ts=? WHERE id=? AND controls_ts<=?",
                  (json.dumps(d["controls"]), ts, d["id"], ts))
            if "context" in d:
                x("UPDATE conversations SET context=?, context_ts=? WHERE id=? AND context_ts<=?",
                  (json.dumps(d["context"]), ts, d["id"], ts))
            if "summary" in d:   # Abstract and Structure (problem, progress, edge), rewritten after each answer
                x("UPDATE conversations SET summary=?, summary_ts=? WHERE id=? AND summary_ts<=?",
                  (json.dumps(d["summary"]) if d["summary"] else None, ts, d["id"], ts))
            if "compass" in d:   # the Compass: the edge and a question in each direction
                x("UPDATE conversations SET compass=?, compass_ts=? WHERE id=? AND compass_ts<=?",
                  (json.dumps(d["compass"]) if d["compass"] else None, ts, d["id"], ts))
            if "topics" in d or "project" in d:   # the topics it belongs to (any number); before 0.34, one project or ""
                tops = [t for t in (d["topics"] if "topics" in d else [d["project"]]) if t]
                x("UPDATE conversations SET topics=?, project=?, project_ts=? WHERE id=? AND project_ts<=?",
                  (json.dumps(tops), tops[0] if tops else None, ts, d["id"], ts))
            if "archived" in d:
                x("UPDATE conversations SET archived=?, archived_ts=? WHERE id=? AND archived_ts<=?",
                  (1 if d["archived"] else 0, ts, d["id"], ts))
            if "deleted" in d:  # a time: in the trash since then; 0: restored
                x("UPDATE conversations SET deleted=?, deleted_ts=? WHERE id=? AND deleted_ts<=?",
                  (float(d["deleted"] or 0), ts, d["id"], ts))
        elif t == "settings.changed":   # preferences that follow you between Macs: last change wins, per setting
            for k, v in d.items():
                x("INSERT INTO prefs (key, value, ts) VALUES (?,?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value, "
                  "ts=excluded.ts WHERE excluded.ts >= prefs.ts", (k, json.dumps(v), ts))
        elif t == "conversation.purged":  # emptied from the trash: gone for good
            x("DELETE FROM messages WHERE conversation_id=?", (d["id"],))
            x("DELETE FROM conversations WHERE id=?", (d["id"],))
        elif t in ("prompt.created", "prompt.updated"):
            row = x("SELECT data, updated FROM prompts WHERE id=?", (d["id"],)).fetchone()
            if not row:
                x("INSERT INTO prompts (id, data, created, updated) VALUES (?,?,?,?)",
                  (d["id"], json.dumps({k: v for k, v in d.items() if k != "id"}), ts, ts))
            elif ts >= row["updated"]:
                data = json.loads(row["data"]); data.update({k: v for k, v in d.items() if k != "id"})
                x("UPDATE prompts SET data=?, updated=? WHERE id=?", (json.dumps(data), ts, d["id"]))
        elif t in ("project.created", "project.updated"):
            row = x("SELECT data, updated FROM projects WHERE id=?", (d["id"],)).fetchone()
            if not row:
                x("INSERT INTO projects (id, data, created, updated) VALUES (?,?,?,?)",
                  (d["id"], json.dumps({k: v for k, v in d.items() if k != "id"}), ts, ts))
            elif ts >= row["updated"]:
                data = json.loads(row["data"]); data.update({k: v for k, v in d.items() if k != "id"})
                x("UPDATE projects SET data=?, updated=? WHERE id=?", (json.dumps(data), ts, d["id"]))
        elif t == "project.deleted":
            x("UPDATE projects SET deleted=1, updated=? WHERE id=?", (ts, d["id"]))
            for r in x("SELECT id, topics, project FROM conversations WHERE project=? OR topics LIKE ?", (d["id"], f'%"{d["id"]}"%')).fetchall():
                tops = [t for t in self._topics(r["topics"], r["project"]) if t != d["id"]]
                x("UPDATE conversations SET topics=?, project=? WHERE id=?", (json.dumps(tops), tops[0] if tops else None, r["id"]))
        elif t == "prompt.deleted":
            x("UPDATE prompts SET deleted=1, updated=? WHERE id=?", (ts, d["id"]))
        elif t == "memory.created":
            x("INSERT OR IGNORE INTO memories (id, workspace_id, kind, provenance, text, origin, state, evidence, "
              "pinned, created, updated) VALUES (?,?,?,?,?,?,?,?,?,?,?)",
              (d["id"], d["workspace_id"], d.get("kind", "conversation"), d["provenance"], d["text"],
               json.dumps(d.get("origin") or {}), d.get("state", "proposed"), json.dumps(d.get("evidence") or []),
               1 if d.get("pinned") else 0, ts, ts))
        elif t == "memory.updated":
            row = x("SELECT updated FROM memories WHERE id=?", (d["id"],)).fetchone()
            if row and ts >= row["updated"]:
                for field in ("text", "state", "provenance", "kind", "pinned", "flagged", "flag_reason", "evidence"):
                    if field in d:
                        val = json.dumps(d[field]) if field == "evidence" else (
                            1 if d[field] is True else 0 if d[field] is False else d[field])
                        x(f"UPDATE memories SET {field}=? WHERE id=?", (val, d["id"]))
                x("UPDATE memories SET updated=? WHERE id=?", (ts, d["id"]))
        elif t == "voice.created":
            x("INSERT OR IGNORE INTO voices (id, data, created, updated) VALUES (?,?,?,?)",
              (d["id"], json.dumps({k: v for k, v in d.items() if k != "id"}), ts, ts))
        elif t == "voice.updated":
            row = x("SELECT data, updated FROM voices WHERE id=?", (d["id"],)).fetchone()
            if row and ts >= row["updated"]:
                data = json.loads(row["data"])
                data.update({k: v for k, v in d.items() if k != "id"})
                x("UPDATE voices SET data=?, updated=? WHERE id=?", (json.dumps(data), ts, d["id"]))
        elif t == "voice.deleted":
            x("UPDATE voices SET deleted=1, updated=? WHERE id=?", (ts, d["id"]))
        elif t == "memory.deleted":
            x("UPDATE memories SET deleted=1, updated=? WHERE id=?", (ts, d["id"]))
        # Comments in an answer's margin: a passage (message, its text from `start` for `length` characters, and the
        # quote itself, to find it again), then a thread of entries: the researcher's questions and Hoopoe's answers.
        elif t == "comment.created":
            data = {k: d.get(k) for k in ("message_id", "quote", "start", "length")} | {"thread": [], "resolved": False}
            x("INSERT OR IGNORE INTO comments (id, conversation_id, data, created, updated) VALUES (?,?,?,?,?)",
              (d["id"], d["conversation_id"], json.dumps(data), ts, ts))
        elif t in ("comment.entry", "comment.edited", "comment.resolved"):
            cid = d.get("comment_id") or d.get("id")
            row = x("SELECT data FROM comments WHERE id=?", (cid,)).fetchone()
            if row:
                data = json.loads(row["data"])
                if t == "comment.entry":
                    e = d["entry"]
                    if not any(x_["id"] == e["id"] for x_ in data["thread"]):
                        data["thread"].append({"id": e["id"], "role": e["role"], "text": e["text"], "ts": ts})
                        data["thread"].sort(key=lambda x_: x_["ts"])
                elif t == "comment.edited":
                    for e in data["thread"]:
                        if e["id"] == d["entry_id"]:
                            e["text"], e["edited"] = d["text"], ts
                else:
                    data["resolved"] = bool(d.get("resolved"))
                x("UPDATE comments SET data=?, updated=? WHERE id=?", (json.dumps(data), ts, cid))
        elif t == "comment.deleted":
            x("UPDATE comments SET deleted=1, updated=? WHERE id=?", (ts, d["id"]))
        elif t == "message.added":
            x("INSERT OR IGNORE INTO messages VALUES (?,?,?,?,?,?)",
              (d["id"], d["conversation_id"], d["role"], d["content"], ts,
               json.dumps(d.get("run")) if d.get("run") else None))
        elif t == "message.removed":   # an answer regenerated: the old one goes
            x("DELETE FROM messages WHERE id=?", (d["id"],))
        elif t == "restored":   # undone, or done again: these fields of a row are as they were (undo.py)
            table, row = d["table"], d["row"]
            cols = {r[1] for r in x(f"PRAGMA table_info({table})")} if table in undo.TABLES.values() else set()
            row = {k: v for k, v in row.items() if k in cols and k != "id"}
            if table == "messages":
                x("INSERT OR IGNORE INTO messages VALUES (?,?,?,?,?,?)",
                  (d["id"], row["conversation_id"], row["role"], row["content"], row["created"], row.get("run")))
            elif table == "conversations":
                for k, v in row.items():
                    if k in undo.STAMP:
                        x(f"UPDATE conversations SET {k}=?, {undo.STAMP[k]}=? WHERE id=? AND {undo.STAMP[k]}<=?", (v, ts, d["id"], ts))
            elif row:
                x(f"UPDATE {table} SET {', '.join(k + '=?' for k in row)}, updated=? WHERE id=? AND updated<=?", (*row.values(), ts, d["id"], ts))
        x("INSERT OR IGNORE INTO ingested VALUES (?)", (rec["id"],))

    # ---------- queries ----------

    def lost_sources(self, ids: list[str]) -> dict:
        """For scopes whose rule has no sources now: the last ones it had, from the records ({} for one that never had
        any). Reads the records only when there is such a scope."""
        ids, last = set(ids), {}
        if not ids:
            return {}
        for f in self.records_dir.rglob("*.json"):
            if f.name.startswith(".tmp-"):
                continue
            try:
                rec = json.loads(f.read_text(encoding="utf-8"))
            except (OSError, json.JSONDecodeError):
                continue
            d = rec.get("data") or {}
            src = (d.get("rule") or {}).get("sources") if d.get("id") in ids and rec["type"].startswith("workspace.") else None
            if src and rec["ts"] > last.get(d["id"], (0,))[0]:
                last[d["id"]] = (rec["ts"], src)
        return {i: src for i, (_, src) in last.items()}

    def workspaces(self) -> list[dict]:
        rows = self.db.execute("SELECT * FROM workspaces WHERE deleted=0 ORDER BY updated DESC").fetchall()
        return [self._ws(r) for r in rows]

    def workspace(self, wid: str) -> dict | None:
        r = self.db.execute("SELECT * FROM workspaces WHERE id=? AND deleted=0", (wid,)).fetchone()
        return self._ws(r) if r else None

    @staticmethod
    def _ws(r) -> dict:
        m = json.loads(r["manifest"])
        return {"id": r["id"], "title": r["title"], "rule": json.loads(r["rule"]), "manifest": m,
                "defaults": json.loads(r["defaults"]), "n_items": len(m.get("items", {})),
                "created": r["created"], "updated": r["updated"]}

    # ---------- conversations ----------

    @staticmethod
    def default_context(wid: str) -> list:
        """What a conversation from before scopes drew on, from the space it was made in."""
        return {"library": [{"type": "library"}], "web": [{"type": "library"}, {"type": "web"}],
                "notes": [{"type": "vault"}], "": [{"type": "library"}]}.get(wid or "", [{"type": "context", "id": wid}])

    def all_conversations(self) -> list[dict]:
        rows = self.db.execute(
            "SELECT c.id, c.workspace_id, c.title, c.created, c.pinned, c.archived, c.deleted, c.controls, c.context, c.project, c.topics, "
            "(SELECT MAX(created) FROM messages m WHERE m.conversation_id=c.id) AS last "
            "FROM conversations c ORDER BY COALESCE(last, created) DESC").fetchall()
        out = []
        for r in rows:
            d = dict(r)
            d["controls"] = json.loads(d["controls"]) if d["controls"] else None
            d["context"] = json.loads(d["context"]) if d["context"] else self.default_context(d["workspace_id"])
            d["topics"] = self._topics(d.pop("topics"), d.pop("project"))
            out.append(d)
        return out

    def search_all(self, q: str, limit: int = 60) -> list[dict]:
        """Conversations whose title or text has every word of `q` (in any order, anywhere: its title, a question, an answer),
        titles first, then the latest. Each with a snippet around the words in the text that matched best."""
        words = [w for w in re.findall(r"[^\s\"“”]+|\"[^\"]+\"|“[^”]+”", q.strip()) if w]
        words = [w.strip("\"“”") for w in words if w.strip("\"“”")][:8]
        if not words:
            return []
        esc = lambda w: "%" + w.replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_") + "%"   # noqa: E731
        conds, args = [], []
        for w in words:
            conds.append("(c.title LIKE ? ESCAPE '\\' OR EXISTS (SELECT 1 FROM messages m WHERE m.conversation_id=c.id "
                         "AND m.content LIKE ? ESCAPE '\\'))")
            args += [esc(w), esc(w)]
        rows = self.db.execute(
            "SELECT c.id, c.title, c.created, c.pinned, c.archived, c.deleted, c.controls, c.context, "
            "(SELECT MAX(created) FROM messages m WHERE m.conversation_id=c.id) AS last FROM conversations c WHERE "
            + " AND ".join(conds) + " ORDER BY COALESCE(last, c.created) DESC LIMIT ?", (*args, limit * 2)).fetchall()
        out = []
        for r in rows:
            d = dict(r)
            d["controls"] = json.loads(d["controls"]) if d["controls"] else None
            d["context"] = json.loads(d["context"]) if d["context"] else []
            low = [w.lower() for w in words]
            d["in_title"] = all(w in d["title"].lower() for w in low)
            best, score = "", 0
            for (text,) in self.db.execute("SELECT content FROM messages WHERE conversation_id=? ORDER BY created DESC", (d["id"],)):
                t = " ".join(text.split()); tl = t.lower()
                n = sum(w in tl for w in low)
                if n > score:
                    best, score = t, n
                    if n == len(low):
                        break
            if best:
                tl = best.lower()
                i = min((tl.find(w) for w in low if w in tl), default=0)
                d["snippet"] = ("…" if i > 50 else "") + best[max(0, i - 50): i + 130] + ("…" if i + 130 < len(best) else "")
            else:
                d["snippet"] = ""
            out.append(d)
        out.sort(key=lambda d: not d["in_title"])   # stable: titles first, each part latest first
        return out[:limit]

    # ---------- prompts (skill.md-style instructions attached as context) ----------

    def prompts(self) -> list[dict]:
        rows = self.db.execute("SELECT * FROM prompts WHERE deleted=0 ORDER BY created").fetchall()
        return [{"id": r["id"], **json.loads(r["data"]), "updated": r["updated"]} for r in rows]

    def prompt(self, pid: str) -> dict | None:
        return next((p for p in self.prompts() if p["id"] == pid), None)

    def save_prompt(self, pid: str | None, new_id: str | None = None, **data) -> dict:
        """Saves a skill (once called a prompt); new_id gives a new one a fixed id (the built-in skills)."""
        if pid and self.prompt(pid):
            self.append("prompt.updated", {"id": pid, **data})
        else:
            pid = new_id or str(uuid.uuid4())
            self.append("prompt.created", {"id": pid, **data})
        return self.prompt(pid)

    def delete_prompt(self, pid: str) -> None:
        self.append("prompt.deleted", {"id": pid})

    # ---------- projects: folders of conversations that share instructions, files and memory ----------

    def projects(self) -> list[dict]:
        rows = self.db.execute("SELECT * FROM projects WHERE deleted=0 ORDER BY created").fetchall()
        return [{"id": r["id"], **json.loads(r["data"]), "created": r["created"], "updated": r["updated"]} for r in rows]

    def project(self, pid: str) -> dict | None:
        r = self.db.execute("SELECT * FROM projects WHERE id=? AND deleted=0", (pid,)).fetchone()
        return {"id": r["id"], **json.loads(r["data"]), "created": r["created"], "updated": r["updated"]} if r else None

    def save_project(self, pid: str | None, **data) -> dict:
        if pid and self.project(pid):
            self.append("project.updated", {"id": pid, **data})
        else:
            pid = str(uuid.uuid4())
            self.append("project.created", {"id": pid, "name": "", "description": "", "instructions": "", "files": [], **data})
        return self.project(pid)

    def delete_project(self, pid: str) -> None:
        self.append("project.deleted", {"id": pid})

    def memories_of_conversation(self, cid: str) -> list[dict]:
        """A conversation's memory: entries kept for it, or that came from it (wherever they were kept)."""
        rows = self.db.execute("SELECT workspace_id FROM memories WHERE deleted=0 AND (workspace_id=? OR origin LIKE ?)",
                               (cid, f'%"conversation_id": "{cid}"%')).fetchall()
        out, seen = [], set()
        for (w,) in rows:
            for m in self.memories(w, include_archived=False):
                if m["id"] not in seen and (w == cid or (m.get("origin") or {}).get("conversation_id") == cid):
                    seen.add(m["id"])
                    out.append(m)
        return out

    def conversation(self, cid: str) -> dict | None:
        r = self.db.execute("SELECT * FROM conversations WHERE id=?", (cid,)).fetchone()
        if not r:
            return None
        d = dict(r)
        d["controls"] = json.loads(d["controls"]) if d.get("controls") else None
        d["context"] = json.loads(d["context"]) if d.get("context") else self.default_context(d.get("workspace_id"))
        d["summary"] = json.loads(d["summary"]) if d.get("summary") else None
        d.pop("compass", None); d.pop("compass_ts", None)   # the Compass of 0.24–0.33 (now a skill): kept in the records, unused
        d["topics"] = self._topics(d.pop("topics", None), d.pop("project", None))
        return d

    @staticmethod
    def _topics(raw, project) -> list[str]:
        """A conversation's topics: the list, or (saved before 0.34) its one project."""
        if raw:
            try:
                return [t for t in json.loads(raw) if t]
            except ValueError:
                pass
        return [project] if project else []

    # ---------- voices ----------

    def voices(self) -> list[dict]:
        rows = self.db.execute("SELECT * FROM voices WHERE deleted=0 ORDER BY created").fetchall()
        return [{"id": r["id"], **json.loads(r["data"]), "created": r["created"], "updated": r["updated"]} for r in rows]

    def voice(self, vid: str) -> dict | None:
        return next((v for v in self.voices() if v["id"] == vid or v.get("slug") == vid), None)

    def create_voice(self, **data) -> dict:
        vid = str(uuid.uuid4())
        self.append("voice.created", {"id": vid, **data})
        return self.voice(vid)

    def update_voice(self, vid: str, **fields) -> None:
        self.append("voice.updated", {"id": vid, **fields})

    def delete_voice(self, vid: str) -> None:
        self.append("voice.deleted", {"id": vid})

    # ---------- memory ----------

    def memories(self, wid: str, include_archived: bool = True) -> list[dict]:
        q = "SELECT * FROM memories WHERE workspace_id=? AND deleted=0"
        if not include_archived:
            q += " AND state!='archived'"
        rows = self.db.execute(q + " ORDER BY pinned DESC, updated DESC", (wid,)).fetchall()
        out = []
        for r in rows:
            d = dict(r)
            d["origin"], d["evidence"] = json.loads(d["origin"]), json.loads(d["evidence"])
            d["pinned"], d["flagged"] = bool(d["pinned"]), bool(d["flagged"])
            out.append(d)
        return out

    def memory(self, mid: str) -> dict | None:
        r = self.db.execute("SELECT workspace_id FROM memories WHERE id=? AND deleted=0", (mid,)).fetchone()
        return next((m for m in self.memories(r[0]) if m["id"] == mid), None) if r else None

    def add_memory(self, wid: str, provenance: str, text: str, kind: str = "conversation", state: str = "proposed",
                   evidence: list | None = None, origin: dict | None = None, pinned: bool = False) -> dict:
        mid = str(uuid.uuid4())
        self.append("memory.created", {"id": mid, "workspace_id": wid, "kind": kind, "provenance": provenance,
                                       "text": text, "state": state, "evidence": evidence or [],
                                       "origin": origin or {"manual": True}, "pinned": pinned})
        return self.memory(mid)

    def update_memory(self, mid: str, **fields) -> None:
        self.append("memory.updated", {"id": mid, **fields})

    def delete_memory(self, mid: str) -> None:
        self.append("memory.deleted", {"id": mid})

    def comments(self, cid: str) -> list[dict]:
        rows = self.db.execute("SELECT * FROM comments WHERE conversation_id=? AND deleted=0 ORDER BY created", (cid,)).fetchall()
        return [{"id": r["id"], "conversation_id": r["conversation_id"], "created": r["created"], **json.loads(r["data"])} for r in rows]

    def comment(self, cid: str) -> dict | None:
        r = self.db.execute("SELECT * FROM comments WHERE id=? AND deleted=0", (cid,)).fetchone()
        return {"id": r["id"], "conversation_id": r["conversation_id"], "created": r["created"], **json.loads(r["data"])} if r else None

    def messages(self, cid: str) -> list[dict]:
        rows = self.db.execute("SELECT * FROM messages WHERE conversation_id=? ORDER BY created", (cid,)).fetchall()
        out = []
        for r in rows:
            d = dict(r)
            d["run"] = json.loads(d["run"]) if d["run"] else None
            out.append(d)
        return out

    # ---------- convenience writers ----------

    def create_workspace(self, title: str, rule: dict, manifest: dict, defaults: dict | None = None) -> dict:
        wid = str(uuid.uuid4())
        self.append("workspace.created", {"id": wid, "title": title, "rule": rule, "manifest": manifest,
                                          "defaults": defaults or {}})
        return self.workspace(wid)

    def update_workspace(self, wid: str, **fields) -> dict:
        self.append("workspace.updated", {"id": wid, **fields})
        return self.workspace(wid)

    def delete_workspace(self, wid: str) -> None:
        self.append("workspace.deleted", {"id": wid})

    def create_conversation(self, wid: str, title: str) -> dict:
        cid = str(uuid.uuid4())
        self.append("conversation.created", {"id": cid, "workspace_id": wid, "title": title})
        return self.conversation(cid)

    def update_conversation(self, cid: str, **fields) -> None:
        self.append("conversation.updated", {"id": cid, **fields})

    def purge_conversation(self, cid: str) -> None:
        self.append("conversation.purged", {"id": cid})

    def trash_expired(self, days: int = 30) -> list[str]:
        cutoff = time.time() - days * 86400
        return [r[0] for r in self.db.execute("SELECT id FROM conversations WHERE deleted>0 AND deleted<?", (cutoff,))]

    def remove_message(self, mid: str) -> None:
        self.append("message.removed", {"id": mid})

    def add_message(self, cid: str, role: str, content: str, run: dict | None = None) -> dict:
        mid = str(uuid.uuid4())
        self.append("message.added", {"id": mid, "conversation_id": cid, "role": role, "content": content,
                                      "run": run})
        return {"id": mid}
