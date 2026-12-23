"""A sample library for Hoopoe's test bench: a sandbox home folder with everything Hoopoe reads, made up from
scratch so it can be built anywhere (the cloud workspace, GitHub's Macs) without the researcher's computer.

    python bench/make_library.py HOME_DIR

It makes, under HOME_DIR:
  Zotero/zotero.sqlite         Zotero's own schema (bench/schema, from github.com/zotero/zotero), with the items below
  Zotero/storage/<KEY>/…       their files
  Notes/                       a vault of Markdown notes (the `obsidian` stand-in reads it)
  .config/zotero-mcp/config.json, .config/hoopoe/settings.json

Each item is there to exercise something that has broken before (see CASES): a born-digital article, a book with
blank pages between chapters and printed page numbers that differ from the PDF's, a scan with no text (OCR), a scan
with a garbled text layer (the poor-text tag), an EPUB, an EPUB that declares XML 1.1, a video, a web snapshot only,
a record with no file, a Persian text, items under a collection and tags. All the prose is written for the bench.
"""
from __future__ import annotations

import json
import os
import random
import shutil
import sqlite3
import sys
import zipfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
LIB = 1

# ---------- the text -------------------------------------------------------------------------------------------

TOPICS = {
    "bicycles": ["The high-wheeled bicycle", "the safety bicycle", "the pneumatic tyre", "racing clubs", "women riders",
                 "the chain drive", "the Coventry workshops", "the dwarf machines"],
    "kitchens": ["the electric stove", "the counter height", "the fitted cabinet", "the refrigerator's door",
                 "the time and motion study", "the domestic engineer", "the gas lobby", "the showroom kitchen"],
    "gardens": ["the hydroponic tray", "the grow light", "the sensor array", "the recipe file", "the climate box",
                "the open-source plant", "the demonstration day", "the press photograph"],
}
SENT = [
    "Historians have long told the story of {a} as a straight line, but the record shows many paths abandoned along the way.",
    "What counted as {a} depended on who was asked: engineers, users and critics each saw a different machine.",
    "The design of {a} was settled less by technical merit than by a slow agreement among the groups that cared about it.",
    "Contemporary reports describe {a} with an enthusiasm that later accounts quietly drop.",
    "Seen from the workshop rather than the showroom, {a} looks less like an invention and more like a compromise.",
    "Several rival versions of {a} were sold side by side for a decade before one became the obvious choice.",
    "The advertisements promised that {a} would change daily life; the diaries of its users are more cautious.",
    "No single inventor can be credited with {a}; it was assembled from parts that already existed.",
    "Critics at the time worried that {a} would make its users lazy, careless or vain.",
    "The archive holds letters, patents and price lists, and each tells a slightly different story about {a}.",
]


def paragraph(rng: random.Random, topic: str, n: int = 6) -> str:
    return " ".join(rng.choice(SENT).format(a=rng.choice(TOPICS[topic])) for _ in range(n))


# ---------- PDFs and EPUBs -------------------------------------------------------------------------------------

def pdf_text(path: Path, title: str, author: str, pages: list[str | None], heads: list[str] | None = None) -> None:
    """A born-digital PDF: one entry per page, None for a blank page; heads: the running head of each page (printed
    page numbers that differ from the PDF's, as in a scanned book)."""
    from reportlab.lib.pagesizes import A5
    from reportlab.lib.styles import getSampleStyleSheet
    from reportlab.platypus import Frame, Paragraph
    from reportlab.pdfgen import canvas
    c = canvas.Canvas(str(path), pagesize=A5)
    c.setTitle(title); c.setAuthor(author)
    st = getSampleStyleSheet()["BodyText"]
    w, h = A5
    for i, text in enumerate(pages):
        if text is not None:
            if heads and heads[i]:
                c.setFont("Times-Italic", 8); c.drawString(40, h - 30, heads[i])
            f = Frame(40, 40, w - 80, h - 90, showBoundary=0)
            f.addFromList([Paragraph(p, st) for p in text.split("\n\n")], c)
        c.showPage()
    c.save()


