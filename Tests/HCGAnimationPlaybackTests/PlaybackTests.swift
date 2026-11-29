import XCTest
@testable import HCGAnimationCore
@testable import HCGAnimationPackage
@testable import HCGAnimationPlayback

final class PlaybackControllerTests: XCTestCase {
    func testPlayPauseStopSeek() {
        var c = PlaybackController(duration: 2, loopMode: .loop)
        XCTAssertEqual(c.state, .stopped)
        XCTAssertEqual(c.advance(by: 1), [], "stopped clips do not advance")
        XCTAssertEqual(c.play(), [.started])
        XCTAssertEqual(c.play(), [], "play while playing is a no-op")
        c.advance(by: 0.5)
        XCTAssertEqual(c.time, 0.5, accuracy: 1e-12)
        XCTAssertEqual(c.pause(), [.paused])
        c.advance(by: 1)
        XCTAssertEqual(c.time, 0.5, accuracy: 1e-12, "paused clips do not advance")
        XCTAssertEqual(c.seek(to: 1.25), [.seeked(1.25)])
        XCTAssertEqual(c.state, .paused)
        c.seek(to: 99)
        XCTAssertEqual(c.time, 2, "seek clamps to the duration")
        c.seek(to: -3)
        XCTAssertEqual(c.time, 0)
        c.play()
        c.advance(by: 0.3)
        XCTAssertEqual(c.stop(), [.stopped])
        XCTAssertEqual(c.time, 0)
        XCTAssertEqual(c.state, .stopped)
    }

    func testOnceCompletesAndReplayRestarts() {
        var c = PlaybackController(duration: 1, loopMode: .once)
        c.play()
        XCTAssertEqual(c.advance(by: 0.6), [])
        XCTAssertEqual(c.advance(by: 0.6), [.completed])
        XCTAssertEqual(c.state, .finished)
        XCTAssertEqual(c.time, 1)
        XCTAssertEqual(c.advance(by: 0.6), [])
        c.play()
        XCTAssertEqual(c.time, 0, "playing a finished clip restarts it")
        XCTAssertEqual(c.state, .playing)
    }

    func testLoopWrapsAroundIncludingLargeSteps() {
        var c = PlaybackController(duration: 2, loopMode: .loop)
        c.play()
        XCTAssertEqual(c.advance(by: 2.5), [.looped])
        XCTAssertEqual(c.time, 0.5, accuracy: 1e-12)
        c.advance(by: 7.25)
        XCTAssertEqual(c.time, 1.75, accuracy: 1e-9)
        XCTAssertEqual(c.state, .playing)
    }

    func testPingPongReversesDirection() {
        var c = PlaybackController(duration: 2, loopMode: .pingPong)
        c.play()
        c.advance(by: 2.5)
        XCTAssertEqual(c.time, 1.5, accuracy: 1e-12)
        XCTAssertEqual(c.direction, -1)
        XCTAssertEqual(c.advance(by: 2), [.looped])
        XCTAssertEqual(c.time, 0.5, accuracy: 1e-12)
        XCTAssertEqual(c.direction, 1)
    }

    func testSpeedScalesTimeAndIsClamped() {
        var c = PlaybackController(duration: 10, loopMode: .once, speed: 2)
        c.play()
        c.advance(by: 1)
        XCTAssertEqual(c.time, 2, accuracy: 1e-12)
        c.speed = 50
        XCTAssertEqual(c.speed, 10)
        c.speed = .nan
        XCTAssertEqual(c.speed, 1)
    }

    func testZeroDurationOnceCompletesImmediately() {
        var c = PlaybackController(duration: 0, loopMode: .once)
        c.play()
        XCTAssertEqual(c.advance(by: 0.1), [.completed])
    }
}

