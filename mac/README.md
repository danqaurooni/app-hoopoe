# Hoopoe for macOS

The app itself: a SwiftUI window over Hoopoe's local server. What it does is in the README one folder up.

## Build

Normally GitHub builds it: a push that changes `mac/` runs `.github/workflows/mac-app.yml`, which publishes `Hoopoe-<version>.dmg` as a release, and `ibid update` installs that.

To build on your own Mac (macOS 15 or later, with Xcode or just the Command Line Tools: `xcode-select --install`):

```
bash mac/build-app.sh --install
```

That compiles the app, gives it its icon and copies it to /Applications. To work on it in Xcode: open `Package.swift`, choose the Hoopoe scheme and press ⌘R.

The version is in `Info.plist` (and, for the server, in `pyproject.toml` and `hoopoe/__init__.py`): keep the three the same.

## How it starts

When the app opens, it looks for a running server (`hoopoe serve` writes its port and key to `~/.config/hoopoe/server.json`). If none is running, it starts one in the background and stops it when you quit. The server's output goes to `~/Library/Logs/Hoopoe-server.log`. If the server can't be started, the status line at the bottom left says why; click it to try again.

## What is where

| File | |
|---|---|
| `HoopoeApp.swift` | The app, its menus and shortcuts, the window's layout, the key handling that isn't a menu item |
| `AppModel.swift` | Everything the window shows and every action (one observable object, on the main thread) |
| `Models.swift` | What the server sends, and the interface's own small types |
| `Sidebar.swift` | The left sidebar: conversations, trash, archive |
| `ChatView.swift` | The conversation, the question box and its controls, the citation preview, the skill editor |
| `LinkText.swift` | Answers as selectable text with links; the Copy · Quote · ELI pop-up |
| `Pages.swift` | The Settings window, a scope's conversations, View all, the Configure and Corpus lists |
| `Palette.swift` | The search-and-act windows (conversations, commands, sources, contexts, skills) |
| `Theme.swift` | Colors and the shared pieces: `TabPills`, `IconButton`, `ToggleTile`, `.fieldBox()`, `.page()`, `Tile`'s surfaces, the movable panels |
| `Fields.swift` | What forms are made of: `SettingsPage`, `SettingRow`, `Choice` (a menu), `CheckedField`, `TextBox`, `TokenField` and its list of suggestions, `.escCloses` |
| `ScopeSources.swift` | What a scope draws on, and the New Conversation sheet |
| `Configure.swift` | Principles, skills, scopes and voices, as cards |
| `SettingsPages.swift`, `Sounds.swift`, `Hotkeys.swift` | The pages of Settings |
| `CorpusPages.swift` | The Corpus: its card, Repeat, Sources, Snapshots, Log |
| `HelpPages.swift` | The Activity Log, Feedback, How Hoopoe Works |
| `API.swift`, `Server.swift` | Talking to the server; finding or starting it |

`@Local` is used instead of `@State`: in recent SDKs `@State` is a macro whose plugin ships only with full Xcode, so builds with just the Command Line Tools fail on it.

Dictation uses macOS Dictation. Its language and shortcut are in System Settings → Keyboard → Dictation (the arrow beside the microphone opens it).

## The hoopoe's artwork

The icons and the layers the app moves (the opener's bird) are drawn in code: change `art/hoopoe.mjs`, then run `node art/hoopoe.mjs && python3 art/render.py` (Playwright and Chrome) to write the PNGs, the iconset and the web page's SVGs. Never edit the PNGs by hand.
