import AppKit
import Combine
import HCGAnimationCore
import HCGServerBridge
import SwiftUI

/// Application-level state: which project is open, the start screen, and the HCG Server panel.
final class AppModel: ObservableObject {
    @Published private(set) var editor: EditorModel?
    @Published var banner: StatusMessage?
    @Published var showServerPanel = false
    @Published var showExportSheet = false
    @Published var showNewProjectSheet = false
    let server = ServerPanelModel()

    private var editorObservation: AnyCancellable?
    private let store = ProjectStore()

    // MARK: Opening and closing

    func newProject(named name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let doc = SampleContent.newProject(named: trimmed.isEmpty ? "Untitled Animation" : trimmed)
        open(EditorSession(document: doc, bundleURL: nil, isSaved: false))
        editor?.status = StatusMessage(kind: .info, text: "New project — add objects from the toolbar or the Add menu. Save to choose where it is stored.")
    }

    func openSample() {
        open(EditorSession(document: SampleContent.orbitSample(), bundleURL: nil, isSaved: false))
        editor?.status = StatusMessage(kind: .info, text: "Opened the procedural “HCG Orbit” sample. Save it to keep a copy.")
    }

    func showOpenPanel() {
        let panel = NSOpenPanel()
        panel.title = "Open Project"
        panel.message = "Choose an Animation Studio ⭐ project (.animstudio)."
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        openProject(at: url)
    }

    func openProject(at url: URL) {
        guard closeProject() else { return }
        do {
            let loaded = try store.load(from: url)
            open(EditorSession(document: loaded.document, bundleURL: url, isSaved: !loaded.recoveredFromBackup))
            RecentProjects.add(url)
            if loaded.recoveredFromBackup {
                editor?.status = StatusMessage(kind: .warning, text: "Recovered from backup. Save to repair the project file.")
                banner = StatusMessage(kind: .warning, text: loaded.warnings.first ?? "The project was recovered from its backup.")
            } else if !loaded.warnings.isEmpty {
                banner = StatusMessage(kind: .warning, text: loaded.warnings.prefix(3).joined(separator: " "))
            } else {
                editor?.status = StatusMessage(kind: .success, text: "Opened “\(url.lastPathComponent)”.")
            }
        } catch {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "“\(url.lastPathComponent)” could not be opened."
            alert.informativeText = [error.localizedDescription, (error as? LocalizedError)?.recoverySuggestion].compactMap { $0 }.joined(separator: "\n\n")
            alert.runModal()
        }
    }

    private func open(_ session: EditorSession) {
        let model = EditorModel(session: session)
        editorObservation = model.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        editor = model
        banner = nil
    }

    /// Closes the current project after resolving unsaved changes. Returns false if the user cancelled.
    @discardableResult
    func closeProject() -> Bool {
        guard let editor else { return true }
        guard editor.confirmClose() else { return false }
        editorObservation = nil
        self.editor = nil
        showExportSheet = false
        return true
    }

    func canTerminate() -> Bool { closeProject() }
}

/// State of the HCG Server panel. Unconfigured until the user enters an address; only an actual
/// answer from the agent is ever shown as reachable.
final class ServerPanelModel: ObservableObject {
    @Published var addressText: String
    @Published private(set) var state: HCGServerConnectionState = .notConfigured
    @Published var addressError: String?
    private let defaultsKey = "hcgServerAgentAddress"

    init() {
        addressText = UserDefaults.standard.string(forKey: defaultsKey) ?? ""
    }

    var configuration: HCGServerConfiguration {
        HCGServerConfiguration(agentBaseURL: try? HCGServerConfiguration.validateAddress(addressText))
    }

    func saveAddress() {
        if addressText.trimmingCharacters(in: .whitespaces).isEmpty {
            UserDefaults.standard.removeObject(forKey: defaultsKey)
            addressError = nil
            state = .notConfigured
            return
        }
        do {
            _ = try HCGServerConfiguration.validateAddress(addressText)
            UserDefaults.standard.set(addressText.trimmingCharacters(in: .whitespaces), forKey: defaultsKey)
            addressError = nil
        } catch {
            addressError = error.localizedDescription
        }
    }

    func clear() {
        addressText = ""
        saveAddress()
    }

    func check() {
        saveAddress()
        guard addressError == nil else { return }
        let config = configuration
        guard config.agentBaseURL != nil else { state = .notConfigured; return }
        state = .checking
        Task { [weak self] in
            let result = await HCGServerProbe().check(config)
            await MainActor.run { self?.state = result }
        }
    }
}
