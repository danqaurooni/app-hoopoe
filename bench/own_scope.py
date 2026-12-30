"""A conversation's own scope (hoopoe/scope.py), changed as the scope menu changes it, and what the next question can reach
(0.44.68). Needs the bench running (bench/run.sh).

    python3 bench/own_scope.py
"""
import json, sqlite3, time, urllib.request
from pathlib import Path
import os

U, H = "http://127.0.0.1:8790", {"X-Hoopoe-Token": "bench", "Content-Type": "application/json"}
Q = "Were the designs of the bicycle and the engine treated alike?"
bad = 0


def api(path, body=None, method=None):
    r = urllib.request.Request(U + path, None if body is None else json.dumps(body).encode(), H, method=method or ("GET" if body is None else "POST"))
    raw = urllib.request.urlopen(r, timeout=120).read().decode()
    return json.loads(raw) if raw[:1] in "[{" else raw


def check(what, ok, got=""):
    global bad
    bad += not ok
    print(("ok   " if ok else "FAIL ") + what + ("" if ok else f"   got: {got}"))


L = [{"type": "library"}, {"type": "vault"}]
cid = api("/api/conversations", {"title": "Own scope check", "description": "", "context": L, "controls": {}})["id"]
P = f"/api/conversations/{cid}"
ctx = lambda: next(c for c in api("/api/conversations") if c["id"] == cid)["context"]
view = lambda: api("/api/scope", {"context": ctx(), "conversation": cid})
menu = lambda q="", **k: api("/api/scope/menu", {"context": ctx(), "q": q, **k})
def do(**k):
    api(P, {"context": api("/api/scope/change", {"context": ctx(), "conversation": cid, **k})["context"]}, "PATCH"); return view()
def ask():
    raw = api("/api/ask", {"question": Q, "conversation_id": cid, "context": ctx()})
    done = next(e for e in (json.loads(l[5:]) for l in raw.splitlines() if l.startswith("data:")) if e.get("type") == "done")
    return {s["key"] for s in done["run"]["sources"]}
said = lambda: next(m["run"] for m in reversed(api(P + "/messages")) if m["role"] == "user")
ops = lambda v: [(o[0], o[3]) for o in v["ops"]]

v = view(); N = v["n"]
check("starts as the whole library and the notebooks", [t["name"] for t in v["terms"]] == ["Whole library", "Notebooks"] and not v["edited"] and N > 5, v)
rows = menu()
check("the menu: the notebooks, the web, the library, its tags", [r["kind"] for r in rows][:4] == ["notebook", "web", "all", "tag"] and {r["kind"] for r in rows[3:]} == {"tag"}, rows)
check("  all in but the web", [r["name"] for r in rows if r["state"] != "in"] == ["Web"], rows)
BOOK = rows[0]["id"]
size = lambda t: sum(1 for w in api("/api/library/search?q=%2Fscope%3A" + t + "&limit=100"))
T = next(r["id"] for r in rows if r["kind"] == "tag" and size(r["id"]) > 1); n = size(T)
check("− before the first question changes the scope, and has nothing to report", (v := do(sign="-", kind="tag", id=T))["n"] == N - n and v["edited"] and not v["ops"], v)
api("/api/undo", {}); check("⌘Z takes it back", view()["n"] == N and not view()["edited"], view())
everything = ask()
check("the first question reports nothing", "ops" not in said() and "news" not in said(), said())
v = do(sign="-", kind="all", id="all")
check("−Whole library: nothing left but the notebooks", v["n"] == 0 and ops(v) == [("-", "Whole library")], v)
v = do(sign="+", kind="tag", id=T); check("then +#tag: its works alone", v["n"] == n, v)
check("  all of them named", all(len(t["works"]) == t["n"] for t in v["terms"] if t["kind"] == "tag"), v)
rows = menu()
check("the menu then: that tag in, the library in part, its works named", next(r for r in rows if r["id"] == T)["state"] == "in"
      and next(r for r in rows if r["kind"] == "all")["state"] == "part" and sum(r["kind"] == "item" and r["state"] == "in" for r in rows) == n, rows)
