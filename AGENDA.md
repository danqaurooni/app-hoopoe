# Ibid. — agenda

What's still open, newest state on top of each section. Updated with every change. (Last update: 0.16.3, 2026-11-17.)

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
7. The chosen Dock icon from the first moment of launch (0.15.7).
8. Sidebar: drag to rearrange Pinned, drag to pin/unpin, pinned projects, Recents by activity, "View all" only on overflow (0.15.8–0.15.9). The cutoff uses a measured row height: may be off by a row.
9. Whole books past Zotero's character limit, on the real library (0.16.0): shows after the next Update snapshot.
10. Reranking, optional, in Settings → Index → Search, with the model as a setting (Qwen3-Reranker-4B by default; any Hugging Face reranker) (0.16.1–0.16.3): first use downloads the model; not yet tried with a real model or on a Mac.
11. Snapshot page updating in place; progress and time left in the status bar; notifications in the app's corner, spaced out (0.16.0).

## Ideas, not requested yet

- A way to compare search results with and without reranking on questions already asked.

## Known limits

12. Pinned projects are kept on this Mac only (pinned conversations sync).
13. Zotero's own word search still stops at Zotero's limit; only Ibid.'s index reads whole books.
14. `ibid update --server-only` with an older Mac app: Settings' folder pickers wait forever. Plain `ibid update` avoids it.
