"""What a question says about its own answer in passing ("go deeper", "in one sentence"): the settings for that one."""
from __future__ import annotations

import re

_RULES = [  # deliberately narrow: only phrases that are instructions, not topics
    (r"\b(go|dig|look|search) deeper\b|\bmore depth\b|\bbe more thorough\b|\bmore thoroughly\b", "depth", +1),
    (r"\bjust (a )?quick (answer|look)\b|\bless depth\b|\bdon'?t (dig|go) (so )?deep\b", "depth", -1),
    (r"\b(simpler|simplify)\b|\bin plain(er)? (language|english|terms)\b|\bless (technical|jargon)\b", "language", -1),
    (r"\bmore technical(ly)?\b|\bkeep the technical terms\b", "language", +1),
    (r"\b(be )?(shorter|briefer)\b|\bin (one|a) sentence\b|\btl;?dr\b", "length", -1),
    (r"\bmore detail(s|ed)?\b|\belaborate\b|\bexpand on (that|this|it)\b|\b(a )?longer (answer|explanation)\b|\bwalk me through\b", "length", +1),
]
_ORDER = {"depth": ("fast", "standard", "deep"), "language": ("simple", "standard", "technical"),
          "length": ("sentence", "paragraph", "multi")}


def infer_controls(question: str, controls: dict) -> tuple[dict, list[str]]:
    """"Go deeper", "simpler", "in one sentence", "elaborate": the settings for this one answer, and which changed."""
    new, changed = dict(controls), []
    q = question.lower()
    for pattern, name, step in _RULES:
        if name in changed or not re.search(pattern, q):
            continue
        order = _ORDER[name]
        i = order.index(new.get(name) or order[1])
        value = order[max(0, min(2, i + step))]
        if value != new.get(name):
            new[name] = value
            changed.append(name)
    return new, changed
