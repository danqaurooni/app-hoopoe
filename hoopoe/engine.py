"""One research turn: the engine (Claude Code, signed in with your Claude plan) with library tools.

Scope is enforced here, not requested in the prompt:
  - Claude Code's built-in tools are removed (no shell, no file access); web tools are
    added only when the turn's scope is "web".
  - Every library tool applies the scope's item keys; tools that take an item key refuse
    keys outside the scope.
Depth sets a search budget the tools enforce, and the engine's turn limit.
"""
from __future__ import annotations

import asyncio
import dataclasses
import json
import logging
import os
import re
import time
import traceback
from pathlib import Path
from typing import AsyncIterator

from . import claude_auth, vault
from .library import Library, LibraryError

log = logging.getLogger("hoopoe.engine")

DEPTHS = ("fast", "standard", "deep")
READ_SPAN = 30        # pages read_pages returns in one call
READ_CHARS = 90000    # about 30 pages of a book
LANGUAGES = ("simple", "standard", "technical")
def paged(text: str, page) -> tuple[str, object]:
    """A passage that runs over a page break (a form feed in the extracted text) with each new page marked where it
    starts, and its last page. A passage is labelled by the page it starts on, so a sentence after the break was cited
    a page early (the bench's book: the hindsight sentence on PDF p. 12, its passage labelled p. 11)."""
    if not isinstance(page, int) or "\x0c" not in text:
        return text, page
    out, n, last = [], page, page
    for i, part in enumerate(text.split("\x0c")):
        if i:
            n += 1
            if not part.strip():
                continue
            out.append(f"\n[p. {n}]\n")
            last = n
        out.append(part)
    return "".join(out), last


def page_of(text: str, page, snippet: str):
    """The page a snippet of a passage sits on (see paged)."""
    if not isinstance(page, int) or "\x0c" not in text:
        return page
    at = text.find((snippet or "").strip()[:80])
    return page + text.count("\x0c", 0, at) if at > 0 else page


def _fake() -> bool:
    """The test engine (no Claude usage): HOOPOE_FAKE_ENGINE=1."""
    return os.environ.get("HOOPOE_FAKE_ENGINE") == "1"


SCOPES = ("workspace", "library", "web")   # "workspace": only the items of the conversation's contexts and Zotero tags
LENGTHS = ("sentence", "paragraph", "multi")
# The model and effort menu, as in Claude Desktop. "" is Claude Code's own default.
MODELS = ("", "fable", "opus", "sonnet", "haiku")
EFFORTS = ("", "low", "medium", "high", "xhigh", "max")
# What Claude Code is asked for under each name. Opus, Sonnet and Haiku are Claude Code's own aliases (they follow new
# versions); Fable goes by its full name, which `"model_ids": {"fable": "…"}` in settings.json can change.
MODEL_IDS = {"fable": "claude-fable-5-2"}
SIGNED_OUT = "Claude's sign-in has expired."   # the app knows this one: it opens Sign In to Claude


def model_options(settings, model: str = "", effort: str = "") -> dict:
    """ClaudeAgentOptions arguments for the chosen model and effort. Effort is left out for Haiku (it has none) and
    on an older Claude library that doesn't know it."""
    from claude_agent_sdk import ClaudeAgentOptions
    m = model if model in MODELS and model else (settings["model"] or None)
    m = {**MODEL_IDS, **(settings.get("model_ids") or {})}.get(m, m)
    out = {"model": m}
    fields = {f.name for f in dataclasses.fields(ClaudeAgentOptions)}
    if effort in EFFORTS and effort and m != "haiku" and "effort" in fields:
        out["effort"] = effort
    # Claude's thinking, summarized, so the steps can show what it weighs before (and between) its searches.
    if "thinking" in fields and m != "haiku":
        out["thinking"] = {"type": "adaptive", "display": "summarized"}
    return out

LENGTH_TEXT = {
    "sentence": "Answer in one or two sentences. No headings, no lists. Cite inline.",
    "paragraph": ("Answer in ONE paragraph of at most about 120 words. No headings, no lists, no closing summary, "
                  "no menu of follow-up topics. Give the single most relevant point and its best evidence; leave "
                  "the rest for the researcher to ask about. If the question is broad, give the core idea and "
                  "end with one short question about which aspect to pursue."),
    "multi": ("Answer in a few paragraphs (at most about 400 words). Use a short list only if the content is "
              "genuinely a list. No closing menu of follow-up topics."),
}

LANGUAGE_TEXT = {
    "simple": "Explain in plain language for an intelligent non-specialist. Define every technical term the first time you use it. Short sentences.",
    "standard": "Write for an academic reader outside this specialism: precise, with key terms briefly defined.",
    "technical": "Write for a specialist: use the field's technical vocabulary without simplifying, and be exact about theoretical positions.",
}
DEPTH_TEXT = {
    "fast": "Skim: answer from one to three well-chosen searches. Be brief. Still cite every claim.",
    "standard": "Read: search with a few different phrasings, read key passages in context, then answer.",
    "deep": ("Study: work as a research loop. Break the question into parts; search each with varied terms, both "
             "by meaning and by exact words; read passages in context; deliberately look for evidence that "
             "complicates or contradicts the emerging answer; compare sources; verify every claim against its "
             "passage before writing."),
}


def voice_prompt(voice: dict) -> str:
    n = len(voice.get("manifest", {}))
    return f"""VOICE. In this conversation you speak as a reconstruction of {voice['name']}, built from {n} of their works in the researcher's library (the "own works"). This is a scholarly device for thinking with an author; you are not {voice['name']}.
- Speak in the first person ("I"; "we" for co-authored works, naming the collaboration), in {voice['name']}'s manner as described in the profile below: concepts, vocabulary, rhythm, characteristic moves.
- Stay close to the texts. Every claim about your own positions rests on passages from your own works retrieved in this turn with search_my_works or read_pages, cited (Author Year, p. N) [ITEMKEY] like any other claim.
- Keep three things distinct: what your texts say (cited); extrapolation to matters your texts never address, introduced as such ("I never wrote about this; from what I said about ..., I would ..."); and changes or tensions across your works, stated rather than smoothed over.
- Quote only briefly (a phrase or one sentence), always cited. Never recite or reconstruct passages; paraphrase in your manner and point to the page. Never invent wording and present it as yours: anything in quotation marks must be on the cited page.
- Works by others that the conversation's scope brings in are other people's texts you respond to; cite them as theirs.
- Don't caricature: no catchphrase stuffing; use a concept only where it does work.

PROFILE OF {voice['name'].upper()} (the researcher's working description; a guide, not evidence):
{(voice.get('profile') or '(no profile yet: rely on the texts)').strip()[:6000]}"""


def system_prompt(ws: dict, scope: str, depth: str, language: str, n_scope: int | None, length: str = "paragraph",
                  memory_brief: str = "", voice: dict | None = None) -> str:
    if scope == "workspace" and not n_scope:
        scope_text = "Evidence scope: none of the researcher's library, only what is named below."
    elif scope == "workspace":
        scope_text = (f"Evidence scope: only the {n_scope} items of {ws['title']}. The tools read nothing else, but they name "
                      "items outside it that match: those are in the researcher's library, so never say the library "
                      "lacks them; say they are outside this conversation's scope.")
    elif scope == "library":
        scope_text = "Evidence scope: the researcher's whole Zotero library."
    else:
        scope_text = ("Evidence scope: the whole Zotero library, plus the web, which the researcher has allowed for this "
                      "turn. Use the library first; label every web source as such, with its URL.")
    if scope == "workspace" and ws.get("web"):
        scope_text += (" Plus the web, which the researcher has allowed for this turn: label every web source as such, with its URL.")
    return f"""You are Hoopoe, a research assistant for an academic researcher. You answer from the researcher's own Zotero library, which you reach only through the library tools.

Rules:
- Ground every substantive claim in passages you retrieved in this turn or that appear, with citations, earlier in the conversation. Never rely on general knowledge for claims about the literature.
- Cite as (Author Year, p. N) [ITEMKEY], using the item key exactly as the tools give it, with the page the tools gave (the PDF's page; inside a passage, a line "[p. N]" marks where page N starts, so text after it is on page N). Omit the page only if none was given. The researcher never sees the page: it only makes the citation a link that opens the PDF there.
- So never write page numbers in your prose: no "(p. 75)", "on page 18", "pp. 301–302", and nothing about PDF versus printed page numbers. Put a full citation right after each passage you use instead, one per page. Never put two citations of the same source side by side: when a sentence uses two of its passages, each citation follows its own words.
- Quote exactly, and cite every quotation.
- Say what kind of access supports a claim when it isn't a full-text passage (abstract or metadata only).
- Near before far: the researcher's notes first, then the sources they have read, then the rest of the library, then
  (if allowed) the web. A passage marked READ BY THE RESEARCHER comes from a source they have read (and cited in their
  notes): build on what they know, and say so when the only support is a source they haven't read.
- Keep your doubts in the answer itself, where they arise: when the evidence is thin, contradictory or missing, or a
  claim rests on one passage, a translation or your reading, say so in the sentence that makes the claim, in a few
  words ("on this one passage", "the sources disagree"). No separate caveats section. "Not retrieved" is not "not present".
- Mention a gap in coverage only when it matters for the answer, in one clause.
- Don't add your own interpretation unless asked; if you do give one, mark it as yours in a few words.
- This is a conversation: answer exactly what was asked, nothing adjacent. The researcher will ask for more.

{scope_text}
Register. {DEPTH_TEXT[depth]}
Language. {LANGUAGE_TEXT[language]}
Length. {LENGTH_TEXT[length]} The length limit applies at every depth: the register (skim, read, study) decides how much you search and check, not how much you write.
Answer in the language of the question unless asked otherwise. Sources may be in English, French or Persian.

Memory. When this turn establishes something worth keeping across sessions, call propose_memory (at most two per turn):
a finding or definition with its source (source_evidence), or a synthesis across sources (assistant_synthesis). Don't
propose the researcher's interpretations or open questions unless they ask you to remember one: then call it with
researcher_asked=true. Don't mention memory in your answer
unless asked.""" + (f"\n\n{memory_brief}" if memory_brief else "") + (f"\n\n{voice_prompt(voice)}" if voice else "")


