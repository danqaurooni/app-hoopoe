"""Updating the index: OCR of scanned PDFs, then zotero-mcp's incremental update (with the files changed since the
last update cleared first, so they're read again), then the notes and websites indexes, a new version, and a
fresh copy for Hoopoe to search."""
from __future__ import annotations

import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import unicodedata
from pathlib import Path

from . import conf_dir, ev, prog, say, zmcp
from .conf import load


# ---------- OCR ----------

def _lock(state: Path) -> bool:
    """Take the OCR lock (a file with our PID); False if another live run holds it."""
    state.mkdir(parents=True, exist_ok=True)
    lock = state / "lock"
    if lock.is_file():
        try:
            pid = int(lock.read_text().strip() or 0)
            os.kill(pid, 0)
            if pid != os.getpid():
                say(f"Another OCR run is active (PID {pid}). Skipping OCR.")
                return False
        except (ValueError, ProcessLookupError, PermissionError, OSError):
            pass
    lock.write_text(str(os.getpid()))
    return True


def _pdf_pages_chars(f: Path) -> tuple[int, int]:
    pages = 0
    try:
        out = subprocess.run(["pdfinfo", str(f)], capture_output=True, text=True, timeout=120).stdout
        for line in out.splitlines():
            if line.startswith("Pages:"):
                pages = int(line.split()[1])
    except (OSError, ValueError, subprocess.TimeoutExpired):
        pass
    try:
        text = subprocess.run(["pdftotext", "-q", str(f), "-"], capture_output=True, timeout=300).stdout
        chars = len(b"".join(text.split()))
    except (OSError, subprocess.TimeoutExpired):
        chars = 0
    return pages, chars


def _pdfs(root: Path, settle_minutes: int = 10):
    """Every PDF under `root`, skipping hidden folders (a plugin's trash) and files written in the last minutes."""
    now = time.time()
    for d, dirs, files in os.walk(root):
        dirs[:] = [x for x in dirs if not x.startswith(".")]
        for f in files:
            if f.lower().endswith(".pdf"):
                p = Path(d) / f
                try:
                    if now - p.stat().st_mtime > settle_minutes * 60:
                        yield p
                except OSError:
                    continue


# The languages Apple's OCR reads, in Tesseract's codes (the plugin takes those): Latin scripts and a few others. Others
# in OCR_LANGS (fas, say) are left out for Apple; Tesseract still has them.
APPLE_LANGS = {"eng", "fra", "deu", "ita", "spa", "por", "nld", "dan", "nor", "swe", "fin", "pol", "ces", "ron", "hrv",
               "slk", "slv", "tur", "ind", "msa", "vie", "rus", "ukr", "chi_sim", "chi_tra", "jpn", "kor", "tha", "ara"}


def ocr_command(c: dict, src: str, dest: str, force: bool = False, deskew: bool = True) -> tuple[list[str], str]:
    """The command that gives a scanned PDF its text layer, and which engine it uses. Apple's (0.41: the Vision
    framework through the ocrmypdf-appleocr plugin; much better than Tesseract on English scans) when it's chosen
    and installed; else Tesseract's. `force`: read every page again, over text an earlier OCR left (a redo). Skewed
    scans are straightened first (--deskew, 0.41.1)."""
    import importlib.util
    langs = [x for x in c["OCR_LANGS"].split("+") if x]
    mode = ["--force-ocr"] if force else ["--skip-text"]
    here = importlib.util.find_spec("ocrmypdf") is not None
    if c.get("OCR_ENGINE", "apple") == "apple" and here and importlib.util.find_spec("ocrmypdf_appleocr"):
        al = [x for x in langs if x in APPLE_LANGS] or ["eng"]
        # No --plugin: the plugin registers itself with ocrmypdf (an entry point), and naming it again made every
        # Apple OCR fail at once ("Plugin already registered under a different name", 0.41.0–0.42.9). Installed, it
        # is the engine ocrmypdf picks.
        return ([sys.executable, "-m", "ocrmypdf", "-q", "-l", "+".join(al), *mode,
                 *(["--deskew"] if deskew else []), "--output-type", "pdf", src, dest], "Apple")
    # Tesseract: named, since with Apple's plugin installed ocrmypdf would otherwise pick Apple's.
    base = [sys.executable, "-m", "ocrmypdf", "--ocr-engine", "tesseract"] if here else ["ocrmypdf"]
    return ([*base, "-q", "-l", c["OCR_LANGS"], *mode, *(["--deskew"] if deskew else []), "--output-type", "pdf", src, dest], "Tesseract")


