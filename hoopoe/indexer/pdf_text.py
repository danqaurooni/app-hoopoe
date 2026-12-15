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

import re

_PIPE_ROW = re.compile(r"^\s*\|.*\|\s*$")
_SEP_ROW = re.compile(r"^\s*\|(?:\s*:?-{2,}:?\s*\|)+\s*$")
_WORD = re.compile(r"[A-Za-zÀ-ÖØ-öø-ÿ]+(?:['’][A-Za-z]+)?")
MARGIN = 0.03   # pdfium's reading has to be this much better


def _share(text: str) -> float | None:
    """The share of words that are words (names inside a sentence count); None if it can't be judged."""
    from .ocr_quality import _known, _words
    words = _words()
    toks = [t for t in _WORD.findall(text) if len(t) >= 2]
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
    """Each item's text quality in the index: its first passages scored (page_quality), averaged. Read-only."""
    import sqlite3
    con = sqlite3.connect(f"file:{db}?mode=ro", uri=True, timeout=30)
    try:
        rows = con.execute(
            """SELECT p.string_value, d.string_value FROM embedding_metadata p
               JOIN embedding_metadata c ON c.id = p.id AND c.key = 'chunk_index' AND c.int_value < ?
               JOIN embedding_metadata d ON d.id = p.id AND d.key = 'chroma:document'
               WHERE p.key = 'parent_item_key'""", (sample,))
        per: dict[str, list[float]] = {}
        for item, doc in rows:
            q = page_quality(doc or "")
            if q is not None:
                per.setdefault(item, []).append(q)
    finally:
        con.close()
    return {k: sum(qs) / len(qs) for k, qs in per.items()}


def misread_items(db: str, sample: int = 6, below: float = 0.92) -> dict[str, float]:
    """The items whose indexed text looks misread: {item key: score} for those below `below` (item_quality)."""
    return {k: round(m, 3) for k, m in item_quality(db, sample).items() if m < below}
