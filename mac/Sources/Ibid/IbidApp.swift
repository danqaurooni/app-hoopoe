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
        // The standard Mac commands: Settings ⌘,  New ⌘N  Find ⌘F  Back ⌘[  Toggle Sidebar ⌃⌘S  Toggle Inspector ⌃⌘I
        // (Edit's ⌘Z ⌘X ⌘C ⌘V ⌘A, Window's ⌘M ⌘W, and ⌘H ⌘Q come with every SwiftUI app).
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { model.selectLeft(.settings) }.keyboardShortcut(",")
        }
        CommandGroup(replacing: .newItem) {
            Button("New Conversation") { model.newConversation() }.keyboardShortcut("n")
        }
        CommandGroup(after: .textEditing) {
            Button("Find in Conversations…") { model.palette = .conversations }.keyboardShortcut("f")
        }
        SidebarCommands()
        InspectorCommands()
        CommandMenu("Go") {
            Button("Search Conversations…") { model.palette = .conversations }.keyboardShortcut("o")
            Button("Command Palette…") { model.palette = .commands }.keyboardShortcut("p")
            Button("Sources…") { model.palette = .sources(nil) }.keyboardShortcut("r")
            Button("Add to the Environment…") { model.palette = .environment(nil) }.keyboardShortcut("e")
            Button("Collections…") { model.palette = .collections }
            Divider()
            Button("Citations…") { model.palette = .sources(nil) }
                .keyboardShortcut("c", modifiers: [.command, .option])
            Divider()
            ForEach(1..<10, id: \.self) { n in
                Button("Conversation \(n)") { model.openNumbered(n) }
                    .keyboardShortcut(KeyEquivalent(Character(String(n))), modifiers: .command)
            }
            Button("Back to the Previous Conversation") { model.cycleRecent() }.keyboardShortcut("[")
            Button("Previous Conversation") { model.cycleRecent() }.keyboardShortcut(.tab, modifiers: .control)
            Divider()
            Button("Conversations") { model.selectLeft(.conversations); model.focusSidebar += 1 }.keyboardShortcut("1", modifiers: .control)
            Button("Voices") { model.selectLeft(.voices); model.focusSidebar += 1 }.keyboardShortcut("2", modifiers: .control)
            Button("Contexts") { model.selectLeft(.contexts); model.focusSidebar += 1 }.keyboardShortcut("3", modifiers: .control)
            Button("Go to the List") { model.focusSidebar += 1 }.keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            Button("Go to the Question Box") { model.focusAsk += 1 }.keyboardShortcut("l")
            Button("Trash") { model.selectLeft(.conversations); model.trashMode = true }
        }
        CommandMenu("Conversation") {
            Button("Attach a File…") { model.attachFiles() }.keyboardShortcut("a", modifiers: [.command, .shift])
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
        .onAppear {
            _ = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { e in
                model.cmdChanged(e.modifierFlags.contains(.command))
                return e
            }
            // ↑↓ anywhere that isn't a text field or a list: move through the left pane's list.
            _ = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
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
            PaneHeader(title: model.screen == .chat ? (model.current?.title ?? "New conversation") : model.leftTab.title)
            content
        }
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
                    .navigationTitle(model.leftTab.title)
            } else {
                ProgressView()
            }
        }
    }
}

/// The top of the middle pane: the title, and the buttons that open the panes and search.
struct PaneHeader: View {
    @Environment(AppModel.self) private var model
    let title: String

    var body: some View {
        HStack(spacing: 10) {
            if model.columns == .detailOnly {
                Color.clear.frame(width: 64)   // room for the window's traffic lights
                Button { model.toggleSidebar() } label: { Image(systemName: "sidebar.left") }
                    .buttonStyle(.borderless).help("Show the left pane (⌃⌘S)")
            }
            Text(title).font(.headline).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 8)
            Button { model.palette = .conversations } label: { Image(systemName: "magnifyingglass") }
                .buttonStyle(.borderless).help("Search conversations (⌘O)")
            Button { model.showInspector.toggle() } label: { Image(systemName: "sidebar.right") }
                .buttonStyle(.borderless).help(model.showInspector ? "Hide the right pane (⌃⌘I)" : "Show the right pane (⌃⌘I)")
        }
        .font(.system(size: 13))
        .padding(.horizontal, 16)
        .frame(height: 38)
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
