# Hoopoe

A research assistant over your Zotero library, as a Mac app. (It was called Hodhod, the hoopoe in Persian, until 0.32, and Ibid. before that.) It answers from your index through your signed-in Claude Code, drawing on what each conversation is given (the library, the web, your Obsidian vaults, a folder of your files, saved scopes that take in all or part of each, attached files), with citations you can open at the page.

Two parts, installed together:

- **The Mac app** (`mac/`, SwiftUI): everything you see.
- **The server** (`hoopoe/`, Python): runs on this Mac only (127.0.0.1). The app starts it when it opens and stops it when it quits. It searches the index, talks to Claude Code and keeps your conversations.

## Before installing

- The index set up (zotero-mcp, Ollama, the index built). Hoopoe's index tool ships inside Hoopoe and is installed with it.
- Claude Code installed and signed in with your Claude plan: run `claude` once in Terminal. When that sign-in lapses, Hoopoe asks you to sign in again (a sheet, then your browser) and from then on keeps its own one-year token from `claude setup-token` in your Keychain ("Ibid Claude token"), warning you a week before it runs out.
- Zotero open, with "Allow other applications on this computer to communicate with Zotero" ticked.
- For your notebooks: Obsidian running, with its command line on (Obsidian → Settings → General → Command line interface).

## Install

The first time on a Mac:

```
brew install gh && gh auth login
gh repo clone danqaurooni/app-hoopoe ~/.local/share/hoopoe/src
bash ~/.local/share/hoopoe/src/install.sh
hoopoe update --app-only
```

`gh` is GitHub's command-line tool: the repository is private, and Hoopoe fetches everything through your sign-in. `install.sh` installs the server and the `hoopoe` command; `hoopoe update --app-only` downloads the Mac app from the newest release and puts it in /Applications.

## Update

```
hoopoe update
```

fetches the newest Hoopoe from GitHub, reinstalls the server and replaces the app in /Applications, then opens it again. `--server-only` and `--app-only` do one half. Hoopoe also checks for new versions by itself (Hoopoe → Check for Updates).

## Where Hoopoe keeps things

