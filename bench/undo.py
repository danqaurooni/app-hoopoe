"""Undo and redo: each thing that can be undone, done, undone and done again on the bench, and what was saved compared
(0.44.66). Needs the bench running (bench/run.sh).

    python3 bench/undo.py
"""
import json, time, urllib.request, urllib.error

U, H = "http://127.0.0.1:8790", {"X-Hoopoe-Token": "bench", "Content-Type": "application/json"}
bad = 0


def api(path, body=None, method=None):
    r = urllib.request.Request(U + path, None if body is None else json.dumps(body).encode(), H, method=method or ("GET" if body is None else "POST"))
    raw = urllib.request.urlopen(r, timeout=120).read().decode()
    return json.loads(raw) if raw[:1] in "[{" else raw


def check(what, ok, got=""):
    global bad
    bad += not ok
    print(("ok   " if ok else "FAIL ") + what + ("" if ok else f"   got: {got}"))


def round_trip(name, see, do):
    """Do it; ⌘Z brings back what was there; ⇧⌘Z does it again; ⌘Z once more."""
    a = see(); do(); b = see()
    check(f"{name}: does something", a != b, b)
    u = api("/api/undo", {}); c = see()
    check(f"{name}: undone", u["did"] and u["did"]["name"] == name and c == a, (u["did"], c, a))
    api("/api/undo", {"redo": True}); check(f"{name}: done again", see() == b, see())
    api("/api/undo", {}); check(f"{name}: undone again", see() == a, see())


def conv(cid):
    c = next(x for x in api("/api/conversations") if x["id"] == cid)
    return {k: c.get(k) for k in ("title", "pinned", "archived", "context", "controls")} | {"trash": bool(c.get("deleted"))}


msgs = lambda: [(m["role"], m["content"]) for m in api(f"/api/conversations/{cid}/messages")]
ask = lambda q, **k: api("/api/ask", {"question": q, "conversation_id": cid, "context": [{"type": "library"}], **k})
cid = api("/api/conversations", {"title": "Undo check", "description": "", "context": [{"type": "library"}], "controls": {}})["id"]
P = f"/api/conversations/{cid}"
see = lambda: conv(cid)
round_trip("Rename", see, lambda: api(P, {"title": "Another name"}, "PATCH"))
round_trip("Pin", see, lambda: api(P, {"pinned": True}, "PATCH"))
round_trip("Archive", see, lambda: api(P, {"archived": True, "pinned": False}, "PATCH"))
round_trip("Move to Trash", see, lambda: api(P, {"deleted": True}, "PATCH"))
round_trip("Scope Change", see, lambda: api(P, {"context": [{"type": "web"}]}, "PATCH"))
round_trip("Question", msgs, lambda: ask("What is a wheel?"))
api(P, {"title": "Kept"}, "PATCH")
ask("What is a wheel?")
m = api(P + "/messages")
def again():
    last = api(P + "/messages")[-1]
    q = api(f"{P}/messages/{last['id']}", method="DELETE")["question"]
    ask(q, retry=True)
ids = lambda: [m["id"] for m in api(P + "/messages")]
round_trip("Regenerate", ids, again)
check("the first answer is back, after its question", [x["role"] for x in api(P + "/messages")] == ["user", "assistant"], msgs())
last = api(P + "/messages")[-1]
api(f"{P}/messages/{last['id']}", method="DELETE")      # regenerating, stopped before the new answer
api("/api/undo", {}); check("Regenerate, stopped: the answer is back", ids()[-1] == last["id"], ids())
api("/api/undo", {}); check("then the question goes, with its words", msgs() == [], msgs())
r = api("/api/undo", {"redo": True}); check("and comes back", len(msgs()) == 2, msgs())

