"""A PDF's text, page by page, the better of two readings (0.41.2).

zotero-mcp reads PDFs with pdf-inspector, as Markdown. On many scanned articles with a publisher's text layer (JSTOR,
Sage) it misreads the page: evenly spaced lines become tables, one word a cell ("|the|attempt|to|them|"), words run
together ("scatteredor", "therelationship"), and lines become headings ("## sociologicaldetails"). Answers then can't
read the text. pdfium (in Hoopoe already) reads the same text layer as plain lines.

Each page is read both ways and scored: the share of its words that are words (ocr_quality), less for lines that are
tables of single words. pdfium's reading replaces pdf-inspector's only when it scores clearly better; pdf-inspector's
headings and structure stay wherever it read well.

    patch()            zotero-mcp's extract_pdf, so wrapped (in the index tool and in the server)
    page_quality(t)    the score of one page's text
"""
from __future__ import annotations

import os
import re

_PIPE_ROW = re.compile(r"^\s*\|.*\|\s*$")
_SEP_ROW = re.compile(r"^\s*\|(?:\s*:?-{2,}:?\s*\|)+\s*$")
_WORD = re.compile(r"[A-Za-zÀ-ÖØ-öø-ÿ]+(?:['’][A-Za-z]+)?")
MARGIN = 0.03   # pdfium's reading has to be this much better


_URL = re.compile(r"\[([^\]]*)\]\([^)]*\)|https?://\S+|www\.\S+|\S+@\S+\.\w+|\b10\.\d{4,}/\S+")
_HEADING = re.compile(r"^\s*#{1,6} .*$", re.M)
_INLINE_HYPHEN = re.compile(r"([a-zà-ÿ])- ([a-zà-ÿ])")


def _prose(text: str) -> str:
    """Only what a word list can judge (0.44.33): ligatures spelled out and broken words joined (ocr_quality._clean),
    "interven- tions" joined too (a line end the reader already removed), and no headings (display type is often
    letter-spaced: "Con ten ts"), web or mail addresses or DOIs."""
    from .ocr_quality import _clean
    text = _HEADING.sub("", _clean(text))
    text = _URL.sub(lambda m: m.group(1) or " ", text)
    return _INLINE_HYPHEN.sub(r"\1\2", text)


def _share(text: str) -> float | None:
    """The share of words that are words (names inside a sentence count); None if it can't be judged."""
    from .ocr_quality import _known, _words
    words = _words()
    toks = [t for t in _WORD.findall(_prose(text)) if len(t) >= 2]
    if not words or len(toks) < 15:
        return None
    ok = sum(1 for i, t in enumerate(toks) if _known(t, words) or (i > 0 and t[0].isupper() and t[1:].islower()))
    return ok / len(toks)


def _fake_table_share(text: str) -> float:
    """The share of lines that are rows of a table of single words (a misread page, not a real table)."""
    lines = [ln for ln in text.splitlines() if ln.strip()]
    if not lines:
        return 0.0
    bad = 0
    for ln in lines:
        if _SEP_ROW.match(ln):
            bad += 1
        elif _PIPE_ROW.match(ln):
            cells = [c.strip() for c in ln.strip().strip("|").split("|") if c.strip()]
            if cells and sum(len(c.split()) for c in cells) / len(cells) <= 2.0:
                bad += 1
    return bad / len(lines)


def page_quality(text: str) -> float | None:
    s = _share(text)
    if s is None:
        return None
    return s * (1 - 0.6 * _fake_table_share(text))


def _pdfium_pages(path: str, numbers: list[int]) -> dict[int, str]:
    import pypdfium2 as pdfium
    out = {}
    doc = pdfium.PdfDocument(path)
    try:
        for n in numbers:
            if 0 <= n < len(doc):
                tp = doc[n].get_textpage()
                out[n] = tp.get_text_range().replace("\r\n", "\n").replace("\r", "\n").replace("\f", "\n")
    finally:
        doc.close()
    return out


def better(doc, path: str):
    """The same ExtractedDoc, with each page pdfium read clearly better replaced by pdfium's reading."""
    from zotero_mcp import extract as ex
    if not doc or getattr(doc, "source", "") != "pdf" or not doc.pages:
        return doc
    numbers = list(doc.page_numbers) if doc.page_numbers else list(range(len(doc.pages)))
    try:
        alt = _pdfium_pages(path, numbers)
    except Exception:
        return doc
    pages, changed = list(doc.pages), 0
    for i, n in enumerate(numbers):
        a = alt.get(n)
        if not a or not a.strip():
            continue
        qa, qi = page_quality(a), page_quality(pages[i] or "")
        if qa is not None and (qi is None or qa > qi + MARGIN):
            pages[i] = a
            changed += 1
    if not changed:
        return doc
    return ex._doc_from_pages(pages, page_count=doc.page_count, source=doc.source, page_numbers=doc.page_numbers,
                              needs_ocr=doc.needs_ocr, truncated=doc.truncated)


def patch() -> bool:
    """zotero-mcp's extract_pdf, wrapped (calls go through the module, so this reaches every reader)."""
    try:
        from zotero_mcp import extract as ex
    except Exception:
        return False
    orig = getattr(ex, "extract_pdf", None)
    if orig is None or getattr(orig, "_hoopoe", False):
        return bool(orig)

    def extract_pdf(file_path, *a, **k):
        return better(orig(file_path, *a, **k), str(file_path))

    extract_pdf._hoopoe = True
    ex.extract_pdf = extract_pdf
    return True


