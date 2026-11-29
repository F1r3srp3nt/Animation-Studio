import XCTest
@testable import HCGAnimationCore

final class InterpolationTests: XCTestCase {
    func track(_ keys: [(Double, Double, KeyInterpolation)]) -> TransformTrack {
        TransformTrack(nodeID: "n", property: .position, keyframes: keys.map { TransformKeyframe(time: $0.0, value: Vec3($0.1, 0, 0), interpolation: $0.2) })
    }

    func testLinearMidpointAndClampingOutsideRange() {
        let t = track([(1, 0, .linear), (3, 10, .linear)])
        XCTAssertEqual(t.value(at: 2)!.x, 5, accuracy: 1e-12)
        XCTAssertEqual(t.value(at: 1.5)!.x, 2.5, accuracy: 1e-12)
        XCTAssertEqual(t.value(at: 0)!.x, 0, "before the first key the first value holds")
        XCTAssertEqual(t.value(at: 99)!.x, 10, "after the last key the last value holds")
    }

    func testStepHoldsUntilNextKey() {
        let t = track([(0, 1, .step), (1, 5, .linear)])
        XCTAssertEqual(t.value(at: 0.999)!.x, 1)
        XCTAssertEqual(t.value(at: 1)!.x, 5)
    }

    func testEaseInOutIsSmoothstep() {
        let t = track([(0, 0, .easeInOut), (1, 1, .linear)])
        XCTAssertEqual(t.value(at: 0.25)!.x, 0.15625, accuracy: 1e-12)
        XCTAssertEqual(t.value(at: 0.5)!.x, 0.5, accuracy: 1e-12)
        XCTAssertEqual(t.value(at: 0.75)!.x, 0.84375, accuracy: 1e-12)
    }

    func testInterpolationModeBelongsToTheOutgoingKey() {
        let t = track([(0, 0, .linear), (1, 10, .step), (2, 20, .linear)])
        XCTAssertEqual(t.value(at: 0.5)!.x, 5, accuracy: 1e-12)
        XCTAssertEqual(t.value(at: 1.5)!.x, 10, accuracy: 1e-12)
    }

    func testManyKeysUseCorrectSegment() {
        let keys = (0..<100).map { (Double($0), Double($0 * 2), KeyInterpolation.linear) }
        let t = track(keys)
        XCTAssertEqual(t.value(at: 57.5)!.x, 115, accuracy: 1e-9)
    }

    func testUpsertReplacesKeyAtSameTimeAndKeepsOrder() {
        var t = track([(2, 2, .linear), (0, 0, .linear)])
        XCTAssertEqual(t.keyframes.map(\.time), [0, 2])
        let originalID = t.keyframes[1].id
        let id = t.upsert(TransformKeyframe(time: 2, value: Vec3(7, 0, 0)))
        XCTAssertEqual(id, originalID)
        XCTAssertEqual(t.keyframes.count, 2)
        XCTAssertEqual(t.keyframes[1].value.x, 7)
        t.upsert(TransformKeyframe(time: 1, value: Vec3(1, 0, 0)))
        XCTAssertEqual(t.keyframes.map(\.time), [0, 1, 2])
    }

    func testMoveRefusesCollisionAndResorts() {
        var t = track([(0, 0, .linear), (1, 1, .linear), (2, 2, .linear)])
        let first = t.keyframes[0].id
        XCTAssertFalse(t.moveKeyframe(id: first, to: 1))
        XCTAssertTrue(t.moveKeyframe(id: first, to: 3))
        XCTAssertEqual(t.keyframes.map(\.time), [1, 2, 3])
        XCTAssertEqual(t.keyframes.last?.id, first)
    }

    func testDecodingRejectsDuplicateKeyTimes() throws {
        let json = #"{"id":"t","nodeID":"n","property":"position","keyframes":[{"id":"a","time":1,"value":[0,0,0],"interpolation":"linear"},{"id":"b","time":1,"value":[1,0,0],"interpolation":"linear"}]}"#
        XCTAssertThrowsError(try JSONDecoder().decode(TransformTrack.self, from: Data(json.utf8)))
    }