cs = lambda: [(c["quote"], c["resolved"], [e["text"] for e in c["thread"]]) for c in api(P + "/comments")]
a = api(P + "/messages")[-1]
word = a["content"].split()[0]
round_trip("New Comment", cs, lambda: api(P + "/comments", {"message_id": a["id"], "quote": word, "start": 0, "length": len(word)}))
c = api(P + "/comments", {"message_id": a["id"], "quote": word, "start": 0, "length": len(word)})["id"]
api(f"/api/comments/{c}/ask", {"text": "Why?"})
round_trip("Resolve Comment", cs, lambda: api(f"/api/comments/{c}", {"resolved": True}, "PATCH"))
e = api(P + "/comments")[-1]["thread"][0]["id"]
round_trip("Edit Comment", cs, lambda: api(f"/api/comments/{c}/entries/{e}", {"text": "How?"}, "PATCH"))
round_trip("Delete Comment", cs, lambda: api(f"/api/comments/{c}", method="DELETE"))
api(f"/api/comments/{c}/entries/{e}", {"text": "How?"}, "PATCH"); api(f"/api/comments/{c}/ask", {"text": "And then?"})
api("/api/undo", {}); t = cs()[-1][2]; check("a reply written since an edit stays", t[0] == "Why?" and "And then?" in t, t)

none = {"on": False, "rules": []}
src = {"library": {"on": True, "rules": []}, "vault": none, "web": none, "folder": none}
sc = lambda: sorted((w["id"], w["title"], w["n_items"]) for w in api("/api/contexts"))
round_trip("New Scope", sc, lambda: api("/api/contexts", {"title": "Undo scope", "sources": src}))
w = api("/api/contexts", {"title": "Undo scope", "sources": src})["id"]
round_trip("Rename Scope", sc, lambda: api(f"/api/contexts/{w}", {"title": "Undo scope 2", "sources": src}, "PUT"))
round_trip("Scope Change", lambda: api(f"/api/contexts/{w}")["counts"]["whole"],
           lambda: api(f"/api/contexts/{w}", {"title": "Undo scope", "sources": {**src, "library": none}}, "PUT"))
round_trip("Delete Scope", sc, lambda: api(f"/api/contexts/{w}", method="DELETE"))
api(P, {"context": [{"type": "context", "id": w}]}, "PATCH")
round_trip("Delete Scope", lambda: (sc(), see()), lambda: api(f"/api/contexts/{w}?conversation={cid}", method="DELETE"))

sk = lambda: sorted((p["id"], p["name"], p["body"]) for p in api("/api/prompts"))
round_trip("New Skill", sk, lambda: api("/api/prompts", {"name": "undo-skill", "body": "Be plain."}))
s = api("/api/prompts", {"name": "undo-skill", "body": "Be plain."})["id"]
def typed():
    for b in ("Be plai", "Be brief.", "Be brief, always."):
        api(f"/api/prompts/{s}", {"name": "undo-skill", "body": b}, "PUT")
round_trip("Skill Change", sk, typed)
round_trip("Delete Skill", sk, lambda: api(f"/api/prompts/{s}", method="DELETE"))

vs = lambda: sorted((v["id"], v["name"]) for v in api("/api/voices"))
v = api("/api/voices", {"name": "Undo voice", "authors": ["Bijker, Wiebe E."]})["id"]
round_trip("Voice Change", vs, lambda: api(f"/api/voices/{v}", {"name": "Undo voice 2"}, "PATCH"))
round_trip("Delete Voice", vs, lambda: api(f"/api/voices/{v}", method="DELETE"))

pr = lambda: [(p["name"], p["text"]) for p in api("/api/principles")]
round_trip("Principles Change", pr, lambda: api("/api/principles", [*api("/api/principles"), {"name": "Undo", "text": "Say so."}], "PUT"))

before = (see(), msgs(), cs(), sc(), sk(), vs())
api("/api/records/rebuild", {})
check("made again from the saved records, everything is the same", (see(), msgs(), cs(), sc(), sk(), vs()) == before)
api(P, {"title": "Gone"}, "PATCH"); api(P, method="DELETE")
u = api("/api/undo")["undo"]; r = api("/api/undo", {})
check("nothing of a conversation deleted for good comes back", not r["did"] or r["did"]["conversation"] != cid, r)
for path in (f"/api/contexts/{w}", f"/api/prompts/{s}", f"/api/voices/{v}"):
    try: api(path, method="DELETE")
    except urllib.error.HTTPError: pass
print(f"\n{bad} failure{'' if bad == 1 else 's'}")
raise SystemExit(bool(bad))
