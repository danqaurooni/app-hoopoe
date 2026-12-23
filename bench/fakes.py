"""Stand-ins for the services Hoopoe talks to, for the test bench (no Zotero, Ollama or Obsidian needed):

  127.0.0.1:11434   Ollama: /api/embed, /api/embeddings, /api/tags, /api/version. Embeddings are hashed bags of words
                    (1024 numbers, like bge-m3): the same words give near vectors, so searches find the right passages,
                    without a model.
  127.0.0.1:23119   Zotero: /connector/ping; the local API's /api/users/0/items, /items/top (q, qmode, tag, itemKey,
                    start, limit, format=json|keys), read from ~/Zotero/zotero.sqlite; /debug-bridge/execute runs the
                    posted JavaScript in Node against a stand-in `Zotero` object over the same database
                    (bench/fake_zotero.mjs), so tagging really changes the database.

    HOME=<bench home> python bench/fakes.py      (Ctrl-C stops both)
"""
from __future__ import annotations

import hashlib
import json
import math
import os
import re
import sqlite3
import subprocess
import threading
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

HERE = Path(__file__).resolve().parent
DB = Path.home() / "Zotero" / "zotero.sqlite"
TOKEN = os.environ.get("BENCH_BRIDGE_TOKEN", "bench-token")
DIM = 1024


# ---------- Ollama ---------------------------------------------------------------------------------------------

def embed(text: str) -> list[float]:
    v = [0.0] * DIM
    words = re.findall(r"\w+", text.lower())
    for w in words + [a + " " + b for a, b in zip(words, words[1:])]:
        h = int.from_bytes(hashlib.blake2b(w.encode(), digest_size=8).digest(), "little")
        v[h % DIM] += 1.0 if (h >> 40) & 1 else -1.0
    n = math.sqrt(sum(x * x for x in v)) or 1.0
    return [x / n for x in v]


class Ollama(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def send(self, obj, code=200):
        b = json.dumps(obj).encode()
        self.send_response(code); self.send_header("Content-Type", "application/json"); self.send_header("Content-Length", str(len(b)))
        self.end_headers(); self.wfile.write(b)

    def do_GET(self):
        if self.path.startswith("/api/tags"):
            return self.send({"models": [{"name": "bge-m3:latest", "model": "bge-m3:latest", "size": 1}]})
        if self.path.startswith("/api/version"):
            return self.send({"version": "0.0.0-bench"})
        self.send({"error": "not found"}, 404)

    def do_HEAD(self):
        self.send_response(200); self.end_headers()

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers.get("Content-Length") or 0)) or b"{}")
        if self.path.startswith("/api/embed"):
            inp = body.get("input", body.get("prompt", ""))
            texts = inp if isinstance(inp, list) else [inp]
            if self.path.startswith("/api/embeddings"):
                return self.send({"embedding": embed(texts[0])})
            return self.send({"model": body.get("model", "bge-m3"), "embeddings": [embed(t) for t in texts]})
        if self.path.startswith("/api/pull") or self.path.startswith("/api/show"):
            return self.send({"status": "success"})
        self.send({"error": "not found"}, 404)


# ---------- Zotero ---------------------------------------------------------------------------------------------

def item_json(con: sqlite3.Connection, row) -> dict:
    iid, key, typ = row
    data = {"key": key, "version": 1, "itemType": typ}
    for name, value in con.execute("SELECT f.fieldName, v.value FROM itemData d JOIN fields f USING (fieldID) "
                                   "JOIN itemDataValues v USING (valueID) WHERE d.itemID = ?", (iid,)):
        data[name] = value.split(" ", 1)[-1] if name == "date" and " " in value else value
    data["creators"] = [{"creatorType": "author", "firstName": f or "", "lastName": l or ""} for f, l in con.execute(
        "SELECT c.firstName, c.lastName FROM itemCreators ic JOIN creators c USING (creatorID) WHERE ic.itemID = ? "
        "ORDER BY ic.orderIndex", (iid,))]
    data["tags"] = [{"tag": t} for (t,) in con.execute("SELECT t.name FROM itemTags it JOIN tags t USING (tagID) WHERE it.itemID = ?", (iid,))]
    data["collections"] = [k for (k,) in con.execute("SELECT c.key FROM collectionItems ci JOIN collections c USING (collectionID) WHERE ci.itemID = ?", (iid,))]
    p = con.execute("SELECT p.key, a.contentType, a.linkMode, a.path FROM itemAttachments a LEFT JOIN items p ON p.itemID = a.parentItemID "
                    "WHERE a.itemID = ?", (iid,)).fetchone()
    if p:
        data.update(parentItem=p[0], contentType=p[1] or "", linkMode={0: "imported_file", 1: "imported_url", 2: "linked_file", 3: "linked_url"}.get(p[2], ""),
                    filename=(p[3] or "").replace("storage:", ""))
    return {"key": key, "version": 1, "library": {"type": "user", "id": 0}, "data": data,
            "meta": {"creatorSummary": data["creators"][0]["lastName"] if data["creators"] else "", "parsedDate": data.get("date", "")}}