    func testDecodingSortsKeys() throws {
        let json = #"{"id":"t","nodeID":"n","property":"scale","keyframes":[{"id":"b","time":2,"value":[2,2,2],"interpolation":"linear"},{"id":"a","time":0,"value":[0,0,0],"interpolation":"linear"}]}"#
        let t = try JSONDecoder().decode(TransformTrack.self, from: Data(json.utf8))
        XCTAssertEqual(t.keyframes.map(\.id), ["a", "b"])
        XCTAssertEqual(t.value(at: 1)!.y, 1, accuracy: 1e-12)
    }
}

final class EvaluationTests: XCTestCase {
    func testHierarchyComposesWorldTransforms() {
        let parent = SceneNode(id: "p", name: "P", transform: Transform(position: Vec3(1, 0, 0), rotation: Vec3(0, 90, 0)), content: .group)
        let child = SceneNode(id: "c", name: "C", parentID: "p", transform: Transform(position: Vec3(0, 0, -2)), content: .mesh(.cube))
        let scene = AnimationScene(name: "S", nodes: [child, parent])
        let pose = SceneEvaluator.evaluate(scene, clip: nil, time: 0)
        // Rotating (0,0,-2) by +90° about Y gives (-2,0,0); then translate by (1,0,0).
        XCTAssertTrue(pose.world("c").translation.isApproximatelyEqual(to: Vec3(-1, 0, 0), tolerance: 1e-9), "\(pose.world("c").translation)")
        XCTAssertEqual(SceneEvaluator.hierarchyOrder(scene).map(\.id), ["p", "c"])
    }

    func testParentCycleDoesNotHangAndIsReported() {
        let a = SceneNode(id: "a", name: "A", parentID: "b", content: .group)
        let b = SceneNode(id: "b", name: "B", parentID: "a", content: .group)
        let scene = AnimationScene(name: "S", nodes: [a, b])
        XCTAssertEqual(SceneEvaluator.hierarchyOrder(scene).count, 2)
        XCTAssertFalse(SceneValidator.problems(in: scene, materials: []).isEmpty)
    }

    func testAnimatedTracksOverrideBaseValues() {
        let node = SceneNode(id: "n", name: "N", transform: Transform(position: Vec3(5, 5, 5)), content: .mesh(.cube))
        let clip = AnimationClip(name: "C", duration: 2, tracks: [
            TransformTrack(nodeID: "n", property: .position, keyframes: [TransformKeyframe(time: 0, value: .zero), TransformKeyframe(time: 2, value: Vec3(2, 0, 0))]),
        ])
        let scene = AnimationScene(name: "S", nodes: [node], clips: [clip])
        let pose = SceneEvaluator.evaluate(scene, clip: clip, time: 1)
        XCTAssertEqual(pose.localTransforms["n"]!.position, Vec3(1, 0, 0))
        XCTAssertEqual(pose.localTransforms["n"]!.scale, .one, "unanimated properties keep their base value")
        XCTAssertEqual(SceneEvaluator.evaluate(scene, clip: nil, time: 1).localTransforms["n"]!.position, Vec3(5, 5, 5))
    }

    func testParametersOverrideVisibilityColourAndHideChildren() {
        let mat = SurfaceMaterial(id: "m", name: "M", baseColor: .white)
        let parent = SceneNode(id: "p", name: "P", content: .group)
        let child = SceneNode(id: "c", name: "C", parentID: "p", content: .mesh(.sphere), materialID: "m")
        let scene = AnimationScene(name: "S", nodes: [parent, child], parameters: [
            ExposedParameter(key: "show", displayName: "Show", binding: .nodeVisible("p"), defaultValue: .bool(true)),
            ExposedParameter(key: "tint", displayName: "Tint", binding: .materialBaseColor("m"), defaultValue: .color(.white)),
        ])
        XCTAssertTrue(SceneValidator.problems(in: scene, materials: [mat]).isEmpty)
        let hidden = SceneEvaluator.evaluate(scene, clip: nil, time: 0, parameters: ["show": .bool(false), "tint": .color(.black)])
        XCTAssertFalse(hidden.isVisible("c"))
        XCTAssertEqual(hidden.materialBaseColorOverrides["m"], .black)
    }