def pdf_scanned(src: Path, dst: Path, garble: bool = False) -> None:
    """A scan made from a text PDF: each page an image, no text layer; with garble, a text layer of nonsense on
    top (the kind a bad OCR leaves)."""
    import fitz
    s = fitz.open(src); d = fitz.open()
    rng = random.Random(7)
    for pg in s:
        pix = pg.get_pixmap(dpi=110, colorspace=fitz.csGRAY)
        p = d.new_page(width=pg.rect.width, height=pg.rect.height)
        p.insert_image(p.rect, pixmap=pix)
        if garble:
            junk = " ".join("".join(rng.choice("tl1I|rnmc;,.~^") for _ in range(rng.randint(2, 7))) for _ in range(160))
            p.insert_textbox(p.rect + (30, 30, -30, -30), junk, fontsize=7, render_mode=3)   # invisible, like OCR text
    d.save(dst)


def epub(path: Path, title: str, author: str, chapters: list[str], xml11: bool = False) -> None:
    decl = '<?xml version="1.1" encoding="utf-8"?>' if xml11 else '<?xml version="1.0" encoding="utf-8"?>'
    with zipfile.ZipFile(path, "w") as z:
        z.writestr(zipfile.ZipInfo("mimetype"), "application/epub+zip")
        z.writestr("META-INF/container.xml", '<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>')
        items = "".join(f'<item id="c{i}" href="c{i}.xhtml" media-type="application/xhtml+xml"/>' for i in range(len(chapters)))
        spine = "".join(f'<itemref idref="c{i}"/>' for i in range(len(chapters)))
        z.writestr("OEBPS/content.opf", f'<?xml version="1.0"?><package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="id">bench-{path.stem}</dc:identifier><dc:title>{title}</dc:title><dc:creator>{author}</dc:creator><dc:language>en</dc:language></metadata><manifest>{items}</manifest><spine>{spine}</spine></package>')
        for i, ch in enumerate(chapters):
            body = "".join(f"<p>{p}</p>" for p in ch.split("\n\n"))
            z.writestr(f"OEBPS/c{i}.xhtml", f'{decl}<html xmlns="http://www.w3.org/1999/xhtml"><head><title>Chapter {i + 1}</title></head><body><h1>Chapter {i + 1}</h1>{body}</body></html>')


# ---------- the cases ------------------------------------------------------------------------------------------
# key, type, title, authors, year, tags, collection, file kind, notes
CASES = [
    ("BIKEBOOK", "book", "Of wheels and workshops: a sociotechnical history", [("Halden", "Mira")], "1995", ["read", "bench_history"], "History", "book"),
    ("ARTCLE01", "journalArticle", "The fitted kitchen and the measured housewife", [("Okafor", "Ada"), ("Lind", "Per")], "2011", ["bench_history"], "History", "article"),
    ("SCANNED1", "book", "A scanned report on climate boxes", [("Varga", "Tomas")], "1987", [], "Gardens", "scan"),
    ("GARBLED1", "book", "Showroom kitchens, badly read", [("Moreau", "Lise")], "1979", [], None, "garbled"),
    ("EPUBBOOK", "book", "Gardens under glass", [("Ishikawa", "Ren")], "2019", ["bench_gardens"], "Gardens", "epub"),
    ("EPUBXML1", "book", "An EPUB that declares XML 1.1", [("Novak", "Jan")], "2015", [], None, "epub11"),
    ("VIDEO001", "videoRecording", "Demonstration day at the lab", [("Reyes", "Ana")], "2017", [], "Gardens", "video"),
    ("SNAPONLY", "webpage", "A blog post saved as a snapshot", [("Weber", "Kai")], "2020", [], None, "snapshot"),
    ("NOFILE01", "journalArticle", "A record with no file at all", [("Silva", "Rui")], "2003", ["bench_history"], None, "none"),
    ("PERSIAN1", "book", "تاریخ دوچرخه در ایران", [("Karimi", "Sara")], "2008", [], None, "persian"),
]