def run_ocr(c: dict, src: str, dest: str, force: bool = False) -> bool:
    """OCR one PDF into dest; straightened first, and if that step fails, without it. A failure says why in the log
    (ocrmypdf's last lines; 0.42.6: until then nothing said why)."""
    why = ""
    for deskew in (True, False):
        p = subprocess.run(ocr_command(c, src, dest, force, deskew)[0], capture_output=True, text=True)
        if p.returncode == 0 and os.path.getsize(dest) > 0:
            return True
        # (a dump of data under the message, "{'ocrmypdf.builtin_plugins…': <module…", says nothing: left out)
        lines = [ln.strip() for ln in (p.stderr or p.stdout or "").splitlines() if ln.strip() and ln.strip()[0] not in "{[<"]
        # The line that names the error (a traceback's last line starts "SomethingError:"), not the tail of a long one
        err = [ln for ln in lines if re.match(r"^[\w.]*(Error|Exception)\b", ln) or ln.lower().startswith(("error", "ocrmypdf:"))]
        why = ((err[-1] if err else lines[-1] if lines else "")[:300] + f" (exit {p.returncode})").strip()
    say(f"    OCR failed: {why}")
    return False


REDO_BUDGET = 30 * 60   # seconds an update spends redoing garbled PDFs; the rest waits for the next update


def redo_garbled(c: dict, root: Path, state: Path, lists: dict) -> dict:
    """The PDFs read before with Tesseract (or whose OCR failed) that Hoopoe judges garbled, read again with Apple's
    engine: from the original scan where one was kept (BACKUP_DIR), else over the old text (--force-ocr). The new
    reading is kept only if it scores better; each PDF is tried once. Scores are kept (ocr-quality.json)."""
    from . import ocr_quality as oq
    out = {"scored": 0, "redone": 0, "better": 0, "left": 0, "redo_failed": 0}
    if ocr_command(c, "", "")[1] != "Apple" or not oq._words():
        return out
    q = oq.load(state)
    # Also the PDFs judged to have text (100 characters a page or more), scored once since 0.43.2: a scan whose
    # pages carry only a publisher's line ("This content downloaded from … All use subject to JSTOR Terms") has
    # enough characters to pass, and was never read.
    files = [ln for n in ("done", "failed", "hastext") for ln in lists[n].read_text(encoding="utf-8", errors="replace").splitlines() if ln]
    t0 = time.monotonic()
    for path in dict.fromkeys(files):
        f = Path(path)
        e = q.get(path) or {}
        # (a try before 0.43.2 didn't read the pages that had text: tried again once, every page)
        # Tried once is tried (0.44.39: a reading that scored 0%, or one that failed, counted as never tried, since
        # 0.0 and None are false, so the same scans, Persian ones Apple's engine can't read, were read again every update)
        if not f.exists() or e.get("engine") == "apple" or ("tried_apple" in e and "forced" in e) \
                or any(part.startswith(".") for part in f.parts[:-1]):   # hidden folders (.zotero-watch-trash) aren't read
            continue
        if "score" not in e or e.get("v") != 2:   # scored again since 0.43.2 (a page of hardly any words is no text)
            if time.monotonic() - t0 > REDO_BUDGET:
                out["left"] += 1
                continue
            sc, nw = oq.pdf_score(f)
            q[path] = e = {**e, "score": sc, "words": nw, "engine": e.get("engine", "tesseract"), "v": 2}
            out["scored"] += 1
        if e.get("score") is None or e["score"] >= oq.LOW:
            continue
        if time.monotonic() - t0 > REDO_BUDGET:
            out["left"] += 1
            continue
        try:
            rel = f.relative_to(root)
        except ValueError:
            rel = Path(f.name)
        orig = Path(c["BACKUP_DIR"]) / rel if c.get("BACKUP_DIR") else None
        # Every page read again, from the kept original where there is one (0.43.2: the original was read with
        # --skip-text, which leaves alone every page that already has text, so a scan with a poor text layer came
        # back unchanged, "61% → 61%", in two seconds).
        src, force = (orig, True) if orig and orig.exists() else (f, True)
        fd, tmp = tempfile.mkstemp(prefix="hoopoe-ocr.", suffix=".pdf")
        os.close(fd)
        say(f"  Reading again with Apple's OCR ({round(e['score'] * 100)}% of words read): {rel}")
        ev("ocr", "progress", f"Reading again: {f.name}")
        ok = run_ocr(c, str(src), tmp, force)
        new, nw = oq.pdf_score(tmp) if ok else (None, 0)
        out["redone"] += 1
        out["redo_failed"] += 0 if ok else 1
        if ok and new is not None and new > e["score"] + 0.02:
            if c.get("BACKUP_ENABLED") == "yes" and orig and not orig.exists():   # a file never OCR'd before: kept first
                orig.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(f, orig)
            shutil.move(tmp, f)
            q[path] = {"score": new, "words": nw, "engine": "apple", "was": e["score"]}
            out["better"] += 1
            say(f"    {round(e['score'] * 100)}% → {round(new * 100)}%")
        else:
            Path(tmp).unlink(missing_ok=True)
            if ok:
                say(f"    {round(e['score'] * 100)}% → {round(new * 100) if new is not None else '?'}%: kept as it was")
            q[path] = {**e, "tried_apple": round(new, 3) if new is not None else None, "forced": ok, **({} if ok else {"failed": True})}
        oq.save(state, q)
    oq.save(state, q)
    return out


