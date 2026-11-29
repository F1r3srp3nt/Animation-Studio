import Foundation

/// Snapshot-based undo history. Documents are small value types, so each entry stores the whole
/// document as it was before the edit; undo and redo can never drift out of sync with the model.
public struct EditHistory {
    public struct Entry {
        public var label: String
        public var before: ProjectDocument
        public var coalescingKey: String?
        public var time: Date
    }

    public private(set) var undoStack: [Entry] = []
    public private(set) var redoStack: [Entry] = []
    public var limit = 200
    /// Edits with the same coalescing key within this interval merge into one undo step (e.g. dragging a value).
    public var coalescingInterval: TimeInterval = 1.0

    public init() {}

    mutating func record(label: String, before: ProjectDocument, key: String?, now: Date) {
        redoStack.removeAll()
        if let key, var last = undoStack.last, last.coalescingKey == key, now.timeIntervalSince(last.time) <= coalescingInterval {
            last.time = now
            undoStack[undoStack.count - 1] = last
            return
        }
        undoStack.append(Entry(label: label, before: before, coalescingKey: key, time: now))
        if undoStack.count > limit { undoStack.removeFirst(undoStack.count - limit) }
    }

    mutating func popUndo(current: ProjectDocument) -> Entry? {
        guard let e = undoStack.popLast() else { return nil }
        redoStack.append(Entry(label: e.label, before: current, coalescingKey: nil, time: e.time))
        return e
    }

    mutating func popRedo(current: ProjectDocument) -> Entry? {
        guard let e = redoStack.popLast() else { return nil }
        undoStack.append(Entry(label: e.label, before: current, coalescingKey: nil, time: e.time))
        return e
    }

    /// Ends coalescing so the next edit starts a new undo step.
    public mutating func breakCoalescing() {
        if var last = undoStack.last {
            last.coalescingKey = nil
            undoStack[undoStack.count - 1] = last
        }
    }

    public mutating func clear() {
        undoStack.removeAll()
        redoStack.removeAll()
    }
}

public enum NewNodeKind: String, CaseIterable, Sendable {
    case cube, sphere, plane, camera, directionalLight, pointLight, group

    public var displayName: String {
        switch self {
        case .cube: return "Cube"
        case .sphere: return "Sphere"
        case .plane: return "Plane"
        case .camera: return "Camera"
        case .directionalLight: return "Directional Light"
        case .pointLight: return "Point Light"
        case .group: return "Group"
        }
    }
}

/// The editing state of one open project: document, selection, playhead, undo history and dirty state.
///
/// This type has no UI dependencies; the macOS editor wraps it in an observable model and every
/// operation here is covered by unit tests on all platforms. Not thread-safe: use from one thread.
public final class EditorSession {
    public private(set) var document: ProjectDocument
    /// The document as last saved (nil if never saved). Dirty state is a comparison against it, so
    /// undoing back to the saved state makes the project clean again.
    public private(set) var savedDocument: ProjectDocument?
    public var bundleURL: URL?
    public private(set) var history = EditHistory()

    public var selection: StableID? {
        didSet { if let s = selection, scene.node(s) == nil { selection = nil } }
    }
    public var activeClipID: StableID?
    public var currentTime: Double = 0
    /// When on, transform edits always record keyframes at the playhead.
    public var autoKey = false
    public var clock: () -> Date = { Date() }
    /// Called after every document change (edit, undo, redo, save).
    public var onChange: (() -> Void)?

    public init(document: ProjectDocument, bundleURL: URL?, isSaved: Bool) {
        self.document = document
        self.bundleURL = bundleURL
        savedDocument = isSaved ? document : nil
        activeClipID = document.activeScene.playback.defaultClipID ?? document.activeScene.clips.first?.id
    }

    // MARK: State

    public var isDirty: Bool {
        guard let saved = savedDocument else { return true }
        return saved.withoutSaveMetadata != document.withoutSaveMetadata
    }
    public var canUndo: Bool { !history.undoStack.isEmpty }
    public var canRedo: Bool { !history.redoStack.isEmpty }
    public var undoLabel: String? { history.undoStack.last?.label }
    public var redoLabel: String? { history.redoStack.last?.label }

    public var scene: AnimationScene { document.activeScene }
    public var activeClip: AnimationClip? { activeClipID.flatMap { scene.clip($0) } }
    public var frameRate: Double { scene.playback.frameRate }

