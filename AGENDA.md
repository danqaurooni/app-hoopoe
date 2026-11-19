# Ibid. — agenda

What's still open, newest state on top of each section. Updated with every change. (Last update: 0.18.6, 2026-11-19.)

## To do

1. **opencode.** Put Ibid.'s one call to Claude Code behind a switch, with opencode as the second engine, so other models can answer.
2. **Absorb the old index tool fully.** `ibid index|snapshot|notes|search|scope|tags` work, but run the bundled bash script (`ibid/bin/corpus-query`). Still to do:
   - port it into Ibid.'s Python;
   - (the old scheduled job `com.<user>.corpus-query` is now replaced by Ibid.'s own Repeat check);
   - the agent skill file it writes still tells agents to run `corpus-query`.

## Built, not yet seen on a Mac

3. Question bubbles fit their text (0.13.2 onward).
4. The AB monogram, retraced at 16× (0.15.5).
5. Native pickers attached to the Settings window; Cancel closes only the picker (0.15.5).
6. Settings window with no blank band at the top (0.15.6).
7. The chosen Dock icon from the first moment of launch (0.15.7; 0.16.6: also right after an update, from the update after 0.16.6 on).
8. Sidebar: drag to rearrange Pinned, drag to pin/unpin, pinned projects, Recents by activity, "View all" only on overflow (0.15.8–0.15.9). The cutoff uses a measured row height: may be off by a row.
9. Whole books past Zotero's character limit, on the real library (0.16.0): shows after the next Update snapshot.
10. Reranking, optional, in Settings → Index → Search, with the model as a setting (Qwen3-Reranker-4B by default) (0.16.1–0.16.3): first use downloads the model; not yet tried with a real model or on a Mac.
11. Embedding and reranking models chosen from dropdowns filled live from Ollama and Hugging Face each time Settings → Index opens, plus Other… (0.16.4); path fields sized on hidden tabs (0.16.4). Untested against the live lists.
12. Settings → Index rebuilt (0.17.0): index card on top (Update index, Repeat, Details…, History…); tabs Sources (References · Zotero, Notes · Obsidian with several vaults), Model (embedding, reranking, OCR), Snapshots (Export…, Import…). Repeat like Things (daily/weekly/monthly/after completion, also at login), run by a LaunchAgent (local.ibid.repeat) that replaces the index tool's own schedule. Not seen on a Mac; several vaults need a notes update to take effect.
13. The index card has a “Retry the N items that gave no text last time” checkbox used by Update index (0.17.4; counted from the index itself); 657 on the researcher's library as of Nov 18.
14. Zotero tag `ibid_notext` (items without text, including those with no file), kept in sync after each update through the Debug Bridge plugin; option in Settings → Index → Sources (0.18.0). Not yet run against the real Zotero.
15. Smoothness pass (0.18.5): Settings asks Save / Don't Save / Cancel before closing, switching panes or quitting with unsaved index settings; ↵ saves settings fields and the Debug Bridge token, commits Repeat; ⌘S saves; voices save as you type; ↵ in a new voice's name creates it; a click outside Repeat closes it.
16. Smoothness pass 2 (0.18.6): scratch pads kept on this Mac (no quit question); Undo on Move to Trash and Archive; notes stay while the pointer is on them; questions name their action (Delete, Clear…) with Cancel, so Esc backs out; skills save themselves as you type (new ones: Create, ↵ or ⌘S); View all's filter takes the keyboard, ↵ opens, Esc clears; palette highlight returns to the top on a new search; command palette's Snapshots opens the Snapshots tab; memory notes edited in a taller box; no duplicate voices, contexts or feedback from a double ↵; plural fixes.
17. Snapshot page updating in place; progress and time left in the status bar; notifications in the app's corner, spaced out (0.16.0).

## Open question


## Ideas, not requested yet

- More Zotero tags: ibid_ocr, ibid_ocrfailed, ibid_partial, ibid_lang_*, ibid_cited, ibid_memory, ibid_voice (discussed 2026-11-18; only ibid_notext built).

- A way to compare search results with and without reranking on questions already asked.

## Known limits

18. Pinned projects are kept on this Mac only (pinned conversations sync).
19. Zotero's own word search still stops at Zotero's limit; only Ibid.'s index reads whole books.
20. `ibid update --server-only` with an older Mac app: Settings' folder pickers wait forever. Plain `ibid update` avoids it.