def items(query: dict, top: bool) -> list:
    con = sqlite3.connect(f"file:{DB}?mode=ro", uri=True)
    sql = ("SELECT i.itemID, i.key, t.typeName FROM items i JOIN itemTypes t USING (itemTypeID) "
           "WHERE i.itemID NOT IN (SELECT itemID FROM deletedItems)")
    rows = con.execute(sql).fetchall()
    out = []
    for r in rows:
        if top and (r[2] in ("attachment", "note", "annotation")):
            continue
        out.append(item_json(con, r))
    if "itemKey" in query:
        want = set(query["itemKey"].split(","))
        out = [o for o in out if o["key"] in want]
    if query.get("tag"):
        out = [o for o in out if any(t["tag"].lower() == query["tag"].lower() for t in o["data"]["tags"])]
    if query.get("q"):
        q = query["q"].lower()
        def hay(o):
            d = o["data"]
            return " ".join([d.get("title", ""), d.get("date", "")] + [c["firstName"] + " " + c["lastName"] for c in d.get("creators", [])]).lower()
        out = [o for o in out if all(w in hay(o) for w in q.split())]
    start, limit = int(query.get("start", 0)), int(query.get("limit", 25))
    out = out[start:start + limit]
    con.close()
    if query.get("format") == "keys":
        return [o["key"] for o in out]
    if query.get("format") == "versions":   # pyzotero's item_versions(): {key: version}
        return {o["key"]: 1 for o in out}
    return out


def bridge(js: str) -> tuple[int, str]:
    p = subprocess.run(["node", str(HERE / "fake_zotero.mjs"), str(DB)], input=js, capture_output=True, text=True, timeout=300)
    if p.returncode != 0:
        return 500, "debug-bridge failed: " + (p.stderr.strip().splitlines() or ["?"])[-1]
    return 200, p.stdout


class Zotero(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def send(self, body, code=200, ctype="application/json"):
        b = (body if isinstance(body, str) else json.dumps(body)).encode()
        self.send_response(code); self.send_header("Content-Type", ctype); self.send_header("Content-Length", str(len(b)))
        self.end_headers(); self.wfile.write(b)

    def do_GET(self):
        u = urllib.parse.urlparse(self.path)
        q = {k: v[-1] for k, v in urllib.parse.parse_qs(u.query).items()}
        if u.path.startswith("/connector/ping"):
            return self.send("Zotero is running", ctype="text/plain")
        m = re.match(r"^/api/users/0/items(/top)?$", u.path)
        if m:
            res = items(q, bool(m.group(1)))
            if q.get("format") == "versions":
                return self.send(items({**q, "limit": 100000}, bool(m.group(1))))
            return self.send("\n".join(res) if q.get("format") == "keys" else res, ctype="text/plain" if q.get("format") == "keys" else "application/json")
        m = re.match(r"^/api/users/0/items/([A-Z0-9]{8})(/children)?$", u.path)
        if m:
            allit = items({"limit": 10000}, False)
            if m.group(2):
                return self.send([o for o in allit if o["data"].get("parentItem") == m.group(1)])
            hit = [o for o in allit if o["key"] == m.group(1)]
            return self.send(hit[0] if hit else {"error": "not found"}, 200 if hit else 404)
        self.send({"error": "not found"}, 404)

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0)).decode()
        if self.path.startswith("/connector/ping"):
            return self.send("Zotero is running", ctype="text/plain")
        if self.path.startswith("/debug-bridge/execute"):
            if self.headers.get("Authorization") != f"Bearer {TOKEN}":
                return self.send("unauthorized", 401, "text/plain")
            code, out = bridge(body)
            return self.send(out, code, "text/plain")
        self.send({"error": "not found"}, 404)


def main():
    servers = [ThreadingHTTPServer(("127.0.0.1", 11434), Ollama), ThreadingHTTPServer(("127.0.0.1", 23119), Zotero)]
    for s in servers:
        threading.Thread(target=s.serve_forever, daemon=True).start()
    print(f"bench fakes: Ollama on 11434, Zotero on 23119 (database {DB}, Debug Bridge token {TOKEN})", flush=True)
    try:
        threading.Event().wait()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
