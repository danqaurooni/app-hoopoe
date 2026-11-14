# Ibid. — prototype 0.6.1

A research assistant over your Zotero library. It answers from your index through your signed-in Claude Code, drawing on whatever context you attach to each conversation, with citations you can check.

*Formerly Research Companion.* Installing 0.5.2 keeps everything: your settings are copied to `~/.config/ibid/`, and they still point to your existing folders, so conversations, workspaces and memory carry on. The old `research-companion` command keeps working; the new one is `ibid`.

Ibid.'s index tool now ships inside Ibid.: the installer installs and updates it. You no longer install it separately.

<!-- old instructions kept for reference -->

```bash
mv ~/Downloads/corpus-query ~/.local/bin/corpus-query && chmod +x ~/.local/bin/corpus-query
corpus-query snapshot publish
```

The second line gives the app its read copy of the index right away (otherwise it appears after the next update).

---

## Before installing

- Your index set up with `corpus-query` (zotero-mcp, Ollama, the index built).
- Claude Code installed and signed in with your Claude plan: run `claude` once in Terminal.
- Zotero open, with "Allow other applications on this computer to communicate with Zotero" ticked.

## Install (on each Mac)

```bash
cd ~/Downloads/ibid && bash install.sh
ibid doctor --engine     # optional: one short test request (uses a little of your plan)
```

It creates its own Python environment in `~/.local/share/ibid/`, using the zotero-mcp and ChromaDB your index was built with.

## Run

```bash
ibid serve
```

It opens in your browser. Keep the Terminal window open; Ctrl-C stops it.

## Using it

- **Workspaces.** **+** next to Workspaces. Type a name, then tags (suggestions come from your Zotero tags; `*` is a wildcard, as in `*atp*`) and/or individual items (search by title, author or year). The item count and a sample update as you go.
- **The left pane** has three collapsible groups:
  - **Workspaces.** Under "No workspace": **Library** (conversations over the whole library) and **Web** (library and web, for every question). Under "Workspaces": yours. Click a space to see its conversations (pinned first) and **+ New conversation**.
  - **Projects:** coming later.
  - **Voices.** **+** builds a voice from an author's works: give a name and the author ("Deleuze, Gilles"; several authors separated by `;`), **Find works**, **Create**. Click a voice to edit it like a skill: name, command (`/voice:deleuze`), authors, works (leave any out, add others by hand), a Markdown **profile** (concepts, style, moves, periods, speaking rules) that you can **Draft from the texts** and then edit, and private notes.