keep = [[r["kind"], r["id"]] for r in rows]
own = [w["key"] for t in v["terms"] for w in t["works"] if w["key"]]
v = do(sign="-", kind="item", id=own[0]); check("−one of its works", v["n"] == n - 1 and any(t["sign"] == "-" for t in v["terms"]), v)
now = menu(of=keep)
check("  the same rows, as they are now", [[r["kind"], r["id"]] for r in now] == keep and next(r for r in now if r["id"] == own[0])["state"] == "out"
      and next(r for r in now if r["id"] == T)["state"] == "part", now)
v = do(sign="+", kind="item", id=own[0]); check("+ it again: the last one said wins, and it cancels out", v["n"] == n and ops(v) == [("-", "Whole library"), ("+", "#" + T)], v)
other = next(k for k in sorted(everything) if k not in own)
v = do(sign="+", kind="item", id=other); check("+ a work from outside", v["n"] == n + 1 and len(v["ops"]) == 3, v)
got = ask()
check("a question reaches only those", got and got <= set(own) | {other}, (got, own, other))
check("  the changes went with it", [o[0] for o in said()["ops"]] == ["-", "+", "+"] and not view()["ops"], said())
api("/api/undo", {}); check("⌘Z takes the question back, its changes waiting again", len(view()["ops"]) == 3, view()["ops"])
api("/api/undo", {"redo": True}); check("⇧⌘Z asks it again", not view()["ops"] and "ops" in said())
v = do(sign="+", kind="web", id="web"); check("+Web", any(a["type"] == "web" for a in ctx()) and ops(v) == [("+", "Web")], v)
v = do(sign="-", kind="vault", id="vault"); check("−Notebooks", not any(t["kind"] == "vault" for t in v["terms"]), v)
v = do(drop=0); check("one change taken back, the other kept", ops(v) == [("-", "Notebooks")] and not any(a["type"] == "web" for a in ctx()), v)
v = do(sign="+", kind="notebook", id=BOOK); check("the only notebook, added by its name: back as it was: nothing to report", not v["ops"], v)

v = do(only={"kind": "tag", "id": T}); check("only #tag: its works, and nothing else", v["n"] == n and [t["kind"] for t in v["terms"]] == ["tag"], v)
v = do(only={"kind": "web", "id": "web"}); check("  only the web", v["n"] == 0 and [t["kind"] for t in v["terms"]] == ["web"], v)
v = do(only={"kind": "notebook", "id": BOOK}); check("  only a notebook", v["n"] == 0 and [t["kind"] for t in v["terms"]] == ["vault"], v)
v = do(only={"kind": "all", "id": "all"}); check("  only the library", v["n"] == N and [t["kind"] for t in v["terms"]] == ["all"], v)
v = do(to="")
do(only={"kind": "tag", "id": T}); do(sign="+", kind="item", id=other); do(sign="+", kind="notebook", id=BOOK)     # as it was, for what follows

# a voice named with @ in a question (0.44.77)
V = api("/api/voices", {"name": "Bench voice", "authors": ["Bijker, Wiebe E."]})["id"]
def answers(**k):
    api("/api/ask", {"question": "@Bench voice: were they alike?", "conversation_id": cid, "context": ctx(), **k})
    m = api(P + "/messages")
    return ((m[-1]["run"].get("voice") or {}).get("name"), next(c for c in api("/api/conversations") if c["id"] == cid)["controls"].get("voice"), m[-1]["id"])
a = answers(voice_once=V); check("the voice named answers; the conversation keeps its own", a[:2] == ("Bench voice", ""), a)
api(P + "/messages/" + a[2], method="DELETE"); a = answers(retry=True); check("  regenerated, it answers again", a[:2] == ("Bench voice", ""), a)
a = answers(); check("  the next question is Hoopoe's", a[:2] == (None, ""), a)
api("/api/voices/" + V, method="DELETE")

