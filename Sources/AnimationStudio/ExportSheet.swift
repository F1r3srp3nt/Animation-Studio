import AppKit
import HCGAnimationCore
import HCGAnimationPackage
import SwiftUI

struct ExportSheet: View {
    @ObservedObject var editor: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var versionText = ""
    @State private var directory: URL?
    @State private var result: ExportResult?
    @State private var errorText: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "shippingbox.fill").font(.system(size: 22)).foregroundColor(HCG.cyan)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Export Animation Package").font(.title3.weight(.semibold))
                    Text("A versioned, hash-verified .hcganim package for Animation Center and other HCG apps.").font(.caption).foregroundColor(HCG.textDim)
                }
            }

            if let result {
                resultView(result)
            } else {
                form
            }
        }
        .padding(22)
        .frame(width: 540)
        .onAppear {
            versionText = PackageExporter.suggestedVersion(for: editor.document).description
            directory = editor.bundleURL?.deletingLastPathComponent() ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        }
    }

    private var version: SemanticVersion? { SemanticVersion(versionText.trimmingCharacters(in: .whitespaces)) }

    @ViewBuilder private var form: some View {
        LabeledRow("Version") {
            TextField("1.0.0", text: $versionText).textFieldStyle(.roundedBorder).frame(width: 120)
            if let last = editor.document.exportSettings.lastExportedVersion {
                Text("last exported: \(last.description)").font(.caption).foregroundColor(HCG.textFaint)
            }
        }
        if version == nil {
            Text("Use major.minor.patch, for example 1.0.0.").font(.caption).foregroundColor(HCG.err)
        }
        LabeledRow("Folder") {
            Text(directory?.path ?? "Choose a folder").font(.caption).foregroundColor(HCG.text).lineLimit(1).truncationMode(.middle)
            Button("Choose…") { chooseDirectory() }.buttonStyle(HCGButtonStyle())
        }
        if let v = version {
            LabeledRow("File") {
                Text(PackageExporter.fileName(projectName: editor.document.name, version: v)).font(HCG.monoSmall).foregroundColor(HCG.textDim)
            }
        }
        LabeledRow("Contents") {
            let clips = editor.scene.clips.count
            let bundled = editor.document.assets.filter(\.includeInPackage).count
            Text("Scene “\(editor.scene.name)”, \(clips) clip\(clips == 1 ? "" : "s"), \(editor.scene.parameters.count) parameters, \(editor.scene.eventMappings.count) events, \(bundled) bundled files")
                .font(.caption).foregroundColor(HCG.textDim)
        }
        if let errorText {
            Label(errorText, systemImage: "xmark.octagon.fill").foregroundColor(HCG.err).font(.callout).fixedSize(horizontal: false, vertical: true)
        }
        HStack {
            Text("The editable project is not included; packages contain only what players need.").font(.caption).foregroundColor(HCG.textFaint)
            Spacer()
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Export") { runExport() }
                .keyboardShortcut(.defaultAction)
                .disabled(version == nil || directory == nil)
        }
    }

    private func resultView(_ r: ExportResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Exported and verified", systemImage: "checkmark.seal.fill").foregroundColor(HCG.ok).font(.headline)
            Text(r.packageURL.path).font(HCG.monoSmall).foregroundColor(HCG.text).textSelection(.enabled)
            Text("Version \(r.manifest.packageVersion.description) · package id \(r.manifest.packageID.rawValue) · \(r.manifest.files.count) file\(r.manifest.files.count == 1 ? "" : "s") · \(ByteCountFormatter.string(fromByteCount: r.totalBytes, countStyle: .file))")
                .font(.caption).foregroundColor(HCG.textDim)
            Text("Requires: " + r.manifest.compatibility.requiredFeatures.joined(separator: ", "))
                .font(.system(size: 10)).foregroundColor(HCG.textFaint).fixedSize(horizontal: false, vertical: true)
            ForEach(r.warnings, id: \.self) { w in
                Label(w, systemImage: "exclamationmark.triangle.fill").foregroundColor(HCG.warn).font(.caption)
            }
            HStack {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([r.packageURL]) }.buttonStyle(HCGButtonStyle())
                Button("Open in Sample Player") { openInPlayer(r.packageURL) }.buttonStyle(HCGButtonStyle())
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
    }

    private func chooseDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.directoryURL = directory
        if panel.runModal() == .OK { directory = panel.url }
    }

    private func runExport() {
        guard let version, let directory else { return }
        switch editor.export(version: version, to: directory) {
        case .success(let r):
            result = r
            errorText = nil
        case .failure(let e):
            errorText = [e.localizedDescription, (e as? LocalizedError)?.recoverySuggestion].compactMap { $0 }.joined(separator: " ")
        }
    }

    /// Opens the package in AnimationPlayerSample if it was built next to this app.
    private func openInPlayer(_ url: URL) {
        let candidates = [
            Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("AnimationPlayerSample.app"),
            Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("AnimationPlayerSample"),
        ].compactMap { $0 }
        guard let player = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }) else {
            errorText = "AnimationPlayerSample was not found next to Animation Studio. Build it with scripts/build-apps.sh."
            NSWorkspace.shared.activateFileViewerSelecting([url])
            return
        }
        if player.pathExtension == "app" {
            let config = NSWorkspace.OpenConfiguration()
            config.arguments = ["--package", url.path]
            config.createsNewApplicationInstance = true
            NSWorkspace.shared.openApplication(at: player, configuration: config) { _, error in
                if let error { DispatchQueue.main.async { errorText = error.localizedDescription } }
            }
        } else {
            let process = Process()
            process.executableURL = player
            process.arguments = ["--package", url.path]
            try? process.run()
        }
    }
}
