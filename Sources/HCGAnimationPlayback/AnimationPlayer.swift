import Foundation
import HCGAnimationCore
import HCGAnimationPackage

/// Events a host application receives from an `AnimationPlayer`.
public enum AnimationPlayerEvent: Equatable, Sendable {
    case started(clipID: StableID)
    case paused(clipID: StableID)
    case stopped(clipID: StableID)
    /// A looping clip wrapped around (or a ping-pong clip returned to its start).
    case looped(clipID: StableID)
    /// A clip playing once reached its end.
    case completed(clipID: StableID)
    case seeked(time: Double)
    case parameterChanged(key: String, value: ParameterValue)
    case eventTriggered(name: String)
    case error(AnimationPlayerError)
}

public enum AnimationPlayerError: Error, Equatable, Sendable, LocalizedError {
    case unknownClip(String)
    case unknownEvent(String)
    case unknownParameter(String)
    case wrongParameterType(key: String, expected: String, received: String)
    case valueOutOfRange(key: String)

    public var errorDescription: String? {
        switch self {
        case .unknownClip(let c): return "This package has no clip named “\(c)”."
        case .unknownEvent(let e): return "This package does not respond to the event “\(e)”."
        case .unknownParameter(let k): return "This package has no parameter “\(k)”."
        case .wrongParameterType(let k, let expected, let received): return "Parameter “\(k)” needs a \(expected) value, not a \(received)."
        case .valueOutOfRange(let k): return "The value for “\(k)” is outside its allowed range."
        }
    }
}

/// The embeddable playback API for HCG applications.
///
/// ```swift
/// let player = try AnimationPlayer(contentsOf: packageURL)
/// player.onEvent = { event in if case .completed = event { … } }
/// try player.trigger("tap")                       // named event → mapped actions
/// try player.setParameter("speed", .number(1.5))
/// player.update(deltaTime: 1 / 60)                // call once per frame (the Metal view does this)
/// let frame = player.renderFrame(aspect: 16 / 9)  // what to draw
/// ```
///
/// All methods must be called from the same thread (normally the main thread).
public final class AnimationPlayer {
    public static var engineVersion: Int { PackageManifest.engineVersion }

    public let package: LoadedPackage
    public private(set) var currentClipID: StableID?
    public private(set) var controller: PlaybackController
    public private(set) var parameterValues: [String: ParameterValue]
    public var onEvent: ((AnimationPlayerEvent) -> Void)?
    /// Longest step `update(deltaTime:)` applies at once, so a stalled frame does not jump the animation.
    public var maximumFrameDelta: Double = 0.25

    public var scene: AnimationScene { package.scene }
    public var manifest: PackageManifest { package.manifest }
    public var currentClip: AnimationClip? { currentClipID.flatMap { scene.clip($0) } }
    public var state: PlaybackState { controller.state }
    public var time: Double { controller.time }
    public var duration: Double { controller.duration }
    public var loopMode: LoopMode { controller.loopMode }
    public var clips: [AnimationClip] { scene.clips }
    public var parameters: [ExposedParameter] { scene.parameters }
    public var eventNames: [String] { scene.eventMappings.map(\.event) }

    /// Loads and fully validates a package, then prepares its default clip (autoplaying if requested).
    public convenience init(contentsOf url: URL, limits: PackageLimits = .standard) throws {
        self.init(package: try PackageLoader(limits: limits).load(from: url))
    }

    public init(package: LoadedPackage) {
        self.package = package
        let playback = package.manifest.playback
        let clip = playback.defaultClipID.flatMap { package.scene.clip($0) } ?? package.scene.clips.first
        currentClipID = clip?.id
        controller = PlaybackController(duration: clip?.duration ?? 0, loopMode: playback.loopMode, speed: playback.speed)
        parameterValues = Dictionary(package.scene.parameters.map { ($0.key, $0.defaultValue) }, uniquingKeysWith: { a, _ in a })
        applySpeed()
        if playback.autoplay && clip != nil { controller.play() }
    }

    // MARK: Transport

