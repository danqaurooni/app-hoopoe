"""The update's log, made to be read (0.42.8).

The index tool redraws a progress line many times a second ("Extracting text: 520/860", "[ 60%] 520/860 — title",
"Processing 520/3534 — title"); each redraw arrived as a line of its own, so the log was mostly counters. Here a run
of progress lines becomes one line when it starts ("Reading the text of 860 items"), one a minute while it runs (how
far, how fast, how long left, the item now), and one when it ends (how many, how long). Lines that say nothing are
dropped (the tool's own timestamps, local HTTP requests that went fine, "Extracting content..."); everything else,
errors and warnings above all, is kept whole.

    Shaper(emit).feed(line)   each line from the tool; emit(text) gets what goes into the log
    Shaper.flush()            the task ended: close a progress run still open
"""
from __future__ import annotations

import re
import time

EVERY = 60   # seconds between two lines of one progress run

# (kind, pattern: done, total, the item now (optional), what the run is called)
KINDS = [
    ("extract", re.compile(r"^Extracting text: (\d+)/(\d+)()$"), "Reading the text of {total} new or changed items"),
    ("scan", re.compile(r"^Processing (\d+)/(\d+)(?: \([^)]*\))? — (.*)$"), "Comparing the {total} items in Zotero with the Corpus"),
    ("embed", re.compile(r"^\[\s*\d+%\]\s+(\d+)/(\d+) — (.*)$"), "Embedding {total} items (their passages turned into search vectors)"),
    ("fulltext", re.compile(r"^Fulltext: (\d+)/(\d+) items checked(), \d+ with text$"), "Checking Zotero's text of {total} items"),
]
_STAMP = re.compile(r"^\d{4}-\d\d-\d\d[ T]\d\d:\d\d:\d\d(?:[.,]\d+)?\s*(?:-\s*)?")
_DROP = [
    re.compile(r"HTTP Request: \w+ https?://(?:localhost|127\.0\.0\.1)\S* \"HTTP/[\d.]+ 2\d\d"),   # Ollama, Zotero: fine
    re.compile(r"^(?:Extracting content|Scanning local Zotero database for items)\.\.\.$"),
    re.compile(r"\bDEBUG\b"),
    re.compile(r"^Indexing \d+ items\.\.\.$"),   # said already, as the embedding run starts
    re.compile(r"^\(To retry these, attach or replace the PDF, or run with --force-rebuild\)$"),
]


def _dur(s: float) -> str:
    s = int(s)
    return f"{s // 3600} h {s % 3600 // 60} min" if s >= 3600 else f"{s // 60} min {s % 60} s" if s >= 60 else f"{s} s"


class Shaper:
    def __init__(self, emit):
        self.emit = emit
        self.run = None   # the progress run open: kind, label, total, done, item, t0, said
        self.cut_list = False   # in the tool's short list of failed items (named in full later, by Hoopoe)

    def feed(self, line: str) -> None:
        line = _STAMP.sub("", line.strip())
        if not line:
            return
        for kind, rx, label in KINDS:
            m = rx.match(line)
            if m:
                self._progress(kind, label, int(m.group(1)), int(m.group(2)), (m.group(3) or "").strip())
                return
        self.flush()
        if self.cut_list:
            if line.startswith("- ") or re.match(r"^\.\.\. and \d+ more$", line):
                return
            self.cut_list = False
        if any(rx.search(line) for rx in _DROP):
            return
        if re.search(r"item\(s\) skipped \(PDF extraction previously failed\):$", line):
            self.cut_list = True
            line = line[:-1] + "; named in full after the Corpus's update."
        self.emit(line)

    def _progress(self, kind: str, label: str, done: int, total: int, item: str) -> None:
        now = time.time()
        r = self.run
        if r and (r["kind"] != kind or r["total"] != total or done < r["done"]):
            self.flush()
            r = None
        if not r:
            self.run = r = {"kind": kind, "total": total, "done": done, "item": item, "t0": now, "said": now, "d0": done}
            self.emit(label.format(total=total) + "…")
            return
        r["done"], r["item"] = done, item or r["item"]
        if now - r["said"] >= EVERY:
            r["said"] = now
            rate = (done - r["d0"]) / max(1e-6, now - r["t0"])
            left = f", about {_dur((total - done) / rate)} left" if rate > 0 and done < total else ""
            per = f"{rate * 60:.0f} a minute" if rate < 1 else f"{rate:.1f} a second"
            self.emit(f"  {done} of {total} ({done * 100 // max(1, total)}%), {per}{left}"
                      + (f"; now: {r['item'][:120]}" if r["item"] else ""))

    def flush(self) -> None:
        r, self.run = self.run, None
        if r:
            self.emit(f"  {r['done']} of {r['total']} in {_dur(time.time() - r['t0'])}")