def make_files(storage: Path) -> dict[str, list[tuple[str, str, str, int]]]:
    """Writes each case's files; for each item key: [(attachment key, filename, content type, link mode)]."""
    rng = random.Random(42)
    out: dict[str, list] = {}
    tmp = storage.parent / "tmp"; tmp.mkdir(exist_ok=True)

    def att(key: str, n: int, name: str, ctype: str, mode: int = 0) -> Path:
        akey = f"{key[:6]}A{n}"
        (storage / akey).mkdir(parents=True, exist_ok=True)
        out.setdefault(key, []).append((akey, name, ctype, mode))
        return storage / akey / name

    # The book: 4 chapters, a blank page after each, front matter of 8 pages, so PDF pages run 8 ahead of the
    # printed ones; one sentence to find on a known page (the citation test).
    pages, heads, printed = [], [], 0
    for i in range(8):
        pages.append(f"<b>Front matter {i + 1}</b>\n\n" + paragraph(rng, "bicycles", 3)); heads.append("")
    for ch in range(4):
        for k in range(6):
            printed += 1
            text = paragraph(rng, "bicycles", 7)
            if ch == 0 and k == 3:
                text += "\n\nThe various designs are treated equally, without using hindsight about which would win."
            if ch == 3 and k == 5:
                text += "\n\nThe story is followed here as far as 1897 and no further."
            pages.append((f"<b>Chapter {ch + 1}</b>\n\n" if k == 0 else "") + text)
            heads.append(f"Chapter {ch + 1}    {printed}")
        pages.append(None); heads.append("")       # a blank verso, as in Bijker's book
    pdf_text(att("BIKEBOOK", 1, "Halden 1995 Of wheels and workshops.pdf", "application/pdf"), CASES[0][2], "Mira Halden", pages, heads)

    pdf_text(att("ARTCLE01", 1, "Okafor and Lind 2011.pdf", "application/pdf"), CASES[1][2], "Ada Okafor; Per Lind",
             ["\n\n".join(paragraph(rng, "kitchens") for _ in range(3)) for _ in range(12)])

    clean = tmp / "garden-report.pdf"
    pdf_text(clean, CASES[2][2], "Tomas Varga", ["\n\n".join(paragraph(rng, "gardens") for _ in range(3)) for _ in range(5)])
    pdf_scanned(clean, att("SCANNED1", 1, "Varga 1987 scan.pdf", "application/pdf"))

    clean2 = tmp / "showroom.pdf"
    pdf_text(clean2, CASES[3][2], "Lise Moreau", ["\n\n".join(paragraph(rng, "kitchens") for _ in range(3)) for _ in range(5)])
    pdf_scanned(clean2, att("GARBLED1", 1, "Moreau 1979 badly read.pdf", "application/pdf"), garble=True)

    chapters = ["\n\n".join(paragraph(rng, "gardens") for _ in range(5)) for _ in range(5)]
    epub(att("EPUBBOOK", 1, "Ishikawa 2019 Gardens under glass.epub", "application/epub+zip"), CASES[4][2], "Ren Ishikawa",
         chapters)
    # Zotero keeps the text of an EPUB it opened beside it; the index reads EPUBs only from there. Not for the XML 1.1
    # one: Zotero can't open it (Hoopoe's "Fix EPUBs" step is for that).
    (storage / "EPUBBOA1" / ".zotero-ft-cache").write_text("\n\n".join(chapters), encoding="utf-8")
    epub(att("EPUBXML1", 1, "Novak 2015.epub", "application/epub+zip"), CASES[5][2], "Jan Novak",
         ["\n\n".join(paragraph(rng, "kitchens") for _ in range(4)) for _ in range(3)], xml11=True)

    att("VIDEO001", 1, "demo-day.mp4", "video/mp4").write_bytes(b"\x00\x00\x00\x18ftypmp42" + b"\x00" * 64)
    att("SNAPONLY", 1, "snapshot.html", "text/html").write_text("<html><body><p>" + paragraph(rng, "gardens") + "</p></body></html>")
    out.setdefault("SNAPONLY", []).append(("SNAPONA2", "https://example.org/post", "", 3))   # a link to a URL

    # Persian: Markdown-free plain text in a PDF made by PyMuPDF, which can set right-to-left text with a font
    import fitz
    d = fitz.open()
    fa = ("دوچرخه در دهه‌های نخست قرن چهاردهم خورشیدی به شهرهای ایران رسید. نخستین دوچرخه‌سواران را با شگفتی "
          "و گاه با بدگمانی می‌نگریستند. روزنامه‌ها از خطر آن برای رهگذران نوشتند و بازاریان از سود آن.")
    font = next((p for p in ("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", "/System/Library/Fonts/Supplemental/Arial Unicode.ttf",
                             "/Library/Fonts/Arial Unicode.ttf") if os.path.exists(p)), None)
    for _ in range(3):
        p = d.new_page()
        if font:
            p.insert_htmlbox(p.rect + (50, 50, -50, -50), f'<p dir="rtl" style="font-size:13px">{fa} {fa}</p>')
    d.save(att("PERSIAN1", 1, "Karimi 2008.pdf", "application/pdf"))
    shutil.rmtree(tmp)
    return out


