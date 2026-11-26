# Ibid. — agenda

What's still open, newest state on top of each section. Updated with every change. (Last update: 0.20.5, 2026-11-26.)

## To do

1. **opencode.** Put Ibid.'s one call to Claude Code behind a switch, with opencode as the second engine, so other models can answer.
2. **Absorb the old index tool fully.** `ibid index|snapshot|notes|search|scope|tags` work, but run the bundled bash script (`ibid/bin/corpus-query`). Still to do:
   - port it into Ibid.'s Python;
   - (the old scheduled job `com.<user>.corpus-query` is now replaced by Ibid.'s own Repeat check);
   - the agent skill file it writes still tells agents to run `corpus-query`;
   - the tool itself is still named corpus-query (`ibid/bin/corpus-query`, `~/.local/bin/corpus-query`), until it is ported.

## Built, not yet seen on a Mac

3. Question bubbles fit their text (0.13.2 onward).
4. The AB monogram, retraced at 16× (0.15.5).
5. Native pickers attached to the Settings window; Cancel closes only the picker (0.15.5).
6. Settings window with no blank band at the top (0.15.6).
7. The chosen Dock icon from the first moment of launch (0.15.7; 0.16.6: also right after an update, from the update after 0.16.6 on).
8. Sidebar: drag to rearrange Pinned, drag to pin/unpin, pinned projects, Recents by activity, "View all" only on overflow (0.15.8–0.15.9). The cutoff uses a measured row height: may be off by a row.
9. Whole books past Zotero's character limit, on the real library (0.16.0): shows after the next Update index.
10. Reranking, optional, in Settings → Index → Model, with the model as a setting (Qwen3-Reranker-4B by default) (0.16.1–0.16.3): first use downloads the model; not yet tried with a real model or on a Mac.
11. Embedding and reranking models chosen from dropdowns filled live from Ollama and Hugging Face each time Settings → Index opens, plus Other… (0.16.4); path fields sized on hidden tabs (0.16.4). Untested against the live lists.
12. Settings → Index rebuilt (0.17.0): index card on top (Update index, Repeat, Details…, History…); tabs Sources (References · Zotero, Notes · Obsidian with several vaults), Model (embedding, reranking, OCR), Snapshots (Export…, Import…). Repeat like Things (daily/weekly/monthly/after completion, also at login), run by a LaunchAgent (local.ibid.repeat) that replaces the index tool's own schedule. Not seen on a Mac; several vaults need a notes update to take effect.
13. The index card has a “Retry the N items that gave no text last time” checkbox used by Update index (0.17.4; counted from the index itself); 657 on the researcher's library as of Nov 18.
14. Zotero tag `ibid_notext` (items without text, including those with no file), kept in sync after each update through the Debug Bridge plugin; option in Settings → Index → Sources (0.18.0). Not yet run against the real Zotero.
15. Smoothness pass (0.18.5): Settings asks Save / Don't Save / Cancel before closing, switching panes or quitting with unsaved index settings; ↵ saves settings fields and the Debug Bridge token, commits Repeat; ⌘S saves; voices save as you type; ↵ in a new voice's name creates it; a click outside Repeat closes it.
16. Smoothness pass 2 (0.18.6): scratch pads kept on this Mac (no quit question); Undo on Move to Trash and Archive; notes stay while the pointer is on them; questions name their action (Delete, Clear…) with Cancel, so Esc backs out; skills save themselves as you type (new ones: Create, ↵ or ⌘S); View all's filter takes the keyboard, ↵ opens, Esc clears; palette highlight returns to the top on a new search; command palette's Snapshots opens the Snapshots tab; memory notes edited in a taller box; no duplicate voices, contexts or feedback from a double ↵; plural fixes.
17. Review pass (0.18.7): shortcuts moved to the Mac's standards — right sidebar ⌥⌘I (was ⌃⌘I), command palette ⇧⌘P (⌘P is Print), Go menu ⌥⌘1–5 (⌃1–5 switch desktops), Dictate has no shortcut of its own (⌥⌘D hides the Dock); ⌘R on a voice or context page opens that page's sources; Esc no longer leaves a conversation while a question is half written, and in the scratch pad goes back to the question box; Esc closes the citation preview; Conversation menu says Pin/Unpin, Archive/Unarchive as fits; command palette gains rename, pin, archive and trash for the conversation on screen; status bar wording, and a click reconnects when the server stopped answering (polling no longer doubles after a reconnect); dead code and stale names from removed panes taken out (old recents list, the Snapshot and Search panes, Coverage and old schedule settings, an unused tag-sync endpoint); README brought up to date.
18. Notes float above Settings, the palettes and the citation preview, in the main window's chosen corner, only while Ibid. is active (0.18.8).
19. Updates (0.19.0): Ibid. checks GitHub when it opens and once a day (Settings → Updates; Ibid. → Check for Updates…). When a version is out: Ask me (default: a note with Update Now), Download it then ask to restart, or Install it by itself (after 10 idle minutes in the background, or on quit). Installing runs `ibid update` detached. Each release now carries the disk image, the app as .tar.gz, the source as .tar.gz, and notes listing the commits since the last release. Not yet tried on a Mac; downloading couldn't be tested here.
20. Narrow windows (0.19.1): the options under the question box go on two rows (Vault, Library and Web above), then three, instead of overlapping; the conversation never gets narrower than 440 points: the right sidebar shrinks to fit, and opening it in a narrow window widens the window; ELI's ages, a project's buttons (icons only) and Configure → Voices' setting wrap when tight; the citation preview fits a 13-inch screen; the status line shortens in the middle instead of pushing the usage meter off; long error text and paths wrap in Settings. Not seen on a Mac.
21. Settings → Hotkeys back (0.19.2; removed with the web app in 0.15.0), now native: every menu command's key, changed by clicking and pressing; Esc cancels, ⌫ clears, a taken key moves; reset per row or all. Tooltips and the sidebar's badges follow. ⌃Tab / ⌃⇧Tab now switch between Ibid.'s windows (was: sidebar rows). Not seen on a Mac.
22. ELI font (0.19.3; the list changed in 0.20.0, see 31); explanations render Markdown (bold, italics, code, lists, headings, links), and the ELI instructions allow it. Not seen on a Mac.
23. Quotations highlighted in the citation preview (0.19.4): the words an answer quotes right before a citation (“…”, "…", «…», or a > block quote) go with the link; the preview looks for them on the cited page, then nearby pages, then the whole PDF (or in the EPUB passage), ignoring line breaks, hyphens, ligatures, case and accents, and pieces split by an ellipsis; it opens where they are, highlighted, or says it didn't find them. Paraphrases have nothing to highlight. Not seen on a Mac.
24. Markdown in the question box (0.19.5): Format menu, ⌘B bold, ⌘I italic, ⌘E code, ⇧⌘X strikethrough, ⌘K link (changeable in Hotkeys); pressed again on wrapped text, the marks come off; ⌘Z undoes. Questions' bubbles show the formatting. The box itself shows the marks, not the styling. Not seen on a Mac.
25. Out-of-context matches named (0.19.6): when a conversation is limited to its context, searches also name (not read) matching items outside it, and Ibid. says they're in the library but outside the context instead of "add it to your library". Sources named only by key get their author, year and title (no more "—" in Sources). (That conversation turned out to use the whole library: see 26.)
26. Word search over Ibid.'s own index (0.19.7): search_exact now looks in the index's whole texts first (with pages and a snippet), then Zotero's word index; a failed search by meaning is kept in the run's log with its reason, and the answer says it failed instead of "not in your library". Found from the Hjelmslev conversation (Nov 22): scope was the whole library; its one search by meaning failed (reason not recorded), and Zotero's word index found "Hjelmslev" only in the Prolegomena's metadata, though the index has A Thousand Plateaus (1,403 passages). Bare item keys in answers link the words naming the source ("O'Hara 2019", a title), else a small ↗, instead of "(source)".
27. Folders renamed (0.19.8): Research Companion → Ibid (conversations in iCloud, the cache), ~/.config/corpus-query → ~/.config/ibid/index, ~/.local/share/corpus-query → ~/.local/share/ibid/index, the index log → ~/Library/Logs/Ibid/index.log; moved on the first start (server or `ibid`), old places left as links, settings repointed, iCloud's empty Ibid folder merged. Snapshots now ibid-index-….ibidsnap (.cqsnap still imported). Token header X-Ibid-Token (X-RC-Token still accepted). On the researcher's Mac settings.json still named the Research Companion folders. Not yet run on a Mac.
28. The question box belongs to each conversation (0.19.9): unsent text is kept per conversation (and for the new one), on this Mac, after quitting too; switching shows that conversation's own. Not seen on a Mac.
29. The Copy · Quote · ELI pop-up over a selection closes when its window loses the keyboard (Settings, a palette, a preview, another window), when Ibid. isn't active, and when the page changes (0.19.10). Not seen on a Mac.
30. Reranking fixed (0.19.11): searches by meaning were failing whenever reranking was on: sentence-transformers 5+ wraps pairs in Qwen's chat template and refuses it ("cannot carry a 'query'/'document' pair", found in the Damasio conversation's log, Nov 22). Qwen rerankers now run straight through transformers with Qwen's prompt; any reranking error leaves the results in the index's order instead of failing the search. Not yet run with the real model.
31. Conversation fonts (0.20.0), Settings → Appearance, five each. Your questions (also the question box and scratch pad): SF Pro, The Artisan (from Font Book; SF Pro where it isn't installed), Noteworthy, Helvetica Neue, SF Mono. Ibid.'s answers: SF Pro, SF Mono, Menlo, Monaco, Andale Mono. ELI: Helvetica Neue (default), Avenir Next, SF Rounded, Noteworthy, Chalkboard SE. Older choices carry over (Monospaced → SF Mono; others → SF Pro or Helvetica Neue). Not seen on a Mac.
32. Preferences travel between Macs (0.20.1): appearance (colors, icon, fonts, sizes, notes corner…), voice searches, update and reranking choices, Zotero tags, hotkeys, pinned projects and their order go into the synced records; each Mac takes the newest within a status check (20 s). Folders, paths, the Zotero token and the index's own settings stay per Mac. Before this, no setting travelled (each Mac's settings.json was its own). First run: each Mac contributes the settings it had set, the most recently changed settings.json winning per setting. Not seen on two Macs.
33. Index tasks keep the Mac awake (0.20.2): Update index, Export, Import and Repeat's own run go through `caffeinate -i`, as the old `caffeinate -i corpus-query index scheduled` job did.
34. Index update from the app failed: zotero-mcp needs ZOTERO_LOCAL=true, which only Terminal had (from ~/.zshrc); the index tool now sets it itself (0.20.3). Seen Nov 26 12:14, after OCR of 5 PDFs.
35. Pause / Continue / Start over for index updates (0.20.5; replaces 0.20.4's SIGSTOP pause, which a restart undid): Pause stops the update cleanly and records where it got to (maintenance/unfinished.json); so does a restart of Ibid. or the Mac mid-update ("interrupted") and a failure. Settings → Index then shows "Index update paused at N%" with Continue (the index tool carries on with the files it had cleared: files.manifest.pending), Start over (compares every file again), Cancel (drops it). The status bar and the command palette show and continue it. Repeat continues an interrupted or failed update and leaves a paused one alone. Export snapshot exports Ibid.'s copy (the last complete version), so it works during or after a stopped update. Tested with a stub index tool (pause, restart, continue, cancel); not seen on a Mac.
36. Snapshot page updating in place; progress and time left in the status bar; notifications in the app's corner, spaced out (0.16.0).

## Open question


## Ideas, not requested yet

- Two source palettes do the same job: the app's (⌘R in a conversation) and the pages' own (⌘R on a voice or context page), with different keys for Open the PDF / Show in Zotero. Could become one.
- ⌘F and ⌘O both open conversation search; ⌘F could instead find text in the conversation on screen.
- In Settings → Index, ticking a vault saves at once while other settings wait for Save changes.

- More Zotero tags: ibid_ocr, ibid_ocrfailed, ibid_partial, ibid_lang_*, ibid_cited, ibid_memory, ibid_voice (discussed 2026-11-18; only ibid_notext built).

- A way to compare search results with and without reranking on questions already asked.

## Known limits

37. Zotero's own word search still stops at Zotero's limit; only Ibid.'s index reads whole books.
38. `ibid update --server-only` with an older Mac app: Settings' folder pickers wait forever. Plain `ibid update` avoids it.
