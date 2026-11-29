import XCTest
@testable import HCGAnimationCore

func makeTempDirectory(_ name: String = #function) throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("hcganim-tests-\(UUID().uuidString.prefix(8))-\(SafePath.sanitizeFileName(name))")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

final class EditorSessionTests: XCTestCase {
    func newSession() -> EditorSession {
        EditorSession(document: SampleContent.newProject(named: "Test"), bundleURL: nil, isSaved: true)
    }

    func testAddNodesSelectsThemAndUndoRedo() {
        let s = newSession()
        let cube = s.addNode(.cube)
        let sphere = s.addNode(.sphere)
        s.addNode(.camera)
        s.addNode(.directionalLight)
        XCTAssertEqual(s.scene.nodes.map(\.name), ["Cube", "Sphere", "Camera", "Directional Light"])
        XCTAssertEqual(s.selection, s.scene.nodes.last?.id)
        XCTAssertEqual(s.undoLabel, "Add Directional Light")
        s.undo(); s.undo()
        XCTAssertEqual(s.scene.nodes.map(\.id), [cube, sphere])
        XCTAssertNil(s.selection, "selection of an undone node is cleared")
        s.redo()
        XCTAssertEqual(s.scene.nodes.count, 3)
        s.addNode(.cube)
        XCTAssertFalse(s.canRedo, "a new edit clears the redo stack")
        XCTAssertEqual(s.scene.nodes.last?.name, "Cube 2")
    }

    func testDirtyStateFollowsSavedSnapshotThroughUndo() {
        let s = newSession()
        XCTAssertFalse(s.isDirty)
        s.addNode(.cube)
        XCTAssertTrue(s.isDirty)
        s.undo()
        XCTAssertFalse(s.isDirty, "undoing back to the saved state is clean")
        let unsaved = EditorSession(document: SampleContent.newProject(named: "U"), bundleURL: nil, isSaved: false)
        XCTAssertTrue(unsaved.isDirty)
    }

    func testCoalescedEditsFormOneUndoStep() {
        let s = newSession()
        var now = Date(timeIntervalSince1970: 1000)
        s.clock = { now }
        let cube = s.addNode(.cube)
        for x in stride(from: 0.1, through: 1.0, by: 0.1) {
            now += 0.05
            s.setTransform(cube, .position, to: Vec3(x, 0.5, 0), coalescingKey: "drag-x")
        }
        XCTAssertEqual(s.history.undoStack.count, 2)
        s.undo()
        XCTAssertEqual(s.scene.node(cube)!.transform.position, Vec3(0, 0.5, 0))
        now += 5
        s.setTransform(cube, .position, to: Vec3(3, 0, 0), coalescingKey: "drag-x")
        s.setTransform(cube, .position, to: Vec3(4, 0, 0), coalescingKey: "drag-y")
        XCTAssertEqual(s.history.undoStack.count, 3, "different keys do not merge")
    }

    func testTransformEditsChangeBaseUntilAnimatedThenRecordKeys() {
        let s = newSession()
        let cube = s.addNode(.cube)
        s.currentTime = 1.01
        XCTAssertEqual(s.setTransform(cube, .position, to: Vec3(1, 1, 1)), .baseValueChanged)
        XCTAssertNil(s.activeClip!.track(for: cube, .position))

        s.autoKey = true
        XCTAssertEqual(s.setTransform(cube, .position, to: Vec3(2, 2, 2)), .keyframeRecorded(time: 1.0), "snapped to 30 fps")
        s.autoKey = false
        s.currentTime = 2
        // The property is animated now, so edits record keys even without Auto Key.
        XCTAssertEqual(s.setTransform(cube, .position, to: Vec3(4, 4, 4)), .keyframeRecorded(time: 2))
        XCTAssertEqual(s.activeClip!.track(for: cube, .position)!.keyframes.map(\.time), [1, 2])
        XCTAssertEqual(s.scene.node(cube)!.transform.position, Vec3(1, 1, 1), "base value untouched by keyed edits")
        s.currentTime = 1.5
        XCTAssertEqual(s.evaluatedTransform(cube)!.position, Vec3(3, 3, 3))
        // Rotation is not animated, so it is still a base edit.
        XCTAssertEqual(s.setTransform(cube, .rotation, to: Vec3(0, 45, 0)), .baseValueChanged)
    }

    func testKeyAllPropertiesAndKeyframeEditing() throws {
        let s = newSession()
        let cube = s.addNode(.cube)
        s.currentTime = 0
        XCTAssertTrue(s.keyAllProperties(cube))
        XCTAssertEqual(s.activeClip!.tracks.count, 3)
        XCTAssertEqual(s.history.undoStack.count, 2, "one undo step for all three keys")
        let track = try XCTUnwrap(s.activeClip!.track(for: cube, .position))
        let key = track.keyframes[0]
        XCTAssertTrue(s.moveKeyframe(trackID: track.id, keyframeID: key.id, to: 0.52))
        XCTAssertEqual(s.activeClip!.track(for: cube, .position)!.keyframes[0].time, 0.5333333333333333, accuracy: 1e-9)
        s.setKeyframeInterpolation(trackID: track.id, keyframeID: key.id, .step)
        XCTAssertEqual(s.activeClip!.track(for: cube, .position)!.keyframes[0].interpolation, .step)
        s.deleteKeyframe(trackID: track.id, keyframeID: key.id)
        XCTAssertNil(s.activeClip!.track(for: cube, .position), "an empty track is removed")
        s.undo()
        XCTAssertNotNil(s.activeClip!.track(for: cube, .position))
    }

    func testDeleteNodeRemovesDescendantsTracksAndBoundParameters() {
        let s = newSession()
        let group = s.addNode(.group)
        let child = s.addNode(.sphere, parent: group)
        s.keyAllProperties(child)
        XCTAssertTrue(s.addParameter(ExposedParameter(key: "show", displayName: "Show", binding: .nodeVisible(child), defaultValue: .bool(true))))
        XCTAssertTrue(s.setEventMapping(EventMapping(event: "hide", actions: [.setParameter(key: "show", value: .bool(false))])))
        s.deleteNode(group)
        XCTAssertTrue(s.scene.nodes.isEmpty)
        XCTAssertTrue(s.activeClip!.tracks.isEmpty)
        XCTAssertTrue(s.scene.parameters.isEmpty)
        XCTAssertEqual(s.scene.eventMappings.first?.actions, [])
        XCTAssertEqual(SceneValidator.problems(in: s.scene, materials: s.document.materials), [])
    }

    func testReparentRefusesCycles() {
        let s = newSession()
        let a = s.addNode(.group)
        let b = s.addNode(.group, parent: a)
        XCTAssertFalse(s.reparent(a, to: b))
        XCTAssertFalse(s.reparent(a, to: a))
        XCTAssertTrue(s.reparent(b, to: nil))
        XCTAssertTrue(s.reparent(a, to: b))
    }

    func testDuplicateCopiesAnimationWithNewIdentifiers() {
        let s = newSession()
        let cube = s.addNode(.cube)
        s.keyAllProperties(cube)
        let copy = s.duplicateNode(cube)!
        XCTAssertNotEqual(copy, cube)
        XCTAssertEqual(s.activeClip!.tracks.filter { $0.nodeID == copy }.count, 3)
        let ids = s.activeClip!.tracks.flatMap { $0.keyframes.map(\.id) }
        XCTAssertEqual(Set(ids).count, ids.count)
    }
}

final class ProjectStoreTests: XCTestCase {
    func testSaveCloseReopenPreservesEverything() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ProjectStore()
        let url = try store.create(SampleContent.newProject(named: "Round Trip"), in: dir)
        XCTAssertEqual(url.lastPathComponent, "Round Trip.animstudio")

        let session = EditorSession(document: try store.load(from: url).document, bundleURL: url, isSaved: true)
        let cube = session.addNode(.cube)
        session.addNode(.sphere)
        session.addNode(.camera)
        session.addNode(.pointLight)
        session.setTransform(cube, .rotation, to: Vec3(10, 20, 30))
        session.currentTime = 0.5
        session.keyAllProperties(cube)
        session.addClip(named: "Second", duration: 2.5)
        session.updateScene(label: "fps") { $0.playback.frameRate = 24 }
        XCTAssertTrue(session.isDirty)

        let saved = try store.save(session.document, to: url)
        session.markSaved(saved, at: url)
        XCTAssertFalse(session.isDirty)

        let reopened = try store.load(from: url)
        XCTAssertFalse(reopened.recoveredFromBackup)
        XCTAssertEqual(reopened.warnings, [])
        XCTAssertEqual(reopened.document, saved, "the reopened document equals what was saved, field for field")
        XCTAssertEqual(reopened.document.activeScene.nodes.map(\.id), session.scene.nodes.map(\.id))
        XCTAssertEqual(reopened.document.activeScene.clips.count, 2)
        XCTAssertEqual(reopened.document.activeScene.playback.frameRate, 24)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.appendingPathComponent("project.backup.json").path))
    }

    func testFailedSaveKeepsPreviousFileAndUnsavedChanges() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        var store = ProjectStore()
        let url = try store.create(SampleContent.newProject(named: "Fragile"), in: dir)
        let before = try Data(contentsOf: url.appendingPathComponent("project.json"))

        let session = EditorSession(document: try store.load(from: url).document, bundleURL: url, isSaved: true)
        session.addNode(.cube)
        store.writeData = { data, target in
            if target.lastPathComponent == "project.json" { throw CocoaError(.fileWriteOutOfSpace) }
            try data.write(to: target, options: .atomic)
        }
        XCTAssertThrowsError(try store.save(session.document, to: url)) { error in
            guard case ProjectStoreError.saveFailed = error else { return XCTFail("unexpected \(error)") }
            XCTAssertNotNil((error as? LocalizedError)?.recoverySuggestion)
        }
        XCTAssertTrue(session.isDirty, "the editor still holds the unsaved changes")
        XCTAssertEqual(try Data(contentsOf: url.appendingPathComponent("project.json")), before, "the previous file is untouched")

        // Recovery: Save As to another location succeeds with the real writer.
        let other = dir.appendingPathComponent("Rescued.animstudio")
        let saved = try ProjectStore().saveAs(session.document, from: url, to: other, replaceExisting: false)
        session.markSaved(saved, at: other)
        XCTAssertFalse(session.isDirty)
        XCTAssertEqual(try ProjectStore().load(from: other).document.activeScene.nodes.count, 1)
    }

    func testDamagedProjectOpensFromBackup() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ProjectStore()
        var doc = SampleContent.newProject(named: "Damaged")
        let url = try store.create(doc, in: dir)
        doc.name = "Damaged v2"
        _ = try store.save(doc, to: url)
        try Data("{ not json".utf8).write(to: url.appendingPathComponent("project.json"))
        let loaded = try store.load(from: url)
        XCTAssertTrue(loaded.recoveredFromBackup)
        XCTAssertEqual(loaded.document.name, "Damaged")
        XCTAssertFalse(loaded.warnings.isEmpty)
    }

    func testNewerSchemaAndUnknownFeaturesGiveActionableMessages() throws {
        var json = String(decoding: try ProjectStore.encode(SampleContent.newProject(named: "Future")), as: UTF8.self)
        json = json.replacingOccurrences(of: "\"schemaVersion\" : 1", with: "\"schemaVersion\" : 7")
        XCTAssertThrowsError(try ProjectStore.decode(Data(json.utf8))) { error in
            XCTAssertEqual((error as? CompatibilityError)?.kind, .newerSchema(found: 7, supported: 1))
            XCTAssertTrue((error as? LocalizedError)?.recoverySuggestion?.contains("Update") ?? false)
        }
        var doc = SampleContent.newProject(named: "Feature")
        doc.requiredFeatures = ["mesh.skinned.v1"]
        let data = try ProjectStore.encode(doc)
        XCTAssertThrowsError(try ProjectStore.decode(data)) { error in
            XCTAssertTrue((error as? LocalizedError)?.errorDescription?.contains("mesh.skinned.v1") ?? false)
        }
    }

    func testUnknownNodeTypeIsReportedWithLocation() throws {
        var doc = SampleContent.newProject(named: "Odd")
        var scene = doc.activeScene
        scene.nodes.append(SceneNode(name: "X", content: .mesh(.cube)))
        doc.activeScene = scene
        let json = String(decoding: try ProjectStore.encode(doc), as: UTF8.self).replacingOccurrences(of: "\"type\" : \"mesh\"", with: "\"type\" : \"particles\"")
        XCTAssertThrowsError(try ProjectStore.decode(Data(json.utf8))) { error in
            let message = (error as? LocalizedError)?.errorDescription ?? ""
            XCTAssertTrue(message.contains("particles"), message)
            XCTAssertTrue(message.contains("nodes"), message)
        }
    }

    func testSaveRefusesInconsistentDocument() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        var doc = SampleContent.newProject(named: "Bad")
        var scene = doc.activeScene
        scene.nodes.append(SceneNode(name: "Orphan", parentID: "nobody", content: .group))
        doc.activeScene = scene
        XCTAssertThrowsError(try ProjectStore().save(doc, to: dir.appendingPathComponent("Bad.animstudio")))
    }

    func testAssetImportCopiesHashesAndRejectsUnsafeInput() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ProjectStore()
        let url = try store.create(SampleContent.newProject(named: "Assets"), in: dir)
        let image = dir.appendingPathComponent("logo.png")
        try Data("not really a png".utf8).write(to: image)
        let record = try store.importAsset(from: image, into: url)
        XCTAssertEqual(record.kind, .image)
        XCTAssertTrue(record.relativePath.hasPrefix("Assets/"))
        XCTAssertEqual(record.sha256, ContentHash.hex(Data("not really a png".utf8)))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.appendingPathComponent(record.relativePath).path))

        let script = dir.appendingPathComponent("run.sh")
        try Data("echo hi".utf8).write(to: script)
        XCTAssertThrowsError(try store.importAsset(from: script, into: url))

        let link = dir.appendingPathComponent("link.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: image)
        XCTAssertThrowsError(try store.importAsset(from: link, into: url))
    }

    func testSafePathRules() throws {
        XCTAssertNoThrow(try SafePath.validateRelative("assets/a.png"))
        for bad in ["", "/etc/passwd", "../x", "a/../../b", "a//b", "./a", "a\\b", "~/x", "c:x", "a\u{0}b"] {
            XCTAssertThrowsError(try SafePath.validateRelative(bad), bad)
        }
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("real"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: dir.appendingPathComponent("linked"), withDestinationURL: URL(fileURLWithPath: "/tmp"))
        XCTAssertNoThrow(try SafePath.resolve("real/file.json", under: dir))
        XCTAssertThrowsError(try SafePath.resolve("linked/file.json", under: dir))
        XCTAssertEqual(SafePath.sanitizeFileName("../My: Project/★"), "My- Project")
    }
}
