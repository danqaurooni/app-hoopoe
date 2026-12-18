"""How well a scanned PDF's text was read: the share of its words that are words (0.41.1).

A PDF's text (pdftotext) is split into words; a word counts as read when it, or its stem (cats → cat, read-ing,
call-ed), is in the Mac's word list (/usr/share/dict/words), or when it's a number or a capitalized name inside a
sentence (names are mostly not in the list, and are not what garbles). Text that is mostly not in the Latin alphabet
(Persian, say) gets no score: the list can't judge it. Garbled OCR ("tbe", "wbich", "c0mmunity", "l'lie") scores low;
a good reading of an English book scores 85–97%.

    score(text)          -> (share 0..1 or None, words counted)
    pdf_score(path)      -> the same, for a PDF
    load(state) / save   the scores kept in the index tool's state folder (ocr-quality.json), by file
    summary(state)       -> {"scored", "median", "low"}: for the Corpus and the update's account
"""
from __future__ import annotations

import json
import re
import subprocess
from functools import lru_cache
from pathlib import Path

LOW = 0.80   # below this share of words read, a PDF counts as garbled (and is read again with Apple's engine)
_WORD = re.compile(r"[A-Za-zÀ-ÖØ-öø-ÿ]+(?:['’][A-Za-z]+)?")


@lru_cache(maxsize=1)
def _words() -> frozenset[str]:
    for p in ("/usr/share/dict/words", "/usr/share/dict/web2"):
        try:
            return frozenset(w.strip().lower() for w in open(p, encoding="utf-8", errors="replace") if w.strip())
        except OSError:
            continue
    return frozenset()


def _known(w: str, words: frozenset[str]) -> bool:
    lw = w.lower().replace("’", "'")
    if lw in words:
        return True
    if "'" in lw:   # don't, Goffman's
        return _known(lw.split("'")[0], words)
    for br, us in (("our", "or"), ("ours", "ors"), ("ise", "ize"), ("ised", "ized"), ("ising", "izing"), ("isation", "ization"),
                   ("yse", "yze"), ("ysed", "yzed"), ("tre", "ter"), ("tres", "ters"), ("ence", "ense"), ("ogue", "og"),
                   ("ourer", "orer"), ("ourers", "orers"), ("ourite", "orite"), ("lled", "led"), ("lling", "ling")):
        if lw.endswith(br) and len(lw) > len(br) + 2 and (lw[: -len(br)] + us) in words:   # British spelling (0.44.33)
            return True
    for suf, add in (("ies", "y"), ("es", ""), ("s", ""), ("ed", ""), ("ed", "e"), ("ing", ""), ("ing", "e"),
                     ("ly", ""), ("er", ""), ("est", ""), ("ness", ""), ("ment", ""), ("ity", ""), ("al", ""), ("ion", "e")):
        if lw.endswith(suf) and len(lw) - len(suf) >= 3 and (lw[: -len(suf)] + add) in words:
            return True
    return False


def _clean(text: str) -> str:
    """Ligatures spelled out (ﬁ → fi, which [A-Za-z] didn't see: "signiﬁcant" was two unknown words), and a word
    broken across a line end joined again (0.43.2)."""
    import unicodedata
    text = unicodedata.normalize("NFKC", text)
    return re.sub(r"(\w)[-\u00ad]\s*\n\s*(\w)", r"\1\2", text)


def unknown(text: str, n: int = 40) -> list[tuple[str, int]]:
    """The words the list doesn't know, most frequent first: what pulls a score down."""
    from collections import Counter
    words = _words()
    toks = [t for t in _WORD.findall(_clean(text)) if len(t) >= 2]
    bad = Counter(t for i, t in enumerate(toks) if not _known(t, words) and not (t[0].isupper() and t[1:].islower() and i > 0))
    return bad.most_common(n)


def score(text: str) -> tuple[float | None, int]:
    words = _words()
    if not words or not text.strip():
        return None, 0
    text = _clean(text)
    letters = sum(ch.isalpha() for ch in text)
    latin = sum(("a" <= ch.lower() <= "z") or ("à" <= ch.lower() <= "ÿ") for ch in text if ch.isalpha())
    if letters == 0 or latin / letters < 0.6:
        return None, 0   # mostly another script: the English list can't judge it
    toks = [t for t in _WORD.findall(text) if len(t) >= 2]
    if len(toks) < 30:
        return (0.0 if letters > 0 else None), len(toks)   # a page of scan with hardly any words read: as bad as it gets
    ok = 0
    for i, t in enumerate(toks):
        if _known(t, words):
            ok += 1
        elif t[0].isupper() and t[1:].islower() and i > 0:   # a name inside a sentence (Goffman, Bijker)
            ok += 1
    return ok / len(toks), len(toks)


def pdf_text(path: str | Path) -> str:
    try:
        return subprocess.run(["pdftotext", "-q", "-enc", "UTF-8", str(path), "-"], capture_output=True, text=True,
                              timeout=300).stdout
    except (OSError, subprocess.SubprocessError):
        return ""


THIN = 40   # fewer words a page than this: the pages are images, whatever the few words say


def pdf_pages(path: str | Path) -> int:
    try:
        out = subprocess.run(["pdfinfo", str(path)], capture_output=True, text=True, timeout=120).stdout
        return next((int(ln.split()[1]) for ln in out.splitlines() if ln.startswith("Pages:")), 0)
    except (OSError, ValueError, subprocess.TimeoutExpired):
        return 0


def pdf_score(path: str | Path) -> tuple[float | None, int]:
    """A PDF's score. A PDF with hardly any words a page scores 0, however well those few read (0.43.2: a scan whose
    only text is the publisher's line on each page, "Downloaded from sss.sagepub.com at …", scored 70% on 167 words
    for a whole article: the article itself had no text at all)."""
    t = pdf_text(path)
    sc, nw = score(t)
    pages = pdf_pages(path)
    if pages and nw / pages < THIN and len(t.strip()) > 0:
        return 0.0, nw
    return sc, nw


def load(state: Path) -> dict:
    try:
        return json.loads((state / "ocr-quality.json").read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {}


def save(state: Path, q: dict) -> None:
    tmp = state / "ocr-quality.json.tmp"
    tmp.write_text(json.dumps(q, ensure_ascii=False), encoding="utf-8")
    tmp.replace(state / "ocr-quality.json")


def summary(state: Path) -> dict:
    vals = sorted(v["score"] for v in load(state).values() if isinstance(v, dict) and v.get("score") is not None)
    if not vals:
        return {"scored": 0, "median": None, "low": 0}
    return {"scored": len(vals), "median": round(vals[len(vals) // 2] * 100), "low": sum(v < LOW for v in vals)}
