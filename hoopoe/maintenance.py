"""Update All, snapshot export/import, run history. Runs the index's commands (indexer); one job at a time.

Stages of an update (specification section 11):
  1. sync     ingest record files that arrived from the other Mac
  2. ocr      the index's OCR (only where OCR is on)
  3. index    the index update, then a new version and Hoopoe's copy
  4. refresh  re-resolve every context's tags; flag memory whose sources left
  5. health   Zotero, Ollama, Hoopoe's copy, failed-extraction count, local database
"""
from __future__ import annotations

import json
import os
import re
import signal
import subprocess
import sys
import threading
import time
import urllib.request
import uuid
from collections import deque
from pathlib import Path

from . import paths
from .words import count

STAGES = [("sync", "Sync records"), ("epubs", "Fix EPUBs that open blank"), ("ocr", "Read the text of scanned PDFs (OCR)"), ("index", "Read new and changed items"),
          ("notes", "Read your notebooks"), ("compact", "Compact the Corpus"), ("tags", "Tag items with no attachment"), ("misread", "Tag items with poor text"), ("read", "Tag what your notebooks cite"),
          ("refresh", "Refresh scopes"), ("health", "Health checks")]

_PROGRESS = re.compile(r"\[\s*(\d+)%\]\s+(\d+)/(\d+)")
_EXTRACT = re.compile(r"Extraction complete:\s+(\d+) items to index,\s+(\d+) already up to date")
_SKIPPED = re.compile(r"(\d+) item\(s\) skipped")
_NOTEXT = re.compile(r"(\d+) item\(s\) (?:have no text-bearing|had attachments that produced no text)")
_DELETED = re.compile(r"Deleted (\d+) items")
_SCAN = re.compile(r"Processing (\d+)/(\d+)")
_BATCH = 25   # zotero-mcp's batch of items (semantic_search.py, batch_size)


def _alive(pid: int, running: bool = False) -> bool:
    """The process exists (running: and hasn't ended, a zombie waiting to be reaped counting as ended)."""
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    if running:
        try:
            st = subprocess.run(["ps", "-p", str(pid), "-o", "stat="], capture_output=True, text=True, timeout=5).stdout
            return bool(st.strip()) and not st.strip().startswith("Z")
        except (OSError, subprocess.TimeoutExpired):
            return True
    return True


def _took(s: float) -> str:
    s = int(s)
    return f"{s // 3600} h {s % 3600 // 60} min" if s >= 3600 else f"{s // 60} min {s % 60} s" if s >= 60 else f"{s} s"


# What a running task is called while it runs (the status bar, its progress notices): "Updating snapshot".
TITLES = {"update": "Update", "compact": "Compact", "export": "Export a snapshot", "import": "Import a snapshot"}
DOING = {"update": "Updating the Corpus", "compact": "Compacting the Corpus", "export": "Exporting a snapshot", "import": "Importing a snapshot"}