    public func snapToFrame(_ t: Double) -> Double {
        let fps = max(frameRate, 1)
        return max(0, (t * fps).rounded() / fps)
    }

    public var pose: ScenePose { SceneEvaluator.evaluate(scene, clip: activeClip, time: currentTime) }

    /// The node's transform as shown at the playhead (base transform plus animation).
    public func evaluatedTransform(_ id: StableID) -> Transform? {
        pose.localTransforms[id] ?? scene.node(id)?.transform
    }

    public func isAnimated(_ id: StableID, _ property: TransformProperty) -> Bool {
        activeClip?.track(for: id, property).map { !$0.keyframes.isEmpty } ?? false
    }

    // MARK: Core edit mechanism

    /// Applies `change` as one undoable edit. Returns false (and records nothing) if nothing changed.
    @discardableResult
    public func perform(_ label: String, coalescingKey: String? = nil, _ change: (inout ProjectDocument) throws -> Void) rethrows -> Bool {
        var next = document
        try change(&next)
        guard next != document else { return false }
        history.record(label: label, before: document, key: coalescingKey, now: clock())
        document = next
        validateSelection()
        onChange?()
        return true
    }

    public func undo() {
        guard let e = history.popUndo(current: document) else { return }
        document = e.before
        validateSelection()
        onChange?()
    }

    public func redo() {
        guard let e = history.popRedo(current: document) else { return }
        document = e.before
        validateSelection()
        onChange?()
    }

    public func endCoalescing() { history.breakCoalescing() }

    /// Records a successful save; `saved` is the document returned by `ProjectStore.save`.
    /// Only the save metadata (modification date, generator, features) is taken from it so that
    /// edits made while saving are not lost.
    public func markSaved(_ saved: ProjectDocument, at url: URL) {
        document.modifiedAt = saved.modifiedAt
        document.generator = saved.generator
        document.requiredFeatures = saved.requiredFeatures
        savedDocument = saved
        bundleURL = url
        onChange?()
    }

    private func validateSelection() {
        if let s = selection, scene.node(s) == nil { selection = nil }
        if let c = activeClipID, scene.clip(c) == nil { activeClipID = scene.clips.first?.id }
        if activeClipID == nil { activeClipID = scene.clips.first?.id }
        if let clip = activeClip { currentTime = min(currentTime, clip.duration) }
    }

    private func editScene(_ doc: inout ProjectDocument, _ body: (inout AnimationScene) -> Void) {
        var s = doc.activeScene
        body(&s)
        doc.activeScene = s
    }

    // MARK: Nodes

    public func uniqueName(_ base: String) -> String {
        let names = Set(scene.nodes.map(\.name))
        if !names.contains(base) { return base }
        var i = 2
        while names.contains("\(base) \(i)") { i += 1 }
        return "\(base) \(i)"
    }

    @discardableResult
    public func addNode(_ kind: NewNodeKind, parent: StableID? = nil) -> StableID {
        let name = uniqueName(kind.displayName)
        var node: SceneNode
        switch kind {
        case .cube:
            node = SceneNode(name: name, transform: Transform(position: Vec3(0, 0.5, 0)), content: .mesh(.cube),
                             materialID: document.materials.first { $0.name.contains("Cyan") }?.id ?? document.materials.first?.id)
        case .sphere:
            node = SceneNode(name: name, transform: Transform(position: Vec3(1.5, 0.5, 0)), content: .mesh(.sphere),
                             materialID: document.materials.first { $0.name.contains("Violet") }?.id ?? document.materials.first?.id)
        case .plane:
            node = SceneNode(name: name, transform: Transform(scale: Vec3(6, 1, 6)), content: .mesh(.plane),
                             materialID: document.materials.first { $0.name.contains("Neutral") }?.id)
        case .camera:
            node = SceneNode(name: name, transform: Transform(position: Vec3(0, 2.2, 8), rotation: Vec3(-12, 0, 0)), content: .camera(CameraSettings()))
        case .directionalLight:
            node = SceneNode(name: name, transform: Transform(position: Vec3(2, 4, 2), rotation: Vec3(-50, 35, 0)), content: .light(LightSettings(type: .directional, intensity: 1.1)))
        case .pointLight:
            node = SceneNode(name: name, transform: Transform(position: Vec3(-2, 2.5, 1.5)), content: .light(LightSettings(type: .point, color: .hcgViolet, intensity: 2, range: 8)))
        case .group:
            node = SceneNode(name: name, content: .group)
        }
        if let parent, scene.node(parent) != nil { node.parentID = parent }
        let id = node.id
        perform("Add \(kind.displayName)") { doc in editScene(&doc) { $0.nodes.append(node) } }
        selection = id
        return id
    }