# several notebooks, one by one
import sys; sys.path.insert(0, str(Path(__file__).resolve().parent.parent))   # noqa: E702
from hoopoe.scope import _set_notebook, notebook
B = ["Field", "Field notes", "Drafts"]
st = lambda p: "".join(notebook(p, n)[0] for n in B)
p = {"on": True, "rules": []}
steps = [("-", "Field", "oii"), ("-", "Drafts", "oio"), ("+", "Drafts", "oii"), ("+", "Field", "iii"), ("-", "Field", "oii"), ("-", "Field notes", "ooi"),
         ("-", "Drafts", "ooo"), ("+", "Drafts", "ooi"), ("+", "Field", "ioi"), ("+", "Field notes", "iii")]
got = []
for sg, nm, want in steps:
    p = _set_notebook(p, sg, nm, B); got.append(st(p) == want)
check("notebooks go in and out one by one", all(got) and p == {"on": True, "rules": []}, (got, p))
p = {"on": True, "rules": [["+", "folder", "Field/2025", ""], ["+", "vault", "Drafts", ""]]}
check("  a folder of one: in part", st(p) == "poi", st(p))
check("  taking it out leaves the other", st(_set_notebook(p, "-", "Field", B)) == "ooi")

# two notebooks for real: a question reads only those in
home = Path(os.environ.get("BENCH_HOME", "/home/claude/benchhome"))
if home.is_dir():
    (home / "Drafts").mkdir(exist_ok=True); (home / "Drafts/Bicycle draft.md").write_text("The bicycle and the engine treated alike, the designs of the two.")
    api("/api/vaults/select", {"names": ["Notes", "Drafts"]})
    c2 = api("/api/conversations", {"title": "Two notebooks", "description": "", "context": L, "controls": {}})["id"]
    keep_cid, cid = (cid, P), c2; P = f"/api/conversations/{c2}"
    def notes():
        raw = api("/api/ask", {"question": "bicycle", "conversation_id": cid, "context": ctx()})
        done = next(e for e in (json.loads(l[5:]) for l in raw.splitlines() if l.startswith("data:")) if e.get("type") == "done")
        return json.dumps(done["run"].get("notes"))
    check("the menu names both", [r["name"] for r in menu() if r["kind"] == "notebook"] == ["Notes", "Drafts"], menu()[:3])
    v = do(sign="-", kind="notebook", id="Notes"); x = notes()
    check("−Notes: only Drafts is read", "Drafts" in x or "Bicycle draft" in x and "Notes:" not in x, x)
    check("  and the ribbon names it", [w["label"] for t in v["terms"] if t["kind"] == "vault" for w in t["works"]] == ["Drafts"], v["terms"])
    do(sign="+", kind="notebook", id="Notes"); v = do(sign="-", kind="notebook", id="Drafts"); x = notes()
    check("the other way round", "Bicycle draft" not in x and x not in ("[]", "null"), x)
    api(P, method="DELETE"); cid, P = keep_cid
    api("/api/vaults/select", {"names": ["Notes"]}); (home / "Drafts/Bicycle draft.md").unlink(); (home / "Drafts").rmdir()

W = api(f"/api/contexts/new/keep", {"context": ctx(), "title": "Own scope kept"}); api(P, {"context": W["context"]}, "PATCH")
v = view(); check("saved as a new scope, it reads the same", v["name"] == "Own scope kept" and not v["edited"] and v["n"] == n + 1, v)
v = do(sign="-", kind="item", id=other)
check("a change leaves the saved scope alone", v["edited"] and v["n"] == n and len(api(f"/api/contexts/{W['id']}/items")["items"]) == n + 1, v)
api(P, {"context": api(f"/api/contexts/{W['id']}/keep", {"context": ctx()})["context"]}, "PATCH")
check("  until it is saved to it", not view()["edited"] and len(api(f"/api/contexts/{W['id']}/items")["items"]) == n, view())
v = do(to=""); check("another scope chosen", v["n"] == N and [o[0] for o in v["ops"]] == ["="], v)
v = do(to=W["id"]); check("and back", not v["ops"] and v["n"] == n, v)