def ocr(dry: bool = False, limit: int = 0) -> int:
    c = load()
    # A missing tool is the step's warning, not a line only the log shows (0.44.47: the Log said "done", with nothing)
    for tool in ("pdftotext", "pdfinfo"):
        if not shutil.which(tool):
            print(f"Missing {tool}. Run: {prog()} index setup")
            ev("ocr", "failed", f"OCR is on, but {tool} isn't installed: run {prog()} index setup")
            return 1
    engine = ocr_command(c, "", "")[1]
    import importlib.util   # ocrmypdf as a module of this Python counts too: ocr_command runs it that way
    if engine == "Tesseract" and not (importlib.util.find_spec("ocrmypdf") or shutil.which("ocrmypdf")):
        print(f"Missing ocrmypdf. Run: {prog()} index setup")
        ev("ocr", "failed", f"OCR is on, but ocrmypdf isn't installed: run {prog()} index setup")
        return 1
    if engine == "Tesseract" and c.get("OCR_ENGINE", "apple") == "apple":
        say("Apple's OCR isn't installed here (ocrmypdf-appleocr): Tesseract instead. Run: hoopoe update")
    root = Path(c["PDF_DIR"])
    if not root.is_dir():
        print(f"PDF_DIR not found: {root}  ({prog()} index set PDF_DIR /path)")
        return 1
    state = Path(c["STATE_DIR"])
    if not _lock(state):
        ev("ocr", "skipped", "Another OCR run is active")
        return 0
    try:
        lists = {n: state / f"{n}.txt" for n in ("done", "failed", "hastext")}
        for p in lists.values():
            p.touch()
        known = set()
        for p in lists.values():
            known |= set(p.read_text(encoding="utf-8", errors="replace").splitlines())
        checked = cand = pages_tot = bytes_tot = processed = nok = nbad = 0
        backup = c["BACKUP_ENABLED"] == "yes"
        say(f"OCR {'dry run' if dry else 'run'} in {root} ({engine}, languages {c['OCR_LANGS']}, backups {c['BACKUP_ENABLED']})")
        ev("ocr", "start", "Checking new PDFs for missing text")
        for f in _pdfs(root):
            if str(f) in known:
                continue
            checked += 1
            if checked % 200 == 0:
                say(f"  checked {checked} new PDFs, {cand} scanned so far")
            pages, chars = _pdf_pages_chars(f)
            if pages > 0 and chars // pages >= 100:
                with open(lists["hastext"], "a", encoding="utf-8") as h:
                    h.write(f"{f}\n")
                continue
            cand += 1
            pages_tot += pages
            bytes_tot += f.stat().st_size
            rel = f.relative_to(root)
            if dry:
                print(f"  SCANNED {pages}p  {rel}")
                continue
            if limit and processed >= limit:
                break
            processed += 1
            if backup:
                dest = Path(c["BACKUP_DIR"]) / rel
                dest.parent.mkdir(parents=True, exist_ok=True)
                if not dest.exists():
                    shutil.copy2(f, dest)
            fd, tmp = tempfile.mkstemp(prefix="hoopoe-ocr.", suffix=".pdf")
            os.close(fd)
            say(f"  OCR {pages}p  {rel}")
            ev("ocr", "progress", f"OCR {pages}p {f.name}", done=nok, failed=nbad)
            # Every page (--force-ocr, 0.43.2): a scan with a line of text on each page (a publisher's "Downloaded
            # from …") has under 100 characters a page, so it's read; but --skip-text then left every page alone.
            if run_ocr(c, str(f), tmp, force=True):
                shutil.move(tmp, f)
                from . import ocr_quality as oq   # how well it was read (0.41.1)
                sc, nw = oq.pdf_score(f)
                q = oq.load(state)
                q[str(f)] = {"score": sc, "words": nw, "engine": engine.lower(), "v": 2}
                oq.save(state, q)
                with open(lists["done"], "a", encoding="utf-8") as h:
                    h.write(f"{f}\n")
                nok += 1
            else:
                Path(tmp).unlink(missing_ok=True)
                with open(lists["failed"], "a", encoding="utf-8") as h:
                    h.write(f"{f}\n")
                nbad += 1
                say(f"  FAILED {rel}")
        if dry:
            say(f"Dry run: {cand} scanned PDFs, {pages_tot} pages, {bytes_tot // 1048576} MB. Nothing changed.")
        else:
            from . import ocr_quality as oq
            r = redo_garbled(c, root, state, lists)
            later = f", {r['left']} left for the next update" if r["left"] else ""
            # (garbled PDFs are read again only with Apple's engine: with Tesseract there's nothing to report)
            redo = (f"; {r['redone']} garbled read again ({r['better']} better, {r['redo_failed']} couldn't be read){later}"
                    if ocr_command(c, "", "")[1] == "Apple" else "")
            pl = lambda n, w: f"{n} {w}{'' if n == 1 else 's'}"
            summary = f"{pl(nok, 'PDF')} read" + (f", {nbad} failed" if nbad else "") + f"; {pl(checked, 'new PDF')} checked"
            say(f"OCR finished: {summary}{redo}.")
            ev("ocr", "done", summary, done=nok, failed=nbad, checked=checked,
               redone=r["redone"], better=r["better"], left=r["left"], redo_failed=r["redo_failed"])
        return 0
    finally:
        (state / "lock").unlink(missing_ok=True)


