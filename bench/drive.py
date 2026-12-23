"""Drive the bench's server from the command line, the way the app would.

    python bench/drive.py update            start an Update, wait, print each step and the log's warnings
    python bench/drive.py settings K=V …    change Corpus settings (Settings → Corpus keys)
    python bench/drive.py search "words"    search the library as the AI model would
    python bench/drive.py tags              each item's tags in the bench's zotero.sqlite
"""
import json
import os
import sqlite3
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

BASE = f"http://127.0.0.1:{os.environ.get('BENCH_PORT', '8790')}"
H = {"x-hoopoe-token": os.environ.get("BENCH_TOKEN", "bench"), "content-type": "application/json"}


def api(path, body=None, method=None):
    req = urllib.request.Request(BASE + path, data=json.dumps(body).encode() if body is not None else None, headers=H,
                                 method=method or ("POST" if body is not None else "GET"))
    with urllib.request.urlopen(req, timeout=600) as r:
        t = r.read().decode()
    try:
        return json.loads(t)
    except ValueError:
        return t


def update():
    try:
        api("/api/maintenance/update", {})
    except urllib.error.HTTPError as e:   # one already running (the app starts one at launch): wait for it
        print("An update was already running; waiting for it.")
    while True:
        time.sleep(3)
        m = api("/api/maintenance")
        if not m.get("job") or m["job"].get("finished"):
            break
    h = m["history"][0]
    print(f"Update: {h.get('result')}")
    for s in h["stages"]:
        print(f"  {s['status'][:8]:<8} {s['name'][:40]:<40} {(s.get('message') or '')[:140]}")
    log = api(f"/api/maintenance/log/{h['id']}")
    bad = [l for l in str(log).splitlines() if any(w in l.lower() for w in ("error", "warning", "failed", "missing", "traceback", "couldn't", "!"))]
    if bad:
        print("Log lines to look at:"); print("\n".join("  " + l[:200] for l in bad[:40]))


def main(a):
    if not a or a[0] == "update":
        update()
    elif a[0] == "settings":
        for kv in a[1:]:
            k, v = kv.split("=", 1)
            print(k, api("/api/index/settings", {"key": k, "value": v}).get("output", "")[:100])
    elif a[0] == "search":
        print(json.dumps(api("/api/search?" + urllib.parse.urlencode({"q": a[1]})), indent=1)[:3000])
    elif a[0] == "tags":
        con = sqlite3.connect(Path.home() / "Zotero/zotero.sqlite")
        for k, t in con.execute("SELECT i.key, group_concat(t.name, ', ') FROM itemTags x JOIN items i USING (itemID) JOIN tags t USING (tagID) GROUP BY i.key"):
            print(f"  {k}: {t}")


if __name__ == "__main__" and sys.argv[1:2] != ["ask"]:
    import urllib.parse
    main(sys.argv[1:])


def ask(q: str) -> None:
    """Ask a question (the test engine answers: it searches, reads the first hit and lists what it found)."""
    req = urllib.request.Request(BASE + "/api/ask", data=json.dumps({"question": q}).encode(), headers=H, method="POST")
    with urllib.request.urlopen(req, timeout=600) as r:
        for line in r:
            line = line.decode().strip()
            if not line.startswith("data:"):
                continue
            ev = json.loads(line[5:])
            t = ev.get("type")
            if t in ("text", "done"):
                print(f"  {t}: {(ev.get('text') or ev.get('answer') or '')[:300]}")
                if t == "done":
                    print("  sources:", [(s.get("key"), s.get("pages")[:4]) for s in (ev["run"].get("sources") or [])][:12])
            elif t not in ("delta",):
                print(f"  {t}: {json.dumps({k: v for k, v in ev.items() if k != 'type'}, ensure_ascii=False)[:240]}")


if __name__ == "__main__" and sys.argv[1:2] == ["ask"]:
    ask(sys.argv[2])
