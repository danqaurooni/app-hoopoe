import AppKit
import CoreText
import SwiftUI

@main
struct HoopoeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    // Settings from the app's earlier identifiers (local.hodhod.app, local.ibid.app) are copied over before the model first reads them.
    @Local private var model: AppModel = { AppDelegate.carrySettingsOver(); return AppModel() }()

    var body: some Scene {
        WindowGroup("Hoopoe") {
            RootView()
                .id(model.themeName)   // a new theme: the window redraws in its colors
                .environment(model)
                .frame(minWidth: 920, minHeight: 560)
                .task { await model.start() }
        }
        .windowStyle(.hiddenTitleBar)
        .windowBackgroundDragBehavior(.enabled)   // drag the window by any empty background
        .commands { HoopoeCommands(model: model) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        // Scroll bars show only while scrolling, whatever System Settings → Appearance says (before any window).
        NSScroller.useOverlayScrollers()
        // The chosen Dock icon and color mode at once (from the copy kept at the last quit), not after the window.
        MainActor.assumeIsolated { AppModel.live?.applyToApp() }
        // The opener, at every launch, before the main window exists (it's kept hidden until the opener becomes it);
        // the first launch of a new version plays the rising call instead of the three calls.
        MainActor.assumeIsolated {
            let d = UserDefaults.standard, version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
            let last = d.string(forKey: "lastLaunchedVersion")
            d.set(version, forKey: "lastLaunchedVersion")
            let split = (d.dictionary(forKey: "appearance")?["split_tips"] as? Bool) ?? true
            Opener.show(splitTips: split, updated: last != nil && last != version)
        }
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Run from `swift run` or a bare binary, the app still gets a Dock icon and a menu bar.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        Self.takeNewName()
    }

    /// The app was local.hodhod.app until 0.32 and local.ibid.app until 0.27, and macOS keeps an app's settings under
    /// its identifier: the first launch as local.hoopoe.app copies them across (hotkeys, window and sidebar sizes,
    /// open folders and tabs…), once, from the newest earlier one there is. Runs before anything reads them.
    static func carrySettingsOver() {
        let d = UserDefaults.standard
        guard !d.bool(forKey: "carriedOverFromHodhod") else { return }
        if let old = d.persistentDomain(forName: "local.hodhod.app") ?? d.persistentDomain(forName: "local.ibid.app") {
            for (k, v) in old where d.object(forKey: k) == nil && !k.hasPrefix("carriedOver") { d.set(v, forKey: k) }
        }
        d.removeObject(forKey: "bundleIcon")   // the icon is given to the app again under its new identifier
        d.set(true, forKey: "carriedOverFromHodhod")
    }
    /// An update from an earlier version installs this app under the name that version's updater knows
    /// (/Applications/Hodhod.app, or Ibid.app from 0.26 or earlier): it moves itself to Hoopoe.app, once, where Finder,
    /// the Dock and later updates find it.
    static func takeNewName() {
        let fm = FileManager.default
        let here = Bundle.main.bundleURL
        guard ["Hodhod.app", "Ibid.app"].contains(here.lastPathComponent) else { return }
        let there = here.deletingLastPathComponent().appendingPathComponent("Hoopoe.app")
        guard !fm.fileExists(atPath: there.path) else { return }
        do {
            try fm.moveItem(at: here, to: there)
            NSWorkspace.shared.noteFileSystemChanged(there.path)
            let ls = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
            _ = try? Process.run(URL(fileURLWithPath: ls), arguments: ["-f", there.path])
        } catch {
            NSLog("Hoopoe: couldn't rename \(here.lastPathComponent) to Hoopoe.app: \(error.localizedDescription)")
        }
    }
    // Like other Mac apps: closing the window (⌘W) keeps Hoopoe running; the Dock icon brings it back; ⌘Q quits.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    /// An update chosen to install on quitting installs first.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            guard let model = AppModel.live else { return .terminateNow }
            // Settings → Updates → Install it by itself, with the new version downloaded: installed as Hoopoe quits.
            if model.installOnQuit {
                Task { await model.installUpdate(reopen: false); NSApp.reply(toApplicationShouldTerminate: true) }
                return .terminateLater
            }
            return .terminateNow
        }
    }
    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { AppModel.live?.saveDrafts(); ServerManager.shared.stopIfOurs() }
    }
}

