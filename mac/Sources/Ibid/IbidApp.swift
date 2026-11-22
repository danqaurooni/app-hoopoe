import AppKit
import CoreText
import SwiftUI

@main
struct IbidApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @Local private var model = AppModel()

    var body: some Scene {
        WindowGroup("Ibid.") {
            RootView()
                .environment(model)
                .frame(minWidth: 920, minHeight: 560)
                .task { await model.start() }
        }
        .windowStyle(.hiddenTitleBar)
        .windowBackgroundDragBehavior(.enabled)   // drag the window by any empty background
        .commands { IbidCommands(model: model) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        // EB Garamond, bundled for the app icon's serif wordmark.
        if let url = Bundle.main.url(forResource: "EBGaramond_500Medium", withExtension: "ttf") {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
        // The chosen Dock icon and color mode at once (from the copy kept at the last quit), not after the window.
        MainActor.assumeIsolated { AppModel.live?.applyToApp() }
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Run from `swift run` or a bare binary, the app still gets a Dock icon and a menu bar.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
    // Like other Mac apps: closing the window (⌘W) keeps Ibid. running; the Dock icon brings it back; ⌘Q quits.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    /// Unsaved index settings ask first.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            guard let model = AppModel.live else { return .terminateNow }
            // Unsaved index settings: Save, Don't Save or Cancel first. Once saved (or not), quitting starts over.
            if model.unsavedSettings > 0 {
                model.leaveSettings(then: { DispatchQueue.main.async { NSApp.terminate(nil) } })
                return .terminateCancel
            }
            // Settings → Updates → Install it by itself, with the new version downloaded: installed as Ibid. quits.
            if model.installOnQuit {
                Task { await model.installUpdate(reopen: false); NSApp.reply(toApplicationShouldTerminate: true) }
                return .terminateLater
            }
            return .terminateNow
        }
    }
    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { AppModel.live?.savePads(); ServerManager.shared.stopIfOurs() }
    }
}

struct IbidCommands: Commands {
    let model: AppModel

