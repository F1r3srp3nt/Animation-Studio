import Foundation

/// Local transform of a node. Rotation is Euler angles in degrees, applied X, then Y, then Z.
public struct Transform: Codable, Hashable, Sendable {
    public var position: Vec3
    public var rotation: Vec3
    public var scale: Vec3

    public init(position: Vec3 = .zero, rotation: Vec3 = .zero, scale: Vec3 = .one) {
        self.position = position
        self.rotation = rotation
        self.scale = scale
    }

    public static let identity = Transform()

    public var matrix: Mat4 {
        Mat4.translation(position) * Mat4.rotationEulerDegrees(rotation) * Mat4.scale(scale)
    }

    public subscript(property: TransformProperty) -> Vec3 {
        get {
            switch property {
            case .position: return position
            case .rotation: return rotation
            case .scale: return scale
            }
        }
        set {
            switch property {
            case .position: position = newValue
            case .rotation: rotation = newValue
            case .scale: scale = newValue
            }
        }
    }
}

public enum MeshPrimitive: String, Codable, CaseIterable, Sendable {
    case cube, sphere, plane

    public var displayName: String { rawValue.capitalized }
}

public struct CameraSettings: Codable, Hashable, Sendable {
    /// Vertical field of view in degrees.
    public var fieldOfView: Double
    public var near: Double
    public var far: Double

    public init(fieldOfView: Double = 50, near: Double = 0.1, far: Double = 200) {
        self.fieldOfView = fieldOfView
        self.near = near
        self.far = far
    }
}

public enum LightType: String, Codable, CaseIterable, Sendable {
    case directional, point
}

public struct LightSettings: Codable, Hashable, Sendable {
    public var type: LightType
    public var color: ColorRGBA
    public var intensity: Double
    /// Point light range in scene units (ignored for directional lights).
    public var range: Double

    public init(type: LightType = .directional, color: ColorRGBA = .white, intensity: Double = 1, range: Double = 10) {
        self.type = type
        self.color = color
        self.intensity = intensity
        self.range = range
    }
}

/// What a node is. Encoded as an object with a `type` discriminator.
public enum NodeContent: Hashable, Sendable {
    case group
    case mesh(MeshPrimitive)
    case camera(CameraSettings)
    case light(LightSettings)

    public var typeName: String {
        switch self {
        case .group: return "group"
        case .mesh: return "mesh"
        case .camera: return "camera"
        case .light: return "light"
        }
    }

    public var isMesh: Bool { if case .mesh = self { return true } else { return false } }
}

extension NodeContent: Codable {
    private enum Keys: String, CodingKey { case type, primitive, camera, light }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let type = try c.decode(String.self, forKey: .type)
        switch type {
        case "group": self = .group
        case "mesh":
            let raw = try c.decode(String.self, forKey: .primitive)
            guard let p = MeshPrimitive(rawValue: raw) else {
                throw DecodingError.dataCorruptedError(
                    forKey: .primitive, in: c,
                    debugDescription: "Unsupported mesh primitive “\(raw.prefix(40))”. Supported: cube, sphere, plane. Update Animation Studio ⭐ to open content that uses it."
                )
            }
            self = .mesh(p)
        case "camera": self = .camera(try c.decode(CameraSettings.self, forKey: .camera))
        case "light": self = .light(try c.decode(LightSettings.self, forKey: .light))
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .type, in: c,
                debugDescription: "Unsupported node type “\(type.prefix(40))”. Supported: group, mesh, camera, light. Update Animation Studio ⭐ to open content that uses it."
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(typeName, forKey: .type)
        switch self {
        case .group: break
        case .mesh(let p): try c.encode(p, forKey: .primitive)
        case .camera(let s): try c.encode(s, forKey: .camera)
        case .light(let s): try c.encode(s, forKey: .light)
        }
    }
}

public struct SceneNode: Codable, Hashable, Identifiable, Sendable {
    public var id: StableID
    public var name: String
    /// Parent node, or nil for a root node. Sibling order follows the order in `AnimationScene.nodes`.
    public var parentID: StableID?
    public var transform: Transform
    public var visible: Bool
    public var content: NodeContent
    /// Material for mesh nodes; nil uses the default material.
    public var materialID: StableID?

    public init(
        id: StableID = StableID(), name: String, parentID: StableID? = nil, transform: Transform = .identity,
        visible: Bool = true, content: NodeContent, materialID: StableID? = nil
    ) {
        self.id = id
        self.name = name
        self.parentID = parentID
        self.transform = transform
        self.visible = visible
        self.content = content
        self.materialID = materialID
    }
}