struct HoopoeCommands: Commands {
    let model: AppModel

    var body: some Commands {
        // Mac-standard: Settings ⌘,  New ⌘N  Open ⌘O  Find ⌘F  Back ⌘[  Forward ⌘]  Toggle Sidebar ⌃⌘S.
        // ⌘1–⌘9 open the conversations the list numbers while ⌘ is held (handled in RootView, not as menu items).
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { model.showSettings() }.keyboardShortcut(",")
        }
        CommandGroup(replacing: .newItem) {
            Button("New Conversation…") { model.askNewConversation() }.keyboardShortcut(model.hotkeys.shortcut("newConversation"))
            Button("New Voice…") { model.newVoice() }.keyboardShortcut(model.hotkeys.shortcut("newVoice"))
            Button("New Context…") { model.newContext() }.keyboardShortcut(model.hotkeys.shortcut("newContext"))
            Divider()
            Button("Open Conversation…") { model.palette = .conversations }.keyboardShortcut(model.hotkeys.shortcut("openConversation"))
        }
        CommandGroup(after: .textEditing) {
            Button("Find in Conversations…") { model.palette = .conversations }.keyboardShortcut(model.hotkeys.shortcut("find"))
        }
        FormatCommands(model: model)
        SidebarCommands()
        CommandGroup(after: .sidebar) {
            // Comments in the margin of the answers (as in Google Docs).
            // Comments: the sidebar's Commentary tab.
            Button(model.rightOpen && model.rightTab == "commentary" ? "Hide Comments" : "Show Comments") {
                if model.rightOpen && model.rightTab == "commentary" { model.rightOpen = false } else { model.rightOpen = true; model.rightTab = "commentary" }
            }
                .disabled(model.screen != .chat)
                .keyboardShortcut(model.hotkeys.shortcut("rightSidebar"))
            Button("Comment on the Selection") { model.commentOnSelection(in: NSApp.keyWindow) }
                .keyboardShortcut(model.hotkeys.shortcut("comment")).disabled(model.screen != .chat)
            Button("Next Comment") { model.stepComment(1) }
                .keyboardShortcut(model.hotkeys.shortcut("nextComment")).disabled(model.comments.isEmpty)
            Button("Previous Comment") { model.stepComment(-1) }
                .keyboardShortcut(model.hotkeys.shortcut("previousComment")).disabled(model.comments.isEmpty)
        }
        CommandMenu("Go") {
            Button("Back") { model.goBack() }.keyboardShortcut(model.hotkeys.shortcut("back")).disabled(!model.canGoBack)
            Button("Forward") { model.goForward() }.keyboardShortcut(model.hotkeys.shortcut("forward")).disabled(!model.canGoForward)
            Divider()
            Button("Conversations") { model.focusSection("conversations") }.keyboardShortcut(model.hotkeys.shortcut("goConversations"))
            Button("All Conversations") { model.go(.allConversations) }.keyboardShortcut(model.hotkeys.shortcut("allConversations"))
            Button("Contexts") { model.focusSection("contexts") }.keyboardShortcut(model.hotkeys.shortcut("goProjects"))
            Divider()
            Button("Voices") { model.focusSection("voices") }.keyboardShortcut(model.hotkeys.shortcut("goVoices"))
            Button("Skills") { model.focusSection("skills") }.keyboardShortcut(model.hotkeys.shortcut("goSkills"))
            Button("Archived Conversations") { model.showArchive() }.keyboardShortcut(model.hotkeys.shortcut("archived"))
            Button("Trash") { model.archiveMode = false; model.trashMode = true }.keyboardShortcut(model.hotkeys.shortcut("trashList"))
            Divider()
            Button("Command Palette…") { model.palette = .commands }.keyboardShortcut(model.hotkeys.shortcut("palette"))
        }
        CommandMenu("Conversation") {
            // Every key here can be changed in Settings → Hotkeys (Hotkeys.swift).
            // ⌃⌘ + arrows move between the parts of the window (handled in RootView, so they work everywhere).
            Button("Go Up: the Conversation, or an Earlier Message") { _ = model.moveFocus("up", window: NSApp.keyWindow) }
                .keyboardShortcut(model.hotkeys.shortcut("focusUp"))
            Button("Go Down: the Question Box's Options, or a Later Message") { _ = model.moveFocus("down", window: NSApp.keyWindow) }
                .keyboardShortcut(model.hotkeys.shortcut("focusDown"))
            Button("Go Left: the Sidebar, or the Question Box") { _ = model.moveFocus("left", window: NSApp.keyWindow) }
                .keyboardShortcut(model.hotkeys.shortcut("focusLeft"))
            Button("Go Right: the Question Box") { _ = model.moveFocus("right", window: NSApp.keyWindow) }
                .keyboardShortcut(model.hotkeys.shortcut("focusRight"))
            Divider()
            Button("Add Sources…") { model.addSourcesCommand() }.keyboardShortcut(model.hotkeys.shortcut("addSources"))
            Button("Add Context…") { model.palette = .collections }.keyboardShortcut(model.hotkeys.shortcut("addContext"))
            Button("Use a Conversation…") { model.palette = .reference }.keyboardShortcut(model.hotkeys.shortcut("reference"))
            Button("Add a Skill…") { model.palette = .skills }.keyboardShortcut(model.hotkeys.shortcut("addSkill"))
            Button("Attach a File…") { model.attachFiles() }.keyboardShortcut(model.hotkeys.shortcut("attach"))
            Button("Stop the Answer") { model.stopAnswer() }.keyboardShortcut(model.hotkeys.shortcut("stop")).disabled(!model.busy)
            Divider()
            Button("New Skill…") { model.newSkill() }.keyboardShortcut(model.hotkeys.shortcut("newSkill"))
            Button("Import Skill…") { model.importSkills() }.keyboardShortcut(model.hotkeys.shortcut("importSkill"))
            Button("Start Dictation") { model.dictate() }.keyboardShortcut(model.hotkeys.shortcut("dictate"))   // none at first: ⌥⌘D hides the Dock
            Divider()
            Button(model.current?.pinned == true ? "Unpin" : "Pin") { if let id = model.currentID { model.togglePin(id) } }.keyboardShortcut(model.hotkeys.shortcut("pin")).disabled(model.currentID == nil)
            Button("Rename…") { if let id = model.currentID { model.rename(id) } }.keyboardShortcut(model.hotkeys.shortcut("rename")).disabled(model.currentID == nil)
            Button(model.current?.archived == true ? "Unarchive" : "Archive") { if let id = model.currentID { model.toggleArchive(id) } }.keyboardShortcut(model.hotkeys.shortcut("archive")).disabled(model.currentID == nil)
            Button("Move to Trash") { if let id = model.currentID { model.trash(id) } }
                .keyboardShortcut(model.hotkeys.shortcut("trash")).disabled(model.currentID == nil)
        }
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") { Task { await model.checkUpdates(manual: true) } }.keyboardShortcut(model.hotkeys.shortcut("checkUpdates"))
        }
        CommandGroup(replacing: .help) {
            Button("Send Feedback…") { model.showFeedback(new: true) }.keyboardShortcut(model.hotkeys.shortcut("feedback"))
            Button("Your Feedback Reports") { model.showFeedback(new: false) }
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        // Left: the sidebar, full height. Right of it: one header across the middle and the right sidebar, then the two side by side.
        // The status bar is the middle's own, under the conversation (see MainView).
        VStack(spacing: 0) {
            NavigationSplitView(columnVisibility: $model.columns) {
                Sidebar()
                    .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 400)
                    .toolbar(removing: .sidebarToggle)
            } detail: {
                MainView()
            }
        }
        // Notes float in a window of their own, above Settings and the palettes (NoticeWindow).
        .onChange(of: model.notices) { NoticeWindow.shared.place() }
        .onChange(of: model.noticePosition) { NoticeWindow.shared.place() }
        // Palettes, the citation preview, Settings and Feedback: movable windows over this one (see Panels).
        .onChange(of: model.palette) { _, k in
            if let k { Panels.shared.show("palette", model: model, onClose: { model.palette = nil }) { PaletteView(kind: k) } }
            else { Panels.shared.close("palette") }
        }
        .onChange(of: model.citePreview?.id) { _, _ in
            if let c = model.citePreview { Panels.shared.show("cite", model: model, closeButton: true, onClose: { model.citePreview = nil }) { CitePreviewView(cite: c) } }
            else { Panels.shared.close("cite") }
        }
        .onChange(of: model.settingsTab != nil) { _, open in
            if open {
                Panels.shared.show("settings", model: model, windowButtons: true, onClose: { model.settingsTab = nil },
                                   guardClose: { close in model.leaveSettings(then: close, stay: { Panels.shared.focus("settings") }) }) { SettingsWindow() }
            }
            else { Panels.shared.close("settings") }
        }
        .onChange(of: model.feedbackPage) { _, page in
            if page != nil { Panels.shared.show("feedback", model: model, windowButtons: true, onClose: { model.feedbackPage = nil }) { FeedbackWindow() } }
            else { Panels.shared.close("feedback") }
        }
        .tint(model.accent)
        .fontDesign(model.fontDesign)
        .font(.system(size: model.fontSize))
        .background(WindowReader { model.measureTitleBar($0); ListHighlight.off(in: $0.contentView); NoticeWindow.shared.attach(to: $0, model: model); model.mainWindow = $0 })
        .onAppear {
            model.applyToApp()   // color mode and Dock icon, now that the application exists
            SelectionMenu.shared.model = model
            _ = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { e in
                model.cmdChanged(e.modifierFlags.contains(.command))
                return e
            }
            // The ⌘ shortcuts on rows stayed up when ⌘ was let go elsewhere (⌘-Tab to another app, a menu, a sheet): the
            // release never reached Hoopoe. They go when Hoopoe loses focus, and whenever any key or click shows ⌘ is up.
            NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { model.cmdChanged(false) }
            }
            _ = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel]) { e in
                if !e.modifierFlags.contains(.command), model.cmdHeld || model.cmdDown { model.cmdChanged(false) }
                return e
            }
            _ = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { e in
                model.tintCaret()
                if model.optionsFocused && !model.optionsHover { model.leaveOptions() }   // a click elsewhere
                return e
            }
            _ = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
                if model.hotkeys.recording != nil { return e }   // Settings → Hotkeys is listening for a new key
                model.tintCaret()
                let mods = e.modifierFlags.intersection([.command, .option, .control, .shift])
                let sheetOpen = model.palette != nil || model.citePreview != nil || model.feedbackPage != nil
                // The options under the question box, when they have the keyboard: arrows, Tab, Return, Space.
                if model.optionsFocused, !sheetOpen, !(NSApp.keyWindow is NSPanel), model.optionKey(e) { return nil }
                // Esc in the main window: a step back toward the conversation. Pages from the server handle it
                // themselves (they close their own sheets first, then send "close"); the separate windows close.
                // Esc closes what is on top first, never the conversation under it: a sheet (New conversation, New
                // project, sign-in) and a popover close themselves; a panel (Settings, a form, a palette) left open
                // behind the main window closes before anything in the window does.
                if e.keyCode == 53, mods.isEmpty, let w = NSApp.keyWindow {
                    if w.sheetParent != nil || w.attachedSheet != nil { return e }
                    if NSApp.windows.contains(where: { $0.isVisible && String(describing: type(of: $0)).contains("Popover") }) { return e }
                    if !(w is NSPanel), Panels.shared.anyOpen { Panels.shared.closeTop(); return nil }
                }
                if e.keyCode == 53, mods.isEmpty, !sheetOpen, let w = NSApp.keyWindow, !(w is NSPanel) {
                    let fr = w.firstResponder
                    if let v = fr as? NSView, String(describing: type(of: v)).hasPrefix("WK") { return e }
                    if SelectionMenu.shared.isOpen, fr is TranscriptTextView { return e }   // the pop-up over a selection closes first
                    // View all's filter: Esc clears what's typed first.
                    if model.screen == .allConversations, let tv = fr as? NSTextView, tv.isFieldEditor, !tv.string.isEmpty { return e }
                    // A comment being written is dropped; the comment in front steps back.
                    if model.commentDraft != nil { model.commentDraft = nil; return nil }
                    if model.focusedComment != nil, !model.composerFocused { model.focusedComment = nil; return nil }
                    // Typing: Esc never leaves the conversation. In the question box with a question half written it
                    // does nothing.
                    if let tv = fr as? NSTextView, tv.isEditable {
                        if model.composerFocused, !model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return nil }
                    }
                    if model.escape() { return nil }
                    return e
                }
                // ⌃⌘ + arrow: to the part of the window in that direction (the sidebars, the question box, the
                // conversation, the options under the box). ⌃ alone is macOS's (Mission Control, desktops).
                if !sheetOpen, !(NSApp.keyWindow is NSPanel),
                   let dir = ["focusLeft": "left", "focusRight": "right", "focusDown": "down", "focusUp": "up"].first(where: { model.hotkeys.matches($0.key, e) })?.value {
                    if model.moveFocus(dir, window: NSApp.keyWindow) { return nil }
                }
                // ⌥⌘↑ / ⌥⌘↓ in the sidebar: move the pinned conversation one place up or down.
                if mods == [.option, .command], e.keyCode == 125 || e.keyCode == 126, model.sidebarFocused, !sheetOpen,
                   let id = model.sidebarSelection, model.pinnedItems.contains(id) {
                    model.movePinned(id, by: e.keyCode == 125 ? 1 : -1)
                    return nil
                }
                // ⌃Tab, ⌃⇧Tab (Settings → Hotkeys): the next or previous Hoopoe window.
                if model.palette == nil, model.hotkeys.matches("nextWindow", e) { model.cycleWindows(1); return nil }
                if model.palette == nil, model.hotkeys.matches("previousWindow", e) { model.cycleWindows(-1); return nil }
                // ⌘1–⌘9: the conversations numbered in the list.
                if mods == .command, !sheetOpen, model.settingsTab == nil,
                   let ch = e.charactersIgnoringModifiers, let n = Int(ch), (1...9).contains(n) {
                    model.openNumbered(n); return nil
                }
                // ↑↓ anywhere that isn't a text field or a list: move through what the window shows.
                // (Only in the main window: in a separate window, such as a preview, the arrows are that window's.)
                guard e.keyCode == 125 || e.keyCode == 126, mods.isEmpty, !sheetOpen, !(NSApp.keyWindow is NSPanel) else { return e }
                let fr = NSApp.keyWindow?.firstResponder
                if fr is NSTextView || fr is NSTableView || fr is NSOutlineView { return e }   // typing, or a list that moves itself
                if let v = fr as? NSView, String(describing: type(of: v)).hasPrefix("WK"), model.webTyping { return e }
                model.moveWithArrows(e.keyCode == 125 ? 1 : -1)
                return nil
            }
        }
        .onChange(of: model.focusAsk) { model.tintCaret() }
        .onChange(of: model.accent) { model.tintCaret() }
        .onChange(of: model.view) { _, _ in model.saveView() }
    }
}

