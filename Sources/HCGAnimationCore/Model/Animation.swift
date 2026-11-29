import Foundation

public enum TransformProperty: String, Codable, CaseIterable, Sendable {
    case position, rotation, scale

    public var displayName: String { rawValue.capitalized }
}

/// How a value moves from this keyframe to the next one.
public enum KeyInterpolation: String, Codable, CaseIterable, Sendable {
    case linear
    /// Holds this keyframe's value until the next keyframe.
    case step
    /// Smoothstep easing between this keyframe and the next one.
    case easeInOut

    public var displayName: String {
        switch self {
        case .linear: return "Linear"
        case .step: return "Step"
        case .easeInOut: return "Ease in/out"
        }
    }
}

public struct TransformKeyframe: Codable, Hashable, Identifiable, Sendable {
    public var id: StableID
    /// Seconds from the start of the clip.
    public var time: Double
    public var value: Vec3
    public var interpolation: KeyInterpolation

    public init(id: StableID = StableID(), time: Double, value: Vec3, interpolation: KeyInterpolation = .linear) {
        self.id = id
        self.time = time
        self.value = value
        self.interpolation = interpolation
    }
}

/// Animates one transform property of one node. Keyframes are kept sorted by time with unique times.
public struct TransformTrack: Codable, Hashable, Identifiable, Sendable {
    public var id: StableID
    public var nodeID: StableID
    public var property: TransformProperty
    public private(set) var keyframes: [TransformKeyframe]

    public init(id: StableID = StableID(), nodeID: StableID, property: TransformProperty, keyframes: [TransformKeyframe] = []) {
        self.id = id
        self.nodeID = nodeID
        self.property = property
        self.keyframes = []
        for k in keyframes { upsert(k) }
    }

    private enum CodingKeys: String, CodingKey { case id, nodeID, property, keyframes }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(StableID.self, forKey: .id)
        nodeID = try c.decode(StableID.self, forKey: .nodeID)
        property = try c.decode(TransformProperty.self, forKey: .property)
        let raw = try c.decode([TransformKeyframe].self, forKey: .keyframes)
        for k in raw where !(k.time.isFinite && k.time >= 0) || !k.value.isFinite {
            throw DecodingError.dataCorruptedError(forKey: .keyframes, in: c, debugDescription: "Keyframe \(k.id) has an invalid time or value.")
        }
        keyframes = raw.sorted { $0.time < $1.time }
        for i in keyframes.indices.dropFirst() where keyframes[i].time - keyframes[i - 1].time < TransformTrack.timeTolerance {
            throw DecodingError.dataCorruptedError(forKey: .keyframes, in: c, debugDescription: "Track \(id) has two keyframes at the same time.")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(nodeID, forKey: .nodeID)
        try c.encode(property, forKey: .property)
        try c.encode(keyframes, forKey: .keyframes)
    }

    /// Two keyframes closer than this are considered to be at the same time.
    public static let timeTolerance = 1e-6

    /// Inserts a keyframe, replacing the value of any keyframe already at that time (keeping its id).
    @discardableResult
    public mutating func upsert(_ key: TransformKeyframe) -> StableID {
        if let i = keyframes.firstIndex(where: { abs($0.time - key.time) < TransformTrack.timeTolerance }) {
            keyframes[i].value = key.value
            keyframes[i].interpolation = key.interpolation
            return keyframes[i].id
        }
        let insertAt = keyframes.firstIndex { $0.time > key.time } ?? keyframes.endIndex
        keyframes.insert(key, at: insertAt)
        return key.id
    }

    @discardableResult
    public mutating func removeKeyframe(id: StableID) -> Bool {
        guard let i = keyframes.firstIndex(where: { $0.id == id }) else { return false }
        keyframes.remove(at: i)
        return true
    }

    /// Moves a keyframe to a new time. Fails if another keyframe already occupies that time.
    @discardableResult
    public mutating func moveKeyframe(id: StableID, to time: Double) -> Bool {
        guard time.isFinite, time >= 0, let i = keyframes.firstIndex(where: { $0.id == id }) else { return false }
        if keyframes.contains(where: { $0.id != id && abs($0.time - time) < TransformTrack.timeTolerance }) { return false }
        var k = keyframes.remove(at: i)
        k.time = time
        upsert(k)
        return true
    }

    public mutating func updateKeyframe(id: StableID, value: Vec3? = nil, interpolation: KeyInterpolation? = nil) {
        guard let i = keyframes.firstIndex(where: { $0.id == id }) else { return }
        if let value { keyframes[i].value = value }
        if let interpolation { keyframes[i].interpolation = interpolation }
    }