def item_quality(db: str, sample: int = 6) -> dict[str, float]:
    """Each item's text quality in the index: `sample` passages from its body scored (page_quality), their median.
    Read-only. Until 0.44.33 these were its first passages: in a book, the title page, the copyright page, the
    contents and a preface full of titles, which no word list can judge, so whole digital books scored as misread.
    Now they are spread over the middle of the item (from a quarter to three quarters of the way in), and the median
    keeps one odd passage (a table, a page of notes) from pulling the rest down."""
    import sqlite3
    con = _open(db)
    try:
        # Only items whose text came from a file (has_fulltext true): an item with no PDF or EPUB has only its catalogue
        # record and abstract in the index, nothing OCR made or could mend (0.44.36: those were tagged as misread).
        last = con.execute(
            f"""SELECT p.string_value, MAX(c.int_value) FROM embedding_metadata p
               JOIN embedding_metadata c ON c.id = p.id AND c.key = 'chunk_index'
               JOIN embedding_metadata h ON h.id = p.id AND h.key = 'has_fulltext' AND {_TRUE(con)}
               WHERE p.key = 'parent_item_key' AND p.string_value IS NOT NULL GROUP BY p.string_value""").fetchall()
        con.execute("CREATE TEMP TABLE want (item TEXT, idx INTEGER)")
        con.executemany("INSERT INTO want VALUES (?, ?)", [(item, i) for item, n in last for i in body_passages(n, sample)])
        # CROSS JOIN keeps want first: left to itself SQLite scanned every item's passages once per wanted passage
        # (0.44.38: the step ran past its 600-second limit on the researcher's library).
        rows = con.execute(
            """SELECT w.item, d.string_value FROM want w
               CROSS JOIN embedding_metadata p ON p.key = 'parent_item_key' AND p.string_value = w.item
               JOIN embedding_metadata c ON c.id = p.id AND c.key = 'chunk_index' AND c.int_value = w.idx
               JOIN embedding_metadata d ON d.id = p.id AND d.key = 'chroma:document'""")
        per: dict[str, list[float]] = {}
        for item, doc in rows:
            q = page_quality(doc or "")
            if q is not None:
                per.setdefault(item, []).append(q)
    finally:
        con.close()
    return {k: _median(qs) for k, qs in per.items()}


def corpus_db() -> str:
    """The Corpus's database to score: Hoopoe's read copy (a clone nobody writes to) when there is one, else the live
    index. 0.44.40: reading the live one, poor-text tagging stopped on "database is locked" after waiting 30 s."""
    from . import compact, read_root
    copy = read_root() / "current" / "chroma_db" / "chroma.sqlite3"
    return str(copy if copy.exists() else compact.index_dir() / "chroma.sqlite3")


def _open(db: str):
    """Read-only; the read copy without locking at all (immutable: nothing writes to it)."""
    import sqlite3
    from . import read_root
    still = os.path.realpath(db).startswith(os.path.realpath(read_root()))
    return sqlite3.connect(f"file:{db}?mode=ro" + ("&immutable=1" if still else ""), uri=True, timeout=30)


def _TRUE(con) -> str:
    """SQL for a true metadata value in Chroma's table, whichever columns this Chroma has (bools are bool_value in
    newer ones, int_value or strings in older)."""
    cols = {r[1] for r in con.execute("PRAGMA table_info(embedding_metadata)")}
    alts = ["h.int_value = 1", "lower(h.string_value) = 'true'"] + (["h.bool_value = 1"] if "bool_value" in cols else [])
    return "(" + " OR ".join(alts) + ")"


def body_passages(last: int, sample: int = 6) -> list[int]:
    """Which of an item's passages (0…last) to score: `sample` of them, spread from a quarter to three quarters of the
    way in; all of a short item's but its first (a title, an abstract's heading)."""
    n = last + 1
    if n <= sample + 1:
        return list(range(1 if n > 1 else 0, n))
    lo, hi = n * 0.25, n * 0.75
    return sorted({int(lo + (hi - lo) * i / (sample - 1)) for i in range(sample)})


def _median(xs: list[float]) -> float:
    xs = sorted(xs)
    m = len(xs) // 2
    return xs[m] if len(xs) % 2 else (xs[m - 1] + xs[m]) / 2


def why(db: str, item: str, sample: int = 6) -> list[dict]:
    """An item's scored passages, for `hoopoe index misread-why KEY`: each passage's number, score and the words the
    list didn't know (what pulled it down)."""
    import sqlite3
    from .ocr_quality import unknown
    con = _open(db)
    try:
        (last,) = con.execute(
            """SELECT MAX(c.int_value) FROM embedding_metadata p JOIN embedding_metadata c ON c.id = p.id AND c.key = 'chunk_index'
               WHERE p.key = 'parent_item_key' AND p.string_value = ?""", (item,)).fetchone()
        if last is None:
            return []
        out = []
        for i in body_passages(last, sample):
            r = con.execute(
                """SELECT d.string_value FROM embedding_metadata p
                   JOIN embedding_metadata c ON c.id = p.id AND c.key = 'chunk_index' AND c.int_value = ?
                   JOIN embedding_metadata d ON d.id = p.id AND d.key = 'chroma:document'
                   WHERE p.key = 'parent_item_key' AND p.string_value = ?""", (i, item)).fetchone()
            doc = (r or [""])[0] or ""
            out.append({"passage": i, "of": last + 1, "score": page_quality(doc), "unknown": unknown(_prose(doc), 12)})
        return out
    finally:
        con.close()


def misread_items(db: str, sample: int = 6, below: float = 0.92) -> dict[str, float]:
    """The items whose indexed text looks misread: {item key: score} for those below `below` (item_quality)."""
    return {k: round(m, 3) for k, m in item_quality(db, sample).items() if m < below}