# ---------- the update ----------

def files_snapshot(root: Path, new: Path, old: Path) -> list[str]:
    """Write the PDFs under `root` with their date and size to `new`; return those changed since `old`."""
    cur = {}
    for d, dirs, files in os.walk(root):
        dirs[:] = [x for x in dirs if not x.startswith(".")]
        for f in files:
            if f.lower().endswith(".pdf") and not f.startswith("."):
                p = os.path.join(d, f)
                try:
                    st = os.stat(p)
                except OSError:
                    continue
                cur[p] = (st.st_mtime_ns, st.st_size)
    prev = {}
    if old.exists():
        for line in old.read_text(encoding="utf-8").splitlines():
            try:
                m, sz, p = line.split("\t", 2)
                prev[p] = (int(m), int(sz))
            except ValueError:
                pass
    new.write_text("".join(f"{m}\t{sz}\t{p}\n" for p, (m, sz) in sorted(cur.items())), encoding="utf-8")
    return [p for p, v in cur.items() if p in prev and prev[p] != v]


def library_state() -> str | None:
    """A fingerprint of the Zotero library: how many items and when the latest changed, what's in the trash, and how
    much text Zotero has indexed. The same as at the last update, with no file changed: nothing for zotero-mcp to do.
    (Hoopoe's own tags are saved without touching an item's date, so they don't count.) None if it can't be read."""
    try:
        import json
        from zotero_mcp.local_db import LocalZoteroReader
        with LocalZoteroReader() as r:
            con = r._get_connection()
            q = lambda sql: list(con.execute(sql).fetchone())
            return json.dumps([q("SELECT COUNT(*), MAX(dateModified) FROM items"), q("SELECT COUNT(*) FROM deletedItems"),
                               q("SELECT COUNT(*), SUM(indexedChars), SUM(indexedPages) FROM fulltextItems")])
    except Exception:
        return None