final class AnimationPlayerTests: XCTestCase {
    var dir: URL!
    var packageURL: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("hcganim-play-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        packageURL = try PackageExporter().export(SampleContent.orbitSample(), version: SemanticVersion(1, 0, 0), projectBundle: nil, to: dir).packageURL
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    func testLoadsPackageAndAutoplaysDefaultClip() throws {
        let player = try AnimationPlayer(contentsOf: packageURL)
        XCTAssertEqual(player.currentClip?.name, "Idle Orbit")
        XCTAssertEqual(player.state, .playing)
        XCTAssertEqual(player.loopMode, .loop)
        XCTAssertEqual(player.eventNames, ["tap", "idle", "success"])
        player.update(deltaTime: 0.1)
        XCTAssertEqual(player.time, 0.1, accuracy: 1e-12)
    }

    func testTriggerPlaysMappedClipAndReportsCompletion() throws {
        let player = try AnimationPlayer(contentsOf: packageURL)
        var events: [AnimationPlayerEvent] = []
        player.onEvent = { events.append($0) }
        try player.trigger("tap")
        XCTAssertEqual(player.currentClip?.name, "Intro")
        XCTAssertEqual(player.loopMode, .once)
        XCTAssertEqual(events, [.eventTriggered(name: "tap"), .started(clipID: "clip-intro")])
        for _ in 0..<90 { player.update(deltaTime: 1.0 / 30) }
        XCTAssertEqual(player.state, .finished)
        XCTAssertEqual(events.last, .completed(clipID: "clip-intro"))
        XCTAssertEqual(events.filter { if case .completed = $0 { return true } else { return false } }.count, 1)
        // The pose at the end matches the clip's last keyframe.
        XCTAssertTrue(player.pose().localTransforms["node-cube"]!.position.isApproximatelyEqual(to: Vec3(0, 0.5, 0)))
    }

    func testIdleEventDoesNotRestartWhenAlreadyPlaying() throws {
        let player = try AnimationPlayer(contentsOf: packageURL)
        player.update(deltaTime: 0.2)
        try player.trigger("idle")
        XCTAssertEqual(player.time, 0.2, accuracy: 1e-12)
    }

    func testEventSetsParameterThenPlays() throws {
        let player = try AnimationPlayer(contentsOf: packageURL)
        try player.trigger("success")
        let frame = player.renderFrame(aspect: 1.5)
        let cube = try XCTUnwrap(frame.items.first { $0.nodeID == "node-cube" })
        XCTAssertEqual(cube.baseColor, ColorRGBA(0.36, 0.8, 0.56))
        XCTAssertEqual(player.currentClip?.name, "Intro")
    }

    func testParametersAreTypeCheckedAndRangeChecked() throws {
        let player = try AnimationPlayer(contentsOf: packageURL)
        var errors: [AnimationPlayerError] = []
        player.onEvent = { if case .error(let e) = $0 { errors.append(e) } }
        XCTAssertThrowsError(try player.setParameter("speed", .bool(true)))
        XCTAssertThrowsError(try player.setParameter("speed", .number(40)))
        XCTAssertThrowsError(try player.setParameter("nope", .number(1)))
        XCTAssertThrowsError(try player.trigger("explode"))
        XCTAssertThrowsError(try player.play(clipNamed: "Missing"))
        XCTAssertEqual(errors, [
            .wrongParameterType(key: "speed", expected: "number", received: "bool"),
            .valueOutOfRange(key: "speed"),
            .unknownParameter("nope"),
            .unknownEvent("explode"),
            .unknownClip("Missing"),
        ])

        try player.setParameter("speed", .number(2))
        let before = player.time
        player.update(deltaTime: 0.1)
        XCTAssertEqual(player.time - before, 0.2, accuracy: 1e-12)

        try player.setParameter("showSphere", .bool(false))
        XCTAssertFalse(player.pose().isVisible("node-sphere"))
        XCTAssertFalse(player.renderFrame(aspect: 1).items.contains { $0.nodeID == "node-sphere" })
        player.resetParameters()
        XCTAssertTrue(player.pose().isVisible("node-sphere"))
    }

    func testTransportControlsEmitEvents() throws {
        let player = try AnimationPlayer(contentsOf: packageURL)
        var events: [AnimationPlayerEvent] = []
        player.onEvent = { events.append($0) }
        player.pause()
        player.seek(to: 1)
        try player.play()
        player.stop()
        XCTAssertEqual(events, [.paused(clipID: "clip-idle"), .seeked(time: 1), .started(clipID: "clip-idle"), .stopped(clipID: "clip-idle")])
        player.setLoopMode(.once)
        try player.play()
        for _ in 0..<20 { player.update(deltaTime: 0.25) }
        XCTAssertEqual(events.last, .completed(clipID: "clip-idle"))
    }

    func testLargeFrameDeltasAreCapped() throws {
        let player = try AnimationPlayer(contentsOf: packageURL)
        player.update(deltaTime: 5)
        XCTAssertEqual(player.time, 0.25, accuracy: 1e-12)
    }

    func testPlayerUsesSceneCamera() throws {
        let player = try AnimationPlayer(contentsOf: packageURL)
        let frame = player.renderFrame(aspect: 16.0 / 9.0)
        XCTAssertTrue(frame.cameraPosition.isApproximatelyEqual(to: Vec3(0, 2.6, 7.5)))
        XCTAssertEqual(frame.lights.count, 2)
    }
}
