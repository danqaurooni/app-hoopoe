import AppKit
import CoreText
import SwiftUI

@main
struct HoopoeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @Local private var model = AppModel()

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
            Opener.show(updated: last != nil && last != version)
        }
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Run from `swift run` or a bare binary, the app still gets a Dock icon and a menu bar.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    // Like other Mac apps: closing the window (⌘W) keeps Hoopoe running; the Dock icon brings it back; ⌘Q quits.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { AppModel.live?.saveDrafts(); ServerManager.shared.stopIfOurs() }
    }
}

struct HoopoeCommands: Commands {
    let model: AppModel

    var body: some Commands {
        // Mac-standard: Settings ⌘,  New ⌘N  Find ⌘F  Back ⌘[  Forward ⌘]  Toggle Sidebar ⌃⌘S.
        // ⌘1–⌘9 open the conversations the list numbers while ⌘ is held (handled in RootView, not as menu items).
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { model.showSettings() }.keyboardShortcut(",")
        }
        CommandGroup(replacing: .newItem) {
            Button("New Conversation…") { model.askNewConversation() }.keyboardShortcut(model.hotkeys.shortcut("newConversation"))
            Button("New Voice…") { model.newVoice() }.keyboardShortcut(model.hotkeys.shortcut("newVoice"))
            Button("New Scope…") { model.newContext() }.keyboardShortcut(model.hotkeys.shortcut("newContext"))
            Divider()
            Button("Rebuild from Saved Records…") { model.rebuildRecords() }
        }
        CommandGroup(replacing: .undoRedo) {
            Button(model.undoTitle) { model.undoKey() }.keyboardShortcut("z")
            Button(model.redoTitle) { model.redoKey() }.keyboardShortcut("z", modifiers: [.command, .shift])
        }
        CommandGroup(after: .textEditing) {
            Button("Find in This Conversation…") { model.openFind() }.keyboardShortcut(model.hotkeys.shortcut("findHere"))
            Button("Find Next") { model.stepFind(1) }.keyboardShortcut(model.hotkeys.shortcut("findNext")).disabled(!model.findOpen)
            Button("Find Previous") { model.stepFind(-1) }.keyboardShortcut(model.hotkeys.shortcut("findPrevious")).disabled(!model.findOpen)
            Button("Search Conversations") { model.searchConversations() }.keyboardShortcut(model.hotkeys.shortcut("find"))
        }
        FormatCommands(model: model)
        SidebarCommands()
        CommandGroup(after: .sidebar) {
            Button("Command Palette…") { model.paletteKey() }.keyboardShortcut(model.hotkeys.shortcut("palette"))
            Divider()
            // Comments in the margin of the answers (as in Google Docs).
            Button(model.margin == .comments ? "Show Citations" : "Show Comments") {
                model.swapMargin()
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
        CommandMenu("Conversation") {
            Group {
            // Every key here can be changed in Settings → Hotkeys (Hotkeys.swift). The ⌃⌥-arrow moves between the parts
            // of the window aren't listed (0.37.4): they work from RootView's key watcher.
            Button("Attach a File…") { model.attachFiles() }.keyboardShortcut(model.hotkeys.shortcut("attach"))
            Button("Stop the Answer") { model.stopAnswer() }.keyboardShortcut(model.hotkeys.shortcut("stop")).disabled(!model.busy)
            Divider()
            Button("Copy the Answer") { model.copyAnswer() }.keyboardShortcut(model.hotkeys.shortcut("copyAnswer")).disabled(model.screen != .chat || model.messages.isEmpty)
            Button("Quote in the Question") { model.quoteHere() }.keyboardShortcut(model.hotkeys.shortcut("quote")).disabled(model.screen != .chat || model.messages.isEmpty)
            Button("Regenerate") { model.regenerateLast() }.keyboardShortcut(model.hotkeys.shortcut("regenerate")).disabled(model.screen != .chat || model.busy || model.messages.isEmpty)
            Divider()
            Button("New Skill…") { model.newSkill() }.keyboardShortcut(model.hotkeys.shortcut("newSkill"))
            Button("Import Skill…") { model.importSkills() }.keyboardShortcut(model.hotkeys.shortcut("importSkill"))
            Button("Start Dictation") { model.dictate() }.keyboardShortcut(model.hotkeys.shortcut("dictate"))   // none at first: ⌥⌘D hides the Dock
            Divider()
            Button(model.current?.pinned == true ? "Unpin" : "Pin") { if let id = model.currentID { model.togglePin(id) } }.keyboardShortcut(model.hotkeys.shortcut("pin")).disabled(model.currentID == nil)
            Button("Rename…") { if let id = model.currentID { model.rename(id) } }.keyboardShortcut(model.hotkeys.shortcut("rename")).disabled(model.currentID == nil)
            Button(model.current?.archived == true ? "Unarchive" : "Archive") { if let id = model.currentID { model.toggleArchive(id) } }.keyboardShortcut(model.hotkeys.shortcut("archive")).disabled(model.currentID == nil)
            Button("Move to Trash") { if let id = model.currentID { model.trash(id) } }
                .keyboardShortcut(model.hotkeys.shortcut("trash")).disabled(model.currentID == nil || model.screen != .chat)   // ⌘⌫ elsewhere never reaches the conversation behind
            }
            .disabled(model.newConversationSheet || model.signIn != nil)   // a sheet in front: nothing happens to the conversation behind it
        }
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") { Task { await model.checkUpdates(manual: true) } }.keyboardShortcut(model.hotkeys.shortcut("checkUpdates"))
        }
        CommandGroup(replacing: .help) {
            Button("How Hoopoe Works") { model.showHowItWorks() }   // the parts, and what happens when you ask and update (0.44.44)
            Button("Activity Log") { model.showActivityLog() }
            Divider()
            Button("Send Feedback…") { model.showFeedback(new: true) }.keyboardShortcut(model.hotkeys.shortcut("feedback"))
            Button("Feedback Reports") { model.showFeedback(new: false) }
            Divider()
            Button("Save Debug Report") { Task { await model.saveDebugReport() } }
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
        .onChange(of: model.palette != nil) { _, open in
            if open { Panels.shared.show("palette", model: model, onClose: { model.palette = nil }) { PaletteView() } }
            else { Panels.shared.close("palette") }
        }
        .onChange(of: model.citePreview?.id) { _, _ in
            if let c = model.citePreview { Panels.shared.show("cite", model: model, closeButton: true, onClose: { model.citePreview = nil }) { CitePreviewView(cite: c) } }
            else { Panels.shared.close("cite") }
        }
        .onChange(of: model.settingsTab != nil) { _, open in
            if open {
                Panels.shared.show("settings", model: model, windowButtons: true, onClose: { model.settingsTab = nil }) { SettingsWindow() }
            }
            else { Panels.shared.close("settings") }
        }
        .onChange(of: model.feedbackPage != nil) { _, open in
            if open { Panels.shared.show("feedback", model: model, windowButtons: true, onClose: { model.feedbackPage = nil }) { FeedbackWindow() } }
            else { Panels.shared.close("feedback") }
        }
        .tint(model.accent)
        .fontDesign(model.fontDesign)
        .font(.system(size: model.fontSize))
        .background(WindowReader { model.measureTitleBar($0); ListHighlight.off(in: $0.contentView); NoticeWindow.shared.attach(to: $0, model: model); model.mainWindow = $0 })
        .onAppear {
            model.applyToApp()   // color mode and Dock icon, now that the application exists
            SelectionMenu.shared.model = model
            // macOS lays the title bar out again when it likes (the window shown late, made key, resized), and puts the
            // traffic lights back in its own place: they are returned to the ribbon's middle each time.
            NotificationCenter.default.addObserver(forName: NSWindow.didUpdateNotification, object: nil, queue: .main) { n in
                MainActor.assumeIsolated { if let w = n.object as? NSWindow, w === model.mainWindow { model.measureTitleBar(w) } }
            }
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
            // A two-finger swipe over the sidebar: the next or previous space (0.40).
            _ = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { e in
                model.swipe(e) ? nil : e
            }
            _ = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { e in
                model.tintCaret()
                if model.optionsFocused { model.leaveOptions() }   // a click elsewhere
                model.clicked(e)
                return e
            }
            _ = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
                if model.hotkeys.recording != nil { return e }   // Settings → Hotkeys is listening for a new key
                // A dialog of Hoopoe's (Rename) shuts the menus off, and ⌘Z with them.
                if NSApp.modalWindow != nil, e.modifierFlags.contains(.command), e.charactersIgnoringModifiers?.lowercased() == "z" {
                    if e.modifierFlags.contains(.shift) { model.redoKey() } else { model.undoKey() }
                    return nil
                }
                model.tintCaret()
                let mods = e.modifierFlags.intersection([.command, .option, .control, .shift])
                // While a sheet is up (New Conversation, the sign-in), the keys are its own: nothing here moves the window behind.
                let onSheet = NSApp.keyWindow?.sheetParent != nil || NSApp.keyWindow?.attachedSheet != nil
                let sheetOpen = onSheet || model.palette != nil || model.citePreview != nil || model.feedbackPage != nil
                // ⌥⌘↵: a note's button, from any window.
                if model.hotkeys.matches("pressNote", e), model.notices.contains(where: { $0.action != nil }) { model.pressNote(); return nil }
                if !sheetOpen, !(NSApp.keyWindow is NSPanel) {
                    // On a citation ⌘⌫ is its source's, not the conversation's; in Configure, the cards' keys.
                    if model.citeStop != nil, mods == .command, e.keyCode == 51 { model.leaveOut(); return nil }
                    if model.settingsTab == nil, model.cardKey(e) { return nil }
                }
                // The options under the question box, when they have the keyboard: arrows, Tab, Return, Space.
                if model.optionsFocused, !sheetOpen, !(NSApp.keyWindow is NSPanel), model.optionKey(e) { return nil }
                // Esc in the main window: a step back toward the conversation; the separate windows close.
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
                    // The search over the conversations: Esc clears it, then goes back to the question box.
                    if !model.sideQuery.isEmpty, model.sideSearchFocused || model.sidebarFocused { model.sideQuery = ""; return nil }
                    if model.sideSearchFocused { model.focusAsk += 1; return nil }
                    if SelectionMenu.shared.isOpen, fr is TranscriptTextView { return e }   // the pop-up over a selection closes first
                    if !model.keyFind.isEmpty, fr is TranscriptTextView { return e }      // then the words being found
                    if let tv = fr as? TranscriptTextView, tv.messageID != nil {
                        if tv.stop != nil { return e }                  // from a citation, back to the word
                        if tv.selectedRange().length == 0, model.commentDraft == nil, model.focusedComment == nil, !model.ribbonOpen, !model.findOpen {
                            model.focusAsk += 1; return nil             // from a word, to the question
                        }
                    }
                    // A page's field first (its list, a mistake), then its open card.
                    if FieldEsc.take() { return nil }
                    if case .configure = model.screen, model.config.close() { return nil }
                    // View all's filter: Esc clears what's typed first.
                    if model.screen == .allConversations, let tv = fr as? NSTextView, tv.isFieldEditor, !tv.string.isEmpty { return e }
                    // The @ or / list over the question box closes itself; then the find bar closes, before anything else.
                    if model.composerMenu { return e }
                    if model.findOpen, model.screen == .chat { model.closeFind(); return nil }
                    if model.ribbonOpen { model.setRibbon(false); return nil }
                    // A comment being written is dropped; the comment in front steps back.
                    if model.commentDraft != nil { model.cancelDraft(); return nil }
                    if model.focusedComment != nil, !model.composerFocused { model.focusedComment = nil; return nil }
                    // Typing: Esc never leaves the conversation. In the question box with a question half written it
                    // does nothing.
                    if let tv = fr as? NSTextView, tv.isEditable {
                        if model.composerFocused, !model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return nil }
                    }
                    if model.escape() { return nil }
                    return e
                }
                // ⌃⌥ + arrow: to the part of the window in that direction (the sidebars, the question box, the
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
                // The keys of the Go and Format menus, which are gone (0.37.4): still Settings → Hotkeys', still working.
                if !sheetOpen, !(NSApp.keyWindow is NSPanel), model.menulessKey(e) { return nil }
                // ⌃Tab, ⌃⇧Tab (Settings → Hotkeys): the next or previous Hoopoe window.
                if !onSheet, model.palette == nil, model.hotkeys.matches("nextWindow", e) { model.cycleWindows(1); return nil }
                if !onSheet, model.palette == nil, model.hotkeys.matches("previousWindow", e) { model.cycleWindows(-1); return nil }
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
                            .id(pageKey)
                            .transition(.opacity)
                    }
                    .animation(Motion.easeInOut(0.15), value: pageKey)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                    .frame(minWidth: Self.middleMin, maxWidth: .infinity, maxHeight: .infinity)
                    .background(Surface.middle)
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