    public func deleteNode(_ id: StableID) {
        guard let node = scene.node(id) else { return }
        let removed = Set([id] + scene.descendants(of: id))
        perform("Delete \(node.name)") { doc in
            editScene(&doc) { s in
                s.nodes.removeAll { removed.contains($0.id) }
                for i in s.clips.indices { s.clips[i].tracks.removeAll { removed.contains($0.nodeID) } }
                let removedKeys = Set(s.parameters.filter { p in
                    switch p.binding {
                    case .nodeVisible(let n), .lightIntensity(let n): return removed.contains(n)
                    default: return false
                    }
                }.map(\.key))
                s.parameters.removeAll { removedKeys.contains($0.key) }
                for i in s.eventMappings.indices {
                    s.eventMappings[i].actions.removeAll { a in
                        if case .setParameter(let k, _) = a { return removedKeys.contains(k) }
                        return false
                    }
                }
                if let cam = s.activeCameraID, removed.contains(cam) { s.activeCameraID = nil }
            }
        }
        if let s = selection, removed.contains(s) { selection = nil }
    }

    @discardableResult
    public func duplicateNode(_ id: StableID) -> StableID? {
        guard let original = scene.node(id) else { return nil }
        var copy = original
        copy.id = StableID()
        copy.name = uniqueName(original.name)
        copy.transform.position = copy.transform.position + Vec3(0.5, 0, 0.5)
        let newID = copy.id
        perform("Duplicate \(original.name)") { doc in
            editScene(&doc) { s in
                let at = (s.nodeIndex(id) ?? s.nodes.count - 1) + 1
                s.nodes.insert(copy, at: at)
                for i in s.clips.indices {
                    let copies = s.clips[i].tracks.filter { $0.nodeID == id }.map { t -> TransformTrack in
                        TransformTrack(nodeID: newID, property: t.property, keyframes: t.keyframes.map {
                            TransformKeyframe(time: $0.time, value: $0.value, interpolation: $0.interpolation)
                        })
                    }
                    s.clips[i].tracks += copies
                }
            }
        }
        selection = newID
        return newID
    }

    public func renameNode(_ id: StableID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        perform("Rename") { doc in editScene(&doc) { s in if let i = s.nodeIndex(id) { s.nodes[i].name = String(trimmed.prefix(120)) } } }
    }

    /// Moves a node under a new parent (nil = root). Refuses moves that would create a cycle.
    @discardableResult
    public func reparent(_ id: StableID, to parent: StableID?) -> Bool {
        if let parent {
            guard parent != id, scene.node(parent) != nil, !scene.descendants(of: id).contains(parent) else { return false }
        }
        return perform("Change Parent") { doc in editScene(&doc) { s in if let i = s.nodeIndex(id) { s.nodes[i].parentID = parent } } }
    }

    public func updateNode(_ id: StableID, label: String, coalescingKey: String? = nil, _ body: (inout SceneNode) -> Void) {
        perform(label, coalescingKey: coalescingKey) { doc in
            editScene(&doc) { s in
                if let i = s.nodeIndex(id) { body(&s.nodes[i]) }
            }
        }
    }

    // MARK: Transforms and keyframes

    public enum TransformEditResult: Equatable {
        case baseValueChanged
        case keyframeRecorded(time: Double)
        case unchanged
    }

    /// Sets a transform property as the user sees it at the playhead.
    ///
    /// If the property is already animated in the active clip, or Auto Key is on, the value is
    /// recorded as a keyframe at the (frame-snapped) playhead. Otherwise the node's base value changes.
    @discardableResult
    public func setTransform(_ id: StableID, _ property: TransformProperty, to value: Vec3, coalescingKey: String? = nil) -> TransformEditResult {
        guard value.isFinite, let node = scene.node(id) else { return .unchanged }
        if let clip = activeClip, autoKey || isAnimated(id, property) {
            let t = snapToFrame(currentTime)
            let changed = setKeyframe(id, property, time: t, value: value, clipID: clip.id, coalescingKey: coalescingKey)
            return changed ? .keyframeRecorded(time: t) : .unchanged
        }
        let changed = perform("Change \(property.displayName) of \(node.name)", coalescingKey: coalescingKey) { doc in
            editScene(&doc) { s in if let i = s.nodeIndex(id) { s.nodes[i].transform[property] = value } }
        }
        return changed ? .baseValueChanged : .unchanged
    }

