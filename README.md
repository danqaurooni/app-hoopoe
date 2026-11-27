# Ibid.

A research assistant over your Zotero library, as a Mac app. It answers from your index through your signed-in Claude Code, drawing on what each conversation is given (the library, the web, your Obsidian vault, contexts, attached files), with citations you can open at the page.

Two parts, installed together:

- **The Mac app** (`mac/`, SwiftUI): everything you see.
- **The server** (`ibid/`, Python): runs on this Mac only (127.0.0.1). The app starts it when it opens and stops it when it quits. It searches the index, talks to Claude Code and keeps your conversations.

## Before installing

- The index set up (zotero-mcp, Ollama, the index built). Ibid.'s index tool ships inside Ibid. and is installed with it.
- Claude Code installed and signed in with your Claude plan: run `claude` once in Terminal.
- Zotero open, with "Allow other applications on this computer to communicate with Zotero" ticked.
- For your notes: Obsidian running, with its command line on (Obsidian → Settings → General → Command line interface).

## Install

The first time on a Mac:

```
brew install gh && gh auth login
gh repo clone danqaurooni/app-ibid ~/.local/share/ibid/src
bash ~/.local/share/ibid/src/install.sh
ibid update --app-only
```

`gh` is GitHub's command-line tool: the repository is private, and Ibid. fetches everything through your sign-in. `install.sh` installs the server and the `ibid` command; `ibid update --app-only` downloads the Mac app from the newest release and puts it in /Applications.

## Update

```
ibid update
```

fetches the newest Ibid. from GitHub, reinstalls the server and replaces the app in /Applications, then opens it again. `--server-only` and `--app-only` do one half. Ibid. also checks for new versions by itself (Settings → Updates).

## Where Ibid. keeps things