    /// Which page is shown, for the crossfade: the Corpus's parts are one page (its card stays put).
    private var pageKey: String {
        if case .corpus = model.screen { return "corpus" }
        return String(describing: model.screen)
    }

    @ViewBuilder private var content: some View {
        switch model.screen {
        case .chat:
            ChatView()
        case .allConversations:
            AllConversationsPage()
        case .project(let id):
            ProjectPage(id: id)
        case .configure(let tab):
            ConfigureDetail(tab: tab)
        case .corpus(let part):
            CorpusPage(part: part)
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
                .disabled(!model.canGoBack).keyHint(model.hotkeys.key("back")?.display, .bottom, x: 0, y: 6).help(model.hotkeys.hint("Back", "back"))
            Button { model.goForward() } label: { Image(systemName: "chevron.right") }
                .buttonStyle(HoverStyle(width: 28, height: 28))
                .disabled(!model.canGoForward).keyHint(model.hotkeys.key("forward")?.display, .bottom, x: 0, y: 6).help(model.hotkeys.hint("Forward", "forward"))
        }
        .font(.system(size: 15))
        .foregroundStyle(.secondary)
    }
}

/// One opaque header across the middle, level with the traffic lights: the title.
struct PaneHeader: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 12) {
            if model.columns == .detailOnly {
                Color.clear.frame(width: max(0, model.trafficRight - 2))
                WindowControls()
            }
            let chat = model.screen == .chat
            if chat && !model.idle { RibbonTitle() }     // a conversation's: pulls down to its summary (Scope.swift)
            else {
                Text(model.screenTitle).lineLimit(2).fixedSize(horizontal: false, vertical: true)   // wraps; the ribbon holds two lines
                    .font(.system(size: 15, weight: .semibold))
            }
            Spacer(minLength: 8)
        }
        .font(.system(size: 13))
        .padding(.horizontal, 16)
        .frame(height: model.ribbon)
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
                        Button(a.label) { a.run(); model.notices.removeAll { $0.id == n.id } }   // its key: over the note, while ⌘ is held
                            .buttonStyle(.link).font(.callout.weight(.medium))
                    }
                }
                .padding(10)
                .frame(maxWidth: 360, alignment: .leading)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                .shadow(radius: 6, y: 2)
                .keyHint(n.id == model.notices.last { $0.action != nil }?.id ? model.hotkeys.key("pressNote")?.display : nil)
                .contentShape(RoundedRectangle(cornerRadius: 10))
                .onHover { model.hoveredNotice = $0 ? n.id : (model.hoveredNotice == n.id ? nil : model.hoveredNotice) }
                .onTapGesture { model.notices.removeAll { $0.id == n.id } }
                .help(n.action != nil ? "" : "Click to dismiss")
                .transition(.move(edge: top ? .top : .bottom).combined(with: .opacity))
            }
        }
        .animation(Motion.snappy(), value: model.notices)
    }
}

/// Window switching, a group of its own (a Commands body holds ten at most). The Format and Go menus went in 0.37.4;
/// their keys still work, from RootView's key watcher (menuless).
struct FormatCommands: Commands {
    let model: AppModel
    var body: some Commands {
        CommandGroup(before: .windowList) {
            // Also handled in RootView's key watcher, so ⌃Tab works in every window, a page or a text box included.
            Button("Next Hoopoe Window") { model.cycleWindows(1) }.keyboardShortcut(model.hotkeys.shortcut("nextWindow"))
            Button("Previous Hoopoe Window") { model.cycleWindows(-1) }.keyboardShortcut(model.hotkeys.shortcut("previousWindow"))
            Divider()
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