# ---------- zotero.sqlite --------------------------------------------------------------------------------------

TYPES = ["book", "journalArticle", "bookSection", "videoRecording", "webpage", "attachment", "note", "annotation"]
FIELDS = ["title", "date", "publicationTitle", "publisher", "url", "extra", "abstractNote", "DOI", "citationKey",
          "accessDate", "language"]


def make_db(home: Path, files: dict) -> None:
    zdir = home / "Zotero"; zdir.mkdir(parents=True, exist_ok=True)
    db = zdir / "zotero.sqlite"
    if db.exists():
        db.unlink()
    con = sqlite3.connect(db)
    for f in ("system.sql", "userdata.sql"):
        con.executescript((HERE / "schema" / f).read_text())
    con.execute("INSERT OR IGNORE INTO libraries (libraryID, type, editable, filesEditable) VALUES (1, 'user', 1, 1)")
    for i, t in enumerate(TYPES, 1):
        con.execute("INSERT INTO itemTypes (itemTypeID, typeName) VALUES (?, ?)", (i, t))
    for i, f in enumerate(FIELDS, 1):
        con.execute("INSERT INTO fields (fieldID, fieldName) VALUES (?, ?)", (i, f))
    con.execute("INSERT INTO creatorTypes (creatorTypeID, creatorType) VALUES (1, 'author')")
    # the *Combined views Zotero builds at startup, as far as zotero-mcp reads them
    for t in ("itemTypesCombined", "fieldsCombined"):
        try:
            src = "itemTypes" if t == "itemTypesCombined" else "fields"
            cols = "itemTypeID, typeName, 0, 0" if src == "itemTypes" else "fieldID, fieldName, NULL, 0"
            con.execute(f"INSERT INTO {t} SELECT {cols} FROM {src}")
        except sqlite3.Error:
            pass
    tid = {t: i for i, t in enumerate(TYPES, 1)}
    fid = {f: i for i, f in enumerate(FIELDS, 1)}
    vals: dict[str, int] = {}

    def value(v: str) -> int:
        if v not in vals:
            vals[v] = len(vals) + 1
            con.execute("INSERT INTO itemDataValues (valueID, value) VALUES (?, ?)", (vals[v], v))
        return vals[v]

    def field(item: int, name: str, v: str) -> None:
        con.execute("INSERT INTO itemData (itemID, fieldID, valueID) VALUES (?, ?, ?)", (item, fid[name], value(v)))

    stamp = "2026-12-01 10:00:00"
    next_id, tags, colls, creators = [1], {}, {}, {}

    def new_item(type_: str, key: str) -> int:
        i = next_id[0]; next_id[0] += 1
        con.execute("INSERT INTO items (itemID, itemTypeID, dateAdded, dateModified, clientDateModified, libraryID, key, version, synced) "
                    "VALUES (?, ?, ?, ?, ?, ?, ?, 1, 0)", (i, tid[type_], stamp, stamp, stamp, LIB, key))
        return i

    for key, type_, title, authors, year, tg, coll, _kind in CASES:
        it = new_item(type_, key)
        field(it, "title", title); field(it, "date", f"{year}-00-00 {year}")
        field(it, "extra", f"Citation Key: {authors[0][0].lower()}{year}")
        for n, (last, first) in enumerate(authors):
            if (last, first) not in creators:
                creators[(last, first)] = len(creators) + 1
                con.execute("INSERT INTO creators (creatorID, firstName, lastName, fieldMode) VALUES (?, ?, ?, 0)", (creators[(last, first)], first, last))
            con.execute("INSERT INTO itemCreators (itemID, creatorID, creatorTypeID, orderIndex) VALUES (?, ?, 1, ?)", (it, creators[(last, first)], n))
        for t in tg:
            if t not in tags:
                tags[t] = len(tags) + 1
                con.execute("INSERT INTO tags (tagID, name) VALUES (?, ?)", (tags[t], t))
            con.execute("INSERT INTO itemTags (itemID, tagID, type) VALUES (?, ?, 0)", (it, tags[t]))
        if coll:
            if coll not in colls:
                colls[coll] = len(colls) + 1
                con.execute("INSERT INTO collections (collectionID, collectionName, clientDateModified, libraryID, key, version, synced) "
                            "VALUES (?, ?, ?, ?, ?, 1, 0)", (colls[coll], coll, stamp, LIB, f"COLL{colls[coll]:04d}"))
            con.execute("INSERT INTO collectionItems (collectionID, itemID, orderIndex) VALUES (?, ?, 0)", (colls[coll], it))
        for akey, name, ctype, mode in files.get(key, []):
            a = new_item("attachment", akey)
            field(a, "title", name if mode != 3 else "Link")
            if mode == 3:
                field(a, "url", name)
            con.execute("INSERT INTO itemAttachments (itemID, parentItemID, linkMode, contentType, path, syncState) VALUES (?, ?, ?, ?, ?, 0)",
                        (a, it, mode, ctype or None, None if mode == 3 else f"storage:{name}"))
    con.commit(); con.close()


