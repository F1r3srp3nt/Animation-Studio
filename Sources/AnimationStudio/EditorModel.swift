import AppKit
import Combine
import HCGAnimationCore
import HCGAnimationPackage
import HCGAnimationPlayback
import HCGAnimationRenderer
import SwiftUI
import UniformTypeIdentifiers

/// Playhead state, published separately so that only the timeline, transport and inspector
/// re-render during playback.
final class PlayheadModel: ObservableObject {
    @Published var time: Double = 0
    @Published var isPlaying = false
    @Published var loopMode: LoopMode = .loop
}

enum ViewpointMode: String, CaseIterable, Identifiable {
    case editor = "Editor View"
    case sceneCamera = "Scene Camera"
    var id: String { rawValue }
}

struct KeyframeSelection: Equatable {
    var trackID: StableID
    var keyframeID: StableID
}

/// The open project in the editor window: wraps the UI-independent `EditorSession`.
final class EditorModel: ObservableObject {
    let session: EditorSession
    let playhead = PlayheadModel()
    private(set) var controller: PlaybackController

    @Published var viewpoint: ViewpointMode = .editor
    @Published var selectedKeyframe: KeyframeSelection?
    @Published var status: StatusMessage?
    @Published var lastSaved: Date?
    @Published var saveError: String?

    var orbit = OrbitCamera()
    private var orbitDragActive = false
    private let store = ProjectStore()

    init(session: EditorSession) {
        self.session = session
        controller = PlaybackController(duration: session.activeClip?.duration ?? 4, loopMode: session.scene.playback.loopMode)
        playhead.loopMode = controller.loopMode
        session.onChange = { [weak self] in self?.documentDidChange() }
    }

    // MARK: Derived state

    var document: ProjectDocument { session.document }
    var scene: AnimationScene { session.scene }
    var isDirty: Bool { session.isDirty }
    var bundleURL: URL? { session.bundleURL }
    var displayName: String { document.name }
    var selection: StableID? { session.selection }
    var selectedNode: SceneNode? { session.selection.flatMap { scene.node($0) } }
    var activeClip: AnimationClip? { session.activeClip }

    private func documentDidChange() {
        if let clip = session.activeClip, clip.duration != controller.duration { controller.duration = clip.duration }
        if let k = selectedKeyframe, !(activeClip?.tracks.contains { $0.id == k.trackID && $0.keyframes.contains { $0.id == k.keyframeID } } ?? false) {
            selectedKeyframe = nil
        }
        syncPlayhead()
        objectWillChange.send()
    }

    // MARK: Selection

    func select(_ id: StableID?) {
        session.selection = id
        objectWillChange.send()
    }

    func selectKeyframe(_ k: KeyframeSelection?) {
        selectedKeyframe = k
        if let k, let track = activeClip?.tracks.first(where: { $0.id == k.trackID }), let key = track.keyframes.first(where: { $0.id == k.keyframeID }) {
            select(track.nodeID)
            seek(to: key.time)
        }
    }

    // MARK: Editing (all routed through the undoable session)

    func add(_ kind: NewNodeKind) {
        let parent = selectedNode.flatMap { node -> StableID? in if case .group = node.content { return node.id } else { return nil } }
        session.addNode(kind, parent: parent)
        status = StatusMessage(kind: .info, text: "Added \(kind.displayName.lowercased()).")
    }

    func deleteSelection() {
        if let k = selectedKeyframe {
            session.deleteKeyframe(trackID: k.trackID, keyframeID: k.keyframeID)
            selectedKeyframe = nil
        } else if let id = session.selection {
            session.deleteNode(id)
        }
    }

    func duplicateSelection() {
        if let id = session.selection { session.duplicateNode(id) }
    }

    func setTransform(_ id: StableID, _ property: TransformProperty, _ value: Vec3, coalescingKey: String? = nil) {
        let result = session.setTransform(id, property, to: value, coalescingKey: coalescingKey)
        if case .keyframeRecorded(let t) = result, coalescingKey == nil {
            status = StatusMessage(kind: .info, text: String(format: "Keyframe recorded at %.2fs.", t))
        }
    }

    func keySelection() {
        guard let id = session.selection else {
            status = StatusMessage(kind: .warning, text: "Select an object to add keyframes.")
            return
        }
        if session.keyAllProperties(id) {
            status = StatusMessage(kind: .info, text: String(format: "Keyframed position, rotation and scale at %.2fs.", session.snapToFrame(session.currentTime)))
        }
    }

