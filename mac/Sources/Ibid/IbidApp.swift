import AppKit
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
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Run from `swift run` or a bare binary, the app still gets a Dock icon and a menu bar.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
    // Like other Mac apps: closing the window (⌘W) keeps Ibid. running; the Dock icon brings it back; ⌘Q quits.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { ServerManager.shared.stopIfOurs() }
    }
}

struct IbidCommands: Commands {
    let model: AppModel

    var body: some Commands {
        // Mac-standard: Settings ⌘,  New ⌘N  Open ⌘O  Find ⌘F  Back ⌘[  Toggle Sidebar ⌃⌘S  Toggle Inspector ⌃⌘I.
        // ⌘1–⌘9 open the conversations the list numbers while ⌘ is held (handled in RootView, not as menu items).
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { model.selectLeft(.settings) }.keyboardShortcut(",")
        }
        CommandGroup(replacing: .newItem) {
            Button("New Conversation") { model.newConversation() }.keyboardShortcut("n")
            Button("New Voice…") { model.selectLeft(.voices); model.newInLeftTab() }.keyboardShortcut("n", modifiers: [.command, .shift])
            Button("New Context…") { model.selectLeft(.contexts); model.newInLeftTab() }.keyboardShortcut("n", modifiers: [.command, .option])
            Divider()
            Button("Open Conversation…") { model.palette = .conversations }.keyboardShortcut("o")
        }
        CommandGroup(after: .textEditing) {
            Button("Find in Conversations…") { model.palette = .conversations }.keyboardShortcut("f")
        }
        SidebarCommands()
        InspectorCommands()
        CommandMenu("Go") {
            Button("Command Palette…") { model.palette = .commands }.keyboardShortcut("p")
            Button("Back") { model.cycleRecent() }.keyboardShortcut("[")
            Divider()
            Button("Conversations") { model.selectLeft(.conversations); model.focusSidebar += 1 }.keyboardShortcut("1", modifiers: .control)
            Button("Voices") { model.selectLeft(.voices); model.focusSidebar += 1 }.keyboardShortcut("2", modifiers: .control)
            Button("Contexts") { model.selectLeft(.contexts); model.focusSidebar += 1 }.keyboardShortcut("3", modifiers: .control)
            Button("Archived Conversations") { model.selectLeft(.conversations); model.archiveMode = true }
            Button("Trash") { model.selectLeft(.conversations); model.trashMode = true }
        }
        CommandMenu("Conversation") {
            Button("Add Sources…") { model.palette = .sources(nil) }.keyboardShortcut("r")
            Button("Add a Collection…") { model.palette = .collections }
            Button("Reference a Conversation…") { model.palette = .environment("others") }
            Button("Add an Instruction…") { model.palette = .environment("instructions") }
            Button("Attach a File…") { model.attachFiles() }.keyboardShortcut("a", modifiers: [.command, .shift])
            Divider()
            Button("New Persistent Instruction…") { model.instructionDraft = InstructionDraft(name: "", body: newInstructionTemplate) }
            Button("Import Skill…") { model.importSkills() }
            Button("Dictate") { model.dictate() }.keyboardShortcut("d", modifiers: [.command, .option])
            Divider()
            Button("Pin or Unpin") { if let id = model.currentID { model.togglePin(id) } }.disabled(model.currentID == nil)
            Button("Rename…") { if let id = model.currentID { model.rename(id) } }.disabled(model.currentID == nil)
            Button("Archive or Unarchive") { if let id = model.currentID { model.toggleArchive(id) } }.disabled(model.currentID == nil)
            Button("Move to Trash") { if let id = model.currentID { model.trash(id) } }
                .keyboardShortcut(.delete, modifiers: .command).disabled(model.currentID == nil)
        }
        CommandGroup(replacing: .help) {
            Button("Send Feedback…") { model.selectLeft(.feedback); model.newInLeftTab() }
            Button("Your Feedback Reports") { model.selectLeft(.feedback) }
        }
    }
}