    @discardableResult
    public func setKeyframe(
        _ id: StableID, _ property: TransformProperty, time: Double, value: Vec3, interpolation: KeyInterpolation? = nil,
        clipID: StableID? = nil, coalescingKey: String? = nil
    ) -> Bool {
        guard let clipID = clipID ?? activeClipID, value.isFinite, time.isFinite, time >= 0 else { return false }
        return perform("Set \(property.displayName) Keyframe", coalescingKey: coalescingKey) { doc in
            editScene(&doc) { s in
                guard let ci = s.clipIndex(clipID) else { return }
                if let ti = s.clips[ci].trackIndex(for: id, property) {
                    let interp = interpolation ?? s.clips[ci].tracks[ti].keyframe(at: time)?.interpolation ?? .easeInOut
                    s.clips[ci].tracks[ti].upsert(TransformKeyframe(time: time, value: value, interpolation: interp))
                } else {
                    s.clips[ci].tracks.append(TransformTrack(nodeID: id, property: property, keyframes: [
                        TransformKeyframe(time: time, value: value, interpolation: interpolation ?? .easeInOut),
                    ]))
                }
            }
        }
    }

    /// Records position, rotation and scale keyframes for a node at the playhead (as one undo step).
    @discardableResult
    public func keyAllProperties(_ id: StableID) -> Bool {
        guard let clip = activeClip, let current = evaluatedTransform(id), let node = scene.node(id) else { return false }
        let t = snapToFrame(currentTime)
        return perform("Add Keyframes to \(node.name)") { doc in
            editScene(&doc) { s in
                guard let ci = s.clipIndex(clip.id) else { return }
                for p in TransformProperty.allCases {
                    if let ti = s.clips[ci].trackIndex(for: id, p) {
                        let interp = s.clips[ci].tracks[ti].keyframe(at: t)?.interpolation ?? .easeInOut
                        s.clips[ci].tracks[ti].upsert(TransformKeyframe(time: t, value: current[p], interpolation: interp))
                    } else {
                        s.clips[ci].tracks.append(TransformTrack(nodeID: id, property: p, keyframes: [TransformKeyframe(time: t, value: current[p], interpolation: .easeInOut)]))
                    }
                }
            }
        }
    }

    public func deleteKeyframe(trackID: StableID, keyframeID: StableID) {
        guard let clip = activeClip else { return }
        perform("Delete Keyframe") { doc in
            editScene(&doc) { s in
                guard let ci = s.clipIndex(clip.id), let ti = s.clips[ci].tracks.firstIndex(where: { $0.id == trackID }) else { return }
                s.clips[ci].tracks[ti].removeKeyframe(id: keyframeID)
                if s.clips[ci].tracks[ti].keyframes.isEmpty { s.clips[ci].tracks.remove(at: ti) }
            }
        }
    }

    @discardableResult
    public func moveKeyframe(trackID: StableID, keyframeID: StableID, to time: Double, coalescingKey: String? = nil) -> Bool {
        guard let clip = activeClip else { return false }
        let t = snapToFrame(min(max(0, time), clip.duration))
        var moved = false
        perform("Move Keyframe", coalescingKey: coalescingKey) { doc in
            editScene(&doc) { s in
                guard let ci = s.clipIndex(clip.id), let ti = s.clips[ci].tracks.firstIndex(where: { $0.id == trackID }) else { return }
                moved = s.clips[ci].tracks[ti].moveKeyframe(id: keyframeID, to: t)
            }
        }
        return moved
    }

    public func setKeyframeInterpolation(trackID: StableID, keyframeID: StableID, _ interpolation: KeyInterpolation) {
        guard let clip = activeClip else { return }
        perform("Change Interpolation") { doc in
            editScene(&doc) { s in
                guard let ci = s.clipIndex(clip.id), let ti = s.clips[ci].tracks.firstIndex(where: { $0.id == trackID }) else { return }
                s.clips[ci].tracks[ti].updateKeyframe(id: keyframeID, interpolation: interpolation)
            }
        }
    }

    // MARK: Clips