/// The middle under one opaque header; on a conversation, its attachments as a tab on the right edge.
struct MainView: View {
    @Environment(AppModel.self) private var model
    static let middleMin: CGFloat = 440            // the conversation never gets narrower than this

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader()
            Divider()
            HStack(spacing: 0) {
                // Changing page crossfades (0.15 s): the old page fades out as the new one fades in. Moving
                // between conversations doesn't (the conversation's own loading is its change).
                VStack(spacing: 0) {
                    ZStack {
                        content
                            .id(String(describing: model.screen))
                            .transition(.opacity)
                    }
                    .animation(.easeInOut(duration: 0.15), value: String(describing: model.screen))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    // The status bar: the middle's width only, ending where the right sidebar begins (0.37.2).
                    Divider()
                    StatusBar()
                }
                    .frame(minWidth: Self.middleMin, maxWidth: .infinity, maxHeight: .infinity)
                    .background(Surface.middle)
                // The conversation's own sidebar: Abstract, Commentary, Attachments (see ConversationSidebar.swift).
                if model.screen == .chat, model.rightOpen, !model.idle {
                    SidebarEdge()   // the line between, dragged to resize the sidebar
                    RightSidebar().frame(width: model.rightWidth).transition(.move(edge: .trailing))
                }
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        // New conversation: the window in miniature (see ContextUI.swift).
        .sheet(isPresented: Binding(get: { model.newConversationSheet }, set: { model.newConversationSheet = $0 })) {
            NewConversationSheet().environment(model).tint(model.accent)
        }
        // Claude's sign-in expired: a sheet from the title bar (see SignIn.swift).
        .sheet(isPresented: Binding(get: { model.signIn != nil }, set: { if !$0 { model.cancelSignIn() } })) {
            SignInSheet().environment(model).tint(model.accent)
        }
    }

