import Foundation
import HCGAnimationCore

public enum PlaybackState: String, Equatable, Sendable {
    case stopped, playing, paused, finished
}

/// Time-keeping for one clip: play, pause, stop, seek, loop, ping-pong and speed.
///
/// A pure value type driven by `advance(by:)`, so it behaves identically in the editor, in players,
/// and in tests (where time is advanced manually instead of by a display link).
public struct PlaybackController: Equatable, Sendable {
    public enum Transition: Equatable, Sendable {
        case started
        case paused
        case stopped
        case looped
        case completed
        case seeked(Double)
    }

    public private(set) var state: PlaybackState = .stopped
    public private(set) var time: Double = 0
    public private(set) var direction: Double = 1
    public var duration: Double {
        didSet {
            duration = max(duration, 0)
            time = min(time, duration)
        }
    }
    public var loopMode: LoopMode
    /// Playback rate multiplier (0…10).
    public var speed: Double {
        didSet { speed = speed.isFinite ? min(max(speed, 0), 10) : 1 }
    }

    public init(duration: Double, loopMode: LoopMode = .loop, speed: Double = 1) {
        self.duration = max(duration, 0)
        self.loopMode = loopMode
        self.speed = min(max(speed, 0), 10)
    }

    public var isPlaying: Bool { state == .playing }
    /// Progress through the clip, 0…1.
    public var progress: Double { duration > 0 ? time / duration : 0 }

    @discardableResult
    public mutating func play() -> [Transition] {
        guard state != .playing else { return [] }
        if state == .finished || (state == .stopped && time >= duration) {
            time = 0
            direction = 1
        }
        state = .playing
        return [.started]
    }

    @discardableResult
    public mutating func pause() -> [Transition] {
        guard state == .playing else { return [] }
        state = .paused
        return [.paused]
    }

    @discardableResult
    public mutating func togglePlayPause() -> [Transition] {
        state == .playing ? pause() : play()
    }

    @discardableResult
    public mutating func stop() -> [Transition] {
        let changed = state != .stopped || time != 0
        state = .stopped
        time = 0
        direction = 1
        return changed ? [.stopped] : []
    }

    /// Moves the playhead. Playing continues from the new time; a finished clip becomes paused.
    @discardableResult
    public mutating func seek(to t: Double) -> [Transition] {
        guard t.isFinite else { return [] }
        time = min(max(t, 0), duration)
        if state == .finished { state = .paused }
        return [.seeked(time)]
    }

    /// Restarts from the beginning and plays.
    @discardableResult
    public mutating func restart() -> [Transition] {
        time = 0
        direction = 1
        state = .playing
        return [.started]
    }

    /// Advances time by `dt` seconds of wall-clock time (scaled by `speed`).
    @discardableResult
    public mutating func advance(by dt: Double) -> [Transition] {
        guard state == .playing, dt.isFinite, dt > 0 else { return [] }
        guard duration > 0 else {
            if loopMode == .once {
                state = .finished
                return [.completed]
            }
            return []
        }
        var t = time + direction * dt * speed
        var transitions: [Transition] = []
        switch loopMode {
        case .once:
            if t >= duration {
                t = duration
                state = .finished
                transitions.append(.completed)
            }
        case .loop:
            if t >= duration {
                t = t.truncatingRemainder(dividingBy: duration)
                transitions.append(.looped)
            }
        case .pingPong:
            var bounces = 0
            while (t > duration || t < 0) && bounces < 1000 {
                if t > duration {
                    t = 2 * duration - t
                    direction = -1
                } else {
                    t = -t
                    direction = 1
                    transitions.append(.looped)
                }
                bounces += 1
            }
            t = min(max(t, 0), duration)
        }
        time = t
        return transitions
    }
}