    @discardableResult
    public func addClip(named name: String = "Clip", duration: Double = 4) -> StableID {
        let names = Set(scene.clips.map(\.name))
        var finalName = name
        var i = 2
        while names.contains(finalName) { finalName = "\(name) \(i)"; i += 1 }
        let clip = AnimationClip(name: finalName, duration: duration)
        perform("Add Clip") { doc in editScene(&doc) { s in
            s.clips.append(clip)
            if s.playback.defaultClipID == nil { s.playback.defaultClipID = clip.id }
        } }
        activeClipID = clip.id
        currentTime = 0
        return clip.id
    }

    public func updateClip(_ id: StableID, label: String, coalescingKey: String? = nil, _ body: (inout AnimationClip) -> Void) {
        perform(label, coalescingKey: coalescingKey) { doc in editScene(&doc) { s in if let i = s.clipIndex(id) { body(&s.clips[i]) } } }
    }

    public func deleteClip(_ id: StableID) {
        guard scene.clips.count > 1 else { return }
        perform("Delete Clip") { doc in editScene(&doc) { s in
            s.clips.removeAll { $0.id == id }
            if s.playback.defaultClipID == id { s.playback.defaultClipID = s.clips.first?.id }
            for i in s.eventMappings.indices {
                s.eventMappings[i].actions.removeAll { if case .play(let c, _, _) = $0 { return c == id } else { return false } }
            }
        } }
    }

    // MARK: Scene-level settings, materials, assets, parameters, events

    public func updateScene(label: String, coalescingKey: String? = nil, _ body: (inout AnimationScene) -> Void) {
        perform(label, coalescingKey: coalescingKey) { doc in editScene(&doc, body) }
    }

    @discardableResult
    public func addMaterial(named name: String = "Material", color: ColorRGBA = .hcgCyan) -> StableID {
        let m = SurfaceMaterial(name: name, baseColor: color)
        perform("Add Material") { $0.materials.append(m) }
        return m.id
    }

    public func updateMaterial(_ id: StableID, label: String = "Edit Material", coalescingKey: String? = nil, _ body: (inout SurfaceMaterial) -> Void) {
        perform(label, coalescingKey: coalescingKey) { doc in
            if let i = doc.materials.firstIndex(where: { $0.id == id }) { body(&doc.materials[i]) }
        }
    }

    public func addAsset(_ record: AssetRecord) {
        perform("Import \(record.name)") { $0.assets.append(record) }
    }

    public func setAssetIncluded(_ id: StableID, _ included: Bool) {
        perform(included ? "Include Asset in Package" : "Exclude Asset from Package") { doc in
            if let i = doc.assets.firstIndex(where: { $0.id == id }) { doc.assets[i].includeInPackage = included }
        }
    }

    public func removeAsset(_ id: StableID) {
        perform("Remove Asset") { doc in doc.assets.removeAll { $0.id == id } }
    }

    public func renameProject(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        perform("Rename Project") { $0.name = String(trimmed.prefix(120)) }
    }

    /// Records the version of a successful export so the next export suggests the following version.
    public func recordExport(version: SemanticVersion) {
        perform("Export \(version)") { $0.exportSettings.lastExportedVersion = version }
        history.breakCoalescing()
    }

    @discardableResult
    public func addParameter(_ parameter: ExposedParameter) -> Bool {
        guard NameRules.isValidKey(parameter.key), !scene.parameters.contains(where: { $0.key == parameter.key }) else { return false }
        return perform("Add Parameter") { doc in editScene(&doc) { $0.parameters.append(parameter) } }
    }

    public func removeParameter(key: String) {
        perform("Remove Parameter") { doc in editScene(&doc) { s in
            s.parameters.removeAll { $0.key == key }
            for i in s.eventMappings.indices {
                s.eventMappings[i].actions.removeAll { if case .setParameter(let k, _) = $0 { return k == key } else { return false } }
            }
        } }
    }

    @discardableResult
    public func setEventMapping(_ mapping: EventMapping) -> Bool {
        guard NameRules.isValidKey(mapping.event) else { return false }
        return perform("Edit Event “\(mapping.event)”") { doc in editScene(&doc) { s in
            if let i = s.eventMappings.firstIndex(where: { $0.id == mapping.id || $0.event == mapping.event }) {
                s.eventMappings[i] = mapping
            } else {
                s.eventMappings.append(mapping)
            }
        } }
    }

    public func removeEventMapping(_ id: StableID) {
        perform("Remove Event") { doc in editScene(&doc) { $0.eventMappings.removeAll { $0.id == id } } }
    }
}