    @ViewBuilder private var content: some View {
        switch model.screen {
        case .chat:
            ChatView()
        case .skill(let id):
            SkillPage(id: id, prompt: id.flatMap { i in model.prompts.first { $0.id == i } })
                .id(id ?? "new")   // a fresh page for each skill
        case .allConversations:
            AllConversationsPage()
        case .projects:
            ProjectsPage()
        case .project(let id):
            ProjectPage(id: id)
        case .configure(let tab):
            ConfigurePage(tab: tab)
        case .index:   // a place of its own, not a setting (0.37): the server's index page, in the middle
            if let url = model.webURL("settings&tab=index") {
                WebPane(url: url, model: model, onClose: { model.closePage() })
            } else {
                ProgressView()
            }
        case .web(let embed):
            if let url = model.webURL(embed) {
                WebPane(url: url, model: model, onClose: { model.closePage() })
            } else {
                ProgressView()
            }
        }
    }
}

/// The pane toggle and back/forward, just past the traffic lights: in the sidebar, or in the header when the sidebar is hidden.
struct WindowControls: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        HStack(spacing: 4) {
            Button { model.toggleSidebar() } label: { Image(systemName: "sidebar.left") }
                .buttonStyle(HoverStyle(width: 32, height: 28))
                .help(model.columns == .detailOnly ? "Show the sidebar (⌃⌘S)" : "Hide the sidebar (⌃⌘S)")
            Button { model.goBack() } label: { Image(systemName: "chevron.left") }
                .buttonStyle(HoverStyle(width: 28, height: 28))
                .disabled(!model.canGoBack).help(model.hotkeys.hint("Back", "back"))
            Button { model.goForward() } label: { Image(systemName: "chevron.right") }
                .buttonStyle(HoverStyle(width: 28, height: 28))
                .disabled(!model.canGoForward).help(model.hotkeys.hint("Forward", "forward"))
        }
        .font(.system(size: 15))
        .foregroundStyle(.secondary)
    }
}

