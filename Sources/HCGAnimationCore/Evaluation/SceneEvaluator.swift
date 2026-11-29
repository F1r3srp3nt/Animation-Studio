import Foundation

/// The evaluated state of a scene at one moment: what the renderer draws.
public struct ScenePose: Sendable {
    public var localTransforms: [StableID: Transform] = [:]
    public var worldMatrices: [StableID: Mat4] = [:]
    /// Effective visibility (a hidden parent hides its children).
    public var visible: [StableID: Bool] = [:]
    public var materialBaseColorOverrides: [StableID: ColorRGBA] = [:]
    public var lightIntensityOverrides: [StableID: Double] = [:]

    public init() {}

    public func world(_ id: StableID) -> Mat4 { worldMatrices[id] ?? .identity }
    public func isVisible(_ id: StableID) -> Bool { visible[id] ?? false }
}

public enum SceneEvaluator {
    /// Nodes ordered so that every parent comes before its children. Nodes in a parent cycle or
    /// with a missing parent are treated as roots, so evaluation never loops.
    public static func hierarchyOrder(_ scene: AnimationScene) -> [SceneNode] {
        let byID = Dictionary(scene.nodes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var result: [SceneNode] = []
        var placed = Set<StableID>()
        func effectiveParent(_ node: SceneNode) -> StableID? {
            guard let p = node.parentID, byID[p] != nil, !SceneValidator.isInCycle(node.id, scene: scene) else { return nil }
            return p
        }
        var childrenOf: [StableID?: [SceneNode]] = [:]
        for n in scene.nodes { childrenOf[effectiveParent(n), default: []].append(n) }
        var stack: [SceneNode] = (childrenOf[nil] ?? []).reversed()
        while let n = stack.popLast() {
            guard !placed.contains(n.id) else { continue }
            placed.insert(n.id)
            result.append(n)
            stack.append(contentsOf: (childrenOf[n.id] ?? []).reversed())
        }
        return result
    }

    /// Evaluates transforms at `time` in `clip` (nil = base transforms) and applies parameter values.
    public static func evaluate(
        _ scene: AnimationScene, clip: AnimationClip?, time: Double, parameters: [String: ParameterValue] = [:]
    ) -> ScenePose {
        var pose = ScenePose()
        var tracksByNode: [StableID: [TransformTrack]] = [:]
        if let clip {
            for t in clip.tracks { tracksByNode[t.nodeID, default: []].append(t) }
        }

        var visibilityOverride: [StableID: Bool] = [:]
        for p in scene.parameters {
            let value = parameters[p.key] ?? p.defaultValue
            switch (p.binding, value) {
            case (.nodeVisible(let id), .bool(let b)): visibilityOverride[id] = b
            case (.materialBaseColor(let id), .color(let c)): pose.materialBaseColorOverrides[id] = c
            case (.lightIntensity(let id), .number(let v)): pose.lightIntensityOverrides[id] = max(0, v)
            default: break
            }
        }

        for node in hierarchyOrder(scene) {
            var local = node.transform
            for track in tracksByNode[node.id] ?? [] {
                if let v = track.value(at: time) { local[track.property] = v }
            }
            pose.localTransforms[node.id] = local
            let parentWorld = node.parentID.flatMap { pose.worldMatrices[$0] } ?? .identity
            pose.worldMatrices[node.id] = parentWorld * local.matrix
            let ownVisible = visibilityOverride[node.id] ?? node.visible
            let parentVisible = node.parentID.flatMap { pose.visible[$0] } ?? true
            pose.visible[node.id] = ownVisible && parentVisible
        }
        return pose
    }
}

/// Structural validation shared by project loading, editing and package import.
public enum SceneValidator {
    public static func isInCycle(_ id: StableID, scene: AnimationScene) -> Bool {
        var seen = Set<StableID>()
        var current: StableID? = id
        while let c = current {
            if seen.contains(c) { return true }
            seen.insert(c)
            current = scene.node(c)?.parentID
            if current == id { return true }
        }
        return false
    }