    /// Plays the current clip, or switches to `clipID` first.
    public func play(clipID: StableID? = nil, loopMode: LoopMode? = nil, restart: Bool = false) throws {
        if let clipID {
            guard let clip = scene.clip(clipID) else { try fail(.unknownClip(clipID.rawValue)) }
            if clipID != currentClipID {
                currentClipID = clip.id
                controller.duration = clip.duration
                controller.stop()
            }
        }
        if let loopMode { controller.loopMode = loopMode }
        guard currentClipID != nil else { try fail(.unknownClip("(none)")) }
        let transitions = restart ? controller.restart() : controller.play()
        emit(transitions)
    }

    /// Plays a clip by its display name.
    public func play(clipNamed name: String, loopMode: LoopMode? = nil, restart: Bool = true) throws {
        guard let clip = scene.clips.first(where: { $0.name == name }) else { try fail(.unknownClip(name)) }
        try play(clipID: clip.id, loopMode: loopMode, restart: restart)
    }

    public func pause() { emit(controller.pause()) }
    public func stop() { emit(controller.stop()) }
    public func togglePlayPause() { emit(controller.togglePlayPause()) }
    public func seek(to time: Double) { emit(controller.seek(to: time)) }
    public func setLoopMode(_ mode: LoopMode) { controller.loopMode = mode }

    /// Advances playback; call once per rendered frame with the elapsed time in seconds.
    public func update(deltaTime: Double) {
        emit(controller.advance(by: min(max(deltaTime, 0), maximumFrameDelta)))
    }

    // MARK: Parameters

    public func setParameter(_ key: String, _ value: ParameterValue) throws {
        guard let p = parameters.first(where: { $0.key == key }) else { try fail(.unknownParameter(key)) }
        guard p.binding.expectedKind == value.kindName else {
            try fail(.wrongParameterType(key: key, expected: p.binding.expectedKind, received: value.kindName))
        }
        if case .number(let v) = value {
            if let lo = p.minimum, v < lo { try fail(.valueOutOfRange(key: key)) }
            if let hi = p.maximum, v > hi { try fail(.valueOutOfRange(key: key)) }
            if case .playbackSpeed = p.binding, !(v >= 0 && v <= 10) { try fail(.valueOutOfRange(key: key)) }
        }
        parameterValues[key] = value
        applySpeed()
        onEvent?(.parameterChanged(key: key, value: value))
    }

    public func resetParameters() {
        for p in parameters { try? setParameter(p.key, p.defaultValue) }
    }

    private func applySpeed() {
        var speed = manifest.playback.speed
        for p in parameters {
            if case .playbackSpeed = p.binding, case .number(let v)? = parameterValues[p.key] { speed *= v }
        }
        controller.speed = speed
    }

    // MARK: Events

    /// Runs the actions mapped to a named event (declarative; see `EventAction`).
    public func trigger(_ event: String) throws {
        guard let mapping = scene.eventMappings.first(where: { $0.event == event }) else { try fail(.unknownEvent(event)) }
        onEvent?(.eventTriggered(name: event))
        for action in mapping.actions {
            switch action {
            case .play(let clipID, let loopMode, let restart): try play(clipID: clipID, loopMode: loopMode, restart: restart)
            case .pause: pause()
            case .stop: stop()
            case .seek(let t): seek(to: t)
            case .setParameter(let key, let value): try setParameter(key, value)
            }
        }
    }

    // MARK: Output

    public func pose() -> ScenePose {
        SceneEvaluator.evaluate(scene, clip: currentClip, time: controller.time, parameters: parameterValues)
    }

    public func renderFrame(aspect: Double, options: RenderOptions = .player) -> RenderFrame {
        let pose = pose()
        let camera = RenderFrameBuilder.playerCamera(scene: scene, pose: pose)
        return RenderFrameBuilder.build(scene: scene, materials: package.materials, pose: pose, camera: camera, aspect: aspect, options: options)
    }

    // MARK: Private

    private func fail(_ error: AnimationPlayerError) throws -> Never {
        onEvent?(.error(error))
        throw error
    }

    private func emit(_ transitions: [PlaybackController.Transition]) {
        guard let onEvent, let clip = currentClipID else { return }
        for t in transitions {
            switch t {
            case .started: onEvent(.started(clipID: clip))
            case .paused: onEvent(.paused(clipID: clip))
            case .stopped: onEvent(.stopped(clipID: clip))
            case .looped: onEvent(.looped(clipID: clip))
            case .completed: onEvent(.completed(clipID: clip))
            case .seeked(let time): onEvent(.seeked(time: time))
            }
        }
    }
}