let newInstructionTemplate = "---\nname: \ndescription: When these instructions apply\n---\n\n# Instructions\n\n- "

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        // The status bar sits under all three columns, across the window's full width; the columns end above it.
        VStack(spacing: 0) {
            NavigationSplitView(columnVisibility: $model.columns) {
                Sidebar()
                    .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 400)
                    .toolbar(removing: .sidebarToggle)
            } detail: {
                MainView()
                    .inspector(isPresented: $model.showInspector) {
                        Inspector()
                            .inspectorColumnWidth(min: 260, ideal: 320, max: 480)
                    }
            }
            Divider()
            StatusBar()
        }
        .overlay(alignment: .topTrailing) { NoticesView().padding(12) }
        .sheet(item: $model.palette) { kind in PaletteView(kind: kind).environment(model) }
        .sheet(item: $model.instructionDraft) { d in InstructionEditor(draft: d).environment(model) }
        .sheet(item: $model.citePreview) { c in CitePreviewView(cite: c).environment(model) }
        .tint(model.accent)
        .fontDesign(model.fontDesign)
        .font(.system(size: model.fontSize))
        .background(WindowReader { model.measureTitleBar($0) })
        .onAppear {
            _ = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { e in
                model.cmdChanged(e.modifierFlags.contains(.command))
                return e
            }
            // ↑↓ anywhere that isn't a text field or a list: move through the left pane's list.
            _ = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
                // ⌘1–⌘9: the conversations numbered in the list.
                if e.modifierFlags.intersection([.command, .option, .control, .shift]) == .command, model.palette == nil,
                   let ch = e.charactersIgnoringModifiers, let n = Int(ch), (1...9).contains(n) {
                    model.openNumbered(n); return nil
                }
                guard e.keyCode == 125 || e.keyCode == 126,
                      e.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
                      model.palette == nil, model.instructionDraft == nil, model.citePreview == nil else { return e }
                let fr = NSApp.keyWindow?.firstResponder
                if fr is NSTextView || fr is NSTableView || fr is NSOutlineView { return e }   // typing, or a list that moves itself
                if let v = fr as? NSView, String(describing: type(of: v)).hasPrefix("WK"), model.webTyping { return e }
                model.moveInLeftList(e.keyCode == 125 ? 1 : -1)
                return nil
            }
        }
        .onChange(of: model.showInspector) { _, v in UserDefaults.standard.set(v, forKey: "showInspector") }
        .onChange(of: model.view) { _, _ in model.saveView() }
    }
}

struct MainView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(title: model.screen == .chat ? (model.current?.title ?? "") : model.leftTab.title)
            content
        }
        .ignoresSafeArea(.container, edges: .top)
        .background(Surface.middle.ignoresSafeArea())
    }

    @ViewBuilder private var content: some View {
        switch model.screen {
        case .chat:
            ChatView()
        case .web(let embed):
            if let url = model.webURL(embed) {
                WebPane(url: url, onChange: { model.webChanged() }, onClose: { model.selectLeft(.conversations) },
                        onTyping: { model.webTyping = $0 })
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

/// The left-pane toggle, always just past the traffic lights (in the left pane, or here when it is hidden).
struct SidebarToggle: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Button { model.toggleSidebar() } label: { Image(systemName: "sidebar.left") }
            .buttonStyle(.borderless)
            .help(model.columns == .detailOnly ? "Show the left pane (⌃⌘S)" : "Hide the left pane (⌃⌘S)")
    }
}

/// The top of the middle pane, level with the traffic lights: the title, search, and the globe that brings back Scope.
struct PaneHeader: View {
    @Environment(AppModel.self) private var model
    let title: String

    var body: some View {
        HStack(spacing: 12) {
            if model.columns == .detailOnly {
                Color.clear.frame(width: max(0, model.trafficRight - 4))
                SidebarToggle()
            }
            Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 8)
            Button { model.palette = .conversations } label: { Image(systemName: "magnifyingglass") }
                .buttonStyle(.borderless).help("Find in conversations (⌘F)")
            if !model.showInspector {
                Button { model.showInspector = true } label: { Image(systemName: "globe") }
                    .buttonStyle(.borderless).help("Show Scope (⌃⌘I)")
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 14)
        .frame(height: model.headerHeight)
        .dragsWindow()
    }
}

struct NoticesView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            ForEach(model.notices) { n in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: n.level == .error ? "exclamationmark.octagon" : n.level == .warn ? "exclamationmark.triangle" : n.level == .ok ? "checkmark.circle" : "info.circle")
                        .foregroundStyle(n.level == .error ? .red : n.level == .warn ? .orange : n.level == .ok ? .green : .secondary)
                    Text(n.text).font(.callout).fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: 360, alignment: .leading)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                .shadow(radius: 6, y: 2)
                .onTapGesture { model.notices.removeAll { $0.id == n.id } }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.snappy, value: model.notices)
    }
}