def text_quality(c: dict) -> None:
    """How well the index's text reads, over every item (0.42.6): the share of words that are words in each item's
    first passages (pdf_text), its median, and how many items fall below the Misread threshold. Until then the update
    gave the median of the few PDFs its OCR had touched, which said nothing about the library."""
    try:
        from . import compact, pdf_text
        db = compact.index_dir() / "chroma.sqlite3"
        per = pdf_text.item_quality(str(db))
    except Exception as e:
        say(f"Text quality: couldn't measure ({type(e).__name__}: {e})")
        return
    if not per:
        return
    vals = sorted(per.values())
    below = misread_below(c)
    low = sum(v < below for v in vals)
    med = round(vals[len(vals) // 2] * 100)
    say(f"Text quality: {med}% of words read (median of {len(vals)} items); {low} below {round(below * 100)}%")
    ev("quality", "done", "", median=med, items=len(vals), below=low, threshold=round(below * 100))
    try:
        import json
        (conf_dir() / "text-quality.json").write_text(json.dumps({"median": med, "items": len(vals), "below": low,
                                                                  "threshold": round(below * 100), "at": time.time()}), encoding="utf-8")
    except OSError:
        pass


def misread_below(c: dict) -> float:
    """MISREAD_BELOW, in % (Model menu; 92 by default), as a share."""
    try:
        return min(max(float(c.get("MISREAD_BELOW", "92")), 50.0), 100.0) / 100
    except ValueError:
        return 0.92


def reread_misread(c: dict) -> int:
    """The items whose indexed text pdf-inspector misread (tables of single words, words run together), cleared so this
    update reads them again, now the better of its reading and pdfium's (pdf_text). Once per threshold: the marker
    keeps the threshold it ran at, so a change in the Model menu looks again. Returns how many."""
    marker = conf_dir() / "pdftext.done"
    below = misread_below(c)
    try:
        done = marker.read_text(encoding="utf-8").split()
        if len(done) > 1 and abs(float(done[1]) - below) < 1e-6:
            return 0
    except (OSError, ValueError):
        pass
    from . import compact, pdf_text
    db = compact.index_dir() / "chroma.sqlite3"
    if not db.exists():
        return 0
    say(f"Looking for PDFs whose text was misread (below {round(below * 100)}% of words read): sampling passages from the body of every item")
    try:
        bad = pdf_text.misread_items(str(db), below=below)
    except Exception as e:
        say(f"  couldn't look ({type(e).__name__}: {e}); it will look again next update")
        return 0
    if bad:
        try:
            zmcp._reset(zmcp._client(), sorted(bad))
        except Exception as e:
            say(f"  couldn't clear them ({type(e).__name__}: {e}); it will look again next update")
            return 0
        worst = sorted(bad.items(), key=lambda kv: kv[1])[:10]
        say(f"  {len(bad)} item(s) misread, read again in this update; the worst: "
            + ", ".join(f"{k} ({round(v * 100)}%)" for k, v in worst))
    marker.write_text(f"{len(bad)} {below}", encoding="utf-8")
    ev("index", "progress", f"{len(bad)} misread PDFs to read again")
    return len(bad)


def update() -> int:
    """zotero-mcp re-reads an item only when its Zotero record changes. A PDF rewritten in place (OCR, a replaced or
    edited file) changes neither, so its old text (or its "extraction failed" mark) would stay for ever. Before
    updating, the items whose files changed since the last update are cleared; zotero-mcp then reads them again.

    Continuing (HOOPOE_CONTINUE=1: Hoopoe's Continue after a pause or an interruption): the run that stopped did the
    clearing (its file list stays in files.manifest.pending until an update finishes), so it isn't repeated:
    zotero-mcp indexes what that run cleared or hadn't reached, and skips what it finished."""
    c = load()
    cd = conf_dir()
    cd.mkdir(parents=True, exist_ok=True)
    manifest, pending = cd / "files.manifest", cd / "files.manifest.pending"
    tmp = cd / "files.manifest.pending.tmp"
    state_path, state = cd / "library.state", library_state()
    quiet = False   # nothing changed in the library since the last update: zotero-mcp isn't run (0.38.8)
    if os.environ.get("HOOPOE_CONTINUE") == "1" and pending.exists():
        say("Continuing the update that stopped: what it finished is kept")
    else:
        pending.unlink(missing_ok=True)
        tmp.unlink(missing_ok=True)
        changed = files_snapshot(Path(c["PDF_DIR"]), tmp, manifest)
        cleared = True
        try:
            if manifest.exists():
                if changed:
                    say(f"{len(changed)} PDF(s) changed since the last update; clearing their items so they're re-read")
                    n, found, given = zmcp.reset_files(changed)
                    print(f"  cleared {n} item(s) for {found} changed file(s); {given - found} file(s) aren't attached to any item")
            else:
                say("First update with change tracking: retrying items whose extraction failed, and OCR'd files")
                done = Path(c["STATE_DIR"]) / "done.txt"
                if done.exists():
                    changed += [x for x in done.read_text(encoding="utf-8").splitlines() if x]
                if changed:
                    zmcp.reset_files(changed)
                print(f"  cleared {zmcp.reset_failed()} item(s) marked 'extraction failed'; the update retries them")
        except Exception as e:
            cleared = False
            say(f"WARNING: could not clear the changed items ({e}); they'll be tried again next update")
        # Kept as pending only once the clearing is done: a run stopped halfway through it starts over next time.
        if cleared:
            os.replace(tmp, pending)
        else:
            tmp.unlink(missing_ok=True)
        partial = 0
        if c["WHOLE_TEXT"] == "yes":
            try:
                n = partial = zmcp.reset_partial()
                if n:
                    print(f"  {n} item(s) that Zotero indexed only in part will be read whole")
            except Exception as e:
                say(f"WARNING: couldn't look for books your library indexed only in part ({e})")
        # Asked for once (Hoopoe: "Retry the items that gave no text"): failed items are tried again in this update.
        if os.environ.get("HOOPOE_RETRY_FAILED") == "1":
            try:
                print(f"  cleared {zmcp.reset_failed()} item(s) marked 'extraction failed'; the update retries them")
            except Exception as e:
                say(f"WARNING: couldn't clear the 'failed' marks ({e})")
        misread = reread_misread(c)
        quiet = (bool(state) and manifest.exists() and not changed and not partial and not misread
                 and os.environ.get("HOOPOE_RETRY_FAILED") != "1"
                 and state_path.exists() and state_path.read_text(encoding="utf-8") == state)
    if quiet:
        say("Nothing has changed in your library since the last update: the Corpus is up to date")
        ev("index", "done", "Nothing changed in your library since the last update", unchanged=True)
        if pending.exists():
            os.replace(pending, manifest)
        from . import notes, web
        if c["NOTES_ENABLED"] == "yes":
            notes.update()
        web.update()
        if c["COMPACT"] == "yes":
            from . import compact
            compact.compact(when_worth=True, publish=True)
        return 0
    say("Index update")
    ev("index", "start", "Index update")
    try:
        import importlib.metadata as md
        v = md.version("zotero-mcp-server")
        if tuple(int(x) for x in re.findall(r"\d+", v)[:2]) >= (0, 18):
            say(f"WARNING: zotero-mcp {v} labels passages in a way Hoopoe doesn't read yet: text quality, misread tags and "
                "the list of items with no text will come up empty. Go back to 0.17 with "
                "uv tool install --force 'zotero-mcp-server[semantic,pdf]<0.18'")
    except Exception:
        pass
    rc = zmcp.update(["--fulltext"], c["WHOLE_TEXT"] == "yes")
    if rc != 0:
        say(f"Index update stopped (exit {rc}); Continue carries on from here, Start over checks every file again")
        ev("index", "failed", f"Index update stopped (exit {rc})")
        return rc
    if pending.exists():
        os.replace(pending, manifest)
    if state:   # as it was when this update read the library: a change made meanwhile is caught next time
        state_path.write_text(state, encoding="utf-8")
    try:
        for ln in zmcp.textless_report():
            say(ln)
    except Exception as e:
        say(f"(Couldn't list the items with no text: {e})")
    text_quality(c)
    ev("index", "done", "Corpus updated")
    from . import notes, snapshot, web
    if c["NOTES_ENABLED"] == "yes":
        notes.update()
    web.update()
    if c["COMPACT"] == "yes":   # the room deleted passages take, given back (when there's enough of it)
        from . import compact
        compact.compact(when_worth=True, publish=False)
    if snapshot.stamp() == 0:
        snapshot.publish()
    return 0


def scheduled() -> int:
    """What an update from Hoopoe runs: OCR (where it's on), then the update."""
    print(f"===== {time.strftime('%F %T')} scheduled run =====", flush=True)
    if load()["OCR_ENABLED"] == "yes":
        ocr()
    else:
        ev("ocr", "skipped", "OCR is off on this Mac")
    rc = update()
    print(f"===== {time.strftime('%F %T')} scheduled run done =====", flush=True)
    return rc


def rebuild(confirmed: bool = False) -> int:
    print("This re-embeds the whole library from scratch. On a large library it takes days.")
    if not confirmed and input("Rebuild now? [y/N]: ").strip().lower() not in ("y", "yes"):
        print("Cancelled.")
        return 0
    rc = zmcp.update(["--fulltext", "--force-rebuild"], load()["WHOLE_TEXT"] == "yes")
    if rc == 0:
        from . import snapshot
        if snapshot.stamp() == 0:
            snapshot.publish()
    return rc


def retry_failed(confirmed: bool = False) -> int:
    print("Items whose text extraction failed are retried only when their Zotero record changes.")
    print("This clears the 'failed' mark on all of them, then updates. Those that still have no text are marked again.")
    if not confirmed and input("Retry them now? [Y/n]: ").strip().lower() not in ("", "y", "yes"):
        return 0
    try:
        print(f"  cleared {zmcp.reset_failed()} item(s) marked 'extraction failed'; the update retries them")
    except Exception as e:
        print(f"  {e}")
        return 1
    return zmcp.update(["--fulltext"], load()["WHOLE_TEXT"] == "yes")


def list_failed() -> int:
    try:
        rows = zmcp.list_failed()
    except Exception as e:
        print(f"  error: {e}")
        return 1
    print(f"{len(rows)} item(s) marked 'extraction failed':")
    for k, t in rows:
        print(f"  {k}  {t}")
    print("Usual causes: a scanned PDF with no text layer (OCR fixes it), an attachment that isn't a PDF, or an unreadable or encrypted file.")
    print(f"Retry all of them: {prog()} index retry-failed")
    return 0


# normalize helper kept for callers that compare paths the way zotero-mcp stores them
def norm(p: str) -> str:
    return unicodedata.normalize("NFC", os.path.realpath(p))