| | |
|---|---|
| Settings | `~/.config/ibid/settings.json` |
| Conversations (synced) | `~/Library/Mobile Documents/com~apple~CloudDocs/Ibid` |
| Conversations (this Mac's cache) | `~/Library/Application Support/Ibid` |
| Index settings, notes index | `~/.config/ibid/index` |
| Ibid.'s copy of the index (what it searches) | `~/.local/share/ibid/index/read-index` |
| Logs | `~/Library/Logs/Ibid/index.log`, `~/Library/Logs/Ibid-server.log` |
| The index itself | `~/.config/zotero-mcp` (zotero-mcp's) |
| Snapshot files | `ibid-index-<version>.ibidsnap`, in the folder you export to |

Folders with the old names (Research Companion, corpus-query) move here by themselves the first time 0.19.8 or later starts; the old places are left as links.

## Releases

Each push that changes the Mac app makes GitHub build it and publish a release, `v<version>`, on the repository's Releases page, with:

- `Ibid-<version>.dmg`: the disk image `ibid update` installs;
- `Ibid-<version>.tar.gz`: the app itself;
- `ibid-<version>-source.tar.gz`: the whole source, server and app;
- notes listing the changes since the previous release.

`ibid doctor` checks the setup (`--engine` also sends one short test request through Claude Code).

## The window

**Left sidebar**: New conversation (⌘N), Search (⌘F or ⌘O), Contexts, Configure; then your conversations, **Pinned** and **Recents**, and **View all**. Trash is at the bottom (30 days, then gone for good); the archive is above the top of the list (pull down), or in the Go menu.

- **Contexts**: named sets of sources (Zotero tags and items picked one by one), each with the conversations that use it; pin one to the sidebar.
- **Configure**: **Voices** (an author's manner, from their works) and **Skills** (SKILL.md-style instructions), as tiles. Right-click a tile for what else it can do.

**Middle**: the conversation and the question box. Under the box (hidden until ⌃⌘↓ or the pointer asks for them, unless Settings → Appearance says always; with the keyboard: ← → or Tab to move, ↑ ↓ to change, Return to do), from the left: attach a file, dictate; in the middle **Vault · Library · Web** (what this conversation may draw on; greyed out with the reason when one can't be reached); on the right the voice, **depth · length · language** (hover a chip to change it), the **model and effort**, and ⓘ on which model to use.

- Depth, length and language are the conversation's defaults. Saying "go deeper", "briefly" or "elaborate" in a question changes that one answer.
- `/voice deleuze` at the start of a question switches the voice (`/voice neutral` switches back).
- `/scratchpad list what I still need to read` writes into the scratch pad instead of the conversation.
- A citation opens its source at the page, with a button to open it in Zotero. **Sources (n)** under an answer lists what it drew on.
- Select text in an answer for **Copy · Quote · ELI15**. From the keyboard: Tab into the pop-up, ← → to choose, ↑ ↓ on ELI to change the age (5, 10, 15, 20), Return.

**Right sidebar** (⌥⌘I), four tabs:

- **ELI**: the selected passage explained; the 5 · 10 · 15 · 20 switch explains it again for another age.
- **Scratch Pad**: notes for this conversation, kept on this Mac as you type.
- **Attachments**: files and notes attached to this conversation.
- **Memory**: notes Ibid. keeps from answers for later ones (findings with sources, syntheses, your interpretations, open questions). Interpretations and open questions are used only once you approve them; "remember that …" saves one directly. Approve, pin, edit or delete each. A context has its own memory, shared by the conversations that use it.

**Bottom bar**: sync, index and Claude status on the left (click for the activity log); how much of your Claude plan is left this session and this week on the right (hover for when each resets; click to refresh). Ibid. reads this the way Claude Code's `/usage` does, through an Anthropic endpoint that isn't documented and could change.

## Keys

The keys Ibid. starts with. Change any of them in Settings → Hotkeys.

| | |
|---|---|
| ⌘N · ⇧⌘N · ⌥⌘N | New conversation · voice · context |
| ⌘O, ⌘F | Search conversations |
| ⇧⌘P | Command palette |
| ⌘R | Sources: search the library, add, remove, open (on a voice or context page: its own sources) |
| ⌘1 … ⌘9 | Open a conversation (hold ⌘ to see the numbers) |
| ⌃Tab, ⌃⇧Tab | Next, previous Ibid. window (main window, Settings, Feedback, a citation preview) |
| ⌘[ · ⌘] | Back · Forward |
| ⌃⌘ + arrows | ← → between the left sidebar, the question box and the right sidebar; from the question box ↑ to the conversation, ↓ to the options under it |
| ⌥⌘1 … ⌥⌘4 | Conversations · Contexts · Voices · Skills |
| ⌃⌘S · ⌥⌘I | Show or hide the left · right sidebar |
| ⌘B · ⌘I · ⌘E · ⇧⌘X · ⌘K | In the question box: Markdown bold · italic · code · strikethrough · link (again to take it off) |
| ⇧⌘A | Attach a file (dictate with your Mac's dictation key, or the microphone under the box) |
| ⌘⌫ | Move this conversation to the trash (Undo in the note that follows) |
| Esc | One step back toward the conversation (not while a question is half written; in the scratch pad: back to the question box) |

In a palette: ↑↓ move, ↵ acts, Space or a click checks, ⇧↑↓ or ⌘-click select several, ⌘K shows what can be done, Esc clears the selection or closes. In the sources palette, filters narrow the search: `/author: guattari`, `/year: 1980` or `/year: 1975-1985`, `/title: plateaus`, `/context: ATP`, `/type: book`.

To change a menu shortcut: System Settings → Keyboard → Keyboard Shortcuts → App Shortcuts, by the menu item's name.

## Settings (⌘,)

- **Appearance**: theme, fonts, transcript size and width, accent and citation colors, the Dock icon.
- **Index**: the index card on top: this Mac's index version and counts, **Update index** (OCR if on here, the index update, a refreshed Ibid.'s copy, Zotero tags, a refresh of every context, health checks), **Pause** while it runs (it stops cleanly; **Continue** picks up where it stopped, even after a restart of Ibid. or the Mac; **Start over** checks every file again; **Cancel** drops it), **Repeat** (never, daily, weekly, monthly, after completion; also at login). The index card stays on top: its version (click the arrow to fold the detail cards), the cards, then **Update index**, **Repeat** and, when some items gave no text, a box to retry them. Under it, four sections that unfold in place (click a heading, or ← → on it), in the order you drag them into (or ⌥↑ ⌥↓ on a heading), kept on both Macs: **Sources** (References · Zotero, Notes · Obsidian with the vaults to index, **Websites**: sites to index, separated by semicolons), **Model** (embedding model, optional reranking, OCR), **Snapshots** (**Export…** and **Import…** move the index between Macs; Export always takes the last complete version), **Log** (every index task, newest first; open one for its steps and log; the one running is open at the top).
- **Hotkeys**: every command's key; click one (or ↵ on a row) and press the new key. Esc cancels, ⌫ leaves it without a key; the arrow at the end of a row puts the original back.
- **Updates**: what happens when a new version is out (ask, download then ask, or install by itself) and the daily check. Ibid. → Check for Updates… checks at any time. Releases: see above.
- **Activity**: everything Ibid. has told you and done, kept for two weeks.

Help → Send Feedback saves a report with the app's logs (nothing is sent anywhere); Help → Your Feedback Reports lists and exports them.

`~/.config/ibid/settings.json` also holds folders, the port, search budgets per depth, `auto_titles` / `title_model`, and `model_ids` (what Claude Code is asked for under a model's name, e.g. `{"fable": "claude-fable-5-2"}`).

## Two Macs

Conversations, contexts, voices, skills and memory are small files in the synced folder's `records` (`iCloud Drive/Ibid`); in Finder, right-click that folder → **Keep Downloaded**, on both Macs. Don't use both Macs at the same time. For the index: update on the Mac that runs OCR, export a snapshot to a folder both Macs see, and import it on the other. If the local database ever looks wrong: `ibid rebuild-cache`.

## Known limits

- Semantic search returns one passage per item for each query; the engine searches again or reads pages for more.
- Each question uses your Claude plan; deeper questions and higher effort use more. Conversation titles use a little (Haiku).
- Nothing in the Mac app has an automated test: the server and the pages it serves are tested; the app is checked by building it.
- Anthropic doesn't allow third-party products to offer Claude plan login; this is a personal tool running your own Claude Code.

## Working on it

- Server: `ibid/` (`server.py` the API, `engine.py` a turn with Claude Code and the library tools, `library.py` Zotero and the index, `records.py` the store, `vault.py` Obsidian's command line, `maintenance.py` index updates and snapshots, `repeat.py` Repeat, `rerank.py` reranking, `zotero_tags.py` Zotero tags). `IBID_FAKE_ENGINE=1` answers without Claude.
- Pages the app shows from the server (Settings, Feedback, a voice, a context): `ibid/static/`, chosen by `/?embed=…`.
- Mac app: `mac/` (see `mac/README.md`). Pushing a change under `mac/` builds it on GitHub and publishes the disk image as a release.