    func testValidatorFindsBrokenReferences() {
        let scene = AnimationScene(
            name: "S", nodes: [SceneNode(id: "n", name: "N", content: .mesh(.cube), materialID: "missing")],
            clips: [AnimationClip(id: "c", name: "C", tracks: [TransformTrack(nodeID: "ghost", property: .position)])],
            eventMappings: [EventMapping(event: "go", actions: [.play(clipID: "nope", loopMode: nil, restart: true)])]
        )
        let problems = SceneValidator.problems(in: scene, materials: [])
        XCTAssertTrue(problems.contains { $0.contains("missing material") })
        XCTAssertTrue(problems.contains { $0.contains("missing node") })
        XCTAssertTrue(problems.contains { $0.contains("missing clip") })
    }

    func testSampleProjectIsConsistent() {
        let doc = SampleContent.orbitSample()
        for s in doc.scenes { XCTAssertEqual(SceneValidator.problems(in: s, materials: doc.materials), []) }
        XCTAssertTrue(Set(doc.requiredFeatures).isSubset(of: Feature.supported))
    }
}

final class MathAndPickingTests: XCTestCase {
    func testInverseRoundTrip() {
        let m = Transform(position: Vec3(1, 2, 3), rotation: Vec3(10, 20, 30), scale: Vec3(2, 0.5, 1.5)).matrix
        let p = Vec3(0.3, -0.7, 4)
        XCTAssertTrue(m.inverse!.transformPoint(m.transformPoint(p)).isApproximatelyEqual(to: p, tolerance: 1e-9))
        XCTAssertNil(Mat4.scale(Vec3(0, 1, 1)).inverse)
    }

    func testCameraRayThroughCentreLooksForward() {
        let cam = CameraView(eye: Vec3(0, 0, 10), target: .zero, up: .up, fieldOfView: 60, near: 0.1, far: 100)
        let r = cam.ray(throughX: 50, y: 50, viewWidth: 100, viewHeight: 100)
        XCTAssertTrue(r.direction.isApproximatelyEqual(to: Vec3(0, 0, -1), tolerance: 1e-9))
        let top = cam.ray(throughX: 50, y: 0, viewWidth: 100, viewHeight: 100)
        XCTAssertGreaterThan(top.direction.y, 0, "top of the view points up")
    }

    func testProjectionMapsNearAndFarToMetalDepthRange() {
        let p = Mat4.perspective(fovYRadians: 1, aspect: 1, near: 1, far: 10)
        func depth(_ z: Double) -> Double {
            let clipZ = p[2, 2] * z + p[3, 2]
            let clipW = p[2, 3] * z + p[3, 3]
            return clipZ / clipW
        }
        XCTAssertEqual(depth(-1), 0, accuracy: 1e-9)
        XCTAssertEqual(depth(-10), 1, accuracy: 1e-9)
    }

