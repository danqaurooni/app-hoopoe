# Ibid. — agenda

What's still open, newest state on top of each section. Updated with every change. (Last update: 0.16.6, 2026-11-17.)

## To do

1. **opencode.** Put Ibid.'s one call to Claude Code behind a switch, with opencode as the second engine, so other models can answer.
2. **Absorb the old index tool fully.** `ibid index|snapshot|notes|search|scope|tags` work, but run the bundled bash script (`ibid/bin/corpus-query`). Still to do:
   - port it into Ibid.'s Python;
   - rename the scheduled job (launchd label still `com.<user>.corpus-query`);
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
12. Snapshot page updating in place; progress and time left in the status bar; notifications in the app's corner, spaced out (0.16.0).

## Open question

- Merge Settings → Index and Snapshot into one pane, top to bottom: settings tabs → index card with Update index → snapshot files (Export…, Import…) → history. Mockup shown 2026-11-17; waiting for a go-ahead.

## Ideas, not requested yet

- A way to compare search results with and without reranking on questions already asked.

## Known limits

13. Pinned projects are kept on this Mac only (pinned conversations sync).
14. Zotero's own word search still stops at Zotero's limit; only Ibid.'s index reads whole books.
15. `ibid update --server-only` with an older Mac app: Settings' folder pickers wait forever. Plain `ibid update` avoids it.
