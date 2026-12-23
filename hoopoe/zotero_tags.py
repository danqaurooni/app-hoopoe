"""Tags Hoopoe keeps on items in your Zotero library, written through the Debug Bridge plugin (Zotero must be running).

    hoopoe_noattachment  the item has no content file in Zotero: no PDF, EPUB or other document, no audio, no video
                         (a web snapshot or a link doesn't count). Until 0.44.37, hoopoe_notext: items the index had
                         no text for, videos and recordings included.
    hoopoe_misread       the item's text, from a document, scores below the lowest text quality (maintenance)

A tag follows what it says: added to the items it fits, taken off those it no longer fits. Only items in My Library
are tagged.

Debug Bridge (https://github.com/retorquere/zotero-better-bibtex/blob/master/test/fixtures/debug-bridge/README.md)
runs JavaScript in Zotero, posted to 127.0.0.1:23119/debug-bridge/execute with the token set in Zotero's Config
Editor (extensions.zotero.debug-bridge.token). Hoopoe takes the token from its settings, else from the
ZOTERO_BRIDGE_TOKEN environment variable, else from an `export ZOTERO_BRIDGE_TOKEN=…` line in ~/.zshrc.
"""
from __future__ import annotations

import json
import os
import re
from urllib.parse import unquote
import urllib.error
import urllib.request
from pathlib import Path

URL = "http://127.0.0.1:23119/debug-bridge/execute"
TAG = "hoopoe_noattachment"
OLD_TAGS = "hoopoe_notext,ibid_notext"   # the tag's earlier names: they come off as the new one goes on


def content_kinds(tok: str) -> dict[str, str]:
    """Every regular item in My Library: "text" if it has a document file (a PDF, an EPUB, any file that isn't audio,
    video or a web page), else "media" if it has an audio or video file, else "none". Web snapshots (an HTML page
    saved with the item) and links to a URL are not content. Read from Zotero's database through the Bridge."""
    js = """
const lib = Zotero.Libraries.userLibraryID;
const all = await Zotero.Items.getAll(lib, false);
const out = {};
for (const it of all) if (it.isRegularItem() && !it.deleted) out[it.key] = 'none';
const byId = new Map(all.map(it => [it.id, it]));
for (const a of all) {
  if (!a.isAttachment() || a.deleted || !a.parentItemID) continue;
  const p = byId.get(a.parentItemID);
  if (!p || !(p.key in out)) continue;
  const ct = (a.attachmentContentType || '').toLowerCase();
  if (a.attachmentLinkMode === Zotero.Attachments.LINK_MODE_LINKED_URL || ct === 'text/html' || ct === 'application/xhtml+xml') continue;
  const kind = (ct.startsWith('audio/') || ct.startsWith('video/')) ? 'media' : 'text';
  if (kind === 'text' || out[p.key] === 'none') out[p.key] = kind;
}
return JSON.stringify(out);
"""
    out = run(js, tok)
    if not isinstance(out, dict):
        raise BridgeError(f"Unexpected answer from your library: {str(out)[:300]}")
    return out


class BridgeError(Exception):
    pass


def token(settings) -> tuple[str, str]:
    """(token, where it came from), or ("", "") when there is none."""
    if t := (settings.get("zotero_bridge_token") or "").strip():
        return t, "Hoopoe's settings"
    if t := os.environ.get("ZOTERO_BRIDGE_TOKEN", "").strip():
        return t, "the environment"
    try:
        for line in (Path.home() / ".zshrc").read_text(encoding="utf-8", errors="replace").splitlines():
            if m := re.match(r"""\s*export\s+ZOTERO_BRIDGE_TOKEN=(['"]?)(.+?)\1\s*$""", line):
                t = m.group(2)
        if t:
            return t, "~/.zshrc"
    except OSError:
        pass
    return "", ""


def run(js: str, tok: str, timeout: float = 600):
    """Run `js` (a function body that returns a JSON string) in Zotero; its answer, decoded."""
    req = urllib.request.Request(URL, data=js.encode("utf-8"), method="POST",
                                 headers={"Authorization": f"Bearer {tok}", "Content-Type": "text/plain"})
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            body = r.read().decode("utf-8", "replace")
    except urllib.error.HTTPError as e:
        detail = e.read().decode("utf-8", "replace")
        # the error itself; the script's stack (file paths inside Zotero's profile) only in the logs
        detail = (detail.split(" anonymous@")[0].split("\n")[0].strip() or "no message")[:300]
        if e.code in (401, 403):
            raise BridgeError("Zotero refused the Debug Bridge token: check it matches extensions.zotero.debug-bridge.token in Zotero's Config Editor.")
        raise BridgeError(f"Zotero's Debug Bridge answered {e.code}: {detail}")
    except urllib.error.URLError:
        raise BridgeError("Zotero isn't answering: is it running, with the Debug Bridge plugin installed?")
    # The answer is the script's return value: our JSON, possibly wrapped once more as a JSON string.
    val = body
    for _ in range(2):
        try:
            val = json.loads(val)
        except (TypeError, ValueError):
            break
        if not isinstance(val, str):
            return val
    m = re.search(r"\{.*\}", body, re.S)
    if m:
        try:
            return json.loads(m.group(0))
        except ValueError:
            pass
    raise BridgeError(f"Unexpected answer from your library: {body[:300]}")