    /// Returns human-readable problems; an empty list means the scene is consistent.
    public static func problems(in scene: AnimationScene, materials: [SurfaceMaterial]) -> [String] {
        var problems: [String] = []
        var ids = Set<StableID>()
        for n in scene.nodes {
            if !ids.insert(n.id).inserted { problems.append("Node id \(n.id) is used more than once.") }
            if !n.transform.position.isFinite || !n.transform.rotation.isFinite || !n.transform.scale.isFinite {
                problems.append("Node “\(n.name)” has a non-finite transform.")
            }
        }
        let materialIDs = Set(materials.map(\.id))
        if materialIDs.count != materials.count { problems.append("A material id is used more than once.") }
        for n in scene.nodes {
            if let p = n.parentID {
                if !ids.contains(p) { problems.append("Node “\(n.name)” refers to a missing parent \(p).") }
                if p == n.id || isInCycle(n.id, scene: scene) { problems.append("Node “\(n.name)” is part of a parent cycle.") }
            }
            if let m = n.materialID, !materialIDs.contains(m), m != SurfaceMaterial.defaultMaterial.id {
                problems.append("Node “\(n.name)” refers to a missing material \(m).")
            }
            if case .camera(let c) = n.content {
                if !(c.fieldOfView > 1 && c.fieldOfView < 179) || !(c.near > 0) || !(c.far > c.near) {
                    problems.append("Camera “\(n.name)” has invalid lens settings.")
                }
            }
            if case .light(let l) = n.content, !(l.intensity.isFinite && l.intensity >= 0) || !(l.range.isFinite && l.range > 0) {
                problems.append("Light “\(n.name)” has invalid intensity or range.")
            }
        }
        if let cam = scene.activeCameraID {
            if let n = scene.node(cam) {
                if case .camera = n.content {} else { problems.append("The active camera “\(n.name)” is not a camera.") }
            } else {
                problems.append("The active camera \(cam) does not exist.")
            }
        }
        var clipIDs = Set<StableID>()
        for clip in scene.clips {
            if !clipIDs.insert(clip.id).inserted { problems.append("Clip id \(clip.id) is used more than once.") }
            if !(clip.duration.isFinite && clip.duration > 0 && clip.duration <= 3600) {
                problems.append("Clip “\(clip.name)” must last between 0 and 3600 seconds.")
            }
            var seenTracks = Set<String>()
            for t in clip.tracks {
                if !ids.contains(t.nodeID) { problems.append("Clip “\(clip.name)” animates a missing node \(t.nodeID).") }
                if !seenTracks.insert("\(t.nodeID)/\(t.property.rawValue)").inserted {
                    problems.append("Clip “\(clip.name)” has two \(t.property.rawValue) tracks for node \(t.nodeID).")
                }
            }
        }
        if let d = scene.playback.defaultClipID, !clipIDs.contains(d) { problems.append("The default clip \(d) does not exist.") }
        if !(scene.playback.frameRate >= 1 && scene.playback.frameRate <= 240) { problems.append("Frame rate must be between 1 and 240.") }
        if !(scene.playback.speed > 0 && scene.playback.speed <= 10) { problems.append("Playback speed must be between 0 and 10.") }

        var keys = Set<String>()
        for p in scene.parameters {
            if !NameRules.isValidKey(p.key) { problems.append("Parameter key “\(p.key.prefix(40))” is not valid.") }
            if !keys.insert(p.key).inserted { problems.append("Parameter key “\(p.key)” is used more than once.") }
            if p.binding.expectedKind != p.defaultValue.kindName {
                problems.append("Parameter “\(p.key)” needs a \(p.binding.expectedKind) value.")
            }
            switch p.binding {
            case .playbackSpeed: break
            case .nodeVisible(let id):
                if !ids.contains(id) { problems.append("Parameter “\(p.key)” controls a missing node.") }
            case .lightIntensity(let id):
                if let n = scene.node(id) {
                    if case .light = n.content {} else { problems.append("Parameter “\(p.key)” must control a light.") }
                } else {
                    problems.append("Parameter “\(p.key)” controls a missing light.")
                }
            case .materialBaseColor(let id):
                if !materialIDs.contains(id) { problems.append("Parameter “\(p.key)” controls a missing material.") }
            }
        }
        var events = Set<String>()
        for e in scene.eventMappings {
            if !NameRules.isValidKey(e.event) { problems.append("Event name “\(e.event.prefix(40))” is not valid.") }
            if !events.insert(e.event).inserted { problems.append("Event “\(e.event)” is mapped more than once.") }
            for a in e.actions {
                switch a {
                case .play(let clipID, _, _):
                    if !clipIDs.contains(clipID) { problems.append("Event “\(e.event)” plays a missing clip \(clipID).") }
                case .setParameter(let key, let value):
                    if let p = scene.parameters.first(where: { $0.key == key }) {
                        if p.binding.expectedKind != value.kindName { problems.append("Event “\(e.event)” sets “\(key)” to the wrong kind of value.") }
                    } else {
                        problems.append("Event “\(e.event)” sets a missing parameter “\(key)”.")
                    }
                case .pause, .stop, .seek: break
                }
            }
        }
        return problems
    }
}
