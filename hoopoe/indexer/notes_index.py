"""The Obsidian notes index: a second, separate index of the vaults' Markdown notes (its own ChromaDB, embedded with
the same Ollama model), updated note by note: only new or changed notes are read again."""
from __future__ import annotations


def run(cmd: str, arg: str, vault: str, db: str, manifest_path: str, model: str, exclude: str) -> None:
    """update | status [--json] | search QUERY"""
    import hashlib, json, os, re, sys, time, urllib.request
    EXCL = {x.strip() for x in exclude.split(",") if x.strip()}

    def ev(status, msg="", **kw):
        if os.environ.get("HOOPOE_EVENTS") == "1":
            print("@@EV " + json.dumps({"stage": "notes", "status": status, "message": msg, **kw}), flush=True)

    def embed(texts):
        out = []
        for i in range(0, len(texts), 16):
            body = json.dumps({"model": model, "input": texts[i:i + 16]}).encode()
            req = urllib.request.Request("http://localhost:11434/api/embed", body, {"Content-Type": "application/json"})
            with urllib.request.urlopen(req, timeout=300) as r:
                out += json.loads(r.read())["embeddings"]
        return out

    import chromadb
    client = chromadb.PersistentClient(path=db)
    col = client.get_or_create_collection("obsidian_notes", metadata={"hnsw:space": "cosine", "embedding_model": model})

    def chunks(text):
        """Sections by heading, then paragraphs packed to about 1,200 characters."""
        text = re.sub(r"\A---\n.*?\n---\n", "", text, flags=re.S)
        heading, buf, out = "", [], []
        def flush():
            t = "\n\n".join(buf).strip()
            if t:
                out.append((heading, t))
            buf.clear()
        for para in re.split(r"\n\s*\n", text):
            p = para.strip()
            if not p:
                continue
            m = re.match(r"^(#{1,6})\s+(.*)", p)
            if m and "\n" not in p:
                flush(); heading = m.group(2).strip(); continue
            if sum(len(x) for x in buf) + len(p) > 1200:
                flush()
            buf.append(p[:4000])
        flush()
        return out

    # Several vaults (VAULT_DIR joined by |): a note is keyed "<vault folder>\t<path in the vault>" in the manifest and
    # carries its vault's name in the index; keys without a tab come from when there was one vault.
    VAULTS = [v for v in vault.split("|") if v]
    def vname(v):
        return os.path.basename(v.rstrip("/"))
    def split_key(k):
        return k.split("\t", 1) if "\t" in k else (None, k)
    def drop(k):
        v, r = split_key(k)
        col.delete(where={"path": r} if v is None else {"$and": [{"path": r}, {"vault": vname(v)}]})

    if cmd == "update":
        for v in VAULTS:
            if not os.path.isdir(v):
                print(f"Vault not found: {v}  (the Corpus → Sources)"); ev("failed", "Vault not found"); sys.exit(1)
        old = json.load(open(manifest_path)) if os.path.exists(manifest_path) else {}
        cur = {}
        for v in VAULTS:
            for d, dirs, files in os.walk(v):
                dirs[:] = [x for x in dirs if not x.startswith(".") and x not in EXCL]
                for f in files:
                    if f.endswith(".md") and not f.startswith("."):
                        full = os.path.join(d, f)
                        try:
                            st = os.stat(full)
                        except OSError:
                            continue
                        if st.st_size <= 2_000_000:
                            cur[f"{v}\t{os.path.relpath(full, v)}"] = [int(st.st_mtime), st.st_size]
        changed = [k for k in cur if old.get(k) != cur[k]]
        removed = [k for k in old if k not in cur]
        print(f"{time.strftime('%F %T')} Notes: {len(cur)} notes in {', '.join(vname(v) for v in VAULTS)}; {len(changed)} new or changed, {len(removed)} removed")
        ev("start", f"{len(changed)} new or changed notes, {len(removed)} removed", notes=len(cur), changed=len(changed), removed=len(removed))
        for k in removed:
            drop(k)
        done = passages = 0
        for k in changed:
            v, r = split_key(k)
            try:
                text = open(os.path.join(v, r), encoding="utf-8", errors="replace").read()
            except OSError:
                continue
            drop(k)
            parts = chunks(text)
            title = os.path.splitext(os.path.basename(r))[0]
            if parts:
                docs = [f"{title}" + (f" — {h}" if h else "") + f"\n\n{t}" for h, t in parts]
                try:
                    vecs = embed(docs)
                except Exception as e:
                    print(f"  embedding failed ({e}); is Ollama running? Stopping; the rest is retried next time."); ev("failed", f"Embedding failed: {e}")
                    cur = {kk: vv for kk, vv in cur.items() if kk not in changed[done:]} | {kk: old[kk] for kk in changed[done:] if kk in old}
                    json.dump(cur, open(manifest_path, "w")); sys.exit(1)
                key = hashlib.sha1(k.encode()).hexdigest()[:16]
                col.add(ids=[f"{key}:{i}" for i in range(len(parts))], embeddings=vecs, documents=[t for _, t in parts],
                        metadatas=[{"path": r, "vault": vname(v), "title": title, "heading": h, "chunk": i, "mtime": cur[k][0]} for i, (h, _) in enumerate(parts)])
                passages += len(parts)
            done += 1
            if done % 25 == 0:
                print(f"  {done}/{len(changed)} notes"); ev("progress", f"{done}/{len(changed)} notes", indexed=done, to_index=len(changed))
        json.dump(cur, open(manifest_path, "w"))
        print(f"{time.strftime('%F %T')} Notebooks updated in the Corpus: {done} notes ({passages} passages) re-read; {col.count()} passages in all")
        ev("done", f"{done} notes re-read, {len(removed)} removed", notes=len(cur), passages=col.count())
    elif cmd == "status":
        n = len(json.load(open(manifest_path))) if os.path.exists(manifest_path) else 0
        print(json.dumps({"notes": n, "passages": col.count(), "vault": vault, "model": model}) if arg == "--json"
              else f"Notes index: {n} notes, {col.count()} passages, vault {vault}, model {model}")
    elif cmd == "search":
        res = col.query(query_embeddings=embed([arg]), n_results=8)
        for d, m, dist in zip(res["documents"][0], res["metadatas"][0], res["distances"][0]):
            print(f"[{1 - dist:.2f}] {m['path']}" + (f" § {m['heading']}" if m.get("heading") else "") + f"\n    {d[:200]!r}")