    var body: some Commands {
        // Mac-standard: Settings ⌘,  New ⌘N  Open ⌘O  Find ⌘F  Back ⌘[  Forward ⌘]  Toggle Sidebar ⌃⌘S.
        // ⌘1–⌘9 open the conversations the list numbers while ⌘ is held (handled in RootView, not as menu items).
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { model.showSettings() }.keyboardShortcut(",")
        }
        CommandGroup(replacing: .newItem) {
            Button("New Conversation") { model.newConversation() }.keyboardShortcut("n")
            Button("New Voice…") { model.newVoice() }.keyboardShortcut("n", modifiers: [.command, .shift])
            Button("New Context…") { model.newContext() }.keyboardShortcut("n", modifiers: [.command, .option])
            Divider()
            Button("Open Conversation…") { model.palette = .conversations }.keyboardShortcut("o")
        }
        CommandGroup(after: .textEditing) {
            Button("Find in Conversations…") { model.palette = .conversations }.keyboardShortcut("f")
        }
        SidebarCommands()
        CommandGroup(after: .sidebar) {
            Button(model.showInspector ? "Hide Right Sidebar" : "Show Right Sidebar") { model.showInspector.toggle() }
                .keyboardShortcut("i", modifiers: [.command, .option])   // the Mac's inspector shortcut
        }
        CommandMenu("Go") {
            Button("Back") { model.goBack() }.keyboardShortcut("[").disabled(!model.canGoBack)
            Button("Forward") { model.goForward() }.keyboardShortcut("]").disabled(!model.canGoForward)
            Divider()
            Button("Conversations") { model.focusSection("conversations") }.keyboardShortcut("1", modifiers: [.command, .option])
            Button("All Conversations") { model.go(.allConversations) }
            Button("Projects") { model.focusSection("projects") }.keyboardShortcut("2", modifiers: [.command, .option])
            Divider()
            Button("Voices") { model.focusSection("voices") }.keyboardShortcut("3", modifiers: [.command, .option])
            Button("Contexts") { model.focusSection("contexts") }.keyboardShortcut("4", modifiers: [.command, .option])
            Button("Skills") { model.focusSection("skills") }.keyboardShortcut("5", modifiers: [.command, .option])
            Button("Archived Conversations") { model.screen = .chat; model.trashMode = false; model.archiveMode = true }
            Button("Trash") { model.archiveMode = false; model.trashMode = true }
            Divider()
            Button("Command Palette…") { model.palette = .commands }.keyboardShortcut("p", modifiers: [.command, .shift])
        }
        CommandMenu("Conversation") {
            // Change these in System Settings → Keyboard → Keyboard Shortcuts → App Shortcuts, by their names.
            // ⌃⌘ + arrows move between the parts of the window (handled in RootView, so they work everywhere).
            Button("Go Up: the Conversation, or an Earlier Message") { _ = model.moveFocus("up", window: NSApp.keyWindow) }
                .keyboardShortcut(.upArrow, modifiers: [.control, .command])
            Button("Go Down: the Question Box's Options, or a Later Message") { _ = model.moveFocus("down", window: NSApp.keyWindow) }
                .keyboardShortcut(.downArrow, modifiers: [.control, .command])
            Button("Go Left: the Sidebar, or the Question Box") { _ = model.moveFocus("left", window: NSApp.keyWindow) }
                .keyboardShortcut(.leftArrow, modifiers: [.control, .command])
            Button("Go Right: the Right Sidebar, or the Question Box") { _ = model.moveFocus("right", window: NSApp.keyWindow) }
                .keyboardShortcut(.rightArrow, modifiers: [.control, .command])
            Divider()
            Button("Add Sources…") { model.addSourcesCommand() }.keyboardShortcut("r")
            Button("Add Context…") { model.palette = .collections }
            Button("Reference a Conversation…") { model.palette = .reference }
            Button("Add a Skill…") { model.palette = .skills }
            Button("Attach a File…") { model.attachFiles() }.keyboardShortcut("a", modifiers: [.command, .shift])
            Divider()
            Button("New Skill…") { model.newSkill() }
            Button("Import Skill…") { model.importSkills() }
            Button("Dictate") { model.dictate() }   // no shortcut of its own: ⌥⌘D hides the Dock; the Mac's dictation key works in the box
            Divider()
            Button(model.current?.pinned == true ? "Unpin" : "Pin") { if let id = model.currentID { model.togglePin(id) } }.disabled(model.currentID == nil)
            Button("Rename…") { if let id = model.currentID { model.rename(id) } }.disabled(model.currentID == nil)
            Button(model.current?.archived == true ? "Unarchive" : "Archive") { if let id = model.currentID { model.toggleArchive(id) } }.disabled(model.currentID == nil)
            Button("Move to Trash") { if let id = model.currentID { model.trash(id) } }
                .keyboardShortcut(.delete, modifiers: .command).disabled(model.currentID == nil)
        }
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") { Task { await model.checkUpdates(manual: true) } }
        }
        CommandGroup(replacing: .help) {
            Button("Send Feedback…") { model.showFeedback(new: true) }
            Button("Your Feedback Reports") { model.showFeedback(new: false) }
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        // Left: the sidebar, full height. Right of it: one header across the middle and the right sidebar, then the two side by side.
        // The status bar runs under everything, the window's full width.
        VStack(spacing: 0) {
            NavigationSplitView(columnVisibility: $model.columns) {
                Sidebar()
                    .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 400)
                    .toolbar(removing: .sidebarToggle)
            } detail: {
                MainView()
            }
            Divider()
            StatusBar()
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
            if let c = model.citePreview { Panels.shared.show("cite", model: model, onClose: { model.citePreview = nil }) { CitePreviewView(cite: c) } }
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
            _ = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { e in
                model.tintCaret()
                if model.optionsFocused && !model.optionsHover { model.leaveOptions() }   // a click elsewhere
                return e
            }
            _ = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
                model.tintCaret()
                let mods = e.modifierFlags.intersection([.command, .option, .control, .shift])
                let sheetOpen = model.palette != nil || model.citePreview != nil || model.feedbackPage != nil
                // The options under the question box, when they have the keyboard: arrows, Tab, Return, Space.
                if model.optionsFocused, !sheetOpen, !(NSApp.keyWindow is NSPanel), model.optionKey(e) { return nil }
                // Esc in the main window: a step back toward the conversation. Pages from the server handle it
                // themselves (they close their own sheets first, then send "close"); the separate windows close.
                if e.keyCode == 53, mods.isEmpty, !sheetOpen, let w = NSApp.keyWindow, !(w is NSPanel) {
                    let fr = w.firstResponder
                    if let v = fr as? NSView, String(describing: type(of: v)).hasPrefix("WK") { return e }
                    if SelectionMenu.shared.isOpen, fr is TranscriptTextView { return e }   // the pop-up over a selection closes first
                    // View all's filter: Esc clears what's typed first.
                    if model.screen == .allConversations, let tv = fr as? NSTextView, tv.isFieldEditor, !tv.string.isEmpty { return e }
                    // Typing: Esc never leaves the conversation. In the question box with a question half written it
                    // does nothing; in the scratch pad it goes back to the question box.
                    if let tv = fr as? NSTextView, tv.isEditable {
                        if model.inspectorFocused { model.focusAsk += 1; return nil }
                        if model.composerFocused, !model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return nil }
                    }
                    if model.escape() { return nil }
                    return e
                }
                // ⌃⌘ + arrow: to the part of the window in that direction (the sidebars, the question box, the
                // conversation, the options under the box). ⌃ alone is macOS's (Mission Control, desktops).
                if mods == [.control, .command], [123, 124, 125, 126].contains(e.keyCode), !sheetOpen, !(NSApp.keyWindow is NSPanel) {
                    let dir = [123: "left", 124: "right", 125: "down", 126: "up"][Int(e.keyCode)] ?? ""
                    if model.moveFocus(dir, window: NSApp.keyWindow) { return nil }
                }
                // ⌥⌘↑ / ⌥⌘↓ in the sidebar: move the pinned conversation one place up or down.
                if mods == [.option, .command], e.keyCode == 125 || e.keyCode == 126, model.sidebarFocused, !sheetOpen,
                   let id = model.sidebarSelection, model.pinnedItems.contains(id) {
                    model.movePinned(id, by: e.keyCode == 125 ? 1 : -1)
                    return nil
                }
                // ⌃Tab, ⌃⇧Tab: the next or previous row of the sidebar.
                if e.keyCode == 48, mods == .control || mods == [.control, .shift], !sheetOpen, model.settingsTab == nil {
                    model.cycleSidebar(mods.contains(.shift) ? -1 : 1); return nil
                }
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
        .onChange(of: model.showInspector) { _, v in UserDefaults.standard.set(v, forKey: "showInspector") }
        .onChange(of: model.view) { _, _ in model.saveView() }
    }
}