    func testPickingChoosesNearestVisibleNode() {
        let near = SceneNode(id: "near", name: "Near", transform: Transform(position: Vec3(0, 0, 2)), content: .mesh(.cube))
        let far = SceneNode(id: "far", name: "Far", transform: Transform(position: Vec3(0, 0, -2)), content: .mesh(.sphere))
        var scene = AnimationScene(name: "S", nodes: [far, near])
        let ray = Ray(origin: Vec3(0, 0, 10), direction: Vec3(0, 0, -1))
        XCTAssertEqual(Picker.pick(ray: ray, scene: scene, pose: SceneEvaluator.evaluate(scene, clip: nil, time: 0)), "near")
        scene.nodes[1].visible = false
        XCTAssertEqual(Picker.pick(ray: ray, scene: scene, pose: SceneEvaluator.evaluate(scene, clip: nil, time: 0)), "far")
        let miss = Ray(origin: Vec3(5, 5, 10), direction: Vec3(0, 0, -1))
        XCTAssertNil(Picker.pick(ray: miss, scene: scene, pose: SceneEvaluator.evaluate(scene, clip: nil, time: 0)))
    }

    func testPickingRespectsScaleAndGizmos() {
        let big = SceneNode(id: "big", name: "Big", transform: Transform(scale: Vec3(4, 1, 1)), content: .mesh(.cube))
        let cam = SceneNode(id: "cam", name: "Cam", transform: Transform(position: Vec3(0, 3, 0)), content: .camera(CameraSettings()))
        let scene = AnimationScene(name: "S", nodes: [big, cam])
        let pose = SceneEvaluator.evaluate(scene, clip: nil, time: 0)
        XCTAssertEqual(Picker.pick(ray: Ray(origin: Vec3(1.8, 0, 10), direction: Vec3(0, 0, -1)), scene: scene, pose: pose), "big")
        let camRay = Ray(origin: Vec3(0, 3, 10), direction: Vec3(0, 0, -1))
        XCTAssertEqual(Picker.pick(ray: camRay, scene: scene, pose: pose, includeEditorGizmos: true), "cam")
        XCTAssertNil(Picker.pick(ray: camRay, scene: scene, pose: pose, includeEditorGizmos: false))
    }

    func testRenderFrameIncludesGizmosAndSelectionOnlyInEditor() {
        let doc = SampleContent.orbitSample()
        let scene = doc.activeScene
        let pose = SceneEvaluator.evaluate(scene, clip: nil, time: 0)
        let cam = RenderFrameBuilder.playerCamera(scene: scene, pose: pose)
        let player = RenderFrameBuilder.build(scene: scene, materials: doc.materials, pose: pose, camera: cam, aspect: 1.6, options: .player)
        XCTAssertEqual(player.items.count, 3, "floor, cube and sphere")
        XCTAssertTrue(player.lines.isEmpty)
        XCTAssertEqual(player.lights.count, 2)
        let editor = RenderFrameBuilder.build(scene: scene, materials: doc.materials, pose: pose, camera: cam, aspect: 1.6, options: .editor(selection: "node-cube"))
        XCTAssertEqual(editor.items.count, 6, "plus camera and two light gizmos")
        XCTAssertTrue(editor.items.contains { $0.nodeID == "node-cube" && $0.highlighted })
        XCTAssertGreaterThan(editor.lines.count, 24)
    }

    func testMeshesAreWellFormed() {
        for kind in [MeshKind.primitive(.cube), .primitive(.sphere), .primitive(.plane), .cameraGizmo, .lightGizmo] {
            let m = MeshFactory.mesh(for: kind)
            XCTAssertEqual(m.indices.count % 3, 0)
            XCTAssertTrue(m.indices.allSatisfy { Int($0) < m.vertexCount }, "\(kind)")
        }
        XCTAssertEqual(MeshFactory.cube().indices.count, 36)
    }

    func testSHA256KnownVectors() {
        XCTAssertEqual(ContentHash.hex(Data()), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        XCTAssertEqual(ContentHash.hex(Data("abc".utf8)), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(
            ContentHash.hex(Data("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq".utf8)),
            "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1"
        )
        var h = SHA256Hasher()
        for _ in 0..<1000 { h.update(Data(repeating: 0x61, count: 1000)) }
        XCTAssertEqual(h.finalize().map { String(format: "%02x", $0) }.joined(), "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0")
    }
}