| | |
|---|---|
| Settings | `~/.config/hoopoe/settings.json` |
| Conversations (synced) | `~/Library/Mobile Documents/com~apple~CloudDocs/Hoopoe` |
| Conversations (this Mac's cache) | `~/Library/Application Support/Hoopoe` |
| Index settings, notes index | `~/.config/hoopoe/index` |
| Hoopoe's copy of the index (what it searches) | `~/.local/share/hoopoe/index/read-index` |
| Logs | `~/Library/Logs/Hoopoe/index.log`, `~/Library/Logs/Hoopoe-server.log` |
| The index itself | `~/.config/zotero-mcp` (zotero-mcp's) |
| Snapshot files | `hoopoe-index-<version>.hoopoesnap`, in the folder you export to |

The index's commands: `hoopoe index`, `hoopoe snapshot`, `hoopoe notes`, `hoopoe web`, `hoopoe search`.

## Releases

Each push that changes the Mac app makes GitHub build it and publish a release, `v<version>`, on the repository's Releases page, with:

- `Hoopoe-<version>.dmg`: the disk image `hoopoe update` installs;
- `Hoopoe-<version>.tar.gz`: the app itself;
- `hoopoe-<version>-source.tar.gz`: the whole source, server and app;
- notes listing the changes since the previous release.

`hoopoe doctor` checks the setup (`--engine` also sends one short test request through Claude Code).

## The window

**Three spaces** (0.40, as spaces in Arc and Dia): **Conversations**, **Configure** and **Corpus**, switched by the buttons at the top of the left sidebar (drag one to change their order), by ⌃1 ⌃2 ⌃3 (first, second, third), ⌘⌥← ⌘⌥→, or a two-finger swipe over the sidebar (it slides to the next or previous space). The sidebar holds the space you're in; each space keeps where you were. **Conversations**: a search field (⇧⌘F; the list below becomes what matches, by title or by any word said in them; Esc clears it), **+** at the foot for a new conversation (⌘N), and **Pinned** and **Recents**, by last activity under **Today**, **This Week** and **Earlier** (the filter menu on the first heading filters them by last activity and voice, and opens the archive and the trash), and **View all** (sorted by last activity, date created or title, filtered by last activity and voice, as in Claude Desktop), which searches every word of every conversation (titles, questions, answers; all the words, in any order; "quotes" for a phrase), with the passage that matched under each, grouped by date. **Configure**: Principles, Skills, Scopes and Voices (see Keys); a section's page shows each item as a card that opens in place, one at a time, with New as the last row (also the + at the right of a section while the pointer is over it). **Corpus**: Sources, Snapshots and Log, each a calm page (sections under small headings, switches at the right, notices as quiet rows with a dot, text buttons), under one card: the Corpus's state with Update and Repeat, and what it holds (or a running task's progress). How the Corpus is read and searched is in Settings → Corpus. The Corpus icon in the control carries a ring of progress while the Corpus updates, and a dot when it needs you. At the foot of the sidebar, in every space, a mark for each connection in use (library, notebooks, search by meaning, AI model, and the Debug Bridge that writes tags): grey while it works, red when it's broken; a click lists them, with what you've lost and its fix. In a conversation that doesn't draw on your notebooks, theirs isn't shown. Trash (30 days, then gone for good) is in the command bar (⌘K → Trash) and the filter menu over Recents; the archive is above the top of the list (pull down), or in the filter menu. If conversations ever look wrong, **File → Rebuild from Saved Records** makes Hoopoe's list again from what is saved in iCloud Drive (it also checks this by itself at each launch). There are no Go or Format menus: their keys (Back ⌘[, Forward ⌘], ⌘B and the rest in the question box) still work, and are listed in Settings → Hotkeys.

- **Scopes**: named sets of sources (Zotero tags and items picked one by one), each with the conversations that use it; pin one to the sidebar.
- **Configure**, four sections: **Principles** (named, ranked, always on), **Skills** (SKILL.md-style instructions, invoked with /name), **Scopes** and **Voices** (an author’s manner, from their works): each item a card with its name and a line of what it is, which opens in place (its name editable where it stands; one open at a time; drag a principle by its ⋮⋮ grip to rerank). How Hoopoe answers comments in the margin is the **comments** skill. A scope's items are named by author and year, with the title on hover. A conversation's ⋯ (or right-click) has Export as Markdown….

**Middle**: the conversation and the question box. Its name is in the ribbon, which pulls down to its summary and when it started (a click elsewhere, or typing, closes it); ⌘-Rename or a right-click renames it there. An answer can't be typed in, so it shows no caret: where the keyboard is, and what is selected, is a pencil line under the words, drawn by hand, growing over what you take (with the mouse or ⇧ and the arrows). One column, no bubbles, no names in a margin; your questions in a lower voice (italic, muted), the answers in full ink, both on the same left edge; a short accent dash in the margin marks where each turn begins. At the right edge, a short line for each question (the one in view longer): the pointer over it lists the questions, a click goes to that turn, as in Gemini. Around an answer (how long it took and its steps, its sources, Copy, when) shows on the last one, and on the others only while the pointer is over them. Settings → Appearance sets the fonts (New York by default), the text size (Medium, 15 pt), the margins (Wide, Medium, Narrow) and the line spacing (Compact, Medium, Airy, the default). The box opens into a card when you click or type in it, and closes to its one field when you click elsewhere; a new conversation shows it open. In the open box (⌃⌥↓ for the keyboard: ← → or Tab to move, ↑ ↓ to change, Return to do), from the left: + (attach a file, add another conversation's memory, reference a conversation), dictate; on the right the scope (the books) and the voice, as icons (hover for what they are set to, click to change), then **register (Skim · Read · Study) · length · language** (hover a chip to change it), the **model and effort**, and ⓘ on which model to use.