class Maintenance:
    def __init__(self, settings, store, library, log):
        self.settings, self.store, self.library, self.log = settings, store, library, log
        self.dir = Path(settings["data_dir"]) / "maintenance"
        (self.dir / "logs").mkdir(parents=True, exist_ok=True)
        self.history_path = self.dir / "history.jsonl"
        self.job: dict | None = None
        self.proc: subprocess.Popen | None = None
        self.adopted: int | None = None   # the index tool's process, run by an earlier Hoopoe, now followed (0.43.5)
        self.lock = threading.Lock()
        self.cancelled = False
        self.pausing = False               # the stop under way is a Pause, not a Cancel
        self.unfinished_path = self.dir / "unfinished.json"
        self._noted = 0.0
        rec = self.unfinished()
        if rec and rec.get("state") == "running":   # it was running when Hoopoe (or the Mac) stopped
            self._note_unfinished(state="interrupted")
        self._awake: subprocess.Popen | None = None   # caffeinate -i -w <task>: no idle sleep while it runs
        self.stamping = False       # giving an unversioned index its version (see state)
        self._samples: deque = deque()  # (time, %) of the current phase, for the time left
        self.stamp_tried = False

    # ---------- info ----------

    def indexer(self) -> list[str]:
        """The index's commands, run in this Python (see indexer; until 0.22, the bash tool corpus-query)."""
        return [sys.executable, "-m", "hoopoe.indexer"]

    def snapshot_info(self) -> dict:
        try:
            p = subprocess.run([*self.indexer(), "snapshot", "info", "--json"], capture_output=True, text=True, timeout=60)
        except FileNotFoundError:
            return {"error": "Hoopoe's indexer isn't installed. Run Hoopoe's install.sh again."}
        except subprocess.TimeoutExpired:
            return {"error": "Reading the Corpus's version took too long. Try again in a moment."}
        try:
            return json.loads(p.stdout.strip().splitlines()[-1])
        except (json.JSONDecodeError, IndexError):
            out = (p.stdout + p.stderr).strip()
            if "snapshot" not in out.lower() or "usage" in out.lower():
                return {"error": "Hoopoe's indexer is out of date. Run Hoopoe's install.sh again to update it."}
            return {"error": "Couldn't read the Corpus's version: " + (out.splitlines()[-1] if out else "no output")[:300]}

    def inspect(self, file: str) -> dict:
        p = subprocess.run([*self.indexer(), "snapshot", "inspect", file, "--json"], capture_output=True, text=True,
                           timeout=300)
        try:
            return json.loads(p.stdout)
        except json.JSONDecodeError:
            return {"error": (p.stdout or p.stderr).strip()[:300] or "Not a snapshot file."}

    def history(self, n: int = 20) -> list[dict]:
        if not self.history_path.exists():
            return []
        lines = self.history_path.read_text(encoding="utf-8").splitlines()[-n:]
        out = []
        for line in reversed(lines):
            try:
                r = json.loads(line)
            except json.JSONDecodeError:
                continue
            # A task's name is its kind's, whatever the version that ran it called it ("Update index" before 0.44)
            r["title"] = "Continue the update" if r.get("title", "").startswith("Continue") else TITLES.get(r.get("kind"), r.get("title", ""))
            out.append(r)
        return out

    def state(self) -> dict:
        job = self.job
        if job:
            job = {k: v for k, v in job.items() if k != "lines"} | {"tail": list(job["lines"])[-60:],
                                                                    "progress": self._live(job["progress"])}
        info = self.snapshot_info()
        # An index that works but has no version (it was built before versions, or its last update was interrupted):
        # give it one now, and Hoopoe its own copy to search, instead of waiting for the next update.
        if (not info.get("error") and not (info.get("index") or {}).get("id") and not info.get("busy")
                and not self.stamp_tried and not (self.job and not self.job.get("finished"))
                and (Path.home() / ".config/zotero-mcp/chroma_db").is_dir()):
            self.stamp_tried = self.stamping = True
            threading.Thread(target=self._stamp, daemon=True).start()
        info["stamping"] = self.stamping
        info["size"] = self._index_size((info.get("read_copy") or {}).get("id"))
        info["last_import"], info["last_export"] = self._last_ok("import"), self._last_ok("export")
        history = self.history()
        live = self.job and not self.job.get("finished")
        return {"job": job, "history": history, "snapshot": info, "files": self.snapshot_files(history),
                "unfinished": None if live else self.unfinished()}

    def _index_size(self, version: str | None) -> int | None:
        """The size on disk of Hoopoe's copy of the index (what Export writes, about), worked out once per version."""
        if not version:
            return None
        if getattr(self, "_size_for", None) != version:
            total = 0
            for root, _, files in os.walk(paths.read_root() / "current", followlinks=True):
                for f in files:
                    try:
                        total += os.stat(os.path.join(root, f)).st_blocks * 512
                    except OSError:
                        pass
            self._size_for, self._size = version, total
        return self._size

    def _last_ok(self, kind: str) -> float | None:
        """When the last import (or export) that worked finished, from the whole history."""
        try:
            lines = self.history_path.read_text(encoding="utf-8").splitlines()
        except OSError:
            return None
        for line in reversed(lines):
            try:
                h = json.loads(line)
            except ValueError:
                continue
            if h.get("kind") == kind and h.get("result") in ("ok", "warnings"):
                return h.get("finished")
        return None

    def _stamp(self) -> None:
        try:
            for step in (["snapshot", "stamp"], ["snapshot", "publish"]):
                p = subprocess.run([*self.indexer(), *step], capture_output=True, text=True, timeout=900)
                out = (p.stdout + p.stderr).strip()
                self.log("maintenance.stamp", out.splitlines()[-1] if out else " ".join(step),
                         "info" if p.returncode == 0 else "warn")
                if p.returncode != 0:
                    break
        except Exception as e:
            self.log("maintenance.stamp", f"Couldn't give the Corpus a version: {e}", "warn")
        finally:
            self.stamping = False

    def snapshot_files(self, history: list[dict]) -> dict:
        """The snapshot files in the folder Export… writes to, newest first, and what the last attempt did."""
        folder = self.settings.get("snapshot_dir") or ""
        files = []
        if folder and Path(folder).is_dir():
            for f in Path(folder).iterdir():
                if f.name.endswith((".hoopoesnap", ".hoopoesnap.partial")):
                    st = f.stat()
                    files.append({"path": str(f), "name": f.name, "bytes": st.st_size, "modified": st.st_mtime,
                                  "partial": f.name.endswith(".partial")})
        files.sort(key=lambda x: -x["modified"])
        last = next((h for h in history if h.get("kind") == "export"), None)
        attempt = None
        if last:
            st = next((s for s in last.get("stages", []) if s.get("id") == "export"), {})
            attempt = {"result": last.get("result"), "finished": last.get("finished"), "id": last.get("id"),
                       "file": (st.get("counts") or {}).get("file"), "detail": st.get("message") or ""}
        return {"folder": folder, "exists": bool(folder) and Path(folder).is_dir(), "files": files[:10], "last": attempt}

    def log_text(self, run_id: str) -> str:
        p = self.dir / "logs" / f"{run_id}.log"
        return p.read_text(encoding="utf-8", errors="replace") if p.exists() else ""

    # ---------- jobs ----------

    def _start(self, kind: str, title: str, stages: list[tuple[str, str]], target, job_id: str | None = None) -> dict:
        with self.lock:
            if self.job and not self.job.get("finished"):
                raise RuntimeError("Another maintenance task is running.")
            self.cancelled = False
            self.pausing = False
            self.job = {"id": job_id or (time.strftime("%Y%m%d-%H%M%S") + "-" + uuid.uuid4().hex[:4]), "kind": kind,
                        "title": title, "started": time.time(), "finished": None, "result": None,
                        "stages": [{"id": s, "name": n, "status": "pending", "counts": {}, "message": ""}
                                   for s, n in stages],
                        "lines": deque(maxlen=400), "progress": {"pct": None, "eta": None, "text": "Starting…"}}
            self._samples.clear()
        (self.dir / "logs").mkdir(parents=True, exist_ok=True)
        threading.Thread(target=self._wrap, args=(target,), daemon=True).start()
        self.log("maintenance.start", f"{title} started", kind=kind, id=self.job["id"])
        return {"id": self.job["id"]}

    def _wrap(self, target):
        job = self.job
        try:
            target()
            if not self.cancelled:
                self._progress(100.0)
            failed = any(s["status"] == "failed" for s in job["stages"])
            warned = any(s["status"] == "warning" for s in job["stages"])
            job["result"] = ("paused" if self.cancelled and self.pausing else "cancelled" if self.cancelled
                             else "failed" if failed else "warnings" if warned else "ok")
        except Exception as e:
            job["result"] = "failed"
            self._line(f"ERROR: {type(e).__name__}: {e}")
            self.log("maintenance.error", f"{job['title']} failed: {type(e).__name__}: {e}", "error", error=f"{type(e).__name__}: {e}")
        job["finished"] = time.time()
        if job["kind"] == "update":
            if job["result"] in ("ok", "warnings"):
                self._forget_unfinished()
            elif job["result"] == "cancelled":
                self._forget_unfinished(start_over=True)
            else:   # paused, or failed: kept for Continue
                self._note_unfinished(state=job["result"], at=job["finished"], text=job["progress"].get("text"),
                                      pct=job["progress"].get("pct"))
        for s in job["stages"]:
            if s["status"] in ("pending", "running"):
                s["status"] = ("paused" if job["result"] == "paused" else "cancelled") if self.cancelled \
                    else ("skipped" if s["status"] == "pending" else "failed")
        rec = {k: v for k, v in job.items() if k != "lines"}
        with open(self.history_path, "a", encoding="utf-8") as f:
            f.write(json.dumps(rec, ensure_ascii=False) + "\n")
        log_file = self.dir / "logs" / f"{job['id']}.log"
        if not log_file.exists():   # (every line is written as it comes; this only if none could be)
            with open(log_file, "w", encoding="utf-8") as f:
                f.write("\n".join(job["lines"]))
        (self.dir / "logs" / f"{job['id']}.raw").unlink(missing_ok=True)   # the tool's own output: its log says it all
        self._prune()
        took = round(job["finished"] - job["started"])
        self.log("maintenance.end", f"{job['title']} " + {"ok": "finished", "warnings": "finished, with warnings"}.get(job["result"], job["result"]) + f" ({_took(took)})",
                 {"ok": "info", "warnings": "warn", "cancelled": "warn", "paused": "info"}.get(job["result"], "error"),
                 id=job["id"], result=job["result"])

    KEEP = 60   # past tasks kept: their record and their log (0.45: until then all of them, for ever)

    def _prune(self) -> None:
        """Only the last KEEP tasks' records and logs are kept; a task's raw output goes as it ends (above)."""
        try:
            lines = self.history_path.read_text(encoding="utf-8").splitlines()
            if len(lines) > self.KEEP:
                self.history_path.write_text("\n".join(lines[-self.KEEP:]) + "\n", encoding="utf-8")
            keep = set()
            for ln in lines[-self.KEEP:]:
                try:
                    keep.add(json.loads(ln)["id"])
                except (ValueError, KeyError):
                    pass
            running = self.job["id"] if self.job and not self.job.get("finished") else None
            for f in (self.dir / "logs").iterdir():
                if f.suffix in (".log", ".raw") and f.stem not in keep and f.stem != running:
                    f.unlink(missing_ok=True)
        except OSError:
            pass

    def _stage(self, sid: str) -> dict:
        return next(s for s in self.job["stages"] if s["id"] == sid)

    def _set(self, sid: str, status: str, message: str = "", **counts):
        s = self._stage(sid)
        if status != s["status"] and status in ("done", "failed", "warning"):
            self.log("maintenance.stage", f"{self.job['title']} · {s['name']}: {status}" + (f" — {message}" if message else ""),
                     {"done": "info", "warning": "warn"}.get(status, "error"), stage=sid)
        if status != s["status"] and self.job:   # each step's start and end, in the log (0.42.8)
            if status == "running" and "started" not in s:
                self._line(f"▸ {s['name']}")
        s["status"] = status
        if message:
            s["message"] = message
        s["counts"].update({k: v for k, v in counts.items() if v is not None})
        if status == "running" and "started" not in s:
            s["started"] = time.time()
        if status in ("done", "failed", "skipped", "warning"):
            s["ended"] = time.time()
            said = self._said(sid, status, s.get("message", ""), s["counts"])
            # A list of sentences; one starting "!" needs your attention (shown in amber).
            said = [x for x in (said if isinstance(said, list) else [said]) if x]
            s["said"] = [("!" + x if status in ("failed", "warning") and not x.startswith("!") else x) for x in said]
            if status != "skipped":
                took = f" in {_took(s['ended'] - s['started'])}" if s.get("started") else ""
                mark = {"done": "✓", "warning": "!", "failed": "✗"}[status]
                self._line(f"{mark} {s['name']}{took}" + (": " + " ".join(x.lstrip("!") for x in s["said"]) if s["said"] else
                                                          f": {s['message']}" if s.get("message") and status != "done" else ""))

    @staticmethod
    def _said(sid: str, status: str, message: str, c: dict):
        """What a finished step did, as one plain sentence for the update's account; None when it had nothing to do
        (0.38.2: the card listed every step, with each count twice)."""
        if status in ("failed", "warning"):
            return message or "didn't finish"
        if status != "done":
            return None
        n = lambda k: c.get(k) or 0
        if sid == "sync":
            return f"{count(n('new'), 'new record')} from the other Mac." if n("new") else None
        if sid == "epubs":
            return message if n("fixed") else None
        if sid == "ocr":
            out = []
            if n("done"):
                out.append(f"{count(n('done'), 'scanned PDF')} made searchable.")
            if n("redone"):
                out.append(f"{count(n('redone'), 'garbled PDF')} read again with Apple's OCR; {n('better')} came out better.")
            if n("redone") and n("redo_failed"):
                out.append(f"!{count(n('redo_failed'), 'garbled PDF')} couldn't be read by Apple's OCR: the log says why.")
            return out or None
        if sid == "index":
            out = []
            if n("to_index"):
                out.append(f"{count(n('to_index'), 'new or changed item')} in your library indexed")
            if n("deleted"):
                out.append(f"{count(n('deleted'), 'item')} removed")
            q = []
            if c.get("quality") is not None:   # the text's quality over the whole index (0.42.6)
                q.append(f"Text quality: {c['quality']}% of words read (the median of {count(n('quality_items'), 'item')} with text).")
                if n("below"):
                    q.append(f"!{count(n('below'), 'item')} below {n('threshold')}% of words read (Settings → Corpus → Reading).")
            if n("metadata_only"):
                return [("; ".join(out) + ".") if out else None, *q,
                        f"!{count(n('metadata_only'), 'item')} gave no text (scans, or files without a text layer): "
                        "found by title and details only."]
            return [("; ".join(out) + ".") if out else None, *q]
        if sid == "notes":
            out = [f"{count(n('changed'), 'changed note')} indexed"] if n("changed") else []
            if n("removed"):
                out.append(f"{count(n('removed'), 'note')} removed")
            return ("; ".join(out) + ".") if out else None
        if sid == "compact":
            return f"{message}." if n("saved") or n("left_out") else None
        if sid in ("tags", "misread", "read"):
            return f"Zotero: {message}." if n("added") or n("removed") else None
        if sid == "refresh":
            return f"Scopes: {message}." if n("added") or n("removed") or n("flagged") else None
        return None   # health: said only when something is wrong

    # How long each step of an update usually takes (s), before there's history to go by.
    TYPICAL = {"sync": 2, "epubs": 5, "ocr": 20, "index": 900, "notes": 120, "compact": 10, "tags": 20, "misread": 20, "read": 20, "refresh": 30, "health": 5}

    def _typical(self) -> tuple[dict, int]:
        """Each step's usual time: the median over the last updates that finished, from when each step started and
        ended (recorded since 0.38.2). (times, how many updates they come from)."""
        runs = [r for r in self.history(40) if r.get("kind") == "update" and r.get("result") in ("ok", "warnings")][:7]
        got: dict[str, list[float]] = {}
        n = 0
        for r in runs:
            ds = {s["id"]: s["ended"] - s["started"] for s in r.get("stages", []) if s.get("started") and s.get("ended")}
            if ds:
                n += 1
                for k, v in ds.items():
                    got.setdefault(k, []).append(max(0.0, v))
        out = {}
        for k, d in self.TYPICAL.items():
            v = sorted(got.get(k, []))
            out[k] = max(1.0, v[len(v) // 2]) if v else d
        return out, n

    def _overall(self, job: dict) -> tuple[float, int | None, bool]:
        """An update's progress as one bar over all its steps, each weighted by its usual time (0.38.7: the bar was the
        current step's own %, so it read 0% with three steps done). Within the running step: how far it says it is
        (items read, notes indexed), or else the time it has taken against its usual time, held under 90%.
        (%, seconds left or None, late)."""
        typ = job.get("typical") or self.TYPICAL
        total = sum(typ.get(s["id"], 1) for s in job["stages"]) or 1
        now, done, left, late = time.time(), 0.0, 0.0, False
        for s in job["stages"]:
            t = typ.get(s["id"], 1)
            if s["status"] in ("done", "warning", "failed", "skipped"):
                done += t
            elif s["status"] == "running":
                took = now - s.get("started", now)
                f = min(0.9, took / t)
                sub = job.get("sub") or {}
                if sub.get("stage") == s["id"] and sub.get("f") is not None:
                    f = max(f, min(0.99, sub["f"]))
                done += t * f
                left += max(0.0, t - took)
                late = took > t * 1.5
            else:
                left += t
        eta = round(left) if job.get("history_n", 0) >= 2 and not late and left > 0 else None
        return round(min(99.9, done / total * 100), 1), eta, late

    def _live(self, p: dict) -> dict:
        """The progress as shown. An update: one bar over all its steps (_overall). Anything else: the time left counts
        down from when it was worked out, and once it has run out with no news it is dropped ("4 s left" stood for
        minutes while the last book was read, 0.38.1)."""
        job = self.job
        if job and job.get("kind") == "update" and p is job.get("progress") and not job.get("finished"):
            pct, eta, late = self._overall(job)
            return {**p, "pct": pct, "eta": eta, "late": late}
        eta, at = p.get("eta"), p.get("eta_at")
        if eta is None or at is None:
            return {**p, "eta": None}
        left = eta - (time.time() - at)
        return {**p, "eta": round(left) if left > 0 else None, "late": left <= 0}

    def _sub(self, sid: str, f: float | None):
        """How far the running step says it is (0–1), for the update's bar."""
        if self.job:
            self.job["sub"] = {"stage": sid, "f": f}

    def _progress(self, pct=None, text=None, units: int | None = None):
        """units: how many things the % counts. Few (under 50) say nothing about time: one of 23 items can be a whole
        book, and an estimate from the others' pace was minutes off. Then there is no time left shown."""
        p = self.job["progress"]
        if pct is not None:
            pct = max(0.0, min(100.0, round(pct, 1)))
            # Time left, from the pace over the last ten minutes of this phase (a phase starts over at a lower %).
            samples = self._samples
            now = time.time()
            if p.get("pct") is not None and pct < p["pct"]:
                samples.clear()
            samples.append((now, pct))
            while len(samples) > 2 and now - samples[0][0] > 600:
                samples.popleft()
            t0, p0 = samples[0]
            p["eta"] = (round((100 - pct) * (now - t0) / (pct - p0))
                        if pct > p0 and now - t0 >= 30 and pct < 100 and (units is None or units >= 50) else None)
            p["eta_at"] = now
            p["pct"] = pct
        if text:
            p["text"] = text
        # Where a running update has got to, kept on disk every half minute: what an interrupted one shows.
        if self.job.get("kind") == "update" and time.time() - self._noted > 30:
            self._noted = time.time()
            self._note_unfinished(pct=self._live(p).get("pct"), text=p.get("text"), at=self._noted)

    def _watch_size(self, find, total: int, verb: str, stop: threading.Event):
        """Progress from how many bytes have been written so far."""
        while not stop.wait(0.5):
            try:
                done = find()
            except OSError:
                continue
            if done and total:
                self._progress(min(99.0, done / total * 100),
                               f"{verb}: {done / 1e9:.2f} of {total / 1e9:.2f} GB")

    def own_pids(self) -> set[int]:
        """The running job's process and everything it started (zotero-mcp, ocrmypdf…): Hoopoe's own, not another's."""
        proc = self.proc
        root = proc.pid if proc and proc.poll() is None else self.adopted if self.adopted and _alive(self.adopted) else None
        if not root:
            return set()
        out = subprocess.run(["ps", "-A", "-o", "pid=,ppid="], capture_output=True, text=True).stdout
        children: dict[int, list[int]] = {}
        for line in out.splitlines():
            parts = line.split()
            if len(parts) == 2 and parts[0].isdigit() and parts[1].isdigit():
                children.setdefault(int(parts[1]), []).append(int(parts[0]))
        seen, todo = set(), [root]
        while todo:
            pid = todo.pop()
            if pid not in seen:
                seen.add(pid)
                todo.extend(children.get(pid, []))
        return seen

    def summary(self) -> dict | None:
        """The running (or last) job in brief, for the app's status bar and its notifications; or a stopped update."""
        job = self.job
        rec = None if job and not job.get("finished") else self.unfinished()
        if rec:
            return {"id": "stopped", "kind": "update", "title": "Update", "doing": "Update",
                    "stopped": rec.get("state"), "finished": None, "result": None, "started": rec.get("started"),
                    "pct": rec.get("pct"), "eta": None, "text": rec.get("text") or "", "stages": []}
        if not job:
            return None
        p = self._live(job["progress"])
        return {"id": job["id"], "kind": job["kind"], "title": job["title"], "doing": DOING.get(job["kind"], job["title"]),
                "finished": job.get("finished"),
                "result": job.get("result"), "started": job["started"], "pct": p.get("pct"), "eta": p.get("eta"),
                "text": p.get("text", ""),
                "stages": [{"name": st["name"], "status": st["status"], "message": st.get("message", "")} for st in job["stages"]]}

    def tag_notext(self, stage: bool = False) -> dict:
        """Put the no-attachment tag (hoopoe_noattachment unless renamed) on exactly the items with no content file in
        Zotero (no document, audio or video; snapshots and links don't count), through Zotero's Debug Bridge; its
        earlier names (hoopoe_notext) come off. Off unless Settings → Corpus says so. With stage, the "tags" step."""
        from . import zotero_tags
        def say(status, msg, **counts):
            if stage:
                self._set("tags", status, msg, **counts)
            return {"status": status, "message": msg, **counts}
        if not self.settings.get("zotero_tags"):
            return say("skipped", "off (Settings → Corpus)")
        tok, _ = zotero_tags.token(self.settings)
        if not tok:
            return say("warning", "No Debug Bridge token: add it in Settings → Corpus.")
        if stage:
            self._set("tags", "running")
        try:
            keys = [k for k, kind in zotero_tags.content_kinds(tok).items() if kind == "none"]
            tag = self.settings.get("notext_tag") or zotero_tags.TAG
            if tag in zotero_tags.OLD_TAGS.split(","):   # the old default: the new one (0.44.37)
                tag = zotero_tags.TAG
                self.settings.save(notext_tag=tag)
            olds = ",".join(x for x in [self.settings.get("notext_tag_prev") or "", zotero_tags.OLD_TAGS] if x)
            r = zotero_tags.sync_notext(keys, tok, tag, olds)
        except (zotero_tags.BridgeError, OSError, subprocess.SubprocessError) as e:
            self.log("zotero.tags", f"Couldn't tag items in your library: {e}", "warn")
            return say("warning", str(e))
        if self.settings.get("notext_tag_prev"):
            self.settings.save(notext_tag_prev=None)   # moved to the new name
        msg = f"{count(r['tagged'], 'item')} tagged {tag}: {r['added']} added, {r['removed']} removed" + \
              (f", {r['renamed']} moved from the old name" if r.get("renamed") else "")
        self.log("zotero.tags", msg, "info", **r)
        return say("done", msg, **r)

    def tag_misread(self, stage: bool = False) -> dict:
        """Put the misread tag (hoopoe_misread unless renamed) on exactly the items whose indexed text scores below
        the lowest text quality (Settings → Corpus): copies worth replacing. Kept in step like the no-attachment tag: it comes off
        once a new copy reads well. Off unless Settings → Corpus says so. With stage, the update's "misread" step."""
        from . import zotero_tags
        def say(status, msg, **counts):
            if stage:
                self._set("misread", status, msg, **counts)
            return {"status": status, "message": msg, **counts}
        if not self.settings.get("misread_tagging"):
            return say("skipped", "off (Settings → Corpus)")
        tok, _ = zotero_tags.token(self.settings)
        if not tok:
            return say("warning", "No Debug Bridge token: add it in Settings → Corpus.")
        if stage:
            self._set("misread", "running")
        try:
            p = subprocess.run([*self.indexer(), "index", "misread-keys"], capture_output=True, text=True, timeout=600)
            if p.returncode != 0:
                return say("warning", "Couldn't list the items with poor text: " + (p.stderr or p.stdout).strip()[-200:])
            text = {k for k, kind in zotero_tags.content_kinds(tok).items() if kind == "text"}   # a document's text only
            keys = [k for k in p.stdout.split() if re.fullmatch(r"[A-Z0-9]{8}", k) and k in text]
            tag = self.settings.get("misread_tag") or "hoopoe_misread"
            r = zotero_tags.sync_notext(keys, tok, tag, self.settings.get("misread_tag_prev"))
        except subprocess.TimeoutExpired:
            self.log("zotero.tags", "Scoring the Corpus's text took over 10 minutes; stopped", "warn")
            return say("warning", "Scoring the text took over 10 minutes, so it stopped; nothing was tagged.")
        except (zotero_tags.BridgeError, OSError, subprocess.SubprocessError) as e:
            self.log("zotero.tags", f"Couldn't tag items in your library: {e}", "warn")
            return say("warning", str(e))
        if self.settings.get("misread_tag_prev"):
            self.settings.save(misread_tag_prev=None)
        msg = f"{count(r['tagged'], 'item')} tagged {tag}: {r['added']} added, {r['removed']} removed" + \
              (f", {r['renamed']} moved from the old name" if r.get("renamed") else "")
        self.log("zotero.tags", msg, "info", **r)
        return say("done", msg, **r)

    def tag_read(self, stage: bool = False) -> dict:
        """Tag as read ("read" unless renamed) every item your vaults link to with zotero://, through Zotero's Debug
        Bridge. Only added: a tag you put on or took off by hand stays as you left it, except that an item newly cited
        gets it again. The items Hoopoe tagged are listed in read-tagged.json, beside the data."""
        from . import indexconf, zotero_tags
        def say(status, msg, **counts):
            if stage:
                self._set("read", status, msg, **counts)
            return {"status": status, "message": msg, **counts}
        if self.settings.get("read_tagging") is False:
            return say("skipped", "off (Settings → Corpus)")
        tok, _ = zotero_tags.token(self.settings)
        if not tok:
            return say("warning", "No Debug Bridge token: add it in Settings → Corpus.")
        # Every vault, not only those the notes index reads (0.38.6: it read only the ticked one, which wasn't the main
        # vault, and tagged 74 items from one output note). Obsidian's own list; the ticked ones if it can't be read.
        from . import vault
        conf = indexconf.read(["VAULT_DIR", "NOTES_EXCLUDE"])
        folders = vault.all_folders() or [v for v in (conf.get("VAULT_DIR") or "").split("|") if v.strip()]
        if not folders:
            return say("skipped", "no notebooks found")
        skip = tuple({".obsidian", ".trash"} | {x.strip() for x in (conf.get("NOTES_EXCLUDE") or "").split(",") if x.strip()})
        if stage:
            self._set("read", "running")
        tag = self.settings.get("read_tag") or "read"
        path = Path(os.path.expanduser(self.settings["data_dir"])) / "read-tagged.json"
        try:
            done = set(json.loads(path.read_text()))
        except (OSError, ValueError):
            done = set()
        try:
            cited = zotero_tags.vault_citations([os.path.expanduser(f) for f in folders], skip)
            new = sorted(cited - done)   # only what wasn't tagged by an earlier update
            r = zotero_tags.add_tag(new, tok, tag) if new else {"added": [], "had": 0, "missing": 0}
        except (zotero_tags.BridgeError, OSError) as e:
            self.log("zotero.read", f"Couldn't tag what your notebooks cite: {e}", "warn")
            return say("warning", str(e))
        path.write_text(json.dumps(sorted(done | set(new))))
        msg = (f"Your notebooks ({count(len(folders), 'notebook')}) link to {count(len(cited), 'item')}; {count(len(r['added']), 'item')} newly tagged {tag}"
               + (f", {r['had']} had it already" if r["had"] else "") + (f", {r['missing']} not found" if r["missing"] else ""))
        self.log("zotero.read", msg, "info", cited=len(cited), added=len(r["added"]))
        return say("done", msg, cited=len(cited), added=len(r["added"]))

    def failed_count(self) -> int | None:
        """How many items the index has marked "text extraction failed" (skipped until they change), read from the
        index itself, so it's right whoever ran the last update. None if it couldn't be read."""
        try:
            p = subprocess.run([*self.indexer(), "index", "failed-count"], capture_output=True, text=True, timeout=180)
            return int(p.stdout.strip().splitlines()[-1]) if p.returncode == 0 and p.stdout.strip() else None
        except (OSError, subprocess.SubprocessError, ValueError):
            return None

    def job_only(self) -> dict | None:
        job = self.job
        return ({k: v for k, v in job.items() if k != "lines"} | {"tail": list(job["lines"])[-20:],
                                                                   "progress": self._live(job["progress"])}) if job else None

    def _line(self, text: str):
        """A line of the task's log: kept whole in its file as it comes (0.42.6; until then only the last 400 lines,
        written at the end, so a long update's early steps were gone), and the last 400 in memory for the live view."""
        line = time.strftime("%H:%M:%S ") + text
        self.job["lines"].append(line)
        try:
            with open(self.dir / "logs" / f"{self.job['id']}.log", "a", encoding="utf-8") as f:
                f.write(line + "\n")
        except OSError:
            pass

    def _run_cq(self, args: list[str], on_event, on_line=None, extra_env: dict | None = None,
                adopt: dict | None = None) -> int | None:
        """Runs the index tool and follows it. Its output goes to a file of its own (logs/<run>.raw), read from as it
        grows, not through a pipe to this server (0.43.5): if Hoopoe restarts (hoopoe update), the tool runs on,
        writing there, and the new server follows it again (adopt: {pid, raw}), reading the file from the start to
        rebuild the steps and the progress, then as it grows. Until then, a restart cut the tool off: it ran on unseen,
        holding the index's lock, shown only as "Also running on this Mac". Returns the exit code (None if followed)."""
        if adopt is None:
            raw = self.dir / "logs" / f"{self.job['id']}.raw"
            env = {**os.environ, "HOOPOE_EVENTS": "1", "HOOPOE_ASSUME_YES": "1", "PYTHONUNBUFFERED": "1", **(extra_env or {})}
            with open(raw, "w", encoding="utf-8") as out:
                self.proc = subprocess.Popen([*self.indexer(), *args], stdout=out, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL,
                                             env=env, start_new_session=True)
            pid = self.proc.pid
            if self.job["kind"] == "update":
                self._note_unfinished(pid=pid, raw=str(raw), job=self.job["id"])
            alive = lambda: self.proc is not None and self.proc.poll() is None
        else:
            raw, pid = Path(adopt["raw"]), int(adopt["pid"])
            self.adopted = pid
            alive = lambda: _alive(pid, running=True)
        self._keep_awake(pid)
        from .logshape import Shaper
        replaying = [adopt is not None]   # what an earlier server logged already: the steps rebuilt, no line again
        shaper = Shaper(lambda t: None if replaying[0] else self._line(t))   # progress a line a minute (0.42.8)
        buf = ""
        with open(raw, "r", encoding="utf-8", errors="replace") as f:
            while True:
                chunk = f.read(65536)
                if not chunk:
                    if replaying[0]:
                        replaying[0] = False
                        self._line("(Hoopoe restarted: this update ran on, and is followed again from here.)")
                    if alive():
                        time.sleep(0.25)
                        continue
                    chunk = f.read()   # the last of it
                    if not chunk:
                        break
                for ch in chunk:
                    if ch not in "\r\n":
                        buf += ch
                        continue
                    line, buf = buf.strip(), ""
                    if not line:
                        continue
                    if line.startswith("@@EV "):
                        try:
                            on_event(json.loads(line[5:]))
                        except json.JSONDecodeError:
                            pass
                        continue
                    if on_line:
                        on_line(line)
                    shaper.feed(line)
        shaper.flush()
        rc = self.proc.wait() if self.proc else None
        self.proc, self.adopted = None, None
        self._let_sleep()
        return rc

    def adopt(self, refresh_workspaces) -> bool:
        """At startup: an update an earlier Hoopoe started that is still running is followed again, its progress and
        log shown and its last steps (tags, contexts, health) run when it ends."""
        rec = self.unfinished()
        if not rec or rec.get("state") != "running" or not rec.get("pid") or not rec.get("raw") or not rec.get("job"):
            return False
        if not _alive(int(rec["pid"])) or not Path(rec["raw"]).exists():
            return False
        try:
            cmd = subprocess.run(["ps", "-p", str(rec["pid"]), "-o", "args="], capture_output=True, text=True).stdout
        except OSError:
            cmd = ""
        if "hoopoe.indexer" not in cmd:   # the number now names another program
            return False
        self.start_update(refresh_workspaces, retry_failed=bool(rec.get("retry_failed")), adopt=rec)
        self.log("maintenance.adopt", "An update started before Hoopoe restarted is running: followed again",
                 "info", id=rec["job"], pid=rec["pid"])
        return True

    # The Mac stays awake (caffeinate -i) while a task runs.
    def _keep_awake(self, pid: int | None = None):
        self._let_sleep()
        pid = pid or (self.proc.pid if self.proc else None)
        if pid and os.path.exists("/usr/bin/caffeinate"):
            self._awake = subprocess.Popen(["/usr/bin/caffeinate", "-i", "-w", str(pid)],
                                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    def _let_sleep(self):
        if self._awake and self._awake.poll() is None:
            self._awake.terminate()
        self._awake = None

    # ---------- a stopped update: paused, interrupted (Hoopoe or the Mac stopped), or failed ----------
    # Kept in unfinished.json, so it outlives Hoopoe and the Mac: the Corpus then offers Continue (from where it
    # stopped: the index keeps every item it finished, and the files it had cleared are re-read, not cleared again)
    # or Start over (every file compared again). Cancel forgets it.

    def fix_epubs(self, stage: bool = True) -> dict | None:
        """Fix every new or changed EPUB in Zotero's storage and the source folder that Zotero's reader can't open."""
        if self.settings.get("fix_epubs") is False:
            if stage:
                self._set("epubs", "skipped", "Off in Settings → Corpus")
            return None
        from . import epubs, indexconf
        src = indexconf.read(["PDF_DIR"]).get("PDF_DIR") or ""
        folders = [Path.home() / "Zotero/storage"] + ([Path(os.path.expanduser(src))] if src else [])
        if stage:
            self._set("epubs", "running", "Checking EPUBs")
        try:
            r = epubs.fix_all(folders, self.dir.parent, (lambda i, n: self._progress(None, f"EPUBs: {i} of {n} checked")) if stage else None)
        except Exception as e:
            if stage:
                self._set("epubs", "failed", f"Couldn't check the EPUBs: {e}")
            return None
        msg = (f"{count(r['fixed'], 'EPUB')} fixed" if r["fixed"] else "None to fix") + f" ({count(r['checked'], 'new or changed EPUB')} checked)"
        if stage:
            self._set("epubs", "warning" if r["failed"] else "done", msg + (f"; {r['failed']} couldn't be read" if r["failed"] else ""), fixed=r["fixed"])
        if r["fixed"]:
            self.log("maintenance.epubs", f"{count(r['fixed'], 'EPUB')} fixed so your library can open them (originals kept in {self.dir.parent / 'epub-originals'})", "info")
        return r

    def unfinished(self) -> dict | None:
        try:
            return json.loads(self.unfinished_path.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            return None

    def _note_unfinished(self, **changes):
        rec = {**(self.unfinished() or {}), **changes}
        self.unfinished_path.write_text(json.dumps(rec), encoding="utf-8")

    def _forget_unfinished(self, start_over: bool = False):
        self.unfinished_path.unlink(missing_ok=True)
        if start_over:   # the index tool's record of what the stopped run had cleared
            (paths.index_conf_dir() / "files.manifest.pending").unlink(missing_ok=True)

    def pause(self) -> bool:
        """Stops the running update cleanly (as Cancel does) but keeps its place, for Continue: now, or after a
        restart of Hoopoe or the Mac."""
        if not self.job or self.job.get("finished") or self.job["kind"] != "update":
            return False
        self.pausing = True
        return self._stop()

    def resume(self, refresh_workspaces) -> dict:
        """Continue the stopped update."""
        rec = self.unfinished()
        if not rec:
            raise RuntimeError("There's no stopped update to continue.")
        return self.start_update(refresh_workspaces, retry_failed=bool(rec.get("retry_failed")), cont=True)

    def cancel(self) -> bool:
        """Stops the running task, or forgets a stopped update. The index keeps the items already done either way;
        the next update compares every file again."""
        if not self.job or self.job.get("finished"):
            if self.unfinished():
                self._forget_unfinished(start_over=True)
                self.log("maintenance.cancel", "The stopped update was dropped", "info")
                return True
            return False
        self.pausing = False
        return self._stop()

    def _stop(self) -> bool:
        self.cancelled = True
        pid = self.proc.pid if self.proc and self.proc.poll() is None else self.adopted
        if pid and _alive(pid):
            try:
                os.killpg(pid, signal.SIGINT)   # (its own session: the group is its pid)
                time.sleep(3)
                if _alive(pid):
                    os.killpg(pid, signal.SIGTERM)
            except (ProcessLookupError, PermissionError):
                pass
        return True

    # ---------- update all ----------

    def _compact_event(self, ev: dict):
        status = ev.get("status")
        self._set("compact", {"start": "running", "progress": "running", "done": "done", "skipped": "skipped",
                              "warning": "warning", "failed": "failed"}.get(status, "running"), ev.get("message", ""),
                  saved=ev.get("saved"), left_out=ev.get("left_out"))
        if status == "progress" and ev.get("total"):
            self._sub("compact", ev.get("done", 0) / ev["total"])
            self._progress(ev.get("done", 0) / ev["total"] * 100, "Compacting: " + ev.get("message", ""), units=ev["total"])
        elif status == "start":
            self._progress(0, ev.get("message", "Compacting the Corpus"))

    def start_update(self, refresh_workspaces, retry_failed: bool = False, cont: bool = False, adopt: dict | None = None) -> dict:
        """retry_failed: also try again the items whose text extraction failed before (otherwise they're tried only
        when their Zotero record or attachments change). cont: continue the stopped update (see unfinished)."""
        if not cont and not adopt:
            self._forget_unfinished(start_over=True)
        def run():
            if adopt:   # started before Hoopoe restarted: its first steps were done then
                for sid in ("sync", "epubs"):
                    self._set(sid, "done", "Done before Hoopoe restarted")
            else:
                self._note_unfinished(kind="update", state="running", retry_failed=retry_failed, started=time.time(),
                                      pct=None, text="Starting…")
                # 1. sync
                self._set("sync", "running")
                n = self.store.ingest()
                self._set("sync", "done", f"{count(n, 'new record')} from the other Mac", new=n)
                if self.cancelled:
                    return
                # 2. EPUBs Zotero's reader can't open (XML 1.1), fixed (Settings → Corpus; on unless turned off)
                self.fix_epubs()
                if self.cancelled:
                    return
            # 2 + 3. OCR and index
            self._set("ocr", "running")

            def on_event(ev):
                st, status = ev.get("stage"), ev.get("status")
                if ev.get("message"):
                    self._progress(0 if status == "start" else None,
                                   "Comparing your library with the Corpus" if st == "index" and status == "start"
                                   else {"ocr": "OCR", "index": "Library", "compact": "Compacting", "notes": "Notebooks", "web": "Websites", "publish": "Hoopoe's copy"}.get(st, st) + ": " + ev["message"])
                if st == "ocr":
                    self._set("ocr", {"start": "running", "progress": "running", "done": "done",
                                      "skipped": "skipped", "failed": "warning"}.get(status, "running"), ev.get("message", ""),
                              done=ev.get("done"), failed=ev.get("failed"), checked=ev.get("checked"),
                              redone=ev.get("redone"), better=ev.get("better"), quality=ev.get("quality"), low=ev.get("low"),
                              scored=ev.get("scored"), redo_failed=ev.get("redo_failed"))
                elif st == "quality":
                    self._stage("index")["counts"].update(quality=ev.get("median"), quality_items=ev.get("items"),
                                                          below=ev.get("below"), threshold=ev.get("threshold"))
                elif st == "index":
                    if self._stage("ocr")["status"] in ("pending", "running"):
                        self._set("ocr", "done")
                    self._set("index", {"start": "running", "done": "done", "failed": "failed"}.get(status, "running"),
                              ev.get("message", ""))
                elif st == "compact":
                    self._compact_event(ev)
                elif st == "notes":
                    if ev.get("to_index"):
                        self._sub("notes", (ev.get("indexed") or 0) / ev["to_index"])
                    self._set("notes", {"start": "running", "progress": "running", "done": "done", "failed": "failed",
                                        "skipped": "skipped"}.get(status, "running"), ev.get("message", ""),
                              notes=ev.get("notes"), changed=ev.get("changed"), removed=ev.get("removed"),
                              indexed=ev.get("indexed"), passages=ev.get("passages"))
                elif st == "web" and status == "progress" and ev.get("to_index"):
                    self._progress(ev.get("indexed", 0) / max(1, ev["to_index"]) * 100, units=ev["to_index"])
                elif st == "publish":
                    self._stage("index")["counts"]["version"] = ev.get("id")

            def on_line(line):
                s = self._stage("index")
                if m := _SCAN.search(line):   # zotero-mcp comparing the library with the index: a third of the step
                    self._sub("index", 0.3 * int(m.group(1)) / max(1, int(m.group(2))))
                if m := _PROGRESS.search(line):
                    # zotero-mcp names the items of a batch of 25 as it takes the batch up, then reads them all:
                    # "22/23" came seconds into a run whose reading had barely begun (stuck at 95%, 0.38.2). So an
                    # item counts as done only once the next batch is taken up; within one batch there's no telling.
                    seen, total = int(m.group(2)), int(m.group(3))
                    done = (seen - 1) // _BATCH * _BATCH
                    s["counts"].update(indexed=done, to_index=total)
                    self._sub("index", 0.3 + 0.7 * done / max(1, total))
                    if total <= _BATCH:
                        self.job["progress"].update(pct=None, eta=None)
                        self._progress(None, f"Indexing {count(total, 'item')}")
                    else:
                        self._progress(done / total * 100, f"Indexing: {done} of {total} items", units=total)
                elif m := _EXTRACT.search(line):
                    s["counts"].update(to_index=int(m.group(1)), up_to_date=int(m.group(2)))
                elif m := _SKIPPED.search(line):
                    s["counts"]["skipped_failed"] = int(m.group(1))
                elif m := _NOTEXT.search(line):
                    s["counts"]["metadata_only"] = s["counts"].get("metadata_only", 0) + int(m.group(1))
                elif m := _DELETED.search(line):
                    s["counts"]["deleted"] = int(m.group(1))
                elif "PDF(s) changed since the last update" in line:
                    s["counts"]["changed_pdfs"] = int(line.split(" PDF(s)")[0].split()[-1])

            env = {**({"HOOPOE_RETRY_FAILED": "1"} if retry_failed and not cont else {}), **({"HOOPOE_CONTINUE": "1"} if cont else {})}
            rc = self._run_cq(["index", "scheduled"], on_event, on_line, env, adopt=adopt)
            if self._stage("index")["status"] != "done":
                self._set("index", "failed", f"the indexer exited with {rc}" if rc is not None
                          else "the indexer ended without finishing (it was started before Hoopoe restarted)")
                return
            if self.cancelled:
                return
            # 4. The no-attachment tag on the items with no content file in Zotero (if asked for, in Settings → Corpus)
            self.tag_notext(stage=True)
            if self.cancelled:
                return
            # 4a. The misread tag on the items whose text is below the lowest text quality
            self.tag_misread(stage=True)
            if self.cancelled:
                return
            # 4b. The read tag on what your notebooks cite with zotero:// links (added, never taken off)
            self.tag_read(stage=True)
            if self.cancelled:
                return
            # 5. refresh contexts
            self._set("refresh", "running")
            r = refresh_workspaces()
            self._set("refresh", "done", f"{count(r['workspaces'], 'scope')}; {count(r['added'], 'item')} added, "
                      f"{r['removed']} removed; {r['flagged']} memory entr{'y' if r['flagged'] == 1 else 'ies'} flagged",
                      **r)
            # 5. health
            self._set("health", "running")
            problems = self.health()
            self._set("health", "warning" if problems else "done", "; ".join(problems) or "All good",
                      problems=len(problems))
        r = self._start("update", "Continue the update" if cont else TITLES["update"], STAGES, run,
                        job_id=adopt.get("job") if adopt else None)
        self.job["typical"], self.job["history_n"] = self._typical()
        return r

    def health(self) -> list[str]:
        problems = []
        for name, url in (("Zotero", "http://localhost:23119/api/users/0/items?limit=1"),
                          ("Ollama", "http://localhost:11434/api/tags")):
            try:
                urllib.request.urlopen(url, timeout=3)
            except Exception:
                problems.append(f"{name} not reachable")
        if not self.library.read_copy():
            problems.append("Hoopoe's copy of the Corpus is missing (hoopoe snapshot publish)")
        try:
            ok = self.store.db.execute("PRAGMA quick_check").fetchone()[0]
            if ok != "ok":
                problems.append(f"local database: {ok} (hoopoe rebuild-cache)")
        except Exception as e:
            problems.append(f"local database: {e}")
        return problems

    # ---------- export / import ----------

    def start_export(self, dest: str) -> dict:
        def run():
            self._set("export", "running", f"To {dest}")
            self._progress(0, "Measuring the Corpus…")
            home = Path.home()
            total = sum(_tree_size(p) for p in (home / ".config/zotero-mcp", paths.index_conf_dir() / "notes_db"))
            stop = threading.Event()

            def partial_size():
                parts = [p for p in Path(dest).glob("*.hoopoesnap.partial")]
                return max((x.stat().st_size for x in parts), default=0)
            threading.Thread(target=self._watch_size, args=(partial_size, total, "Writing the snapshot", stop),
                             daemon=True).start()

            def on_event(ev):
                if ev.get("stage") == "export":
                    msg = ev.get("message", "")
                    if ev.get("status") == "start":
                        self._progress(None, "Checking the copy (a checksum, so it can be verified)…")
                    self._set("export", {"done": "done", "failed": "failed"}.get(ev.get("status"), "running"),
                              msg, file=ev.get("file"))
                    if ev.get("status") == "done":
                        self._progress(100, f"Snapshot written: {ev.get('file', '')}")
            rc = self._run_cq(["snapshot", "export", dest], on_event)
            stop.set()
            if rc != 0 and self._stage("export")["status"] != "failed":
                self._set("export", "failed", self.job["lines"][-1] if self.job["lines"] else f"exit {rc}")
        return self._start("export", TITLES["export"], [("export", "Write the snapshot file")], run)

    def start_import(self, file: str, force: bool) -> dict:
        def run():
            self._set("import", "running", Path(file).name)
            total, stop = Path(file).stat().st_size, threading.Event()

            def staged_size():
                st = sorted((Path.home() / ".config").glob(".zotero-mcp.import-*"))
                return _tree_size(st[-1]) if st else 0
            threading.Thread(target=self._watch_size, args=(staged_size, total, "Unpacking the snapshot", stop),
                             daemon=True).start()

            def on_event(ev):
                if ev.get("stage") == "import":
                    self._set("import", {"done": "done", "failed": "failed"}.get(ev.get("status"), "running"),
                              ev.get("message", ""), version=ev.get("id"))
                elif ev.get("stage") == "publish":
                    self._set("publish", "done", ev.get("message", ""), version=ev.get("id"))
            rc = self._run_cq(["snapshot", "import", file] + (["--force"] if force else []), on_event)
            stop.set()
            if rc != 0 and self._stage("import")["status"] != "failed":
                self._set("import", "failed", self.job["lines"][-1] if self.job["lines"] else f"exit {rc}")
        return self._start("import", TITLES["import"], [("import", "Install snapshot"),
                                                          ("publish", "Refresh Hoopoe's copy")], run)


OBSIDIAN_ICLOUD = Path.home() / "Library" / "Mobile Documents" / "iCloud~md~obsidian" / "Documents"


def pick(kind: str) -> str | None:
    """Native macOS chooser via AppleScript. Returns a POSIX path, or None if cancelled."""
    start = f' default location (POSIX file "{OBSIDIAN_ICLOUD}")' if OBSIDIAN_ICLOUD.is_dir() else ""
    prompt = {"folder": 'choose folder with prompt "Save the snapshot in:"',
              "file": 'choose file with prompt "Choose a snapshot (.hoopoesnap):"',
              "vault": f'choose folder with prompt "Choose your Obsidian vault (the folder that holds .obsidian):"{start}'}[kind]
    script = f'tell application (path to frontmost application as text) to POSIX path of ({prompt})'
    p = subprocess.run(["osascript", "-e", script], capture_output=True, text=True, timeout=600)
    if p.returncode != 0:
        if "-128" in p.stderr:  # user cancelled
            return None
        raise RuntimeError(p.stderr.strip() or "The chooser failed.")
    return p.stdout.strip()


def _tree_size(p: Path) -> int:
    if not p.exists():
        return 0
    if p.is_file():
        return p.stat().st_size
    total = 0
    for root, _, files in os.walk(p):
        for f in files:
            try:
                total += os.path.getsize(os.path.join(root, f))
            except OSError:
                pass
    return total
