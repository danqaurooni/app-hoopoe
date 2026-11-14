# Ibid. for macOS

A native window for Ibid. It runs on the same local server as the web app, so your conversations, contexts, voices, memory and index are shared: use either, or both at once.

## Build and install

You need macOS 15 or later and Xcode (or just the Command Line Tools: `xcode-select --install`). Ibid. itself must already be installed (`bash install.sh` in the folder above).

```
cd ~/Downloads/ibid/mac
bash build-app.sh --install
```

That compiles the app, gives it Ibid.'s icon and copies it to /Applications. The first build takes a minute or two. If it fails, copy the lines that contain `error:` and paste them to Claude.

To work on it in Xcode instead: open `Package.swift`, choose the Ibid scheme and press ⌘R.

## How it starts

When the app opens, it looks for a running Ibid. server (`ibid serve` writes its address to `~/.config/ibid/server.json`). If none is running, it starts one in the background and stops it when you quit. The server's output goes to `~/Library/Logs/Ibid-server.log`.

## What's native and what isn't

Native: the conversation list (Pinned, Recents, archive, trash, ⌘1–⌘9), the conversation and question box, the Environment and Sources panes, the palettes (⌘O, ⌘P, ⌘R, ⌘E, Collections) with multi-select, persistent instructions, attachments, dictation, and the status bar with your Claude usage.

Shown from the web app inside the window: Settings (appearance, hotkeys, snapshot, index, activity), Feedback, the voice editor and the context pages. Hotkeys set in Settings apply to the web app; the native app's shortcuts are in its menus.

## Shortcuts

| | |
|---|---|
| ⌘N | New conversation |
| ⌘O | Search conversations |
| ⌘P | Command palette |
| ⌘R | Sources: search, add, remove, open |
| ⌘E | Add to the environment |
| ⌘1 … ⌘9 | Open a conversation (hold ⌘ to see the numbers) |
| ⌃Tab | Previous conversation |
| ⌥⌘1 / ⌥⌘2 | Environment / Sources |
| ⌃⌘R | Show or hide the right pane |
| ⇧⌘A | Attach a file |
| ⌥⌘D | Dictate |
| ⌘⌫ | Move this conversation to the trash |

In a palette: ↑↓ move, ↵ acts, right-click for the other actions, ⇧↑↓ or ⌘-click select several, Esc clears the selection or closes.

Dictation uses macOS Dictation. Its language and shortcut are in System Settings → Keyboard → Dictation (the arrow beside the microphone opens it).