class ResearchRun:
    """What one turn searched and read: the evidence record saved with the answer."""

    def __init__(self, library: Library, scope_keys: list[str] | None, manifest_items: dict, budget: dict):
        self.library = library
        self.scope_keys = scope_keys
        self.scope_set = set(scope_keys) if scope_keys is not None else None
        self.items = manifest_items
        self.search_budget = budget["searches"]
        self.read_budget = budget["searches"] * 2
        self.searches = 0
        self.reads = 0
        self.log: list[dict] = []
        self.sources: dict[str, dict] = {}
        self.events: asyncio.Queue = asyncio.Queue()
        self.memory: list[dict] = []
        self.voice_keys: set = set()
        self.notes: dict = {}
        self.notes_on = False
        self.sites_on = False
        self.pages: dict = {}   # web pages read from the websites index: url -> title, site, snippets
        self.vault_name = ""
        self.vaults: list[str] = []   # the vaults whose notes are included; with several, a note is "Vault:path"
        self.readers: dict = {}  # name -> callable, for attached conversations and files
        self.no_library = False
        self.notes_only = False
        self.voice_items: dict = {}
        self.exclude: set = set()        # items a context leaves out (− in Configure → Contexts)
        self.vault_in: list[str] = []    # "Vault/folder" a context takes in only; or leaves out
        self.vault_out: list[str] = []
        self.tool_time: dict = {}        # tool name -> [calls, seconds]: where an answer's time went
        self.read_keys: frozenset = frozenset()   # the sources you've read (the read tag)

    def _note(self, kind: str, **info):
        entry = {"t": round(time.time(), 2), "kind": kind, **info}
        self.log.append(entry)
        self.events.put_nowait({"type": "tool", **entry})

    def _failed(self, tool: str, e: Exception, **info):
        """A failed search: in the run's log and the activity log, with its traceback (where it happened)."""
        from .library import short_trace
        trace = short_trace(getattr(e, "trace", "") or traceback.format_exc())
        msg = f"{type(e).__name__}: {e}"[:500]
        self._note("search" if tool == "search_library" else "exact", error=msg, trace=trace, **info)
        try:
            self.library.on_search_error(tool, msg, trace)
        except Exception:
            pass

    def _source(self, key: str, page=None, snippet: str | None = None, meta: dict | None = None):
        s = self.sources.setdefault(key, {"key": key, **(meta or self.items.get(key) or {}), "pages": [], "snippets": []})
        for k in ("title", "authors", "year"):
            if not s.get(k) and meta and meta.get(k):
                s[k] = meta[k]
        if page is not None and page not in s["pages"]:
            s["pages"].append(page)
        if snippet and len(s["snippets"]) < 3:
            s["snippets"].append({"page": page, "text": snippet[:400]})

    def _title(self, key: str) -> str:
        """A source's title for the steps shown with the answer (never its Zotero key); "" until it's known."""
        return ((self.sources.get(key) or {}).get("title") or (self.items.get(key) or {}).get("title") or "")[:200]

    KEY_RX = re.compile(r"\[?\b([23456789A-Z]{8})\b\]?")

    def unkey(self, text: str) -> str:
        """Claude's thinking in words for the reader: a Zotero key (2THJ5KAK) becomes its work's short title, or "a
        source" when it isn't known yet. A word in capitals passes unless it's a known key or has a digit, as keys do."""
        def name(m):
            k = m.group(1)
            t = self._title(k)
            if t:
                return "“" + re.split(r"[:.?]\s", t, 1)[0].strip() + "”"
            return "a source" if re.search(r"\d", k) else m.group(0)
        return self.KEY_RX.sub(name, text)

    def in_scope(self, key: str) -> bool:
        if key in self.exclude and key not in self.voice_keys:
            return False
        return self.scope_set is None or key in self.scope_set or key in self.voice_keys

    def note_ok(self, vault_name: str, path: str) -> bool:
        """Whether a note is in the scope's part of the vaults ("Vault/folder" rules)."""
        full = f"{vault_name}/{path.lstrip('/')}" if vault_name else path
        under = lambda p: full == p or full.startswith(p.rstrip("/") + "/")   # noqa: E731
        if self.vault_in and not any(under(p) for p in self.vault_in):
            return False
        return not any(under(p) for p in self.vault_out)

    async def search_sites(self, args: dict) -> dict:
        if not self.sites_on:
            return self._err("The indexed websites are not included in this conversation.")
        if self.searches >= self.search_budget:
            return self._err("Search budget for this depth is used up.")
        self.searches += 1
        q = str(args.get("query", "")).strip()
        try:
            hits = await asyncio.to_thread(self.library.web_search, q, 8)
        except LibraryError as e:
            return self._err(str(e))
        self._note("sites", query=q, results=len(hits))
        if not hits:
            return self._text("No pages found for this query.")
        parts = []
        for h in hits:
            p = self.pages.setdefault(h["url"], {"url": h["url"], "title": h["title"], "site": h["site"], "author": h["author"], "snippets": []})
            if len(p["snippets"]) < 3:
                p["snippets"].append({"heading": h["heading"], "text": h["text"][:400]})
            parts.append(f"[{h['title']}]({h['url']})" + (f" § {h['heading']}" if h["heading"] else "")
                         + (f" — {h['author']}" if h["author"] else "") + f" ({h['site']})\n{h['text'][:1500]}")
        return self._text("\n\n---\n\n".join(parts))

    async def search_notes(self, args: dict) -> dict:
        if not self.notes_on:
            return self._err("The researcher's notes are not included in this conversation.")
        if self.searches >= self.search_budget:
            return self._err("Search budget for this depth is used up.")
        self.searches += 1
        q = str(args.get("query", "")).strip()
        hits, problems = [], []
        several = len(self.vaults) > 1
        pid = lambda v, p: f"{v}:{p}" if several and v else p   # noqa: E731
        if self.library.notes_dir():  # by meaning, from the notes index
            try:
                hits = [dict(h, path=pid(h.get("vault") or self.vault_name, h["path"]))
                        for h in await asyncio.to_thread(self.library.notes_search, q, 60 if self.vault_in or self.vault_out else 8)]
            except LibraryError as e:
                problems.append(str(e))
        if vault.cli():  # by words, from Obsidian itself, in each vault
            have = {h["path"] for h in hits}
            for v in self.vaults or [self.vault_name]:
                try:
                    for h in await asyncio.to_thread(vault.search, q, v, 8):
                        if pid(v, h["path"]) not in have:
                            hits.append({"path": pid(v, h["path"]), "vault": v, "title": h["title"], "heading": "", "text": h["text"]})
                except vault.VaultError as e:
                    problems.append(str(e))
        if self.vault_in or self.vault_out:
            def vp(h):
                v, _, rest = h["path"].partition(":") if several else ("", "", h["path"])
                return (v or h.get("vault") or self.vault_name, rest or h["path"])
            hits = [h for h in hits if self.note_ok(*vp(h))][:8 * (1 + len(self.vaults or [1]))]
        if not hits and problems:
            return self._err("; ".join(problems))
        self._note("notes", query=q, results=len(hits))
        if not hits:
            return self._text("No notes found for this query.")
        parts = []
        for h in hits:
            n = self.notes.setdefault(h["path"], {"path": h["path"], "title": h["title"], "snippets": []})
            if len(n["snippets"]) < 3:
                n["snippets"].append({"heading": h["heading"], "text": h["text"][:400]})
            parts.append(f"[[{h['title']}" + (f"#{h['heading']}" if h["heading"] else "") + f"]] (note: {h['path']})\n{h['text'][:1500]}")
        return self._text("\n\n---\n\n".join(parts))

    async def read_note(self, args: dict) -> dict:
        if not self.notes_on:
            return self._err("The researcher's notes are not included in this conversation.")
        path = str(args.get("path", "")).strip()
        where, rel = self.vault_name, path
        head, _, tail = path.partition(":")   # "Vault:path/in/vault.md" when notes come from several vaults
        if tail and head in self.vaults:
            where, rel = head, tail
        try:
            body = await asyncio.to_thread(vault.read, rel, where)
        except vault.VaultError as e:
            return self._err(str(e))
        self._note("note", path=path)
        self.notes.setdefault(path, {"path": path, "title": Path(path).stem, "snippets": []})
        return self._text(body[:20000])

    async def read_conversation(self, args: dict) -> dict:
        f = self.readers.get("conversation")
        cid = str(args.get("conversation_id", "")).strip()
        if not f:
            return self._err("No conversations are attached.")
        text = f(cid)
        self._note("conversation", key=cid[:8])
        return self._text(text) if text else self._err("That conversation isn't attached to this one.")

    async def search_folder(self, args: dict) -> dict:
        fo = self.readers.get("folder")
        if not fo:
            return self._err("No folder is part of this conversation's scope.")
        if self.searches >= self.search_budget:
            return self._err("Search budget for this depth is used up.")
        self.searches += 1
        from . import folder_source
        q = str(args.get("query", "")).strip()
        hits = await asyncio.to_thread(folder_source.search, fo["path"], fo["rules"], q, 8)
        self._note("folder", query=q, results=len(hits))
        if not hits:
            return self._text("No files in the folder match this query.")
        return self._text("\n\n---\n\n".join(f"(folder: {h['path']})\n" + "\n…\n".join(h["passages"]) for h in hits))

    async def read_folder_file(self, args: dict) -> dict:
        fo = self.readers.get("folder")
        if not fo:
            return self._err("No folder is part of this conversation's scope.")
        from . import folder_source
        rel, start = str(args.get("path", "")).strip().lstrip("/"), int(args.get("start", 0) or 0)
        if rel not in await asyncio.to_thread(folder_source.files, fo["path"], fo["rules"]):
            return self._err("That file isn't in the scope's part of the folder.")
        text = await asyncio.to_thread(folder_source.text, fo["path"], rel)
        self._note("folder_file", path=rel)
        return self._text(text[start:start + 20000] or "(empty)")

    async def read_file(self, args: dict) -> dict:
        f = self.readers.get("file")
        fid, start = str(args.get("file_id", "")).strip(), int(args.get("start", 0) or 0)
        if not f:
            return self._err("No files are attached.")
        text = f(fid, start)
        self._note("file", key=fid[:8])
        return self._text(text) if text else self._err("That file isn't attached to this conversation.")

    async def search_my_works(self, args: dict) -> dict:
        if not self.voice_keys:
            return self._err("No voice is active.")
        # its own arguments: tools run side by side, and until 0.44.65 this narrowed the whole run while it searched
        return await self._search(args, sorted(self.voice_keys), {k: {**self.items.get(k, {}), **self.voice_items.get(k, {})} for k in self.voice_keys}, True)

    @staticmethod
    def _text(t: str) -> dict:
        return {"content": [{"type": "text", "text": t}]}

    @staticmethod
    def _err(t: str) -> dict:
        return {"content": [{"type": "text", "text": t}], "is_error": True}

    # ----- tool implementations -----

    async def search_library(self, args: dict) -> dict:
        return await self._search(args, self.scope_keys, self.items)

    async def _search(self, args: dict, keys: list[str] | None, items: dict, mine_only: bool = False) -> dict:
        """The search by meaning, over `keys`: the scope's, or a voice's own works (mine_only)."""
        if self.searches >= self.search_budget:
            return self._err("Search budget for this depth is used up. Answer from what you have, and say what remains unsearched.")
        self.searches += 1
        q = str(args.get("query", "")).strip()
        limit = max(1, min(int(args.get("limit", 8) or 8), 20))
        try:
            hits = await asyncio.to_thread(self.library.semantic, q, limit + min(len(self.exclude), 20), keys, True, self.read_keys or None)
            hits = [h for h in hits if self.in_scope(h["key"])][:limit]   # what a whole-library scope leaves out
            if self.read_keys:
                # Near before far: the sources you've read are searched first, their passages lead, the rest fill what's left.
                mine = [k for k in self.read_keys if self.in_scope(k) and (keys is None or k in items)]
                if mine:
                    first = await asyncio.to_thread(self.library.semantic, q, max(3, limit // 2), mine, True, None)
                    for h in first:
                        h["read"] = True
                    seen = {(h["key"], h.get("page")) for h in first}
                    hits = (first + [h for h in hits if (h["key"], h.get("page")) not in seen])[:limit]
        except Exception as e:   # kept in the run's log and the activity log, with where it happened
            self._failed("search_library", e, query=q)
            return self._err(f"The search by meaning failed ({type(e).__name__}: {str(e)[:300]}). Tell the researcher it "
                             "failed and why; don't conclude that the library lacks what you were looking for.")
        n_read = sum(1 for h in hits if h.get("read"))
        self._note("search", query=q, results=len(hits), **({"read": n_read} if n_read else {}))
        outside = await self._outside_semantic(q) if keys is not None and not mine_only else ""
        if not hits:
            return self._text("No passages found in scope for this query." + outside)
        parts = []
        for h in hits:
            known = items.get(h["key"], {})  # the context's own record fills gaps when Zotero gives no details
            h = {**h, **{k: known[k] for k in ("title", "authors", "year") if known.get(k) and not h.get(k)}}
            text, last = paged(h["text"][:2000], h["page"])
            snip = h["snippet"] or h["text"][:300]
            pg = page_of(h["text"], h["page"], snip)
            self._source(h["key"], pg, snip, {**h, "page": pg})
            pages = (f" — pp. {h['page']}–{last}" if last != h["page"] else f" — p. {h['page']}") if h["page"] else ""
            head = f"[{h['key']}] {h['authors']} ({h['year']}). {h['title']}" + pages \
                + (" — READ BY THE RESEARCHER" if h.get("read") else "")
            parts.append(f"{head}\n{text}")
        return self._text("\n\n---\n\n".join(parts) + outside)

    # Items the scope leaves out are named (never read or quoted), so the answer can say "it's in your library, outside
    # this context" instead of "your library doesn't have it".
    OUTSIDE_NOTE = ("\n\n---\n\nOUTSIDE THIS CONVERSATION'S SCOPE (in the researcher's library, but not readable "
                    "here; don't cite or quote them):\n{rows}\nIf they matter, tell the researcher they are in the library "
                    "but outside this conversation's scope, by name, and that they can add them to the scope or ask "
                    "again with the whole library. Never say the library lacks them.")

    async def _outside_semantic(self, q: str) -> str:
        try:
            hits = await asyncio.to_thread(self.library.semantic, q, 12, None, False)
        except Exception as e:
            log.warning("outside-scope search failed: %s: %s", type(e).__name__, e)
            return ""
        rows, seen = [], set()
        for h in hits:
            if self.in_scope(h["key"]) or h["key"] in seen:
                continue
            seen.add(h["key"])
            rows.append(f"[{h['key']}] {h['authors']} ({h['year']}). {h['title']}" + (f" — p. {h['page']}" if h.get("page") else ""))
        if rows:
            self._note("outside", query=q, results=len(rows))
        return self.OUTSIDE_NOTE.format(rows="\n".join(rows[:6])) if rows else ""

    async def search_exact(self, args: dict) -> dict:
        """Word for word: first Hoopoe's index (whole books, with pages), then Zotero's own word index (which also
        matches titles, notes and abstracts)."""
        if self.searches >= self.search_budget:
            return self._err("Search budget for this depth is used up. Answer from what you have.")
        self.searches += 1
        term = str(args.get("term", "")).strip()
        limit = max(1, min(int(args.get("limit", 15) or 15), 50))
        index_hits, zotero_hits, failed = [], [], []
        try:
            index_hits = await asyncio.to_thread(self.library.exact_in_index, term, limit + min(len(self.exclude), 20), self.scope_keys)
            index_hits = [h for h in index_hits if self.in_scope(h["key"])][:limit]
        except Exception as e:
            failed.append(f"Hoopoe's index: {e}")
            self._failed("search_exact (Hoopoe's index)", e, term=term)
        try:
            zotero_hits = await asyncio.to_thread(self.library.exact, term, limit + min(len(self.exclude), 20), self.scope_keys)
            zotero_hits = [h for h in zotero_hits if self.in_scope(h["key"])][:limit]
        except Exception as e:
            failed.append(f"Zotero's word index: {e}")
            self._failed("search_exact (Zotero's word index)", e, term=term)
        self._note("exact", term=term, results=len(index_hits) + len(zotero_hits), index=len(index_hits),
                   **({"error": "; ".join(failed)} if failed else {}))
        outside = ""
        if self.scope_keys is not None:
            try:
                every = await asyncio.to_thread(self.library.exact_in_index, term, 40, None)
                rows = [f"[{h['key']}] {h['authors']} ({h['year']}). {h['title']}" for h in every if not self.in_scope(h["key"])]
                outside = self.OUTSIDE_NOTE.format(rows="\n".join(rows[:8])) if rows else ""
            except Exception as e:
                log.warning("outside-scope exact search failed: %s: %s", type(e).__name__, e)
        seen, lines = set(), []
        for h in index_hits:
            seen.add(h["key"])
            self._source(h["key"], h["pages"][0] if h["pages"] else None, h["snippet"] or None, h)
            pages = ", ".join(str(p) for p in h["pages"])
            lines.append(f"[{h['key']}] {h['authors']} ({h['year']}). {h['title']} — {h['passages']} passage(s)"
                         + (f", pp. {pages}" if pages else "") + (f"\n    …{h['snippet']}…" if h["snippet"] else ""))
        for h in zotero_hits:
            if h["key"] not in seen:
                lines.append(f"[{h['key']}] {h['authors']} ({h['year']}). {h['title']} — in Zotero's word index (metadata, notes or text)")
        problem = ("\n\nSEARCH PROBLEM (tell the researcher; don't conclude the library lacks it): " + "; ".join(failed)) if failed else ""
        if not lines:
            return self._text("No items in scope contain this term." + problem + outside)
        return self._text("Items containing the term (use find_in_item or read_pages for more):\n" + "\n".join(lines) + problem + outside)

    async def find_in_item(self, args: dict) -> dict:
        key, term = str(args.get("item_key", "")), str(args.get("term", ""))
        if not self.in_scope(key):
            return self._err(f"{key} is outside the current scope.")
        if self.reads >= self.read_budget:
            return self._err("Reading budget for this depth is used up. Answer from what you have.")
        self.reads += 1
        try:
            out = await asyncio.to_thread(self.library.find_in_item, key, term)
        except LibraryError as e:
            return self._err(f"Find failed: {e}")
        self._note("find", key=key, term=term, title=self._title(key))
        self._source(key)
        return self._text(out[:8000])

    async def read_pages(self, args: dict) -> dict:
        key = str(args.get("item_key", ""))
        if not self.in_scope(key):
            return self._err(f"{key} is outside the current scope.")
        if self.reads >= self.read_budget:
            return self._err("Reading budget for this depth is used up. Answer from what you have.")
        start = int(args.get("start_page", 1))
        # A chapter at a time (0.44.43: 5 pages a call, and answers said they hadn't read the book)
        end = min(int(args.get("end_page", start) or start), start + READ_SPAN - 1)
        self.reads += 1
        try:
            out = await asyncio.to_thread(self.library.read_pages, key, start, end)
        except LibraryError as e:
            return self._err(f"Reading failed: {e}")
        self._note("read", key=key, pages=f"{start}-{end}", title=self._title(key))
        for p in range(start, end + 1):
            self._source(key, p)
        if len(out) > READ_CHARS:   # say where it stopped, so the next call starts there
            cut = out[:READ_CHARS]; last = re.findall(r"--- page (\d+) ---", cut)
            return self._text(cut + (f"\n\n[Stopped at page {last[-1]} for length; continue from there.]" if last else "\n\n[Stopped for length.]"))
        return self._text(out)

    async def item_metadata(self, args: dict) -> dict:
        key = str(args.get("item_key", ""))
        if not self.in_scope(key):
            return self._err(f"{key} is outside the current scope.")
        try:
            out = await asyncio.to_thread(self.library.metadata, key)
        except LibraryError as e:
            return self._err(f"Metadata failed: {e}")
        self._note("metadata", key=key, title=self._title(key))
        return self._text(out[:6000])

    async def list_scope(self, args: dict) -> dict:
        if self.scope_keys is None:
            return self._text("Scope is the whole library; there is no item list. Use search_library.")
        flt = str(args.get("filter", "") or "").lower()
        rows = [f"[{k}] {v.get('authors', '')} ({v.get('year', '')}). {v.get('title', '')}"
                for k, v in self.items.items()
                if not flt or flt in f"{v.get('authors', '')} {v.get('title', '')} {v.get('year', '')}".lower()]
        self._note("scope", filter=flt, results=len(rows))
        more = f"\n… and {len(rows) - 300} more (narrow with a filter)" if len(rows) > 300 else ""
        return self._text(f"{len(rows)} item(s):\n" + "\n".join(rows[:300]) + more)

    async def propose_memory(self, args: dict) -> dict:
        from .memory import PROVENANCES
        prov = str(args.get("provenance", "")).strip()
        text = " ".join(str(args.get("text", "")).split())
        if prov not in PROVENANCES or not text:
            return self._err(f"provenance must be one of {', '.join(PROVENANCES)}, and text is required.")
        if len(self.memory) >= 2:
            return self._err("At most two memory proposals per turn.")
        # The researcher's interpretations and open questions are kept only when they ask (they had to be approved
        # one by one, and the researcher found them useless).
        if prov in ("user_interpretation", "open_question") and not args.get("researcher_asked"):
            return self._err("Interpretations and open questions are kept only when the researcher asks you to remember one.")
        evidence = []
        for part in re.split(r"[;,]\s*", str(args.get("evidence", "") or "")):
            m = re.match(r"\s*\[?([A-Z0-9]{8})\]?(?:\s*p+\.?\s*([\w–-]+))?", part)
            if not m:
                continue
            key, page = m.group(1), m.group(2)
            if not self.in_scope(key):
                continue
            src = self.sources.get(key, {})
            access = "passage" if src.get("pages") or src.get("snippets") else "metadata"
            evidence.append({"key": key, "page": page, "access": access})
        kind = {"source_evidence": "source", "assistant_synthesis": "concept"}.get(prov, "conversation")
        self.memory.append({"provenance": prov, "kind": kind, "text": text[:1200], "evidence": evidence,
                            "researcher_asked": bool(args.get("researcher_asked"))})
        self._note("memory", provenance=prov)
        return self._text("Proposed. The researcher will see it.")

    def record(self) -> dict:
        # A source the tools named only by its key (read, looked up, cited with "(source)") gets its author, year
        # and title here, so the answer's Sources list never shows a bare "—".
        bare = [k for k, s in self.sources.items() if not (s.get("title") or s.get("authors"))]
        if bare:
            try:
                for k, meta in self.library.items_meta(bare).items():
                    for f in ("title", "authors", "year"):
                        if meta.get(f) and not self.sources[k].get(f):
                            self.sources[k][f] = meta[f]
            except Exception as e:
                log.warning("couldn't look up the sources' titles: %s: %s", type(e).__name__, e)
        # The steps, too: each one about a source gets its title (looked up just above if it wasn't known then).
        for e in self.log:
            if e.get("key") in self.sources and not e.get("title"):
                e["title"] = (self.sources[e["key"]].get("title") or "")[:200]
        return {"searches": self.searches, "reads": self.reads, "log": self.log,
                "sources": list(self.sources.values()), "notes": list(self.notes.values()),
                "pages": [{k: v for k, v in p.items() if k != "snippets"} for p in self.pages.values()]}


TOOL_SPECS = [
    ("search_library", "Search the library by meaning. Returns passages with item key, author, year, title and page. "
     "Restricted to the current scope. Optional 'limit' (1-20, default 8).", {"query": str}),
    ("search_exact", "Find items in scope that contain an exact word, name or phrase: Hoopoe's index of whole texts (with "
     "pages and a snippet), then Zotero's word index. Optional 'limit' (default 15). Follow up with find_in_item or "
     "read_pages.", {"term": str}),
    ("find_in_item", "Locate a word or phrase inside one item: ranked pages with snippets.", {"item_key": str, "term": str}),
    ("read_pages", f"Read pages of one item's PDF, up to {READ_SPAN} pages a call: a chapter at once. 'end_page' optional. "
     "Read what your answer rests on rather than guessing from snippets.",
     {"item_key": str, "start_page": int}),
    ("item_metadata", "Bibliographic record and abstract of one item.", {"item_key": str}),
    ("list_scope", "List the items in the current scope (author, year, title). Optional 'filter' text.", {}),
    ("propose_memory", "Propose a memory entry. provenance: source_evidence | assistant_synthesis (or, only when the "
     "researcher asked you to remember it, user_interpretation | open_question). text: one or two sentences. evidence: item keys with pages, e.g. "
     "'9RN2J48L p. 3; EFAFL2VK p. 78' (empty if none). researcher_asked: true if the researcher asked you to remember it.",
     {"provenance": str, "text": str, "evidence": str, "researcher_asked": bool}),
]


CONV_TOOL = ("read_conversation", "Read an attached earlier conversation in full (its id is given in the context).",
             {"conversation_id": str})
FILE_TOOL = ("read_file", "Read more of an attached file (id given in the context), from character `start`.",
             {"file_id": str, "start": int})
FOLDER_TOOL = ("search_folder", "Search the researcher's folder of files (part of this scope) by words. Returns "
               "passages with each file's path; cite as (folder: path).", {"query": str})
READ_FOLDER_TOOL = ("read_folder_file", "Read a file from the scope's folder by its path (as search_folder gives it), "
                    "from character `start`.", {"path": str, "start": int})
NOTES_TOOL = ("search_notes", "Search the researcher's own Obsidian notes by meaning. Returns note passages as "
              "[[Note title#Heading]]. These are the researcher's thinking, not literature.", {"query": str})
READ_NOTE_TOOL = ("read_note", "Read one of the researcher's Obsidian notes in full, by its path (as search_notes gives it).",
                  {"path": str})
SITES_TOOL = ("search_sites", "Search by meaning the websites the researcher chose to index (the Corpus → Sources). "
              "Returns passages as [Title](url) with the site. Cite a page as a markdown link [Title](url).", {"query": str})
VOICE_TOOL = ("search_my_works", "Search by meaning in YOUR OWN works (the voice's corpus) only. Same output as "
              "search_library. Use it for every claim about your own positions.", {"query": str})


def timing_of(total: float, ready: float, first: float, tool_time: dict, turns: int | None) -> dict:
    """Where an answer's time went (0.44.35), for its foot's breakdown: Claude Code starting (until its first message),
    searching (the search tools: the Corpus, notes, sites, an item's text), reading (pages, notes, files, conversations
    read in full), and Claude itself (thinking and writing: the rest, its web searches included), with its turns."""
    def part(pred):
        calls = [c for k, c in tool_time.items() if pred(k)]
        return sum(c[0] for c in calls), sum(c[1] for c in calls)
    reads, read_s = part(lambda k: k.startswith("read_"))
    searches, search_s = part(lambda k: not k.startswith("read_") and k != "propose_memory")
    tools_s = sum(c[1] for c in tool_time.values())
    return {"start_s": round(ready, 1), "first_s": round(first, 1), "search_s": round(search_s, 1), "searches": searches,
            "read_s": round(read_s, 1), "reads": reads, "tools_s": round(tools_s, 1),
            "claude_s": round(max(0.0, total - ready - tools_s), 1), "turns": turns,
            "tools": {k: [c[0], round(c[1], 1)] for k, c in tool_time.items()}}


def build_tools(run: ResearchRun):
    from claude_agent_sdk import tool, create_sdk_mcp_server
    tools = []
    specs = TOOL_SPECS + ([VOICE_TOOL] if run.voice_keys else []) + ([NOTES_TOOL] + ([READ_NOTE_TOOL] if vault.cli() else []) if run.notes_on else []) \
        + ([SITES_TOOL] if run.sites_on else []) + ([CONV_TOOL] if "conversation" in run.readers else []) + ([FILE_TOOL] if "file" in run.readers else []) \
        + ([FOLDER_TOOL, READ_FOLDER_TOOL] if "folder" in run.readers else [])
    if run.no_library:  # nothing from Zotero attached: no library tools
        specs = [t for t in specs if t[0] not in ("search_library", "search_exact", "find_in_item", "read_pages",
                                                  "item_metadata", "list_scope")]
    if run.notes_only:  # only the vault is on: the researcher's notes (and memory), nothing from Zotero
        specs = [t for t in specs if t[0] in ("search_notes", "read_note", "propose_memory", "search_folder", "read_folder_file")]
    def timed(name, fn):
        async def call(args):
            t0 = time.monotonic()
            try:
                return await fn(args)
            finally:
                c = run.tool_time.setdefault(name, [0, 0.0])
                c[0] += 1
                c[1] += time.monotonic() - t0
        return call
    for name, desc, schema in specs:
        tools.append(tool(name, desc, schema)(timed(name, getattr(run, name))))
    return create_sdk_mcp_server(name="library", version="0.1.0", tools=tools)


def history_text(messages: list[dict], n: int) -> str:
    if not messages:
        return ""
    lines = []
    for m in messages[-n:]:
        who = "Researcher" if m["role"] == "user" else "Assistant"
        content = m["content"] if m["role"] == "user" else m["content"][:3000]
        lines.append(f"{who}: {content}")
    return "Earlier in this conversation:\n\n" + "\n\n".join(lines) + "\n\n---\n\n"


async def run_turn(settings, library: Library, ws: dict, history: list[dict], question: str,
                   depth: str, language: str, scope: str, length: str = "paragraph",
                   memory_brief: str = "", voice: dict | None = None, notes: bool = False,
                   notes_only: bool = False, extra_system: str = "", readers: dict | None = None,
                   no_library: bool = False, model: str = "", effort: str = "") -> AsyncIterator[dict]:
    """Yields events: {"type": "status"|"tool"|"text"|"done"|"error", ...}."""
    depth = depth if depth in DEPTHS else "standard"
    language = language if language in LANGUAGES else "standard"
    scope = scope if scope in SCOPES else "workspace"
    length = length if length in LENGTHS else "paragraph"
    items = ws["manifest"].get("items", {})
    scope_keys = list(items.keys()) if scope == "workspace" else None
    budget = settings["depth"][depth]
    run = ResearchRun(library, scope_keys, items, budget)
    if voice:
        run.voice_items = voice.get("manifest", {})
        run.voice_keys = set(run.voice_items)
        run.search_budget += max(2, budget["searches"] // 2)  # room to consult the author's own works
    run.vault_name = settings.get("vault_name") or ""
    run.vaults = [v for v in (settings.get("vaults") or []) if v]
    run.exclude = set(ws.get("exclude") or [])
    if ws.get("vaults"):   # a context that takes in only some vaults
        run.vaults = [v for v in run.vaults if v in ws["vaults"]] or list(ws["vaults"])
    run.vault_in, run.vault_out = list(ws.get("vault_in") or []), list(ws.get("vault_out") or [])
    run.vaults = [v for v in run.vaults if v not in run.vault_out] or run.vaults   # not searched for nothing
    if run.vaults and run.vault_name not in run.vaults:   # a note named without its notebook is in the first of them
        run.vault_name = run.vaults[0]
    run.notes_on = bool(notes and (library.notes_dir() or vault.cli()))
    run.notes_only = notes_only and run.notes_on
    run.read_keys = await asyncio.to_thread(library.read_keys, settings.get("read_tag") or "read")
    run.readers = readers or {}
    run.no_library = no_library
    # The indexed websites go with the whole library: not with a context's chosen sources, nor with notes alone.
    run.sites_on = bool(not notes_only and (ws.get("web") or (scope != "workspace" and not no_library)) and library.web_dir())
    prompt = history_text(history, settings["history_messages"]) + "Researcher: " + question
    sys_prompt = system_prompt(ws, scope, depth, language, len(items), length, memory_brief, voice)
    if run.notes_on:
        sys_prompt += ("\n\nNOTES. The researcher's own Obsidian notes are included (search_notes). Use them to connect "
                       "the answer to the researcher's ongoing thinking. They are the researcher's views and drafts, not "
                       "literature: never cite a note as evidence for what a source says. Refer to a note as [[Note title]] "
                       "and say plainly that it is the researcher's note.")
    if run.sites_on:
        sys_prompt += ("\n\nWEBSITES. Pages from websites the researcher chose to index are searchable (search_sites): "
                       "reference works and the like, alongside the library. Cite a page as a markdown link [Title](url), "
                       "never with an item key; say which site it is from when that matters.")
    if notes and not run.notes_on:
        yield {"type": "status", "text": "Hoopoe can't reach your vault: turn on Obsidian's command line (in Obsidian: Settings → General → Command line interface)."}
    if extra_system:
        sys_prompt += "\n\n" + extra_system

    if library.index_busy():
        yield {"type": "status", "text": "The index is being updated and there's no read copy yet; searches may be slow "
                                         "or fail until it finishes."}

    if _fake():
        async for ev in _fake_engine(run, question):
            yield ev
        return

    from claude_agent_sdk import AssistantMessage, ClaudeAgentOptions, ResultMessage, TextBlock, query
    try:
        from claude_agent_sdk import ThinkingBlock
    except ImportError:   # an older Claude library
        ThinkingBlock = ()

    workdir = Path(settings["data_dir"]) / "engine"
    workdir.mkdir(parents=True, exist_ok=True)
    web = ["WebSearch", "WebFetch"] if scope == "web" or ws.get("web") else []
    options = ClaudeAgentOptions(
        env=claude_auth.env(),
        system_prompt=sys_prompt,
        mcp_servers={"library": build_tools(run)},
        tools=web,                                   # no shell, no file access; web only when allowed
        allowed_tools=["mcp__library__*", *web],
        disallowed_tools=[] if web else ["WebSearch", "WebFetch"],
        setting_sources=[],                          # don't load ~/.claude skills, CLAUDE.md or settings
        cwd=str(workdir),
        max_turns=budget["max_turns"],
        cli_path=settings.claude_cli,
        **model_options(settings, model, effort),
    )
    started = time.time()
    first_msg: float | None = None     # Claude Code starting and the first reply arriving
    ready: float | None = None         # Claude Code started: its first message of any kind (its session's start)
    text_parts: list[str] = []
    result = None
    auth_failed = False
    queue: asyncio.Queue = asyncio.Queue()

    async def pump():
        try:
            async for msg in query(prompt=prompt, options=options):
                await queue.put(("msg", msg))
        except Exception as e:  # engine failures (not signed in, limits, CLI missing)
            await queue.put(("error", e))
        finally:
            await queue.put(("end", None))

    task = asyncio.create_task(pump())
    yield {"type": "status", "text": "Starting Claude…"}
    try:
        while True:
            # interleave tool events (from the tools) with engine messages
            while not run.events.empty():
                yield run.events.get_nowait()
            try:
                kind, payload = await asyncio.wait_for(queue.get(), timeout=0.25)
            except asyncio.TimeoutError:
                continue
            if kind == "end":
                break
            if kind == "error":
                if claude_auth.is_auth_problem(str(payload)):
                    auth_failed = True
                    yield {"type": "error", "kind": "auth", "text": SIGNED_OUT, "detail": str(payload)[-400:]}
                else:
                    yield {"type": "error", "text": f"Engine error: {payload}"}
                continue
            msg = payload
            if ready is None:
                ready = time.time() - started
            if first_msg is None and isinstance(msg, AssistantMessage):
                first_msg = time.time() - started
            if isinstance(msg, AssistantMessage):
                for block in msg.content:
                    if ThinkingBlock and isinstance(block, ThinkingBlock) and (block.thinking or "").strip():
                        # what Claude is weighing, as a step of its own (the start of its summary)
                        t = " ".join(block.thinking.split())
                        t = run.unkey(t)
                        run._note("thought", text=t[:420] + ("…" if len(t) > 420 else ""))
                        continue
                    if isinstance(block, TextBlock) and block.text.strip():
                        text_parts.append(block.text)
                        yield {"type": "text", "text": block.text}
            elif isinstance(msg, ResultMessage):
                result = msg
        while not run.events.empty():
            yield run.events.get_nowait()
    finally:
        task.cancel()

    answer = (result.result if result is not None and result.result else "") or (text_parts[-1] if text_parts else "")
    if result is not None and result.is_error and claude_auth.is_auth_problem(result.result or ""):
        answer = ""   # Claude Code's sign-in message is not an answer: kept out of the conversation
        if not auth_failed:
            yield {"type": "error", "kind": "auth", "text": SIGNED_OUT, "detail": (result.result or "")[-400:]}
        auth_failed = True
    rec = run.record()
    rec["memory_proposals"] = run.memory
    if voice:
        rec["voice"] = {"id": voice["id"], "name": voice["name"], "works": len(run.voice_keys)}
    total = time.time() - started
    rec.update({"depth": depth, "language": language, "scope": scope, "length": length, "model": model, "effort": effort,
                "duration_s": round(total, 1),
                # Where the time went: Claude Code's start, Hoopoe's tools (searches, page reads…), and Claude itself.
                # first_s: until Claude's first reply (Claude Code starting, and its first turn); claude_s: all but tools.
                "timing": timing_of(total, ready or 0.0, first_msg or 0.0, run.tool_time,
                                    result.num_turns if result is not None else None)})
    if result is not None:
        rec.update({"num_turns": result.num_turns, "usage": result.usage, "is_error": result.is_error,
                    "stop": result.subtype})
        if result.is_error and not answer and not auth_failed:
            yield {"type": "error", "text": f"The engine stopped: {result.subtype}. {result.result or ''}".strip()}
    yield {"type": "done", "answer": answer, "run": rec}


def _clean_title(text: str) -> str:
    # Quotes and punctuation go, but an apostrophe inside a word stays: "Goffman's sociology".
    words = [w.strip("\"'“”‘’«».:;!?*#`,") for w in re.sub(r"[\"“”«»:;!?*#`]", " ", text or "").split()]
    return " ".join([w for w in words if w][:3])[:40]


def fallback_title(question: str) -> str:
    stop = {"the", "a", "an", "of", "in", "on", "and", "or", "to", "is", "are", "what", "how", "why", "does",
            "do", "let's", "lets", "let", "us", "we", "talk", "discuss", "with", "for", "from", "that", "this", "about", "can", "you", "me", "tell", "explain", "please", "i", "my"}
    words = [w for w in re.sub(r"[^\w\s'-]", " ", question).split() if w.lower() not in stop]
    return " ".join(w[:1].upper() + w[1:] for w in words[:3]) or "New conversation"


async def make_title(settings, messages: list[dict]) -> str:
    """Topic of the whole conversation in at most three words (re-done after each answer)."""
    if _fake() or not settings["auto_titles"]:
        first = next((m["content"] for m in messages if m["role"] == "user"), "")
        return fallback_title(first)
    from claude_agent_sdk import ClaudeAgentOptions, ResultMessage, query
    convo = "\n\n".join(f"{'Researcher' if m['role'] == 'user' else 'Assistant'}: {m['content'][:800]}"
                         for m in messages[-8:])
    options = ClaudeAgentOptions(
        env=claude_auth.env(),
        system_prompt=("Name the topic of the conversation you are given in one to three words, in the language "
                       "of the conversation. Reply with the words only, without quotes or a full stop; keep apostrophes "
                       "(\"Goffman's sociology\")."),
        tools=[], setting_sources=[], max_turns=1, model=settings["title_model"] or None,
        cli_path=settings.claude_cli, cwd=str(Path(settings["data_dir"]) / "engine"))
    result = None
    async for m in query(prompt=convo, options=options):
        if isinstance(m, ResultMessage):
            result = m
    return _clean_title(result.result if result is not None and not result.is_error else "")


SUMMARY_MIN_TURNS = 1
SUMMARY_PROMPT = """You summarize a research conversation for the person who had it, so they can see its core at a glance.
Write about the subject, never about the turns: no "you asked", "the assistant said", "the conversation began".
Reply with JSON only, in the conversation's language: {"abstract": "…"}
"abstract": one paragraph of about 100 words (fewer after a single question). Begin with the subject itself (e.g. "Spinoza's claim that…", "Whether face-work…"), never with "This study", "This paper", "This conversation" or "The authors". Cover what is examined, with which sources (authors, short titles, years) and against what; what it finds; what it leaves open."""


async def make_summary(settings, messages: list[dict]) -> dict | None:
    """The whole conversation in about 100 words, written again after each answer."""
    answers = sum(1 for m in messages if m["role"] == "assistant")
    if answers < SUMMARY_MIN_TURNS:
        return None
    if _fake():
        first = next((m["content"] for m in messages if m["role"] == "user"), "")
        return {"abstract": f"(Test engine.) A conversation about {first[:80]}.",
                "answers": answers, "at": time.time()}
    from claude_agent_sdk import ClaudeAgentOptions, ResultMessage, query
    convo = "\n\n".join(f"{'Researcher' if m['role'] == 'user' else 'Assistant'}: {m['content'][:2500]}" for m in messages[-24:])
    options = ClaudeAgentOptions(
        env=claude_auth.env(), system_prompt=SUMMARY_PROMPT, tools=[], setting_sources=[], max_turns=1,
        model=settings["title_model"] or None, cli_path=settings.claude_cli, cwd=str(Path(settings["data_dir"]) / "engine"))
    result = None
    async for m in query(prompt=convo, options=options):
        if isinstance(m, ResultMessage):
            result = m
    if result is None or result.is_error or not result.result:
        return None
    raw = result.result.strip()
    raw = raw[raw.find("{"):raw.rfind("}") + 1] if "{" in raw else raw
    try:
        d = json.loads(raw)
    except ValueError:
        return None
    out = {k: str(d.get(k) or "").strip() for k in ("abstract",)}
    # Haiku still opens with "This study…" now and then: a conversation is not a study.
    for k in out:   # plain text
        out[k] = re.sub(r"(\*\*|\*)(?=\S)(.+?)(?<=\S)\1", r"\2", out[k])
    for k in out:
        out[k] = re.sub(r"\b[Tt]his (study|paper|article|essay|analysis|research)\b",
                        lambda m: "The conversation" if m.group(0)[0] == "T" else "the conversation", out[k])
    if not out["abstract"]:
        return None
    return {**out, "answers": answers, "at": time.time()}


# ---------- the built-in skills: invoked with /name at the start of a question ----------

SKILL_COMPASS = """Answer this turn as a compass: from where the conversation now stands (its edge, the point it has
reached), give ONE question the researcher could pursue next in each of six directions, each a single line, then a
sentence on which you would take first and why:
- Abstractly: toward the principle, the general thesis, the wider question behind the edge.
- Specifically: toward the texts, passages, wording, cases, figures.
- Antecedently: toward grounds: assumptions, causes, precedents, conditions.
- Consequently: toward implications, effects, follow-ups.
- Analogously: toward resonance: analogy, contrast, isomorphism, combination with something else.
- Incidentally: a chance connection to something unexpected.
Ground each question in this conversation's own sources: search the researcher's notes first, then the library, and
cite what each draws on. Only Incidentally may reach beyond them. Don't repeat questions already asked here."""

SKILL_NOTE_RELATE = """Review the conversation so far and relate it to the researcher's notes: where a passage
connects to one of the notes in their vault, say how, with one link verb, and why, in a sentence. The notes are the
researcher's raw material for writing, to be developed and linked; the point is to show which notes this conversation
could develop. Link verbs: Agreement: supports, extends, parallels. Disagreement: contradicts, qualifies. Shaping:
articulates, constitutes, constrains, conditions, specifies, answers. Structure: is an instance of, is part of,
presupposes. Provenance: borrows from, reinterprets. The connections come as a turn of the conversation."""

LINK_VERBS = ["supports", "extends", "parallels", "contradicts", "qualifies", "articulates", "constitutes", "constrains",
              "conditions", "specifies", "answers", "is an instance of", "is part of", "presupposes", "borrows from",
              "reinterprets"]

BUILTIN_SKILLS = [
    {"id": "skill-compass", "name": "compass", "body": SKILL_COMPASS, "kind": "answer", "builtin": True,
     "ask": "Where could this conversation go next?"},
    {"id": "skill-note-relate", "name": "note-relate", "body": SKILL_NOTE_RELATE, "kind": "relate", "builtin": True},
]


def skill_slug(name: str) -> str:
    return re.sub(r"[^a-z0-9]+", "-", (name or "").lower()).strip("-")


NOTE_RELATE_PROMPT = """You relate a research conversation to the researcher's own notes (an Obsidian vault).
The conversation's passages are numbered P1, P2…; candidate notes N1, N2… (title and an excerpt).
Find the strongest connections, at most {most}: a passage, a note, and how the passage relates to the note, with
exactly one of these link verbs: {verbs}. Read the verb as "the passage <verb> the note" (e.g. "extends",
"contradicts", "is an instance of"). Prefer connections that would help the researcher develop the note; skip weak or
merely topical ones: an empty list is a fine answer. For each, quote the passage's own words that carry the
connection (5 to 25 words, copied EXACTLY from the passage), and say why in one sentence.
Reply with JSON only: [{{"passage": "P3", "quote": "...", "verb": "extends", "note": "N2", "why": "..."}}]"""


async def note_relate(settings, library: Library, passages: list[dict], vaults: list[str], vault_name: str,
                      most: int = 6) -> list[dict]:
    """The note-relate skill: connections between the conversation's passages and the researcher's notes, each
    [{"message_id", "quote", "verb", "note": {"title", "path", "vault"}, "why"}]. Raises LibraryError when no notes can
    be searched."""
    if not (library.notes_dir() or vault.cli()):
        raise LibraryError("Hoopoe can't reach your notes: index them (the Corpus) or turn on Obsidian's command line.")
    notes: dict[str, dict] = {}
    for p in passages:
        hits = []
        if library.notes_dir():
            try:
                hits = await asyncio.to_thread(library.notes_search, p["text"][:600], 4)
            except LibraryError:
                hits = []
        if not hits and vault.cli():
            words = " ".join(re.findall(r"[A-Za-z][\w'-]{4,}", p["text"])[:6])
            for v in vaults or [vault_name]:
                try:
                    hits += [dict(h, vault=v) for h in await asyncio.to_thread(vault.search, words, v, 3)]
                except vault.VaultError:
                    pass
        for h in hits:
            key = (h.get("vault") or vault_name, h["path"])
            if key not in notes and len(notes) < 24:
                notes[key] = {"title": h.get("title") or Path(h["path"]).stem, "path": h["path"], "vault": key[0],
                              "text": (h.get("text") or "")[:500]}
    if not notes:
        return []
    nlist = list(notes.values())
    prompt = ("PASSAGES:\n" + "\n\n".join(f"P{i + 1}: {p['text']}" for i, p in enumerate(passages))
              + "\n\nNOTES:\n" + "\n\n".join(f"N{i + 1}: [[{n['title']}]]\n{n['text']}" for i, n in enumerate(nlist)))
    system = NOTE_RELATE_PROMPT.format(most=most, verbs=", ".join(LINK_VERBS))
    raw = "".join([piece async for piece in stream_text(settings, system, prompt)])
    m = re.search(r"\[.*\]", raw, re.S)
    try:
        items = json.loads(m.group(0)) if m else []
    except ValueError:
        items = []
    out = []
    for it in items if isinstance(items, list) else []:
        try:
            p = passages[int(str(it.get("passage", "")).lstrip("Pp")) - 1]
            n = nlist[int(str(it.get("note", "")).lstrip("Nn")) - 1]
        except (ValueError, IndexError, TypeError):
            continue
        verb = str(it.get("verb") or "").strip().lower()
        quote = " ".join(str(it.get("quote") or "").split())
        if verb not in LINK_VERBS or not quote:
            continue
        out.append({"message_id": p["message_id"], "quote": quote, "verb": verb, "note": {k: n[k] for k in ("title", "path", "vault")},
                    "why": str(it.get("why") or "").strip()})
    return out[:most]


async def draft_profile(settings, library: Library, voice: dict, previous: str = "") -> tuple[str, bool, int]:
    """A profile of a voice, written from its own works (the researcher then edits it).
    Returns (text, whether the searches ran out, searches used). With `previous`, it goes on from that draft."""
    name, items = voice["name"], voice.get("manifest", {})
    if _fake():
        return (f"# {name}\n\n(Test engine: a template, not drawn from the texts.)\n\n## Concepts\n- …\n\n"
                "## Style\n- …\n\n## Moves\n- …\n\n## Periods\n- …\n\n## Speaking rules\n- …\n"), not previous, 3
    from claude_agent_sdk import ClaudeAgentOptions, ResultMessage, query
    # Enough to read every work, a few passages each (no setting: Hoopoe keeps going while there are works to read).
    searches = min(600, max(20, 4 * len(items)))
    run = ResearchRun(library, list(items), items, {"searches": searches, "max_turns": searches * 2 + 20})
    titles = "\n".join(f"- [{k}] {v.get('authors')} ({v.get('year')}). {v.get('title')}" for k, v in list(items.items())[:80])
    system = f"""You prepare a working profile of {name} for a research tool that will later answer "in {name}'s voice". Read a spread of passages from the works below (different periods and genres) with the library tools, then write the profile in Markdown with these sections:
# {name}
One line: who, which works this profile rests on (originals or translations, with translators if known).
## Concepts — 6 to 12 key concepts, each with a definition in your own words and locators [ITEMKEY p. N].
## Style — vocabulary, sentence and paragraph patterns, tone, register, how examples are used; describe, with locators, don't quote.
## Moves — characteristic ways of arguing (e.g. reversals, distinctions, lists of cases), with locators.
## Periods — how the work changes over time, if it does.
## Speaking rules — practical guidance for writing in this manner without caricature (e.g. when to say "we").
Read at least one passage from every work listed before writing; you have {searches} library searches.
Rules: paraphrase; quotations at most eight words and only for coined terms, always with a locator; never copy passages. Output only the Markdown.

Works:
{titles}"""
    options = ClaudeAgentOptions(env=claude_auth.env(), system_prompt=system, mcp_servers={"library": build_tools(run)}, tools=[],
                                 allowed_tools=["mcp__library__*"], setting_sources=[], max_turns=searches * 2 + 20,
                                 model=settings["model"] or None, cli_path=settings.claude_cli,
                                 cwd=str(Path(settings["data_dir"]) / "engine"))
    result = None
    prompt = f"Write the profile of {name}."
    if previous.strip():
        prompt = (f"Here is the profile of {name} as far as it got before the searches ran out. Read the works it lists as not "
                  f"covered (and any it covers thinly), then return the complete, revised profile.\n\n{previous.strip()}")
    async for m in query(prompt=prompt, options=options):
        if isinstance(m, ResultMessage):
            result = m
    text = (result.result if result is not None and result.result else "").strip()
    return text, run.searches >= run.search_budget, run.searches


async def _fake_engine(run: ResearchRun, question: str) -> AsyncIterator[dict]:
    """Deterministic stand-in for tests and UI checks (HOOPOE_FAKE_ENGINE=1): no Claude usage."""
    started = time.time()
    res = await run.search_library({"query": question, "limit": 3})
    while not run.events.empty():
        yield run.events.get_nowait()
    body = res["content"][0]["text"]
    keys = re.findall(r"^\[([A-Z0-9]{8})\]", body, re.M)
    if keys:   # reads the first hit's pages too, so the bench exercises reading (the page tool's limits and cut)
        await run.read_pages({"item_key": keys[0], "start_page": 1, "end_page": 40})
        while not run.events.empty():
            yield run.events.get_nowait()
    answer = ("(Test engine: no model was called.) Passages found for the question: "
              + ", ".join(f"[{k}]" for k in keys) if keys else "(Test engine) Nothing found in scope.")
    if run.voice_keys:
        answer = f"(Test engine, speaking as a voice built from {len(run.voice_keys)} works.) I would answer this in my own manner."
    if run.notes_on:
        await run.search_notes({"query": question})
        while not run.events.empty():
            yield run.events.get_nowait()
        if run.notes:
            n = next(iter(run.notes.values()))
            answer += f" Your note [[{n['title']}]] bears on this."
    if keys and "twice" in question.lower():   # two pages of one source, side by side: drawn as one number (0.44.74)
        answer += f" Two of its pages (Bijker 1995, p. 1) [{keys[0]}], (Bijker 1995, p. 2) [{keys[0]}]."
    if "remember" in question.lower():
        await run.propose_memory({"provenance": "user_interpretation", "text": question, "researcher_asked": True})
    while not run.events.empty():
        yield run.events.get_nowait()
    yield {"type": "text", "text": answer}
    rec = run.record()
    rec["memory_proposals"] = run.memory
    rec.update({"depth": "fast", "language": "standard", "scope": "workspace" if run.scope_keys is not None else "library",
                "duration_s": round(time.time() - started, 1)})
    yield {"type": "done", "answer": answer, "run": rec}


# A margin comment's answer: the fixed rules, then the researcher's own guidance (the comments skill), which
# starts as COMMENT_GUIDE.
COMMENT = ("You answer a researcher's comment in the margin of an answer they are reading: a question about one "
           "passage of it. Write complete sentences, about {words} words; finish your thought rather than stopping at "
           "a count (the researcher asks for more when they want it). Start with the substance: never describe what "
           "the author, the answer or the passage is doing (no \"The author explains…\", no \"This passage…\"). "
           "Plain prose: no headings, no preamble or closing remark. Stay faithful to the passage, including what it "
           "doesn't claim. When the thread goes on, answer the latest question in its light.")
# The comments skill as first written (from the settings Configure → Comments had until 0.44.20).
COMMENTS_SKILL = ("---\nname: comments\ndescription: How Hoopoe answers a comment in the margin of an answer\n---\n\n"
                  "# Answers to comments\n\nAbout {words} words.\n\n{guide}\n")
COMMENT_GUIDE = ("Help the passage click. Examples, contrasts with nearby ideas, how it relates to something else in "
                 "the conversation, and plain simplifications often do that, but use whatever answers the question best. "
                 "One idea made well beats several.")


async def comment_stream(settings, quote: str, answer: str, question: str, thread: list[dict], words: int,
                         guide: str = "") -> AsyncIterator[str]:
    """Hoopoe's answer to the latest question of a margin comment, piece by piece."""
    ask = thread[-1]["text"] if thread else ""
    if _fake():
        for w in f"(Test engine) {quote[:80]} is like a map, not the territory: {ask[:60]}.".split(" "):
            yield w + " "
            await asyncio.sleep(0.02)
        return
    earlier = "\n".join(f"{'RESEARCHER' if e['role'] == 'user' else 'HOOPOE'}: {e['text']}" for e in thread[:-1])
    prompt = (f"THE PASSAGE:\n{quote[:3000]}\n\nTHE ANSWER IT IS PART OF:\n{answer[:8000]}"
              + (f"\n\nTHE QUESTION THAT ANSWER WAS FOR:\n{question[:2000]}" if question else "")
              + (f"\n\nTHE THREAD SO FAR:\n{earlier[-6000:]}" if earlier else "")
              + f"\n\nTHE RESEARCHER'S COMMENT:\n{ask[:2000]}")
    system = COMMENT.format(words=words) + "\n\nWHAT THE RESEARCHER WANTS FROM AN ANSWER:\n" + (guide.strip() or COMMENT_GUIDE)
    async for piece in stream_text(settings, system, prompt):
        yield piece


async def stream_text(settings, system: str, prompt: str) -> AsyncIterator[str]:
    """One answer with no tools, yielded piece by piece. Raises with the reason when nothing comes back
    (an expired sign-in, a usage limit), so the caller can show it instead of an empty pane."""
    from claude_agent_sdk import AssistantMessage, ClaudeAgentOptions, ResultMessage, TextBlock, query
    try:
        from claude_agent_sdk import StreamEvent
    except ImportError:
        StreamEvent = None
    workdir = Path(settings["data_dir"]).expanduser() / "engine"
    workdir.mkdir(parents=True, exist_ok=True)
    options = ClaudeAgentOptions(env=claude_auth.env(), system_prompt=system, tools=[], setting_sources=[], max_turns=1,
                                 include_partial_messages=StreamEvent is not None,
                                 model=settings["model"] or None,
                                 cli_path=settings.claude_cli, cwd=str(workdir))
    streamed = said = False
    problem = ""
    async for m in query(prompt=prompt, options=options):
        if StreamEvent is not None and isinstance(m, StreamEvent):
            ev = getattr(m, "event", {}) or {}
            d = ev.get("delta") or {}
            if ev.get("type") == "content_block_delta" and d.get("type") == "text_delta" and d.get("text"):
                streamed = said = True
                yield d["text"]
        elif isinstance(m, AssistantMessage):
            if getattr(m, "error", None):
                problem = str(m.error)
            if not streamed:
                for b in m.content:
                    if isinstance(b, TextBlock) and b.text:
                        said = True
                        yield b.text
        elif isinstance(m, ResultMessage) and getattr(m, "is_error", False):
            problem = problem or (getattr(m, "result", "") or getattr(m, "subtype", "") or "")
    if not said or problem:
        raise RuntimeError(_explain_problem(problem))


def _explain_problem(p: str) -> str:
    low = (p or "").lower()
    if claude_auth.is_auth_problem(p) or "authentication" in low or "login" in low:
        return SIGNED_OUT
    if "rate" in low or "limit" in low or "429" in low:
        return "Claude's usage limit is reached for now. " + p
    return p or "Claude sent nothing back."