- **The right-hand panel** (toggle at the top right) holds the conversation's settings in three groups: **Voice** (Neutral or one of your voices), **Conversation** (Depth, Scope, Length, Language; "Save as default" for the workspace or the Library), and **Sources**. Its other tabs show **Memory** and the sources **Cited** by an answer.
- **Changing a workspace's sources:** the Sources group of the panel. Add or remove tags; add items one by one; remove any item, even one a tag brings in (it stays out until you put it back, under "Removed by you"). **↻** in the top bar re-reads the tags after you tag or untag items in Zotero. Memory entries that cite a removed item are flagged for review.
- **Your Obsidian notes.** Tick **Include my Obsidian notes** under Scope to let answers draw on your notes as well. Notes are cited as 📝 links that open the note in Obsidian, listed separately under "Your notes", and always treated as your thinking, never as evidence for what a source says. To set it up: Settings → Index → **Index my Obsidian notes** = yes (and the vault folder, if it isn't found), then Settings → Snapshot → **Update snapshot**. The notes index is included in snapshots.
- **Voices in conversation.** Pick one in the panel, or start a question with `/voice:deleuze` (`/voice:neutral` switches back). The voice answers in the first person, in the author's manner, citing the author's own works for its positions (and others' works as theirs); it marks extrapolation, quotes only briefly, and never puts invented words in quotation marks. Its replies are labelled with the voice and the number of works it rests on.
- **Asking.** Enter sends; Shift-Enter starts a new line. The sliders in the panel are remembered per conversation. You can also say it: "go deeper", "simpler", "in one sentence", "more detail", "search the whole library"; add "from now on" to make it the workspace default. The sliders move to show what changed.
- **Answers** are typed out (click to show the rest). **Hover over a citation** `[ITEMKEY]` to see the cited page of the PDF (the page named in the text, or the page the passage came from); **Open in Zotero** there opens the PDF at that page. Clicking a citation, or "N sources", opens the sources panel with pages and snippets. Items without a PDF on this Mac show a note instead of a page.
- **Conversations.** Topics of up to three words, revised after each answer. ⌘N new, ⌘F search; right-click to pin or rename.
- **Memory** (the panel's Memory tab). The companion proposes entries as you talk: findings with their sources, syntheses, your interpretations, open questions. Interpretations and open questions are used only after you approve them (✓ under the answer or in the panel); saying "remember that …" saves directly. You can edit, pin (always included), archive or delete entries, and add your own. Each question gets a short brief of the most relevant entries, never the whole memory; the brief is a guide, not a source to quote. When a workspace's sources change, entries that cite removed items are flagged for review.
- **Report a problem** (speech bubble, bottom left): describe what happened; the app attaches its recent logs, timings, errors and screen state. Reports are saved in the `feedback` folder inside your synced folder; **Settings → Feedback → Export all as one document** writes `Feedback.md` there.

## Settings (gear, bottom left)

- **Appearance:** accent colour; where notices appear (top left, top center, top right, middle center). When something takes more than a moment (changing a workspace's sources, opening a long conversation, building a voice), a notice says what Ibid. is doing and the window eases out of focus until it's done; clicks wait meanwhile. Other notices confirm what happened (pinned, saved to memory, snapshot stages and results, changes from your other Mac, a lost connection); errors stay longer and are marked red.
- **Activity** (or click the status line at the bottom left): everything Ibid. has told you and done, newest first; tick *Show technical events* for the full trace. Kept for two weeks in daily files (`logs/` in Ibid.'s data folder) and attached to problem reports.
- **Snapshot:** this Mac's index version and counts (items, passages, failed extractions, OCR).
  - **Update snapshot** runs, in order: sync records from the other Mac; OCR (if on here); the index update; a new version and read copy; refresh of every workspace (flagging affected memory); health checks. Each stage shows its status and counts; **Cancel** stops it (an interrupted index update resumes next time). History keeps every run with its log.
  - **Export…** asks for a folder (Finder) and writes the snapshot file there.
  - **Import…** asks for a `.cqsnap` file, shows its version against this Mac's, warns if it is older (and lets you go ahead), then installs it.
  - While any update runs, the app searches the read copy, so it stays responsive.
- **Index:** corpus-query's settings.
- **Feedback:** your reports.

`~/.config/ibid/settings.json` also holds folders, the Claude model, port, search budgets per depth, `auto_titles` / `title_model`.

## Two Macs

Conversations, workspaces and memory are small files in the synced folder's `records` (`iCloud Drive/Research Companion` if you installed before 0.3, otherwise `iCloud Drive/Ibid`); in Finder, right-click that folder → **Keep Downloaded**, on both Macs. Don't use both Macs at the same time. For the index: update on the Mac that runs OCR, **Export…** to a folder both Macs see, **Import…** on the other. If the local database ever looks wrong: `ibid rebuild-cache`.

## Known limits

- Semantic search returns one passage per item for each query; the engine searches again or reads pages for more.
- Each question uses your Claude plan; deep questions use more. Topic titles use a little (Haiku).
- Corrections in plain language are recognised from a fixed set of phrases; anything else, use the sliders.
- Policy: Anthropic doesn't allow third-party products to offer Claude plan login; this is a personal tool running your own Claude Code (specification 6.2).


## Keyboard and layout (0.6)

- **⌘O** search conversations, spaces, voices and every command (shortcuts shown next to each). **⌘J** the sources palette: search your library, ↵ add or remove the source in this workspace, ⌘↵ open the PDF, ⇧↵ show in Zotero, ⌘K all actions; type `#` for tags.
- **⌃Tab** recent conversations of this session (hold ⌃, press Tab, release). If your browser takes ⌃Tab, assign another key in Settings → Hotkeys.
- **Settings → Hotkeys**: change any shortcut (click, press keys; Backspace clears).
- Modals and palettes keep Tab inside themselves; Esc closes the top one; the window blurs behind them.
- Drag section and group headers to reorder, click them to fold, drag pane edges to resize; Settings → Appearance swaps the panes or resets the layout.
- Notices are minimal by default (errors, warnings, results you'd otherwise miss); errors stay until clicked. Verbose mode is in Settings → Appearance.
- **Take snapshot** (⌘O → "take snapshot", or Settings → Snapshot) writes the index as one file to the folder you chose last time (the first time it asks). A card at the top shows a progress bar and what is happening (measuring, checksumming, writing x of y GB); click it for details. Updates and imports show the same card.
- Voices are commands now (⌘O → "voice"): new, use, edit, delete.

## How Ibid. is laid out (0.8)

**Left pane**, five tabs: **Conversations** (default), **Voices**, **Contexts**, **Settings**, **Feedback**. **+** makes a new one of whatever the tab shows.
- Conversations: **Pinned** and **Recents** (click a heading to fold it). **⋯** on a conversation: pin, rename, archive, add to this conversation, delete. The filter icon beside Recents: sort by date, group by context or by voice, show one voice only.
- Hold **⌘**: numbers appear beside the first nine conversations; **⌘1–⌘9** opens them.
- **Archive**: scroll up past the top of the list to reveal it.
- **Trash**: deleted conversations wait 30 days, then go for good. Open it from the trash icon at the bottom left; restore, delete for good, or empty it.

**Right pane**, two tabs:
- **Environment**: **Scope** (Library, Web, Obsidian vault: switch each on or off), **Persistent instructions** (skill.md-style; import a Claude skill's `.md` with **Import skill…**), **Attachments** (files and single Obsidian notes), **Other conversations**, **Memory**. **+** on a heading adds to that section.
- **Sources**: **Citations** in this conversation and **Collections**: the collections (Zotero tags) and contexts this conversation draws on, each with its sources.

**Question box**: **+** (attach a file, add to the environment, collections, sources, new or imported instruction), the microphone (dictation; the arrow beside it picks English, Persian or French), and on the right the conversation settings (depth, length, language, voice).

**Bottom bar**: settings, feedback and trash on the left; sync status and the activity log in the middle; on the right, how much of your Claude plan is left this session and this week. Ibid. reads this the way Claude Code's `/usage` does, through an Anthropic endpoint that isn't documented and could change. The first time, macOS may ask to let Ibid. read the "Claude Code-credentials" keychain item.

**Searching sources** (⌘R): filters narrow the search, alone or together: `/author: guattari`, `/year: 1980` or `/year: 1975-1985`, `/title: plateaus`, `/collection: ATP`, `/type: book`. **⌘-click** or **⇧↑/↓** selects several results (**⇧⌘A** selects all); **↵** then acts on all of them, e.g. removes them from a context. **Esc** clears the selection.

**Collections** are your Zotero tags. Add them to a conversation with **Collections…** (in ⌘E or the **+** menu); pick several at once.

**Hotkeys**: ⌘O search conversations · ⌘P command palette · ⌘R sources · ⌘E add to the environment · ⌥⌘1 Environment · ⌥⌘2 Sources · ⌥⌘N new conversation. All can be changed in Settings → Hotkeys.

## The Mac app

A native SwiftUI version lives in `mac/`. Build and install it with `bash mac/build-app.sh --install` (macOS 15+, Xcode or the Command Line Tools). It uses the same local server as the web app, so everything is shared. See `mac/README.md`.

## Updating

```
ibid update
```

Fetches the newest Ibid. from GitHub (`danqaurooni/ibid`), reinstalls the server, and replaces the Mac app in /Applications with the newest release. `--server-only` leaves the app alone. It needs GitHub's `gh` tool, signed in once: `brew install gh && gh auth login`.