/// The middle and the right sidebar under one opaque header.
struct MainView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("scopeWidth") private var sideWidth = 300.0   // (the key is from when this pane was called Scope)
    @Local private var dragStart: Double? = nil
    @Local private var total: CGFloat = 0          // the middle and the right sidebar together
    static let middleMin: CGFloat = 440            // the conversation never gets narrower than this
    static let sideMin: CGFloat = 240, sideMax: CGFloat = 480

    /// The right sidebar's width: as set, but never so wide that the middle drops under its minimum.
    private var sideShown: CGFloat {
        guard total > 0 else { return sideWidth }
        return max(Self.sideMin, min(sideWidth, total - Self.middleMin - 1))
    }

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader()
            Divider()
            HStack(spacing: 0) {
                content
                    .frame(minWidth: Self.middleMin, maxWidth: .infinity, maxHeight: .infinity)
                    .background(Surface.middle)
                if model.showInspector {
                    Divider()
                        .overlay {
                            // Drag the divider to resize the right sidebar.
                            Color.clear.frame(width: 8).contentShape(Rectangle())
                                .pointerStyle(.columnResize)
                                .gesture(DragGesture()
                                    .onChanged { g in
                                        let start = dragStart ?? sideShown
                                        dragStart = start
                                        let room = total > 0 ? total - Self.middleMin - 1 : Self.sideMax
                                        sideWidth = min(Self.sideMax, room, max(Self.sideMin, start - g.translation.width))
                                    }
                                    .onEnded { _ in dragStart = nil })
                        }
                    Inspector()
                        .frame(width: sideShown)
                        .transition(.move(edge: .trailing))
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { total = $0 }
        }
        .ignoresSafeArea(.container, edges: .top)
        .animation(.snappy(duration: 0.2), value: model.showInspector)
        // Opening the right sidebar in a window too narrow for it and the conversation: the window widens, as a
        // Mac app's inspector does, rather than squeezing the conversation.
        .onChange(of: model.showInspector) { _, shown in
            guard shown, total > 0 else { return }
            let need = Self.middleMin + 1 + max(Self.sideMin, min(sideWidth, Self.sideMax)) - total
            if need > 0 { model.widenWindow(by: need) }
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
        HStack(spacing: 10) {
            Button { model.toggleSidebar() } label: { Image(systemName: "sidebar.left") }
                .help(model.columns == .detailOnly ? "Show the sidebar (⌃⌘S)" : "Hide the sidebar (⌃⌘S)")
            Button { model.goBack() } label: { Image(systemName: "chevron.left") }
                .disabled(!model.canGoBack).help("Back (⌘[)")
            Button { model.goForward() } label: { Image(systemName: "chevron.right") }
                .disabled(!model.canGoForward).help("Forward (⌘])")
        }
        .buttonStyle(.borderless)
        .font(.system(size: 13))
    }
}

/// One opaque header across the middle and the right sidebar, level with the traffic lights: the title, and the
/// right sidebar's toggle.
struct PaneHeader: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 12) {
            if model.columns == .detailOnly {
                Color.clear.frame(width: max(0, model.trafficRight - 2))
                WindowControls()
            }
            Text(model.screenTitle).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 8)
            Button { model.showInspector.toggle() } label: {
                ToggleTile(on: model.showInspector) { Image(systemName: "sidebar.right") }
            }
            .buttonStyle(.plain)
            .help(model.showInspector ? "Hide the right sidebar (⌥⌘I)" : "Show the right sidebar (⌥⌘I)")
        }
        .font(.system(size: 13))
        .padding(.horizontal, 14)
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
