"""A scope means what it says: each kind of scope asked a question on the bench, and what it could reach compared with
what it should (0.44.65). Needs the bench running (bench/run.sh).

    python3 bench/scopes.py
"""
import json, sys, urllib.request

U, H = "http://127.0.0.1:8790", {"X-Hoopoe-Token": "bench", "Content-Type": "application/json"}
Q = "Were the designs of the bicycle and the engine treated alike?"
bad = 0


def api(path, body=None, method=None):
    r = urllib.request.Request(U + path, None if body is None else json.dumps(body).encode(), H, method=method or ("GET" if body is None else "POST"))
    raw = urllib.request.urlopen(r, timeout=120).read().decode()
    return json.loads(raw) if raw[:1] in "[{" else raw


def ask(context):
    """The run's record for one question asked in a new conversation."""
    raw = api("/api/ask", {"question": Q, "context": context})
    done = [json.loads(l[5:]) for l in raw.splitlines() if l.startswith("data:")]
    done = next(e for e in done if e.get("type") == "done")
    cid = next(json.loads(l[5:])["id"] for l in raw.splitlines() if l.startswith("data:") and '"conversation"' in l)
    api(f"/api/conversations/{cid}", method="DELETE")
    return {s["key"] for s in done["run"]["sources"]}, done["run"]["scope"]


def scope(name, **src):
    base = {k: {"on": False, "rules": []} for k in ("library", "vault", "web", "folder")}
    return api("/api/contexts", {"title": name, "sources": {**base, **src}})["id"]


def check(what, ok, got=""):
    global bad
    bad += not ok
    print(("ok   " if ok else "FAIL ") + what + ("" if ok else f"   got: {got}"))


made = []
def use(wid):
    made.append(wid); return [{"type": "context", "id": wid}]


everything, _ = ask([{"type": "library"}])
some = sorted(everything)
one, other = some[0], some[-1]
check("the library alone reaches several items", len(everything) > 1, everything)
ALL = {"on": True, "rules": []}
W = scope("t whole", library=ALL, vault=ALL)
check("a whole-library scope reaches as much", ask(use(W)) == (everything, "library"), ask([{"type": "context", "id": W}]))
def rules(wid, *rs):
    """The scope's library part, with these rules (as the sources editor saves it)."""
    v = api(f"/api/contexts/{wid}")
    v["sources"]["library"].update(on=bool(rs), rules=[[sign, "item", key, ""] for sign, key in rs])
    api(f"/api/contexts/{wid}", {"title": v["title"], "sources": v["sources"]}, "PUT")


rules(W, ("-", one))
v = api(f"/api/contexts/{W}")
check("leaving one out leaves the rest whole", v["counts"]["whole"] and v["sources"]["vault"]["on"], v)
got = ask([{"type": "context", "id": W}])[0]
check("removing one leaves out just that one", got and one not in got, got)
C = scope("t one", library={"on": True, "rules": [["+", "item", one, ""]]})
check("a narrowed scope reaches only its items", ask(use(C))[0] == {one}, ask([{"type": "context", "id": C}]))
check("  with the web on too", ask([{"type": "context", "id": C}, {"type": "web"}])[0] == {one}, ask([{"type": "context", "id": C}, {"type": "web"}]))
rules(C, ("+", one), ("+", other))
check("  and takes in one that's added", ask([{"type": "context", "id": C}])[0] == {one, other}, ask([{"type": "context", "id": C}]))
rules(C)
check("  emptied, it isn't the whole library", not ask([{"type": "context", "id": C}])[0], ask([{"type": "context", "id": C}]))
N = scope("t web, no library", web=ALL)
check("without the library, none of it, web on", not ask(use(N) + [{"type": "web"}])[0], ask([{"type": "context", "id": N}, {"type": "web"}]))
for w in made:
    api(f"/api/contexts/{w}", method="DELETE")
check("a deleted scope is the library again", ask([{"type": "context", "id": W}])[0] == everything, ask([{"type": "context", "id": W}]))
print(f"{bad} failure(s).")
sys.exit(bool(bad))
