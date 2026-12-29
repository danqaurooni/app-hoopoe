"""A conversation's own scope: + and − (hoopoe/scope.py), as the app uses them, and what the next question can reach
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
menu = lambda sign, q="": api("/api/scope/menu", {"context": ctx(), "sign": sign, "q": q})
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
rows = menu("+")
check("+ on everything has nothing but the web to add", [r["name"] for r in rows if r["ok"]] == ["Web"], rows)
tag = next(r for r in menu("-") if r["kind"] == "tag" and r["n"] > 1); T, n = tag["id"], tag["n"]
check("− before the first question changes the scope, and has nothing to report", (v := do(sign="-", kind="tag", id=T))["n"] == N - n and v["edited"] and not v["ops"], v)
api("/api/undo", {}); check("⌘Z takes it back", view()["n"] == N and not view()["edited"], view())
everything = ask()
check("the first question reports nothing", "ops" not in said() and "news" not in said(), said())
v = do(sign="-", kind="all", id="all")
check("−Whole library: nothing left but the notebooks", v["n"] == 0 and ops(v) == [("-", "Whole library")], v)
v = do(sign="+", kind="tag", id=T); check("then +#tag: its works alone", v["n"] == n, v)
check("  all of them named", all(len(t["works"]) == t["n"] for t in v["terms"] if t["kind"] == "tag"), v)
one = next(k for k in sorted(everything) if True)
label = next(r for r in menu("-", "") if r["kind"] == "tag" and r["ok"])
check("− offers only what is in", all(r["state"] != "out" for r in menu("-") if r["ok"]) and not next(r for r in menu("-") if r["kind"] == "all")["n"] == N, menu("-"))
own = [w["key"] for t in v["terms"] for w in t["works"] if w["key"]]
v = do(sign="-", kind="item", id=own[0]); check("−one of its works", v["n"] == n - 1 and any(t["sign"] == "-" for t in v["terms"]), v)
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
v = do(sign="+", kind="vault", id="vault"); check("back as it was: nothing to report", not v["ops"], v)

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
    con.execute("DELETE FROM deletedItems WHERE itemID=?", (gone,))
    for t in ("deletedItems", "itemData", "itemCreators", "itemTags", "items"):
        con.execute(f"DELETE FROM {t} WHERE itemID=?", (twin,))
    con.execute("DELETE FROM itemTags WHERE itemID=?", (iid,)); con.execute("DELETE FROM items WHERE itemID=?", (iid,)); con.commit(); time.sleep(3); view(); time.sleep(1)

api(P, method="DELETE"); api(f"/api/contexts/{W['id']}", method="DELETE")
print(f"\n{bad} failure{'' if bad == 1 else 's'}")
raise SystemExit(bool(bad))