    public func keyframe(at time: Double) -> TransformKeyframe? {
        keyframes.first { abs($0.time - time) < TransformTrack.timeTolerance }
    }

    /// Evaluates the track. Before the first key the first value holds; after the last key the last value holds.
    public func value(at time: Double) -> Vec3? {
        guard let first = keyframes.first, let last = keyframes.last else { return nil }
        if time <= first.time { return first.value }
        if time >= last.time { return last.value }
        // Binary search for the segment [k0, k1] containing time.
        var lo = 0
        var hi = keyframes.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if keyframes[mid].time <= time { lo = mid } else { hi = mid }
        }
        let k0 = keyframes[lo]
        let k1 = keyframes[hi]
        let span = k1.time - k0.time
        let t = span > 0 ? (time - k0.time) / span : 1
        return Vec3.lerp(k0.value, k1.value, Interpolator.ease(t, k0.interpolation))
    }
}

public enum Interpolator {
    /// Maps linear segment progress `t` in 0...1 through the interpolation curve.
    public static func ease(_ t: Double, _ mode: KeyInterpolation) -> Double {
        let t = t.clamped(to: 0...1)
        switch mode {
        case .linear: return t
        case .step: return t >= 1 ? 1 : 0
        case .easeInOut: return t * t * (3 - 2 * t)
        }
    }
}

/// A named animation (for example “Intro” or “Idle loop”) made of transform tracks.
public struct AnimationClip: Codable, Hashable, Identifiable, Sendable {
    public var id: StableID
    public var name: String
    /// Length in seconds. Keyframes after the duration are kept but not played.
    public var duration: Double
    public var tracks: [TransformTrack]

    public init(id: StableID = StableID(), name: String, duration: Double = 4, tracks: [TransformTrack] = []) {
        self.id = id
        self.name = name
        self.duration = duration
        self.tracks = tracks
    }

    public func track(for nodeID: StableID, _ property: TransformProperty) -> TransformTrack? {
        tracks.first { $0.nodeID == nodeID && $0.property == property }
    }

    public func trackIndex(for nodeID: StableID, _ property: TransformProperty) -> Int? {
        tracks.firstIndex { $0.nodeID == nodeID && $0.property == property }
    }

    /// Time of the last keyframe in any track (0 when there are none).
    public var lastKeyframeTime: Double {
        tracks.compactMap { $0.keyframes.last?.time }.max() ?? 0
    }
}

// MARK: - Exposed parameters and event mappings

/// A value a host application can set at runtime.
public enum ParameterValue: Hashable, Sendable {
    case number(Double)
    case bool(Bool)
    case color(ColorRGBA)

    public var kindName: String {
        switch self {
        case .number: return "number"
        case .bool: return "bool"
        case .color: return "color"
        }
    }
}

extension ParameterValue: Codable {
    private enum Keys: String, CodingKey { case number, bool, color }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        if let v = try c.decodeIfPresent(Double.self, forKey: .number) {
            guard v.isFinite else { throw DecodingError.dataCorruptedError(forKey: .number, in: c, debugDescription: "Number must be finite.") }
            self = .number(v)
        } else if let v = try c.decodeIfPresent(Bool.self, forKey: .bool) {
            self = .bool(v)
        } else if let v = try c.decodeIfPresent(ColorRGBA.self, forKey: .color) {
            self = .color(v)
        } else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unsupported parameter value; expected number, bool or color."))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        switch self {
        case .number(let v): try c.encode(v, forKey: .number)
        case .bool(let v): try c.encode(v, forKey: .bool)
        case .color(let v): try c.encode(v, forKey: .color)
        }
    }
}

/// What an exposed parameter controls. Declarative only; nothing executes code.
public enum ParameterBinding: Hashable, Sendable {
    /// Multiplies playback speed (number, 0…10).
    case playbackSpeed
    /// Shows or hides a node (bool).
    case nodeVisible(StableID)
    /// Replaces a material's base colour (color).
    case materialBaseColor(StableID)
    /// Replaces a light's intensity (number).
    case lightIntensity(StableID)

    public var expectedKind: String {
        switch self {
        case .playbackSpeed, .lightIntensity: return "number"
        case .nodeVisible: return "bool"
        case .materialBaseColor: return "color"
        }
    }
}