db = Path(os.environ.get("BENCH_HOME", "/home/claude/benchhome")) / "Zotero/zotero.sqlite"
if db.exists():
    con = sqlite3.connect(db, timeout=30); at = time.strftime("%Y-%m-%d %H:%M:%S", time.gmtime(time.time() + 5))
    iid, tid = (con.execute(q).fetchone()[0] for q in ("SELECT max(itemID)+1 FROM items", "SELECT itemTypeID FROM itemTypes WHERE typeName='book'"))
    con.execute("INSERT INTO items (itemID,itemTypeID,dateAdded,dateModified,clientDateModified,libraryID,key,version,synced) VALUES (?,?,?,?,?,1,'NEWWRK23',1,1)", (iid, tid, at, at, at))
    con.execute("INSERT INTO itemTags (itemID,tagID,type) SELECT ?, tagID, 0 FROM tags WHERE name=?", (iid, T))
    gone = con.execute("SELECT itemID FROM items WHERE key=?", (own[0],)).fetchone()[0]
    con.execute("INSERT INTO deletedItems (itemID,dateDeleted) VALUES (?,?)", (gone, at)); con.commit()
    time.sleep(3); view(); time.sleep(1)
    nw = {(x["k"], x["key"]) for x in view()["news"]}
    check("a new work with the tag, and one deleted, are reported", nw == {("new", "NEWWRK23"), ("gone", own[0])}, nw)
    ask(); check("  and go with the next question", {x["k"] for x in said().get("news", [])} == {"new", "gone"}, said().get("news"))
    # a second copy of a work, merged into the first: the work is still there
    con.execute("DELETE FROM deletedItems WHERE itemID=?", (gone,))
    twin = iid + 1; at = time.strftime("%Y-%m-%d %H:%M:%S", time.gmtime(time.time() + 5))
    con.execute("INSERT INTO items (itemID,itemTypeID,dateAdded,dateModified,clientDateModified,libraryID,key,version,synced) SELECT ?,itemTypeID,?,?,?,1,'TWINWRK2',1,1 FROM items WHERE itemID=?", (twin, "2020-01-01 10:00:00", at, at, gone))
    for t, cols in (("itemData", "fieldID,valueID"), ("itemCreators", "creatorID,creatorTypeID,orderIndex"), ("itemTags", "tagID,type")):
        con.execute(f"INSERT INTO {t} (itemID,{cols}) SELECT ?,{cols} FROM {t} WHERE itemID=?", (twin, gone))
    con.execute("INSERT INTO deletedItems (itemID,dateDeleted) VALUES (?,?)", (twin, at)); con.commit(); time.sleep(3); view(); time.sleep(1)
    nw = [(x["k"], x["key"]) for x in view()["news"] if x["key"] != "NEWWRK23"]
    check("a second copy of a work, merged away: not said to be deleted", not nw, nw)
    # the other way round: the new copy is kept, the one there before goes
    con.execute("UPDATE items SET dateAdded=? WHERE itemID=?", (at, twin)); con.execute("UPDATE deletedItems SET itemID=? WHERE itemID=?", (gone, twin)); con.commit(); time.sleep(3); view(); time.sleep(1)
    nw = [(x["k"], x["key"]) for x in view()["news"] if x["key"] != "NEWWRK23"]
    check("  nor is the copy kept said to be new", not nw, nw)
    # copies that differ: another title and year, the old one's citation key in the kept one's Extra
    con.execute("UPDATE deletedItems SET itemID=? WHERE itemID=?", (twin, gone)); con.execute("UPDATE items SET dateAdded='2020-01-01 10:00:00' WHERE itemID=?", (twin,))
    f = dict(con.execute("SELECT fieldName, fieldID FROM fields"))
    def put(item, name, value):
        con.execute("INSERT OR IGNORE INTO itemDataValues (value) VALUES (?)", (value,))
        con.execute("INSERT OR REPLACE INTO itemData (itemID,fieldID,valueID) SELECT ?,?,valueID FROM itemDataValues WHERE value=?", (item, f[name], value))
    old = {n: con.execute("SELECT v.value FROM itemData d JOIN itemDataValues v USING (valueID) WHERE itemID=? AND fieldID=?", (gone, f[n])).fetchone() for n in ("extra", "DOI")}
    con.execute("DELETE FROM itemData WHERE itemID=? AND fieldID=?", (twin, f["DOI"]))
    put(twin, "title", "Quite another title"); put(twin, "extra", "Citation Key: oldkey99a"); put(twin, "citationKey", "oldkey99a"); con.commit(); time.sleep(3); view(); time.sleep(1)
    other = lambda: [(x["k"], x["key"]) for x in view()["news"] if x["key"] != "NEWWRK23"]
    check("  a trashed work nothing stands in for: deleted", other() == [("gone", "TWINWRK2")], other())
    put(gone, "extra", "tex.ids= oldkey99a"); con.commit(); time.sleep(3); view(); time.sleep(1)
    check("  its citation key in another's Extra: replaced, not deleted", not other(), other())
    put(gone, "extra", "x"); put(gone, "DOI", "10.1/AB"); put(twin, "DOI", "https://doi.org/10.1/ab"); con.commit(); time.sleep(3); view(); time.sleep(1)
    check("  the same DOI: replaced", not other(), other())
    for n, v in old.items():
        con.execute("DELETE FROM itemData WHERE itemID=? AND fieldID=?", (gone, f[n]))
        if v: put(gone, n, v[0])
    # the whole library in scope: only what the conversation used
    con.execute("DELETE FROM deletedItems WHERE itemID=?", (twin,))
    whole = api("/api/conversations", {"title": "Whole", "description": "", "context": L, "controls": {}})["id"]
    raw = api("/api/ask", {"question": "Were the designs alike?", "conversation_id": whole, "context": L})
    cited = [s["key"] for s in next(e for e in (json.loads(l[5:]) for l in raw.splitlines() if l.startswith("data:")) if e.get("type") == "done")["run"]["sources"]]
    c1 = con.execute("SELECT itemID FROM items WHERE key=?", (cited[0],)).fetchone()[0]
    later = time.strftime("%Y-%m-%d %H:%M:%S", time.gmtime(time.time() + 5))
    con.execute("UPDATE items SET dateAdded=? WHERE itemID IN (?,?)", (later, iid, twin)); con.commit(); time.sleep(3); api("/api/scope", {"context": L, "conversation": whole}); time.sleep(1)
    wn = lambda: [(x["k"], x["key"]) for x in api("/api/scope", {"context": L, "conversation": whole})["news"] if x["k"] != "note"]
    check("the whole library: new works it never used aren't listed", not wn(), wn())
    con.execute("INSERT INTO deletedItems (itemID,dateDeleted) VALUES (?,?)", (c1, later)); con.commit(); time.sleep(3); wn(); time.sleep(1)
    check("  one it cited, deleted, is", wn() == [("gone", cited[0])], wn())
    con.execute("DELETE FROM deletedItems WHERE itemID=?", (c1,)); con.commit(); api(f"/api/conversations/{whole}", method="DELETE")
    con.execute("DELETE FROM deletedItems WHERE itemID=?", (gone,))
    for t in ("deletedItems", "itemData", "itemCreators", "itemTags", "items"):
        con.execute(f"DELETE FROM {t} WHERE itemID=?", (twin,))
    con.execute("DELETE FROM itemTags WHERE itemID=?", (iid,)); con.execute("DELETE FROM items WHERE itemID=?", (iid,)); con.commit(); time.sleep(3); view(); time.sleep(1)

api(P, method="DELETE"); api(f"/api/contexts/{W['id']}", method="DELETE")
print(f"\n{bad} failure{'' if bad == 1 else 's'}")
raise SystemExit(bool(bad))
