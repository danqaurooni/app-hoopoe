"""Workspace memory: the brief given to each turn, and plain-language corrections to the controls.

Policy (specification 4.2): the engine proposes entries. Interpretations and open questions are used only
once the researcher approves them (or asked for them to be remembered). Source evidence and the
assistant's syntheses are used while still proposed, marked as unreviewed. A summary is a
navigation aid, never evidence for a quotation or a page.
"""
from __future__ import annotations

import re

PROVENANCES = ("source_evidence", "assistant_synthesis", "user_interpretation", "open_question")
KINDS = ("source", "concept", "conversation")
NEEDS_APPROVAL = ("user_interpretation", "open_question")
LABEL = {"source_evidence": "source", "assistant_synthesis": "synthesis",
         "user_interpretation": "your interpretation", "open_question": "open question"}
_WORD = re.compile(r"\w{3,}", re.U)


def usable(m: dict) -> bool:
    if m["state"] == "archived":
        return False
    return m["state"] == "approved" or m["provenance"] not in NEEDS_APPROVAL


def brief(memories: list[dict], question: str, max_chars: int = 2500, max_entries: int = 14) -> str:
    """Pinned entries first, then the entries sharing most words with the question, then the newest."""
    pool = [m for m in memories if usable(m)]
    if not pool:
        return ""
    qw = {w.lower() for w in _WORD.findall(question)}

    def score(m):
        overlap = len(qw & {w.lower() for w in _WORD.findall(m["text"])})
        return (m["pinned"], overlap, m["state"] == "approved", m["updated"])
    lines, used = [], 0
    for m in sorted(pool, key=score, reverse=True)[:max_entries]:
        ev = ", ".join(e["key"] + (f" p. {e['page']}" if e.get("page") else "") for e in m["evidence"][:4])
        tag = LABEL[m["provenance"]] + ("" if m["state"] == "approved" else ", unreviewed") + \
            (", flagged: " + m["flag_reason"] if m["flagged"] else "")
        line = f"- [{tag}] {m['text']}" + (f" (sources: {ev})" if ev else "")
        if used + len(line) > max_chars:
            break
        lines.append(line)
        used += len(line)
    return ("Workspace memory (notes from earlier sessions: a navigation aid, NOT evidence; check passages "
            "before quoting or citing pages; the researcher's interpretations are theirs, not the sources'):\n"
            + "\n".join(lines))


# ---------- plain-language corrections ----------

_RULES = [  # deliberately narrow: only phrases that are instructions, not topics
    (r"\b(go|dig|look|search) deeper\b|\bmore depth\b|\bbe more thorough\b|\bmore thoroughly\b", "depth", +1),
    (r"\bjust (a )?quick (answer|look)\b|\bless depth\b|\bdon'?t (dig|go) (so )?deep\b", "depth", -1),
    (r"\b(simpler|simplify)\b|\bin plain(er)? (language|english|terms)\b|\bless (technical|jargon)\b", "language", -1),
    (r"\bmore technical(ly)?\b|\bkeep the technical terms\b", "language", +1),
    (r"\b(be )?(shorter|briefer)\b|\bin (one|a) sentence\b|\btl;?dr\b", "length", -1),
    (r"\bmore detail(s|ed)?\b|\belaborate\b|\bexpand on (that|this|it)\b|\b(a )?longer (answer|explanation)\b|\bwalk me through\b", "length", +1),
    (r"\b(search|look (in|at)|use) the (whole|entire|full) library\b|\boutside (this|the) workspace\b", "scope", "library"),
    (r"\bonly (in )?(this|the) workspace\b|\bback to (this|the) workspace\b", "scope", "workspace"),
]
_ORDER = {"depth": ("fast", "standard", "deep"), "language": ("simple", "standard", "technical"),
          "length": ("sentence", "paragraph", "multi")}
_DEFAULT = re.compile(r"\bfrom now on\b|\bby default\b|\bmake (this|that|it) (the )?default\b", re.I)


def infer_controls(question: str, controls: dict) -> tuple[dict, list[str], bool]:
    """Returns (new controls, changed names, applies to the workspace default)."""
    new, changed = dict(controls), []
    q = question.lower()
    for pattern, name, step in _RULES:
        if name in changed or not re.search(pattern, q):
            continue
        if isinstance(step, str):
            value = step
        else:
            order = _ORDER[name]
            i = order.index(new.get(name) or order[1])
            value = order[max(0, min(2, i + step))]
        if value != new.get(name):
            new[name] = value
            changed.append(name)
    return new, changed, bool(changed) and bool(_DEFAULT.search(question))