/// One opaque header across the middle, level with the traffic lights: the title, and the comments' toggle.
struct PaneHeader: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 12) {
            if model.columns == .detailOnly {
                Color.clear.frame(width: max(0, model.trafficRight - 2))
                WindowControls()
            }
            HStack(spacing: 5) {
                Text(model.screenTitle).lineLimit(2).fixedSize(horizontal: false, vertical: true)   // wraps; the ribbon holds two lines
            }
            .font(.system(size: 15, weight: .semibold))
            Spacer(minLength: 8)
            if model.screen == .chat && !model.idle {   // the conversation's voice and context, set for the whole conversation
                VoiceButton(voice: model.controls.voice) { model.setControl("voice", $0) }
                // The context it started in, named; fixed once the conversation has begun (chosen under the box before).
                if !model.messages.isEmpty, let id = ContextChoice.context(model.env), let w = model.contexts.first(where: { $0.id == id }) {
                    HStack(spacing: 5) { Symbol(KindIcon.context); Text(w.title).lineLimit(1) }
                        .foregroundStyle(.secondary)
                        .help("This conversation draws on the context “\(w.title)”")
                }
                if model.has("web") {
                    Text("+ Web").foregroundStyle(.secondary).help("Hoopoe may search the web in this conversation")
                }
                Button { withAnimation(.easeOut(duration: 0.2)) { model.rightOpen.toggle() } } label: {
                    Image(systemName: "sidebar.right").font(.system(size: 15))
                }
                .buttonStyle(HoverStyle(width: 32, height: 30))
                .foregroundStyle(.primary.opacity(0.8))
                .help(model.rightOpen ? "Hide the sidebar" : "Show the sidebar")
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 16)
        .frame(height: model.mainHeaderHeight)
        .background(Surface.middle)
        .dragsWindow()
    }
}