    func toggleAutoKey() {
        session.autoKey.toggle()
        objectWillChange.send()
    }

    func undo() { session.undo() }
    func redo() { session.redo() }

    func setActiveClip(_ id: StableID) {
        session.activeClipID = id
        controller.stop()
        controller.duration = activeClip?.duration ?? 0
        selectedKeyframe = nil
        syncPlayhead()
        objectWillChange.send()
    }

    // MARK: Playback

    func tick(_ dt: Double) {
        guard controller.isPlaying else { return }
        controller.advance(by: min(dt, 0.25))
        syncPlayhead()
    }

    func togglePlay() {
        controller.togglePlayPause()
        session.endCoalescing()
        syncPlayhead()
    }

    func stop() {
        controller.stop()
        syncPlayhead()
    }

    func seek(to t: Double) {
        if controller.isPlaying { controller.pause() }
        controller.seek(to: t)
        syncPlayhead()
    }

    func step(frames: Int) {
        let fps = session.frameRate
        seek(to: session.snapToFrame(controller.time) + Double(frames) / fps)
    }

    func setLoopMode(_ mode: LoopMode) {
        controller.loopMode = mode
        playhead.loopMode = mode
    }

    func cycleLoopMode() {
        let all = LoopMode.allCases
        setLoopMode(all[((all.firstIndex(of: controller.loopMode) ?? 0) + 1) % all.count])
    }

    private func syncPlayhead() {
        session.currentTime = controller.time
        if playhead.time != controller.time { playhead.time = controller.time }
        if playhead.isPlaying != controller.isPlaying { playhead.isPlaying = controller.isPlaying }
    }

    // MARK: Viewport

    func cameraView() -> CameraView {
        if viewpoint == .sceneCamera { return RenderFrameBuilder.playerCamera(scene: scene, pose: session.pose) }
        return orbit.cameraView
    }

    func renderFrame(size: CGSize) -> RenderFrame {
        let pose = session.pose
        let aspect = Double(size.width / max(size.height, 1))
        let options = viewpoint == .editor ? RenderOptions.editor(selection: session.selection) : RenderOptions(selectedNodeID: nil, addDefaultLightIfNone: true)
        return RenderFrameBuilder.build(scene: scene, materials: document.materials, pose: pose, camera: cameraView(), aspect: aspect, options: options)
    }

    func click(at point: CGPoint, size: CGSize) {
        let ray = cameraView().ray(throughX: Double(point.x), y: Double(point.y), viewWidth: Double(size.width), viewHeight: Double(size.height))
        let hit = Picker.pick(ray: ray, scene: scene, pose: session.pose, includeEditorGizmos: viewpoint == .editor)
        selectedKeyframe = nil
        select(hit)
    }

    func drag(_ d: ViewportDrag, viewHeight: Double) {
        // Shift-drag or right/middle drag pans; plain drag orbits (editor view only).
        guard viewpoint == .editor else { return }
        if d.button != .primary || d.modifiers.contains(.shift) {
            orbit.pan(deltaX: d.deltaX, deltaY: d.deltaY, viewHeight: viewHeight)
        } else {
            orbit.orbit(deltaX: d.deltaX, deltaY: d.deltaY)
        }
    }

    func scroll(dx: Double, dy: Double, precise: Bool) {
        guard viewpoint == .editor else { return }
        orbit.zoom(by: exp(-dy * (precise ? 0.01 : 0.08)))
    }

    func magnify(_ m: Double) {
        guard viewpoint == .editor else { return }
        orbit.zoom(by: 1 / max(0.2, 1 + m))
    }

    func frameSelection() {
        if let id = session.selection {
            orbit.focus(on: session.pose.world(id).translation, radius: 1)
        } else {
            orbit = OrbitCamera()
        }
        viewpoint = .editor
    }

    // MARK: Saving

    /// Saves to the current location, or asks for one. Returns false if the project is still unsaved.
    @discardableResult
    func save() -> Bool {
        guard let url = session.bundleURL else { return saveAs() }
        do {
            let saved = try store.save(session.document, to: url)
            session.markSaved(saved, at: url)
            lastSaved = Date()
            saveError = nil
            status = StatusMessage(kind: .success, text: "Saved “\(url.lastPathComponent)”.")
            RecentProjects.add(url)
            return true
        } catch {
            reportSaveFailure(error)
            return false
        }
    }