- ⌃C (or the send button, a stop button while Hoopoe answers) stops the answer.
- The margin beside the answers holds their citations or your comments. The tab at the window's right edge, there once a conversation has comments, swaps them (or ⌥⌘I).
- A file you attach shows in the question box; once a question has taken it, it is listed under **Attached** in the scope's list.
- **Sources you've read** weigh more: each index update tags read, in Zotero, every item your notebooks link to with zotero://, in every vault Obsidian knows, by item or by citekey (you can tag others yourself); in answers they come right after your notebooks, before the rest of the library: near before far. The tag's name is in Settings → Corpus → Zotero's tags.
- Skills are invoked with /name at the start of a question, for that question only: /compass (where the conversation could go next, in six directions), /note-relate (a turn relating the conversation's passages to your vault notes, each with a link verb and why). Type / anywhere in the question for the list (↑↓, Return or Tab to choose): your skills, and how the conversation is answered (register, length, language, voice, model), which can be typed out too, as /study and a space. **@** and a few letters of a title, author or year lists Zotero items; the one chosen goes into the question as @Author Year and is in scope for that question, even outside the scope. **Principles** (Configure → Principles) are always on: ranked stances every answer and comment follows.
- Citations are sidenotes, as in Tufte's books: a number right after the words, an old-style figure on the line in the source's color (lighter when Hoopoe saw only its record), one per source; and in the margin, level with its line, the source in serif (the citation as the answer gave it, then the item's title, in full), which a click opens. With too little room on the right, the column moves left to make it; narrower still, the numbers alone, the source on hover. Settings → Appearance → Conversations → Citations can show them as author and year, in the text.
- Register, length and language are the conversation’s defaults; answers keep their doubts inline, where a claim is weak. Saying "go deeper", "briefly" or "elaborate" in a question changes that one answer.
- **@** names a voice too: “@Deleuze: what do you make of this?” asks Deleuze that one question; the conversation's own voice stays. The voice icon under the question sets who answers from then on (Hoopoe, or a voice).
- A citation opens its source at the page, with a button to open it in Zotero. **Sources (n)** under an answer lists what it drew on; above it, Copy, Regenerate (the last answer) and how long ago (hover for the date).
- Select text for **Copy · Quote**, and in an answer **Comment** (or ⌥⌘M). From the keyboard: Tab into the pop-up, ← → to choose, Return.

**Comments**, as in Google Docs: select words in an answer and choose **Comment**; the passage stays highlighted and a card opens in the margin, level with the passage, for your question. Hoopoe answers in complete sentences, about 200 words, straight to the substance (never "the author explains…"). The **comments** skill (Configure → Skills) sets their length (“About 200 words.”) and what you want from them (it starts with: examples, contrasts, relationships, simplifications, whichever answers best). Ask in the comment for more when you want it. Reply in the card to go on; ✓ resolves a comment (its highlight goes; View → Show Resolved Comments brings it back to reopen); right-click a card to edit your question, copy the thread or delete it. Click a highlight to bring its card to the front; ⌥⌘] ⌥⌘[ go to the next and previous comment; ⌥⌘I, or the tab at the window's right edge (it carries the number of open comments), swaps comments and citations; click a card to bring its passage into view. Comments are kept with the conversation and follow you to your other Mac.

**Scope**: the books under the question open the list of what this conversation can draw on: the files attached, your saved scopes, each notebook, the web, the whole library, its tags and its works. What is in is in ink, what is out is grey. ↑↓ choose, ↵ adds the row or takes it out (+ or − at its end says which), **Only** (⌥↵) leaves just that row, a saved scope is used in place of this one, and Esc closes the list. The last change decides: the whole library out, then #face in, leaves only #face. It changes this conversation alone; the saved scope it started in stays as it is, unless you save the change to it, or as a new one, at the list's foot. A line in the conversation says what was changed between two questions, and what changed by itself in your library.

**Attachments**: the paperclip in the question box attaches files (⇧⌘A). **@** names a work of your library, or another conversation, which Hoopoe then reads: for that question and the later ones. A source's preview gives the page in view as printed and as the PDF counts (“p. 103 · PDF p. 118”), the printed one when the file says it.

**New conversation** (⌘N) asks, in order: a name, a voice and a scope. **Bottom bar**: sync, index and Claude status on the left (click for the activity log, where each answer says where its time went: scope, Claude, searches, page reads); how much of your Claude plan is left this session and this week on the right (hover for when each resets; click to refresh). Hoopoe reads this the way Claude Code's `/usage` does, through an Anthropic endpoint that isn't documented and could change.

**The hoopoe**: drawn as one continuous line. At each launch, before the window, a small box shows it calling, its crest opening with each call; then the box becomes the window (a click skips to it). Settings → Appearance → App icon offers five treatments of the drawing for the Dock.

**Steps**: above each answer, "Worked for 12 s · 7 steps" opens to what Hoopoe did to answer, in order: each search, each reading, each lookup, with sources named by their title. While Hoopoe works, the steps appear as they happen.

**Sound**: four, all glazed tiles in a courtyard. Three tiles as Hoopoe opens; one set in its place when an answer is ready (or a comment's answer, or a voice's profile); a row of them when the Corpus finishes updating (not an update that Repeat started); one that cracks when something failed: no answer came, or an update failed or stopped. Softer in dark mode, and by default only while Hoopoe is in the background, but for the opening. Settings → Sound turns each on or off and sets the volume.

## Keys

The keys Hoopoe starts with. Change any of them in Settings → Hotkeys.

| | |
|---|---|
| ⌘N · ⇧⌘N · ⌥⌘N | New conversation · voice · scope |
| ⇧⌘F | Search conversations, in the sidebar |
| ⌘F, then ↵ ⇧↵ (⌘G ⇧⌘G) | Find in this conversation; Esc closes |
| ⌘K | Do, open or find anything: first what can be done with whatever has the keyboard, then commands, conversations, sources, scopes, voices and skills (Tab shows one kind only) |
| / in the question | How it is answered, for the whole conversation: /study, /paragraph, /simple, a voice, a model; or a skill, for that question |
| ⌘Z · ⇧⌘Z | Undo · redo: what you type, then what you did, since Hoopoe opened |
| ⌘1 … ⌘9 | Open a conversation (hold ⌘ to see the numbers, and the keys of the buttons on screen) |
| ⌃Tab, ⌃⇧Tab | Next, previous Hoopoe window (main window, Settings, Feedback, a citation preview) |
| ⌘[ · ⌘] | Back · Forward |
| ⌃⌥ + arrows | ← to the sidebar, → to the question box; from the question box ↑ to the conversation, ↓ to the options under it |
| In an answer | ← → a word, ↑ ↓ a line (past either end into the answer before or after; questions are passed over); ⌥← ⌥→ a sentence, ⌥↑ ⌥↓ a paragraph; ⌘← ⌘→ the line's first or last word, ⌘↑ ⌘↓ the answer's; with ⇧ any of them take the words; type to find words in the answers (Tab the next place, ⌫ a letter back, Esc ends it); Return opens Copy, Quote, Comment |
| On a citation | Tab and ⇧Tab go from citation to citation; Space shows the passage (Tab takes it to the next one); ↵ opens the page; ⌘⌫ leaves the source out of the scope, or puts it back; ⌥⌘L shows it in the library; Esc goes back to the word you left |
| ⇧⌘C · ⇧⌘U · ⇧⌘R | Copy the answer · quote the sentence or selection in the question · regenerate the last answer |
| In Configure | ↑ ↓ the cards, ↵ opens one, Esc closes it, ⌥⌘↑ ⌥⌘↓ reorder principles, ⌘N a new one, ⌘⌫ deletes; ← the sections, → back to the cards |
| ⌥⌘↵ | Press a note's button (Undo, Update Now…) |
| ⌥⌘1 | The conversation list |
| ⌃⌘S · ⌥⌘I | Show or hide the sidebar · swap citations and comments |
| ⌥⌘M · ⌥⌘] · ⌥⌘[ | Comment on the selection, or the sentence · next comment · previous comment |
| ⌘B · ⌘I · ⌘E · ⇧⌘X · ⇧⌘K | In the question box: Markdown bold · italic · code · strikethrough · link (again to take it off) |
| ⇧⌘A | Attach a file (dictate with your Mac's dictation key, or the microphone under the box) |
| ⌘⌫ | Move this conversation to the trash (Undo in the note that follows) |
| Esc | One step back toward the conversation (not while a question is half written; a comment being written is dropped first) |

In the palette: ↑↓ move, ↵ acts, ⌘K again shows what else can be done with a row, Esc closes. Among its Sources and Skills, Space or a click checks, and ⇧↑↓ or ⌘-click select several; filters narrow the search: `/author: guattari`, `/year: 1980` or `/year: 1975-1985`, `/title: plateaus`, `/scope: ATP`, `/type: book`.

To change a menu shortcut: System Settings → Keyboard → Keyboard Shortcuts → App Shortcuts, by the menu item's name.

## Settings (⌘,)

- **Appearance**: Claude usage (rings around Send, for the session and the week, from 75% used unless changed; ⌘K → Claude usage any time), theme, fonts, transcript size and width, accent and citation colors, the Dock icon.
- The index is no longer here: it is the **Corpus** space (see above). What follows describes its parts.
- **Corpus** (what is read): at the top of every part, a card with this Mac's Corpus version, **Update** (Pause, Stop and Start over while it runs) and **Repeat** (its schedule as the label), and a line of what the Corpus holds (references, notes, web pages, size, text quality), or a running task's progress with a bar. Sources: Zotero's folder, whole books, the box to retry items that gave no text (the next update only), the Obsidian vaults, Websites (a site a line). Snapshots: **Export…** (always the last complete version), **Import…**, **Inspect…** (what a snapshot holds and whether it is newer than this Mac's, with Import… there), the snapshot folder (**Show in Finder**), and the files, each with Inspect and Show in Finder. Log: the running task with its live log, then every past task, which opens to its steps and log.
- **Settings → Corpus** (how it is read, 0.44.27): Zotero's tags, kept up to date after each update through Zotero's Debug Bridge: `hoopoe_noattachment` on items with no content file (no document, audio or video; web snapshots and links don't count), `hoopoe_misread` on items whose document text is below the lowest text quality (copies worth replacing; it comes off once a new copy reads well), and read on what your notebooks cite. Reading: fixing EPUBs Zotero can't open, OCR (Apple's engine by default, or Tesseract; skewed pages straightened first; each scanned PDF scored by the share of its words that are words), and the lowest text quality (92% by default: lower is read again, the better of two readings kept). Search: the embedding model and reranking. Upkeep: **Compact after each update** (on by default: when deleted passages are at least 15% of the Corpus and take at least 1 GB, both settable; short of free space it says so and leaves it as it is). There is no Compact command.
- **Hotkeys**: every command's key; click one (or ↵ on a row) and press the new key. Esc cancels, ⌫ leaves it without a key; the arrow at the end of a row puts the original back.
- **Sound**: see above.

Hoopoe → Check for Updates… looks for a new version (it also looks once a day). Help → Activity Log lists what Hoopoe has told you and done, for two weeks.

Help → How Hoopoe Works shows the parts of Hoopoe and what happens when you ask and when the Corpus updates. Help → Send Feedback saves a report with the app's logs (nothing is sent anywhere); Help → Feedback Reports lists and exports them.

`~/.config/hoopoe/settings.json` also holds folders, the port, search budgets per depth, `auto_titles` / `title_model`, and `model_ids` (what Claude Code is asked for under a model's name, e.g. `{"fable": "claude-fable-5-2"}`).

## Two Macs

Conversations, scopes, voices and skills are small files in the synced folder's `records` (`iCloud Drive/Hoopoe`); in Finder, right-click that folder → **Keep Downloaded**, on both Macs. Don't use both Macs at the same time. For the index: update on the Mac that runs OCR, export a snapshot to a folder both Macs see, and import it on the other. If the local database ever looks wrong: `hoopoe rebuild-cache`.

## Known limits

- Semantic search returns one passage per item for each query; the engine searches again or reads pages for more.
- Each question uses your Claude plan; deeper questions and higher effort use more. Conversation titles use a little (Haiku).
- The Mac app is checked on a GitHub Mac by a script that drives it and takes pictures (`bench/mac_screens.sh`); a person, or Claude, looks at the pictures.
- Anthropic doesn't allow third-party products to offer Claude plan login; this is a personal tool running your own Claude Code.

## Working on it

- Server: `hoopoe/` (`server.py` the API, `engine.py` a turn with Claude Code and the library tools, `library.py` Zotero and the index, `records.py` the store, `vault.py` Obsidian's command line, `maintenance.py` index updates and snapshots, `repeat.py` Repeat, `rerank.py` reranking, `zotero_tags.py` Zotero tags). `HOOPOE_FAKE_ENGINE=1` answers without Claude.
- Mac app: `mac/` (see `mac/README.md`). Pushing a change under `mac/` builds it on GitHub and publishes the disk image as a release.
- Something wrong: Help → Save Debug Report puts a zip on the Desktop (no keys, passwords or email addresses in it) to send along.
- The bench (`bench/`): Hoopoe running on a made-up library with nothing of yours, for testing without your Mac. `bench/run.sh ~/hoopoe-bench` builds a small library (a book with front matter and blank pages, an article, a scan, a scan whose text was misread, two EPUBs, one Zotero can't open, a Persian PDF, a video, a web snapshot, an item with no file, notes that cite items), stands in for Zotero's local API, Ollama and Obsidian's command line, and starts the server with the test engine. `bench/drive.py update`, `ask "…"`, `settings KEY=value`, `tags` drive it from the command line. `bench/native_basics.py` checks the app's screens from their source before each release: Esc closes what opens, what depends on a switch greys out, short notes, every setting findable by Settings' search, wording, empty states, named icons, the cursor where you type. The Mac screens job on GitHub (Actions → Mac screens) runs the app itself and photographs it; it uses GitHub's Mac minutes, so it runs only when asked. Needs zotero-mcp, Node 22, ocrmypdf and Tesseract.

## License

MIT: see [LICENSE](LICENSE).