struct NoticesView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let left = model.noticePosition.hasSuffix("left"), top = model.noticePosition.hasPrefix("top")
        VStack(alignment: left ? .leading : .trailing, spacing: 8) {
            ForEach(model.notices) { n in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: n.level == .error ? "exclamationmark.octagon" : n.level == .warn ? "exclamationmark.triangle" : n.level == .ok ? "checkmark.circle" : "info.circle")
                        .foregroundStyle(n.level == .error ? .red : n.level == .warn ? .orange : n.level == .ok ? .green : .secondary)
                    Text(n.text).font(.callout).fixedSize(horizontal: false, vertical: true)
                    if let a = n.action {
                        Button(a.label) { a.run(); model.notices.removeAll { $0.id == n.id } }
                            .buttonStyle(.link).font(.callout.weight(.medium))
                    }
                }
                .padding(10)
                .frame(maxWidth: 360, alignment: .leading)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                .shadow(radius: 6, y: 2)
                .contentShape(RoundedRectangle(cornerRadius: 10))
                .onHover { model.hoveredNotice = $0 ? n.id : (model.hoveredNotice == n.id ? nil : model.hoveredNotice) }
                .onTapGesture { model.notices.removeAll { $0.id == n.id } }
                .help(n.action != nil ? "" : "Click to dismiss")
                .transition(.move(edge: top ? .top : .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy, value: model.notices)
    }
}

