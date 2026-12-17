"""The websites index: the pages of the sites in WEB_DOMAINS (joined by ;), each read from its sitemap (or, without
one, by following its links), as its robots.txt allows and at the pace it asks for; its own ChromaDB, embedded with
the same Ollama model. Only new or changed pages are read again."""
from __future__ import annotations


def run(cmd: str, arg: str, domains: str, db: str, manifest_path: str, model: str, max_pages: str, version: str) -> None:
    """update | status [--json] | search QUERY"""
    import hashlib, html, json, os, re, sys, time, urllib.error, urllib.parse, urllib.request, urllib.robotparser
    from html.parser import HTMLParser

    # Websites: a third index, of the pages of the sites listed in WEB_DOMAINS (joined by ;). Each site's pages come from
    # its sitemap (or, without one, by following its links), as its robots.txt allows and at the pace it asks for.
    UA = f"Hoopoe/{version} (personal research index; respects robots.txt)"
    MAX = int(max_pages or 5000)
    SKIP_EXT = re.compile(r"\.(pdf|jpe?g|png|gif|svg|webp|zip|gz|mp3|mp4|mov|docx?|xlsx?|pptx?|css|js|xml|json|ico)(\?|$)", re.I)


    def ev(status, msg="", **kw):
        if os.environ.get("HOOPOE_EVENTS") == "1":
            print("@@EV " + json.dumps({"stage": "web", "status": status, "message": msg, **kw}), flush=True)


    def say(msg):
        print(f"{time.strftime('%F %T')} {msg}", flush=True)


    def sites():
        """'iep.utm.edu; https://plato.stanford.edu/entries/' → [(https://iep.utm.edu, /), (https://plato.stanford.edu, /entries/)]"""
        out = []
        for d in re.split(r"[;\n]", domains):
            d = d.strip()
            if not d:
                continue
            u = urllib.parse.urlsplit(d if "://" in d else "https://" + d)
            if u.netloc:
                out.append((f"{u.scheme}://{u.netloc.lower()}", u.path or "/"))
        return out


    def fetch(url, timeout=30):
        req = urllib.request.Request(url, headers={"User-Agent": UA, "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9"})
        with urllib.request.urlopen(req, timeout=timeout) as r:
            ctype = r.headers.get("Content-Type", "")
            raw = r.read(5_000_000)
            cs = r.headers.get_content_charset() or "utf-8"
            return r.geturl(), ctype, raw.decode(cs, errors="replace")


    def sitemap_urls(rp, base):
        """Every page the site's sitemaps list: {url: lastmod}."""
        todo = list(rp.site_maps() or []) or [base + p for p in ("/sitemap.xml", "/sitemap_index.xml", "/wp-sitemap.xml")]
        seen, pages = set(), {}
        while todo and len(seen) < 200:
            sm = todo.pop(0)
            if sm in seen:
                continue
            seen.add(sm)
            try:
                _, _, xml = fetch(sm)
            except Exception:
                continue
            if "<sitemapindex" in xml:
                todo += [html.unescape(x.strip()) for x in re.findall(r"<loc>\s*([^<]+?)\s*</loc>", xml)]
                continue
            for block in re.findall(r"<url>(.*?)</url>", xml, re.S):
                loc = re.search(r"<loc>\s*([^<]+?)\s*</loc>", block)
                mod = re.search(r"<lastmod>\s*([^<]+?)\s*</lastmod>", block)
                if loc:
                    pages[html.unescape(loc.group(1))] = mod.group(1) if mod else ""
        return pages


    class Page(HTMLParser):
        """The readable text of a page: its article (or main) if it has one, without menus, headers and footers."""
        SKIP = {"script", "style", "nav", "header", "footer", "aside", "form", "noscript", "svg", "button", "select"}
        BLOCK = {"p", "li", "h1", "h2", "h3", "h4", "h5", "h6", "blockquote", "td", "th", "dd", "dt", "pre", "figcaption", "div", "section", "br", "tr"}
        MAIN = {"article", "main"}

        def __init__(self):
            super().__init__(convert_charrefs=True)
            self.skip = 0; self.main = 0; self.in_title = False
            self.title = ""; self.meta = {}; self.links = []
            self.all, self.inner = [], []   # [(heading or None, text)]
            self.buf, self.heading_tag = [], None

        def handle_starttag(self, tag, attrs):
            a = dict(attrs)
            if tag == "meta":
                k = (a.get("property") or a.get("name") or "").lower()
                if k and a.get("content"):
                    self.meta.setdefault(k, a["content"])
            elif tag == "a" and a.get("href"):
                self.links.append(a["href"])
            elif tag == "title":
                self.in_title = True
            if tag in self.SKIP:
                self.skip += 1
            if tag in self.MAIN:
                self.flush(); self.main += 1
            if tag in self.BLOCK:
                self.flush()
                if re.fullmatch(r"h[1-6]", tag):
                    self.heading_tag = tag

        def handle_endtag(self, tag):
            if tag == "title":
                self.in_title = False
            if tag in self.SKIP and self.skip:
                self.skip -= 1
            if tag in self.BLOCK or tag in self.MAIN:
                self.flush()
            if tag in self.MAIN and self.main:
                self.main -= 1

        def handle_data(self, data):
            if self.in_title:
                self.title += data
            elif not self.skip:
                self.buf.append(data)

        def flush(self):
            t = re.sub(r"\s+", " ", "".join(self.buf)).strip()
            self.buf = []
            if not t:
                self.heading_tag = None
                return
            item = ("#" if self.heading_tag else "", t)
            self.heading_tag = None
            self.all.append(item)
            if self.main:
                self.inner.append(item)

        def result(self):
            self.flush()
            body = self.inner if sum(len(t) for _, t in self.inner) > 500 else self.all
            title = self.meta.get("og:title") or self.title.strip()
            site = self.meta.get("og:site_name")
            if site and title.endswith(site):
                title = re.sub(r"\s*[|\-–—:]\s*$", "", title[: -len(site)]).strip() or title
            author = self.meta.get("citation_author") or self.meta.get("author") or self.meta.get("article:author") or ""
            return title, author, body


    def chunks(body):
        """Sections by heading, then paragraphs packed to about 1,200 characters."""
        heading, buf, out = "", [], []

        def flush():
            t = "\n\n".join(buf).strip()
            if t:
                out.append((heading, t))
            buf.clear()
        for kind, t in body:
            if kind == "#" and len(t) < 200:
                flush(); heading = t; continue
            if len(t) < 3:
                continue
            if sum(len(x) for x in buf) + len(t) > 1200:
                flush()
            buf.append(t[:4000])
        flush()
        return out


    def embed(texts):
        out = []
        for i in range(0, len(texts), 16):
            body = json.dumps({"model": model, "input": texts[i:i + 16]}).encode()
            req = urllib.request.Request("http://localhost:11434/api/embed", body, {"Content-Type": "application/json"})
            with urllib.request.urlopen(req, timeout=300) as r:
                out += json.loads(r.read())["embeddings"]
        return out


    CACHE = {}


    def crawl(rp, base, prefix, limit, delay):
        """No sitemap: follow the site's own links from its start page, breadth first."""
        start = base + prefix
        todo, seen, pages = [start], {start}, {}
        while todo and len(pages) < limit:
            u = todo.pop(0)
            if not rp.can_fetch(UA, u):
                continue
            try:
                final, ctype, text = fetch(u)
            except Exception:
                continue
            time.sleep(delay)
            if "html" not in ctype:
                continue
            pages[u] = ""
            CACHE[u] = (final, ctype, text)   # read once: indexed below without fetching it again
            p = Page(); p.feed(text)
            for h in p.links:
                v = urllib.parse.urldefrag(urllib.parse.urljoin(final, h))[0]
                if v.startswith(base + prefix) and v not in seen and not SKIP_EXT.search(v):
                    seen.add(v); todo.append(v)
        return pages


    import chromadb
    client = chromadb.PersistentClient(path=db)
    col = client.get_or_create_collection("web_pages", metadata={"hnsw:space": "cosine", "embedding_model": model})

    if cmd == "update":
        old = json.load(open(manifest_path)) if os.path.exists(manifest_path) else {}
        cur = dict(old)
        wanted = sites()
        hosts = {b for b, _ in wanted}
        for u in [u for u in old if urllib.parse.urlsplit(u).scheme + "://" + urllib.parse.urlsplit(u).netloc not in hosts]:
            col.delete(where={"url": u}); cur.pop(u, None)   # a site taken off the list
        plan = []   # (url, lastmod, delay)
        for base, prefix in wanted:
            rp = urllib.robotparser.RobotFileParser(base + "/robots.txt")
            try:
                rp.read()
            except Exception as e:
                say(f"{base}: couldn't read robots.txt ({e}); skipped"); ev("progress", f"{base}: unreachable"); continue
            if not rp.can_fetch(UA, base + prefix):
                say(f"{base}: its robots.txt doesn't allow indexing {prefix}; skipped"); ev("progress", f"{base}: not allowed by the site"); continue
            delay = max(1.0, float(rp.crawl_delay(UA) or 0))
            pages = {u: m for u, m in sitemap_urls(rp, base).items() if u.startswith(base + prefix)}
            how = "sitemap"
            if not pages:
                how = "links"
                say(f"{base}: no sitemap; following links (up to {MAX} pages)")
                pages = crawl(rp, base, prefix, MAX, delay)
            pages = {u: m for u, m in pages.items() if not SKIP_EXT.search(u) and rp.can_fetch(UA, u)}
            if len(pages) > MAX:
                say(f"{base}: {len(pages)} pages; indexing the first {MAX} (WEB_MAX_PAGES)")
                pages = dict(list(pages.items())[:MAX])
            for u in [u for u in cur if u.startswith(base) and u not in pages]:
                col.delete(where={"url": u}); cur.pop(u, None)   # gone from the site
            todo = [(u, m) for u, m in pages.items() if not (m and cur.get(u, {}).get("lastmod") == m)]
            say(f"{base}: {len(pages)} pages (from its {how}); {len(todo)} new or changed; one page every {delay:g} s")
            plan += [(u, m, delay) for u, m in todo]
        ev("start", f"{len(plan)} new or changed pages", to_index=len(plan))
        done = failed = passages = 0
        for i, (u, mod, delay) in enumerate(plan):
            cached = u in CACHE
            try:
                final, ctype, text = CACHE.pop(u, None) or fetch(u)
            except Exception as e:
                failed += 1
                if failed <= 20:
                    say(f"  couldn't fetch {u}: {e}")
                time.sleep(delay); continue
            if not cached:
                time.sleep(delay)
            if "html" not in ctype:
                continue
            p = Page(); p.feed(text)
            title, author, body = p.result()
            parts = chunks(body)
            digest = hashlib.sha1("\n".join(t for _, t in parts).encode()).hexdigest()
            if cur.get(u, {}).get("hash") != digest:
                col.delete(where={"url": u})
                if parts:
                    docs = [title + (f" — {h}" if h else "") + f"\n\n{t}" for h, t in parts]
                    try:
                        vecs = embed(docs)
                    except Exception as e:
                        say(f"  embedding failed ({e}); is Ollama running? Stopping; the rest is fetched next time.")
                        json.dump(cur, open(manifest_path, "w")); ev("failed", f"Embedding failed: {e}"); sys.exit(1)
                    key = hashlib.sha1(u.encode()).hexdigest()[:16]
                    site = urllib.parse.urlsplit(u).netloc
                    col.add(ids=[f"{key}:{k}" for k in range(len(parts))], embeddings=vecs, documents=[t for _, t in parts],
                            metadatas=[{"url": u, "site": site, "title": title, "author": author, "heading": h, "chunk": k}
                                       for k, (h, _) in enumerate(parts)])
                    passages += len(parts)
            cur[u] = {"lastmod": mod, "hash": digest, "title": title}
            done += 1
            if done % 25 == 0:
                json.dump(cur, open(manifest_path, "w"))   # kept as it goes: a stopped update carries on from here
                say(f"  {done}/{len(plan)} pages"); ev("progress", f"{done} of {len(plan)} pages", indexed=done, to_index=len(plan))
        json.dump(cur, open(manifest_path, "w"))
        say(f"Websites updated: {done} pages read, {failed} couldn't be fetched; {col.count()} passages in all")
        ev("done", f"{done} pages read" + (f", {failed} couldn't be fetched" if failed else ""), pages=len(cur), passages=col.count())
    elif cmd == "status":
        n = len(json.load(open(manifest_path))) if os.path.exists(manifest_path) else 0
        print(json.dumps({"pages": n, "passages": col.count(), "sites": domains, "model": model}) if arg == "--json"
              else f"Websites index: {n} pages, {col.count()} passages, sites {domains or '(none)'}, model {model}")
    elif cmd == "search":
        res = col.query(query_embeddings=embed([arg]), n_results=8)
        for d, m, dist in zip(res["documents"][0], res["metadatas"][0], res["distances"][0]):
            print(f"[{1 - dist:.2f}] {m['title']} <{m['url']}>" + (f" § {m['heading']}" if m.get("heading") else "") + f"\n    {d[:200]!r}")