public struct SurfaceMaterial: Codable, Hashable, Identifiable, Sendable {
    public var id: StableID
    public var name: String
    public var baseColor: ColorRGBA
    public var metallic: Double
    public var roughness: Double
    public var emissive: ColorRGBA
    public var emissiveIntensity: Double

    public init(
        id: StableID = StableID(), name: String, baseColor: ColorRGBA, metallic: Double = 0, roughness: Double = 0.5,
        emissive: ColorRGBA = .black, emissiveIntensity: Double = 0
    ) {
        self.id = id
        self.name = name
        self.baseColor = baseColor
        self.metallic = metallic
        self.roughness = roughness
        self.emissive = emissive
        self.emissiveIntensity = emissiveIntensity
    }

    public static let defaultMaterial = SurfaceMaterial(id: "default-material", name: "Default", baseColor: ColorRGBA(0.75, 0.77, 0.8))
}

public enum LoopMode: String, Codable, CaseIterable, Sendable {
    case once, loop, pingPong

    public var displayName: String {
        switch self {
        case .once: return "Once"
        case .loop: return "Loop"
        case .pingPong: return "Ping-pong"
        }
    }
}

public struct PlaybackSettings: Codable, Hashable, Sendable {
    /// Frames per second used for keyframe snapping and frame stepping.
    public var frameRate: Double
    public var defaultClipID: StableID?
    public var loopMode: LoopMode
    public var autoplay: Bool
    public var speed: Double

    public init(frameRate: Double = 30, defaultClipID: StableID? = nil, loopMode: LoopMode = .loop, autoplay: Bool = false, speed: Double = 1) {
        self.frameRate = frameRate
        self.defaultClipID = defaultClipID
        self.loopMode = loopMode
        self.autoplay = autoplay
        self.speed = speed
    }
}

public struct SceneEnvironment: Codable, Hashable, Sendable {
    public var backgroundColor: ColorRGBA
    public var ambientColor: ColorRGBA
    public var ambientIntensity: Double

    public init(backgroundColor: ColorRGBA = ColorRGBA(0.05, 0.06, 0.08), ambientColor: ColorRGBA = .white, ambientIntensity: Double = 0.18) {
        self.backgroundColor = backgroundColor
        self.ambientColor = ambientColor
        self.ambientIntensity = ambientIntensity
    }
}

public struct AnimationScene: Codable, Hashable, Identifiable, Sendable {
    public var id: StableID
    public var name: String
    public var nodes: [SceneNode]
    public var clips: [AnimationClip]
    public var environment: SceneEnvironment
    public var playback: PlaybackSettings
    /// The camera used by players. Nil means the first camera node, or a default view if none exists.
    public var activeCameraID: StableID?
    public var parameters: [ExposedParameter]
    public var eventMappings: [EventMapping]

    public init(
        id: StableID = StableID(), name: String, nodes: [SceneNode] = [], clips: [AnimationClip] = [],
        environment: SceneEnvironment = SceneEnvironment(), playback: PlaybackSettings = PlaybackSettings(),
        activeCameraID: StableID? = nil, parameters: [ExposedParameter] = [], eventMappings: [EventMapping] = []
    ) {
        self.id = id
        self.name = name
        self.nodes = nodes
        self.clips = clips
        self.environment = environment
        self.playback = playback
        self.activeCameraID = activeCameraID
        self.parameters = parameters
        self.eventMappings = eventMappings
    }

    public func node(_ id: StableID) -> SceneNode? { nodes.first { $0.id == id } }
    public func nodeIndex(_ id: StableID) -> Int? { nodes.firstIndex { $0.id == id } }
    public func clip(_ id: StableID) -> AnimationClip? { clips.first { $0.id == id } }
    public func clipIndex(_ id: StableID) -> Int? { clips.firstIndex { $0.id == id } }
    public func children(of id: StableID?) -> [SceneNode] { nodes.filter { $0.parentID == id } }

    /// The camera players should use, if the scene has one.
    public var effectiveCamera: SceneNode? {
        if let id = activeCameraID, let n = node(id), case .camera = n.content { return n }
        return nodes.first { if case .camera = $0.content { return true } else { return false } }
    }

    /// All descendants of a node (not including the node).
    public func descendants(of id: StableID) -> [StableID] {
        var result: [StableID] = []
        var frontier = [id]
        while let next = frontier.popLast() {
            for child in nodes where child.parentID == next && !result.contains(child.id) {
                result.append(child.id)
                frontier.append(child.id)
            }
        }
        return result
    }
}