/// The Format menu (Markdown in the question box, Markdown.swift) and window switching: a group of their own, since
/// a Commands body holds ten at most.
struct FormatCommands: Commands {
    let model: AppModel
    var body: some Commands {
        CommandGroup(before: .windowList) {
            // Also handled in RootView's key watcher, so ⌃Tab works in every window, a page or a text box included.
            Button("Next Hoopoe Window") { model.cycleWindows(1) }.keyboardShortcut(model.hotkeys.shortcut("nextWindow"))
            Button("Previous Hoopoe Window") { model.cycleWindows(-1) }.keyboardShortcut(model.hotkeys.shortcut("previousWindow"))
            Divider()
        }
        // Markdown in the question box (Markdown.swift). Off elsewhere, so the keys reach other text (pages, Settings).
        CommandMenu("Format") {
            let off = !model.composerFocused || model.palette != nil
            Button("Bold") { model.format(.bold) }.keyboardShortcut(model.hotkeys.shortcut("bold")).disabled(off)
            Button("Italic") { model.format(.italic) }.keyboardShortcut(model.hotkeys.shortcut("italic")).disabled(off)
            Button("Code") { model.format(.code) }.keyboardShortcut(model.hotkeys.shortcut("code")).disabled(off)
            Button("Strikethrough") { model.format(.strike) }.keyboardShortcut(model.hotkeys.shortcut("strike")).disabled(off)
            Divider()
            Button("Link") { model.format(.link) }.keyboardShortcut(model.hotkeys.shortcut("link")).disabled(off)
        }
    }
}

extension NSScroller {
    @objc class var hoopoeOverlayStyle: NSScroller.Style { .overlay }
    /// Every scroll view in Hoopoe (they ask NSScroller which style to use) gets overlay scroll bars: hidden until you
    /// scroll, drawn over the content.
    static func useOverlayScrollers() {
        guard let a = class_getClassMethod(NSScroller.self, #selector(getter: NSScroller.preferredScrollerStyle)),
              let b = class_getClassMethod(NSScroller.self, #selector(getter: NSScroller.hoopoeOverlayStyle)) else { return }
        method_exchangeImplementations(a, b)
    }
}