# ---------- notes, configs ------------------------------------------------------------------------------------

NOTES = {
    "Wheels/Interpretive flexibility.md": "# Interpretive flexibility\n\nHalden argues that the design stayed open while groups disagreed. See [[Closure]].\n\nCites: [Halden 1995](zotero://select/library/items/BIKEBOOK) and [@okafor2011].",
    "Wheels/Closure.md": "# Closure\n\nWhen a design stops being argued over. Compare [[Interpretive flexibility]].",
    "Kitchens/Measured housewife.md": "# The measured housewife\n\nOkafor and Lind on time and motion in the kitchen (2011).",
    "Gardens/Climate boxes.md": "# Climate boxes\n\nVarga's report (1987) describes the boxes as demonstration pieces.",
    "Inbox/Questions.md": "# Questions\n\n- Did the safety bicycle win on merit?\n- Who decided the counter height?",
}


def make_notes(home: Path) -> None:
    v = home / "Notes"
    for rel, text in NOTES.items():
        p = v / rel; p.parent.mkdir(parents=True, exist_ok=True); p.write_text(text)
    (v / ".obsidian").mkdir(exist_ok=True)


def make_configs(home: Path) -> None:
    zc = home / ".config/zotero-mcp/config.json"; zc.parent.mkdir(parents=True, exist_ok=True); zc.parent.chmod(0o700)
    zc.write_text(json.dumps({"semantic_search": {
        "embedding_model": "ollama", "embedding_config": {"model_name": "bge-m3", "timeout": 120, "request_batch_size": 32},
        "extraction": {"pdf_max_pages": 2000}, "chunking": {"enabled": True, "chunk_size": 1500, "overlap": 200, "max_chunks_per_item": 2000},
        "update_config": {"auto_update": False}}}, indent=2))
    hc = home / ".config/hoopoe/settings.json"; hc.parent.mkdir(parents=True, exist_ok=True)
    if not hc.exists():
        hc.write_text(json.dumps({"vault_name": "Notes", "sync_dir": str(home / "Sync/Hoopoe")}, indent=2))


def main(home: str) -> None:
    h = Path(home).expanduser().resolve()
    storage = h / "Zotero/storage"
    if storage.exists():
        shutil.rmtree(storage)
    storage.mkdir(parents=True)
    files = make_files(storage)
    make_db(h, files)
    old = __import__("time").time() - 3600   # an hour old: the OCR leaves files written in the last ten minutes alone
    for p in storage.rglob("*"):
        os.utime(p, (old, old))
    make_notes(h)
    make_configs(h)
    print(f"Sample library in {h}: {len(CASES)} items, {sum(len(v) for v in files.values())} attachments, {len(NOTES)} notes")


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "~/hoopoe-bench")