    @discardableResult
    func saveAs() -> Bool {
        let panel = NSSavePanel()
        panel.title = "Save Project"
        panel.nameFieldStringValue = SafePath.sanitizeFileName(document.name) + "." + ProjectStore.bundleExtension
        panel.allowedContentTypes = [StudioTypes.project]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        guard panel.runModal() == .OK, var url = panel.url else { return false }
        if url.pathExtension != ProjectStore.bundleExtension { url.appendPathExtension(ProjectStore.bundleExtension) }
        do {
            let saved = try store.saveAs(session.document, from: session.bundleURL, to: url, replaceExisting: true)
            session.markSaved(saved, at: url)
            lastSaved = Date()
            saveError = nil
            status = StatusMessage(kind: .success, text: "Saved “\(url.lastPathComponent)”.")
            RecentProjects.add(url)
            return true
        } catch {
            reportSaveFailure(error)
            return false
        }
    }

    private func reportSaveFailure(_ error: Error) {
        let message = [error.localizedDescription, (error as? LocalizedError)?.recoverySuggestion].compactMap { $0 }.joined(separator: " ")
        saveError = message
        status = StatusMessage(kind: .error, text: "Save failed — your changes are still open. \(error.localizedDescription)")
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "The project could not be saved."
        alert.informativeText = message
        alert.addButton(withTitle: "Save As…")
        alert.addButton(withTitle: "OK")
        if alert.runModal() == .alertFirstButtonReturn { saveAs() }
    }

    /// Asks what to do with unsaved changes. Returns true if it is fine to close.
    func confirmClose() -> Bool {
        guard isDirty else { return true }
        let alert = NSAlert()
        alert.messageText = "Save changes to “\(document.name)”?"
        alert.informativeText = "Your changes will be lost if you don’t save them."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Don’t Save")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return save()
        case .alertSecondButtonReturn: return true
        default: return false
        }
    }

    // MARK: Assets

    func importAssets() {
        guard let bundle = session.bundleURL else {
            status = StatusMessage(kind: .warning, text: "Save the project first — imported files are stored inside the project folder.")
            if !saveAs() { return }
            return importAssets()
        }
        let panel = NSOpenPanel()
        panel.title = "Import Assets"
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = AssetKind.allowedExtensions.keys.compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK else { return }
        var imported = 0
        for url in panel.urls {
            do {
                let record = try store.importAsset(from: url, into: bundle)
                session.addAsset(record)
                imported += 1
            } catch {
                status = StatusMessage(kind: .error, text: "“\(url.lastPathComponent)”: \(error.localizedDescription)")
            }
        }
        if imported > 0 { status = StatusMessage(kind: .success, text: "Imported \(imported) file\(imported == 1 ? "" : "s"). Save to keep them in the project.") }
    }

    func assetURL(_ asset: AssetRecord) -> URL? {
        guard let bundle = session.bundleURL else { return nil }
        return try? SafePath.resolve(asset.relativePath, under: bundle)
    }

    // MARK: Export

    func export(version: SemanticVersion, to directory: URL) -> Result<ExportResult, Error> {
        do {
            let result = try PackageExporter().export(session.document, version: version, projectBundle: session.bundleURL, to: directory)
            session.recordExport(version: version)
            if session.bundleURL != nil { save() }
            status = StatusMessage(kind: .success, text: "Exported \(result.packageURL.lastPathComponent).")
            return .success(result)
        } catch {
            status = StatusMessage(kind: .error, text: "Export failed: \(error.localizedDescription)")
            return .failure(error)
        }
    }
}

enum StudioTypes {
    static let project = UTType(filenameExtension: ProjectStore.bundleExtension, conformingTo: .package) ?? .package
    static let package = UTType(filenameExtension: PackageExporter.fileExtension, conformingTo: .package) ?? .package
}

/// Recently opened projects, stored as paths in user defaults.
enum RecentProjects {
    private static let key = "recentProjects"

    static var urls: [URL] {
        (UserDefaults.standard.stringArray(forKey: key) ?? []).map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    static func add(_ url: URL) {
        var paths = UserDefaults.standard.stringArray(forKey: key) ?? []
        paths.removeAll { $0 == url.path }
        paths.insert(url.path, at: 0)
        UserDefaults.standard.set(Array(paths.prefix(12)), forKey: key)
    }

    static func remove(_ url: URL) {
        var paths = UserDefaults.standard.stringArray(forKey: key) ?? []
        paths.removeAll { $0 == url.path }
        UserDefaults.standard.set(paths, forKey: key)
    }
}