extension ParameterBinding: Codable {
    private enum Keys: String, CodingKey { case target, id }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let target = try c.decode(String.self, forKey: .target)
        switch target {
        case "playback.speed": self = .playbackSpeed
        case "node.visible": self = .nodeVisible(try c.decode(StableID.self, forKey: .id))
        case "material.baseColor": self = .materialBaseColor(try c.decode(StableID.self, forKey: .id))
        case "light.intensity": self = .lightIntensity(try c.decode(StableID.self, forKey: .id))
        default:
            throw DecodingError.dataCorruptedError(forKey: .target, in: c, debugDescription: "Unsupported parameter target “\(target.prefix(40))”.")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        switch self {
        case .playbackSpeed: try c.encode("playback.speed", forKey: .target)
        case .nodeVisible(let id):
            try c.encode("node.visible", forKey: .target)
            try c.encode(id, forKey: .id)
        case .materialBaseColor(let id):
            try c.encode("material.baseColor", forKey: .target)
            try c.encode(id, forKey: .id)
        case .lightIntensity(let id):
            try c.encode("light.intensity", forKey: .target)
            try c.encode(id, forKey: .id)
        }
    }
}

public struct ExposedParameter: Codable, Hashable, Identifiable, Sendable {
    public var id: StableID
    /// Key used by host applications, e.g. "speed" or "accentColor". Must be a valid identifier.
    public var key: String
    public var displayName: String
    public var binding: ParameterBinding
    public var defaultValue: ParameterValue
    public var minimum: Double?
    public var maximum: Double?

    public init(
        id: StableID = StableID(), key: String, displayName: String, binding: ParameterBinding, defaultValue: ParameterValue,
        minimum: Double? = nil, maximum: Double? = nil
    ) {
        self.id = id
        self.key = key
        self.displayName = displayName
        self.binding = binding
        self.defaultValue = defaultValue
        self.minimum = minimum
        self.maximum = maximum
    }
}

/// What happens when a host application triggers a named event.
public enum EventAction: Hashable, Sendable {
    case play(clipID: StableID, loopMode: LoopMode?, restart: Bool)
    case pause
    case stop
    case seek(time: Double)
    case setParameter(key: String, value: ParameterValue)
}

extension EventAction: Codable {
    private enum Keys: String, CodingKey { case action, clipID, loopMode, restart, time, key, value }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let action = try c.decode(String.self, forKey: .action)
        switch action {
        case "play":
            self = .play(
                clipID: try c.decode(StableID.self, forKey: .clipID),
                loopMode: try c.decodeIfPresent(LoopMode.self, forKey: .loopMode),
                restart: try c.decodeIfPresent(Bool.self, forKey: .restart) ?? true
            )
        case "pause": self = .pause
        case "stop": self = .stop
        case "seek":
            let t = try c.decode(Double.self, forKey: .time)
            guard t.isFinite, t >= 0 else { throw DecodingError.dataCorruptedError(forKey: .time, in: c, debugDescription: "Seek time must be ≥ 0.") }
            self = .seek(time: t)
        case "setParameter":
            self = .setParameter(key: try c.decode(String.self, forKey: .key), value: try c.decode(ParameterValue.self, forKey: .value))
        default:
            throw DecodingError.dataCorruptedError(forKey: .action, in: c, debugDescription: "Unsupported event action “\(action.prefix(40))”.")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        switch self {
        case .play(let clipID, let loopMode, let restart):
            try c.encode("play", forKey: .action)
            try c.encode(clipID, forKey: .clipID)
            try c.encodeIfPresent(loopMode, forKey: .loopMode)
            try c.encode(restart, forKey: .restart)
        case .pause: try c.encode("pause", forKey: .action)
        case .stop: try c.encode("stop", forKey: .action)
        case .seek(let t):
            try c.encode("seek", forKey: .action)
            try c.encode(t, forKey: .time)
        case .setParameter(let key, let value):
            try c.encode("setParameter", forKey: .action)
            try c.encode(key, forKey: .key)
            try c.encode(value, forKey: .value)
        }
    }
}

public struct EventMapping: Codable, Hashable, Identifiable, Sendable {
    public var id: StableID
    /// Event name host applications send, e.g. "tap", "success", "idle".
    public var event: String
    public var actions: [EventAction]

    public init(id: StableID = StableID(), event: String, actions: [EventAction]) {
        self.id = id
        self.event = event
        self.actions = actions
    }
}

public enum NameRules {
    /// Event names and parameter keys: 1–64 characters of [A-Za-z0-9._-].
    public static func isValidKey(_ s: String) -> Bool { StableID.isValid(s) }
}
