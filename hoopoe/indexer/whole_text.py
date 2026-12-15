"""Run zotero-mcp so that a file Zotero indexed only in part is read whole (WHOLE_TEXT=yes).

Zotero stops extracting a file's text at its own limit ("Maximum characters to index per file", 500,000 by default:
about 200 pages). zotero-mcp reads most PDFs itself, whole, but falls back on Zotero's text for what it can't read
(EPUBs, PDFs it fails to parse), and then a book stops partway. This runs zotero-mcp with that fallback extended:
wherever Zotero's text stopped early, the whole file is read instead.

    python -m hoopoe.indexer.whole_text zotero-mcp ARGS...   zotero-mcp, with the whole text where Zotero's stopped early
    python -m hoopoe.indexer.whole_text partial-keys         the items with such a file, one key per line
"""
import os, re, subprocess, sys, zipfile
from html.parser import HTMLParser
from pathlib import Path

CACHE = Path.home() / ".local" / "share" / "hoopoe" / "index" / "whole-text"   # (was …/ibid/index until 0.27, …/corpus-query before 0.19.8)
PARTIAL = ("(f.totalChars > 0 AND f.indexedChars < f.totalChars) OR (f.totalPages > 0 AND f.indexedPages < f.totalPages)")


class _Text(HTMLParser):
    BLOCK = {"p", "div", "br", "li", "h1", "h2", "h3", "h4", "h5", "h6", "tr", "section", "blockquote", "pre"}

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.out, self.skip = [], 0

    def handle_starttag(self, tag, attrs):
        if tag in ("script", "style", "head"):
            self.skip += 1
        elif tag in self.BLOCK:
            self.out.append("\n")

    def handle_endtag(self, tag):
        if tag in ("script", "style", "head") and self.skip:
            self.skip -= 1
        elif tag in self.BLOCK:
            self.out.append("\n")

    def handle_data(self, data):
        if not self.skip:
            self.out.append(data)


def _html_text(raw: bytes) -> str:
    t = _Text()
    t.feed(raw.decode("utf-8", "replace"))
    return re.sub(r"\n{3,}", "\n\n", re.sub(r"[ \t]+", " ", "".join(t.out))).strip()


def epub_text(path: Path) -> str:
    with zipfile.ZipFile(path) as z:
        container = z.read("META-INF/container.xml").decode("utf-8", "replace")
        opf_path = re.search(r'full-path="([^"]+)"', container).group(1)
        opf = z.read(opf_path).decode("utf-8", "replace")
        base = opf_path.rsplit("/", 1)[0] + "/" if "/" in opf_path else ""
        hrefs = {}
        for tag in re.findall(r"<(?:\w+:)?item\b[^>]*>", opf):
            i, h = re.search(r'\bid="([^"]+)"', tag), re.search(r'\bhref="([^"]+)"', tag)
            if i and h:
                hrefs[i.group(1)] = h.group(1)
        order = re.findall(r'<(?:\w+:)?itemref\b[^>]*\bidref="([^"]+)"', opf)
        parts = []
        for idref in order:
            href = hrefs.get(idref)
            if not href:
                continue
            try:
                parts.append(_html_text(z.read(base + href.split("#")[0])))
            except KeyError:
                continue
        return "\n\n".join(p for p in parts if p)


def pdf_text(path: Path) -> str:
    try:
        import fitz  # PyMuPDF, installed with zotero-mcp's [pdf] extra
        with fitz.open(path) as doc:
            return "\n\n".join(page.get_text() for page in doc)
    except ImportError:
        p = subprocess.run(["pdftotext", "-enc", "UTF-8", str(path), "-"], capture_output=True, text=True)
        return p.stdout if p.returncode == 0 else ""


def whole_text(path: Path, ctype: str, key: str) -> str | None:
    st = path.stat()
    cached = CACHE / f"{key}-{st.st_mtime_ns}-{st.st_size}.txt"
    if cached.exists():
        return cached.read_text(encoding="utf-8")
    kind = (ctype or "").lower()
    if kind.startswith("application/epub") or path.suffix.lower() == ".epub":
        text = epub_text(path)
    elif kind == "application/pdf" or path.suffix.lower() == ".pdf":
        text = pdf_text(path)
    else:
        return None
    CACHE.mkdir(parents=True, exist_ok=True)
    for old in CACHE.glob(f"{key}-*.txt"):
        old.unlink(missing_ok=True)
    cached.write_text(text, encoding="utf-8")
    return text


