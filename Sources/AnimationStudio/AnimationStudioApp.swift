import AppKit
import HCGAnimationCore
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppModel?
    private var pendingOpen: [URL] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Running from `swift run` or Xcode without a bundle still gets a regular Dock app.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        NSApp.appearance = NSAppearance(named: .darkAqua)
        if let model, let url = pendingOpen.first { model.openProject(at: url) }
        pendingOpen.removeAll()
        // Command-line convenience for automation: AnimationStudio --open <project.animstudio>
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--open"), i + 1 < args.count {
            model?.openProject(at: URL(fileURLWithPath: args[i + 1]))
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first(where: { $0.pathExtension == ProjectStore.bundleExtension }) else { return }
        if let model { model.openProject(at: url) } else { pendingOpen.append(url) }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        (model?.canTerminate() ?? true) ? .terminateNow : .terminateCancel
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct AnimationStudioApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        Window(AnimationStudioVersion.displayName, id: "studio") {
            RootView()
                .environmentObject(model)
                .onAppear { delegate.model = model }
                .frame(minWidth: 1100, minHeight: 680)
                .preferredColorScheme(.dark)
        }
        .windowToolbarStyle(.unified(showsTitle: true))
        .commands { StudioCommands(model: model) }
    }
}

/// Keeps unmodified shortcuts (Space) from stealing keystrokes while a text field is being edited.
enum TextInputGuard {
    /// Returns true if a text field has focus; in that case the keystroke is forwarded to it.
    static func forwardSpaceIfEditing() -> Bool {
        guard let textView = NSApp.keyWindow?.firstResponder as? NSTextView else { return false }
        textView.insertText(" ", replacementRange: textView.selectedRange())
        return true
    }

    static var isEditingText: Bool { NSApp.keyWindow?.firstResponder is NSTextView }
}

struct StudioCommands: Commands {
    @ObservedObject var model: AppModel

    private var editor: EditorModel? { model.editor }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Project…") { if model.closeProject() { model.showNewProjectSheet = true } }
                .keyboardShortcut("n")
            Button("Open Project…") { model.showOpenPanel() }
                .keyboardShortcut("o")
            Button("Open Sample Project") { if model.closeProject() { model.openSample() } }
            Divider()
            Button("Close Project") { model.closeProject() }
                .keyboardShortcut("w", modifiers: [.command, .shift])
                .disabled(editor == nil)
        }
        CommandGroup(replacing: .saveItem) {
            Button("Save") { editor?.save() }
                .keyboardShortcut("s")
                .disabled(editor == nil)
            Button("Save As…") { editor?.saveAs() }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(editor == nil)
            Divider()
            Button("Export Animation Package…") { model.showExportSheet = true }
                .keyboardShortcut("e")
                .disabled(editor == nil)
            Button("Import Assets…") { editor?.importAssets() }
                .keyboardShortcut("i", modifiers: [.command, .shift])
                .disabled(editor == nil)
        }
        CommandGroup(replacing: .undoRedo) {
            Button(editor?.session.undoLabel.map { "Undo \($0)" } ?? "Undo") {
                if TextInputGuard.isEditingText, let um = NSApp.keyWindow?.firstResponder?.undoManager, um.canUndo { um.undo() } else { editor?.undo() }
            }
            .keyboardShortcut("z")
            .disabled(!(editor?.session.canUndo ?? false) && !TextInputGuard.isEditingText)
            Button(editor?.session.redoLabel.map { "Redo \($0)" } ?? "Redo") {
                if TextInputGuard.isEditingText, let um = NSApp.keyWindow?.firstResponder?.undoManager, um.canRedo { um.redo() } else { editor?.redo() }
            }
            .keyboardShortcut("z", modifiers: [.command, .shift])
            .disabled(!(editor?.session.canRedo ?? false) && !TextInputGuard.isEditingText)
        }
        CommandGroup(after: .pasteboard) {
            Divider()
            Button("Duplicate") { editor?.duplicateSelection() }
                .keyboardShortcut("d")
                .disabled(editor?.selection == nil)
            Button("Delete Selection") { editor?.deleteSelection() }
                .keyboardShortcut(.delete, modifiers: [.command])
                .disabled(editor?.selection == nil && editor?.selectedKeyframe == nil)
        }
        CommandMenu("Object") {
            ForEach(Array(NewNodeKind.allCases.enumerated()), id: \.element) { index, kind in
                Button("Add \(kind.displayName)") { editor?.add(kind) }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: [.command, .option])
                    .disabled(editor == nil)
            }
            Divider()
            Button("Frame Selection") { editor?.frameSelection() }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(editor == nil)
            Button(editor?.viewpoint == .sceneCamera ? "Use Editor View" : "Look Through Scene Camera") {
                if let e = editor { e.viewpoint = e.viewpoint == .editor ? .sceneCamera : .editor }
            }
            .keyboardShortcut("c", modifiers: [.command, .option])
            .disabled(editor == nil)
        }
        CommandMenu("Playback") {
            Button("Play / Pause") {
                if !TextInputGuard.forwardSpaceIfEditing() { editor?.togglePlay() }
            }
            .keyboardShortcut(.space, modifiers: [])
            .disabled(editor == nil)
            Button("Stop and Return to Start") { editor?.stop() }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                .disabled(editor == nil)
            Button("Previous Frame") { editor?.step(frames: -1) }
                .keyboardShortcut(.leftArrow, modifiers: [.option])
                .disabled(editor == nil)
            Button("Next Frame") { editor?.step(frames: 1) }
                .keyboardShortcut(.rightArrow, modifiers: [.option])
                .disabled(editor == nil)
            Button("Cycle Loop Mode") { editor?.cycleLoopMode() }
                .keyboardShortcut("l")
                .disabled(editor == nil)
            Divider()
            Button("Add Keyframe at Playhead") { editor?.keySelection() }
                .keyboardShortcut("k")
                .disabled(editor?.selection == nil)
            Button(editor?.session.autoKey == true ? "Turn Auto Key Off" : "Turn Auto Key On") { editor?.toggleAutoKey() }
                .keyboardShortcut("k", modifiers: [.command, .shift])
                .disabled(editor == nil)
        }
        CommandMenu("HCG") {
            Button("HCG Server Connection…") { model.showServerPanel = true }
        }
    }
}