def sync_notext(keys: list[str], tok: str, tag: str = TAG, old: str | None = None) -> dict:
    """Make the tag (hoopoe_noattachment unless renamed) sit on exactly these items (in My Library): {added, removed, missing,
    tagged}. With old (its previous name, or several, comma-separated), those tags come off every item first."""
    js = """
const TAG = %s, OLDS = %s, want = new Set(%s);
const lib = Zotero.Libraries.userLibraryID;
const s = new Zotero.Search({ libraryID: lib });
s.addCondition('tag', 'is', TAG);
const tagged = await s.search();
const r = { added: 0, removed: 0, missing: 0, tagged: 0, renamed: 0 };
const have = new Set();
const before = [];
for (const OLD of OLDS) {
  if (!OLD || OLD === TAG) continue;
  const o = new Zotero.Search({ libraryID: lib }); o.addCondition('tag', 'is', OLD);
  for (const id of await o.search()) before.push([id, OLD]);
}
await Zotero.DB.executeTransaction(async () => {
  for (const [id, OLD] of before) {   // the tag's old names come off
    const it = Zotero.Items.get(id);
    if (it) { it.removeTag(OLD); await it.save({ skipDateModifiedUpdate: true }); r.renamed++; }
  }
  for (const id of tagged) {
    const it = Zotero.Items.get(id);
    if (!it) continue;
    if (want.has(it.key)) { have.add(it.key); continue; }
    it.removeTag(TAG); await it.save({ skipDateModifiedUpdate: true }); r.removed++;
  }
  for (const key of want) {
    if (have.has(key)) continue;
    const it = Zotero.Items.getByLibraryAndKey(lib, key);
    if (!it || !it.isRegularItem()) { r.missing++; continue; }
    it.addTag(TAG); await it.save({ skipDateModifiedUpdate: true }); r.added++;
  }
});
r.tagged = want.size - r.missing;
return JSON.stringify(r);
""" % (json.dumps(tag), json.dumps([t.strip() for t in (old or "").split(",") if t.strip()]), json.dumps(sorted(set(keys))))
    out = run(js, tok)
    if not isinstance(out, dict) or "added" not in out:
        raise BridgeError(f"Unexpected answer from your library: {str(out)[:300]}")
    return out


# An item or its file by key (zotero://select/library/items/KEY, open-pdf…, groups/N…, select/items/N_KEY), or by its
# citekey (zotero://select/items/@citekey, the Better BibTeX form: 2,780 of the links in the researcher's main vault, 0.38.6).
ZOTERO_LINK = re.compile(r"zotero://(?:select|open-pdf|open)/(?:library|groups/\d+)/items/([A-Z0-9]{8})"
                         r"|zotero://select/items/\d+_([A-Z0-9]{8})"
                         r"|zotero://select/(?:library/)?items/@([^\s)\]>\"'?&#/|]+)")


def vault_citations(folders: list[str], skip: tuple = (".obsidian", ".trash")) -> set[str]:
    """The Zotero keys your notes link to with zotero:// (an item, or one of its files: Zotero finds the item), and
    the citekeys, as "@citekey"."""
    keys: set[str] = set()
    for root in folders:
        for d, dirs, files in os.walk(root):
            dirs[:] = [x for x in dirs if x not in skip and not x.startswith(".")]
            for f in files:
                if not f.endswith(".md"):
                    continue
                try:
                    text = Path(d, f).read_text(encoding="utf-8", errors="replace")
                except OSError:
                    continue
                if "zotero://" in text:
                    keys |= {a or b or "@" + unquote(c) for a, b, c in ZOTERO_LINK.findall(text)}
    return keys


def add_tag(keys: list[str], tok: str, tag: str) -> dict:
    """Put the tag on these items (in My Library), never taking it off any: a key of a file or a note stands for its
    item. {added: [keys], had, missing}."""
    js = """
const TAG = %s, keys = %s;
const lib = Zotero.Libraries.userLibraryID;
const r = { added: [], had: 0, missing: 0 };
// "@citekey": the item whose citation key it is (Zotero's own field, else a "Citation Key:" line in Extra).
let cite = null;
if (keys.some(k => k.startsWith("@"))) {
  cite = new Map();
  for (const it of await Zotero.Items.getAll(lib, true)) {
    if (!it.isRegularItem()) continue;
    let ck = "";
    try { ck = it.getField("citationKey") || ""; } catch (e) {}
    if (!ck) { const m = /^Citation Key:\\s*(\\S+)/mi.exec(it.getField("extra") || ""); if (m) ck = m[1]; }
    if (ck) cite.set(ck, it.key);
  }
}
await Zotero.DB.executeTransaction(async () => {
  const seen = new Set();
  for (const key of keys) {
    let it = key.startsWith("@") ? (cite.has(key.slice(1)) ? Zotero.Items.getByLibraryAndKey(lib, cite.get(key.slice(1))) : null)
                                 : Zotero.Items.getByLibraryAndKey(lib, key);
    if (it && !it.isRegularItem() && it.parentItemID) it = Zotero.Items.get(it.parentItemID);
    if (!it || !it.isRegularItem()) { r.missing++; continue; }
    if (seen.has(it.key)) continue; seen.add(it.key);
    if (it.hasTag(TAG)) { r.had++; continue; }
    it.addTag(TAG); await it.save({ skipDateModifiedUpdate: true }); r.added.push(it.key);
  }
});
return JSON.stringify(r);
""" % (json.dumps(tag), json.dumps(sorted(set(keys))))
    out = run(js, tok)
    if not isinstance(out, dict) or "added" not in out:
        raise BridgeError(f"Unexpected answer from your library: {str(out)[:300]}")
    return out