def patch():
    from zotero_mcp import local_db
    reader_cls = local_db.LocalZoteroReader
    original = getattr(reader_cls, "_read_zotero_ft_cache", None)
    if original is None:
        sys.stderr.write("whole_text: this zotero-mcp has no Zotero-text fallback to extend; running it as is\n")
        return

    def read(self, attachment_key):
        text = original(self, attachment_key)
        try:
            row = self._get_connection().execute(
                f"SELECT ia.contentType, ia.path FROM items i JOIN itemAttachments ia ON ia.itemID = i.itemID "
                f"JOIN fulltextItems f ON f.itemID = i.itemID WHERE i.key = ? AND ({PARTIAL})", (attachment_key,)).fetchone()
            if row:
                path = self._resolve_attachment_path(attachment_key, row[1] or "")
                whole = whole_text(Path(path), row[0], attachment_key) if path and Path(path).exists() else None
                if whole and len(whole) > len(text or ""):
                    sys.stderr.write(f"whole_text: {attachment_key}: Zotero's text stopped at {len(text or ''):,} characters; read the whole file ({len(whole):,})\n")
                    return whole
        except Exception as e:  # never let this stop the update: Zotero's text is still there
            sys.stderr.write(f"whole_text: {attachment_key}: {type(e).__name__}: {e}\n")
        return text

    reader_cls._read_zotero_ft_cache = read


def patch_gaps():
    """zotero-mcp counts an item with an article record but no passages as a gap to fill, every run. An item with no
    text (a scan without a text layer, no PDF or EPUB) can never have passages, so it was re-processed in every update:
    the same 23 items each time, minutes for nothing (0.38.9). Such items are left alone now; the gaps that remain
    (items with text but no passages) are named in the log."""
    try:
        from zotero_mcp import semantic_search as ss
    except Exception:
        return
    cls = getattr(ss, "ZoteroSemanticSearch", None)
    original = getattr(cls, "_find_index_gaps", None) if cls else None
    if original is None:
        return
    passages = getattr(ss, "SEARCH_PASSAGES", "passages")

    def find(self, *a, **k):
        gaps = original(self, *a, **k)
        if not gaps:
            return gaps
        dropped, kept = [], []
        for key, levels in list(gaps.items()):
            if set(levels) != {passages}:
                continue
            try:
                m = self.chroma_client.get_document_metadata(key) or {}
            except Exception:
                continue
            if m.get("has_fulltext") in ("failed", False, "false", "False", None, ""):
                del gaps[key]
                dropped.append(key)
            else:
                kept.append(key)
        if dropped:
            sys.stderr.write(f"whole_text: {len(dropped)} item(s) without text can't have passages: left alone\n")
        if kept:
            sys.stderr.write(f"whole_text: {len(kept)} item(s) with text but no passages, read again: {' '.join(sorted(kept)[:20])}\n")
        return gaps

    cls._find_index_gaps = find


def patch_prune():
    """zotero-mcp drops an item's leftover passages, after writing its new ones, with a delete by metadata filter
    (parent_item_key and chunk_index >= n): on the researcher's index (a million passages) each took about a minute, so 23
    re-read items held "Indexing 23 items" for 23 minutes (0.38.10, seen in the index's own write log). The same
    passages, found by id (<key>#n, n from the new count up, a block at a time) and deleted by id: no scan."""
    try:
        from zotero_mcp.chroma_client import ChromaClient
    except Exception:
        return
    if not hasattr(ChromaClient, "prune_item_chunks"):
        return

    def prune(self, item_key, keep):
        try:
            stale, start = [], int(keep)
            while True:
                block = [f"{item_key}#{i}" for i in range(start, start + 256)]
                got = self.collection.get(ids=block, include=[]).get("ids") or []
                if not got:
                    break
                stale += got
                start += 256
            if stale:
                self.collection.delete(ids=stale)
            self.collection.delete(ids=[item_key])   # a bare <key> document from before passages
        except Exception as e:
            sys.stderr.write(f"whole_text: pruning {item_key}: {type(e).__name__}: {e}\n")

    ChromaClient.prune_item_chunks = prune


if __name__ == "__main__":
    if sys.argv[1:2] == ["partial-keys"]:
        from zotero_mcp.local_db import LocalZoteroReader
        with LocalZoteroReader() as reader:
            rows = reader._get_connection().execute(
                f"SELECT DISTINCT p.key FROM fulltextItems f JOIN itemAttachments ia ON ia.itemID = f.itemID "
                f"JOIN items p ON p.itemID = ia.parentItemID WHERE {PARTIAL}").fetchall()
        print("\n".join(r[0] for r in rows))
    elif sys.argv[1:2] == ["zotero-mcp"]:
        if os.environ.get("HOOPOE_WHOLE", "1") == "1":
            patch()
        patch_gaps()
        patch_prune()
        from . import pdf_text   # each PDF page, the better of pdf-inspector's and pdfium's readings (0.41.2)
        pdf_text.patch()
        from zotero_mcp.cli import main
        sys.argv = ["zotero-mcp", *sys.argv[2:]]
        sys.exit(main())
    else:
        sys.exit(__doc__)
