import XCTest
@testable import HCGAnimationCore
@testable import HCGAnimationPackage

final class PackageTests: XCTestCase {
    var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("hcganim-pkg-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    func exportSample(version: SemanticVersion = SemanticVersion(1, 0, 0)) throws -> ExportResult {
        try PackageExporter().export(SampleContent.orbitSample(), version: version, projectBundle: nil, to: dir)
    }

    func rewriteManifest(_ pkg: URL, _ edit: (inout [String: Any]) -> Void) throws {
        let url = pkg.appendingPathComponent("manifest.json")
        var obj = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        edit(&obj)
        try JSONSerialization.data(withJSONObject: obj).write(to: url)
    }

    func assertLoadFails(_ pkg: URL, file: StaticString = #filePath, line: UInt = #line, _ check: (PackageError) -> Bool) {
        XCTAssertThrowsError(try PackageLoader().load(from: pkg), file: file, line: line) { error in
            guard let e = error as? PackageError else { return XCTFail("unexpected \(error)", file: file, line: line) }
            XCTAssertTrue(check(e), "unexpected \(e): \(e.localizedDescription)", file: file, line: line)
            XCTAssertNotNil(e.errorDescription, file: file, line: line)
        }
    }

    func testExportProducesVersionedVerifiablePackage() throws {
        let result = try exportSample(version: SemanticVersion(1, 2, 3))
        XCTAssertEqual(result.packageURL.lastPathComponent, "HCG Orbit-1.2.3.hcganim")
        let m = result.manifest
        XCTAssertEqual(m.format, "hcg.animation.package")
        XCTAssertEqual(m.packageVersion.description, "1.2.3")
        XCTAssertEqual(m.packageID, "hcg.sample.orbit")
        XCTAssertEqual(m.source.projectID, "project-hcg-orbit-sample")
        XCTAssertEqual(m.events, ["tap", "idle", "success"])
        XCTAssertEqual(m.parameters.map(\.key), ["speed", "accentColor", "showSphere"])
        XCTAssertEqual(m.clips.map(\.name), ["Intro", "Idle Orbit"])
        XCTAssertTrue(m.compatibility.requiredFeatures.contains(Feature.transformTracks))

        let loaded = try PackageLoader().load(from: result.packageURL)
        XCTAssertEqual(loaded.scene, SampleContent.orbitSample().activeScene)
        XCTAssertEqual(loaded.materials.count, 3)
        let entry = try XCTUnwrap(m.files.first)
        XCTAssertEqual(entry.sha256, try ContentHash.hex(fileAt: result.packageURL.appendingPathComponent(entry.path)))
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasPrefix(".") }
        XCTAssertEqual(leftovers, [], "no staging folders remain")
    }

    func testExportRefusesToOverwriteExistingVersion() throws {
        _ = try exportSample()
        XCTAssertThrowsError(try exportSample()) { XCTAssertTrue(($0 as? PackageError).map { if case .destinationExists = $0 { return true } else { return false } } ?? false) }
    }

    func testExportWarnsAboutNonIncreasingVersion() throws {
        var doc = SampleContent.orbitSample()
        doc.exportSettings.lastExportedVersion = SemanticVersion(2, 0, 0)
        XCTAssertEqual(PackageExporter.suggestedVersion(for: doc).description, "2.0.1")
        let result = try PackageExporter().export(doc, version: SemanticVersion(1, 0, 0), projectBundle: nil, to: dir)
        XCTAssertTrue(result.warnings.contains { $0.contains("not newer") })
    }

    func testTamperedFileIsRejected() throws {
        let pkg = try exportSample().packageURL
        let scene = pkg.appendingPathComponent("scene.json")
        var data = try Data(contentsOf: scene)
        data[data.count / 2] = data[data.count / 2] == 0x20 ? 0x09 : 0x20
        try data.write(to: scene)
        assertLoadFails(pkg) { if case .hashMismatch("scene.json") = $0 { return true } else { return false } }
    }

    func testSizeMismatchIsRejected() throws {
        let pkg = try exportSample().packageURL
        let h = try FileHandle(forWritingTo: pkg.appendingPathComponent("scene.json"))
        h.seekToEndOfFile()
        h.write(Data(" ".utf8))
        try h.close()
        assertLoadFails(pkg) { if case .sizeMismatch = $0 { return true } else { return false } }
    }

    func testUnlistedAndScriptFilesAreRejected() throws {
        let pkg = try exportSample().packageURL
        try Data("console.log(1)".utf8).write(to: pkg.appendingPathComponent("payload.js"))
        assertLoadFails(pkg) { if case .unlistedFile("payload.js") = $0 { return true } else { return false } }
    }

    func testListedScriptTypeIsRejectedEvenWithValidHash() throws {
        let pkg = try exportSample().packageURL
        let script = Data("#!/bin/sh\necho owned".utf8)
        try script.write(to: pkg.appendingPathComponent("run.sh"))
        try rewriteManifest(pkg) { m in
            var files = m["files"] as! [[String: Any]]
            files.append(["path": "run.sh", "role": "asset", "size": script.count, "sha256": ContentHash.hex(script)])
            m["files"] = files
        }
        assertLoadFails(pkg) { if case .disallowedFileType("run.sh") = $0 { return true } else { return false } }
    }

    func testTraversalAndAbsolutePathsAreRejected() throws {
        for bad in ["../outside.json", "/etc/hosts.json", "assets/../../x.json", "a\\b.json"] {
            let pkg = try exportSample(version: SemanticVersion(1, 0, Int.random(in: 10...99999))).packageURL
            try rewriteManifest(pkg) { m in
                var files = m["files"] as! [[String: Any]]
                files.append(["path": bad, "role": "asset", "size": 1, "sha256": String(repeating: "a", count: 64)])
                m["files"] = files
            }
            assertLoadFails(pkg) { if case .unsafePath = $0 { return true } else { return false } }
        }
    }

    func testSymbolicLinksAreRejected() throws {
        let pkg = try exportSample().packageURL
        try FileManager.default.createSymbolicLink(at: pkg.appendingPathComponent("assets"), withDestinationURL: URL(fileURLWithPath: "/etc"))
        assertLoadFails(pkg) { if case .unsafePath(.symbolicLink) = $0 { return true } else { return false } }

        let pkg2 = try exportSample(version: SemanticVersion(1, 0, 1)).packageURL
        let scene = pkg2.appendingPathComponent("scene.json")
        let real = dir.appendingPathComponent("real-scene.json")
        try FileManager.default.moveItem(at: scene, to: real)
        try FileManager.default.createSymbolicLink(at: scene, withDestinationURL: real)
        assertLoadFails(pkg2) { if case .unsafePath(.symbolicLink) = $0 { return true } else { return false } }

        let linkedPackage = dir.appendingPathComponent("link.hcganim")
        try FileManager.default.createSymbolicLink(at: linkedPackage, withDestinationURL: pkg2)
        assertLoadFails(linkedPackage) { if case .notAPackage = $0 { return true } else { return false } }
    }

    func testNewerFormatAndUnknownFeaturesExplainWhatToDo() throws {
        let pkg = try exportSample().packageURL
        try rewriteManifest(pkg) { $0["formatVersion"] = 2 }
        assertLoadFails(pkg) { e in
            guard case .incompatible(let c) = e else { return false }
            return c.kind == .newerSchema(found: 2, supported: 1) && (e.recoverySuggestion?.contains("Update") ?? false)
        }

        let pkg2 = try exportSample(version: SemanticVersion(1, 0, 1)).packageURL
        try rewriteManifest(pkg2) { m in
            var c = m["compatibility"] as! [String: Any]
            c["requiredFeatures"] = ["scene.hierarchy.v1", "mesh.skinned.v1"]
            m["compatibility"] = c
        }
        assertLoadFails(pkg2) { e in
            guard case .incompatible(let c) = e else { return false }
            return c.kind == .unsupportedFeatures(["mesh.skinned.v1"]) && (e.errorDescription?.contains("mesh.skinned.v1") ?? false)
        }

        let pkg3 = try exportSample(version: SemanticVersion(1, 0, 2)).packageURL
        try rewriteManifest(pkg3) { m in
            var c = m["compatibility"] as! [String: Any]
            c["minimumEngineVersion"] = 9
            m["compatibility"] = c
        }
        assertLoadFails(pkg3) { if case .incompatible = $0 { return true } else { return false } }
    }

    func testUndeclaredFeaturesAreRejected() throws {
        let pkg = try exportSample().packageURL
        try rewriteManifest(pkg) { m in
            var c = m["compatibility"] as! [String: Any]
            c["requiredFeatures"] = ["scene.hierarchy.v1"]
            m["compatibility"] = c
        }
        assertLoadFails(pkg) { if case .invalidManifest(let d) = $0 { return d.contains("does not declare") } else { return false } }
    }

    func testOversizedManifestAndFilesAreRejected() throws {
        let pkg = try exportSample().packageURL
        var limits = PackageLimits()
        limits.maxManifestBytes = 100
        XCTAssertThrowsError(try PackageLoader(limits: limits).load(from: pkg)) {
            guard case PackageError.tooLarge = $0 else { return XCTFail("\($0)") }
        }
        limits = PackageLimits()
        limits.maxSceneBytes = 1000
        XCTAssertThrowsError(try PackageLoader(limits: limits).load(from: pkg)) {
            guard case PackageError.tooLarge("scene.json", _) = $0 else { return XCTFail("\($0)") }
        }
    }

    func testBrokenDependenciesAreRejected() throws {
        let pkg = try exportSample().packageURL
        try rewriteManifest(pkg) { m in m["events"] = ["tap", "idle", "success", "explode"] }
        assertLoadFails(pkg) { if case .dependency = $0 { return true } else { return false } }

        // A scene whose event plays a clip that does not exist (hash kept consistent).
        let pkg2 = try exportSample(version: SemanticVersion(1, 0, 1)).packageURL
        let sceneURL = pkg2.appendingPathComponent("scene.json")
        let broken = String(decoding: try Data(contentsOf: sceneURL), as: UTF8.self).replacingOccurrences(of: "\"clipID\" : \"clip-intro\"", with: "\"clipID\" : \"clip-gone\"")
        let data = Data(broken.utf8)
        try data.write(to: sceneURL)
        try rewriteManifest(pkg2) { m in
            var files = m["files"] as! [[String: Any]]
            files[0]["size"] = data.count
            files[0]["sha256"] = ContentHash.hex(data)
            m["files"] = files
        }
        assertLoadFails(pkg2) { if case .invalidScene(let p) = $0 { return p.contains { $0.contains("missing clip") } } else { return false } }
    }

    func testMissingManifestAndInvalidJSON() throws {
        let empty = dir.appendingPathComponent("Empty.hcganim")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        assertLoadFails(empty) { if case .missingManifest = $0 { return true } else { return false } }
        try Data("[1,2".utf8).write(to: empty.appendingPathComponent("manifest.json"))
        assertLoadFails(empty) { if case .invalidManifest = $0 { return true } else { return false } }
        try Data(#"{"format":"something.else","formatVersion":1}"#.utf8).write(to: empty.appendingPathComponent("manifest.json"))
        assertLoadFails(empty) { if case .incompatible = $0 { return true } else { return false } }
    }

    func testBundledAssetsAreCopiedHashedAndVerified() throws {
        let store = ProjectStore()
        var doc = SampleContent.orbitSample()
        let bundle = try store.create(doc, in: dir)
        let video = dir.appendingPathComponent("intro.mp4")
        try Data(repeating: 7, count: 4096).write(to: video)
        var record = try store.importAsset(from: video, into: bundle)
        record.includeInPackage = true
        doc.assets.append(record)
        doc = try store.save(doc, to: bundle)

        let out = dir.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let result = try PackageExporter().export(doc, version: SemanticVersion(1, 0, 0), projectBundle: bundle, to: out)
        XCTAssertEqual(result.manifest.files.map(\.role), [.scene, .asset])
        XCTAssertTrue(result.manifest.compatibility.requiredFeatures.contains(Feature.bundledAssets))
        let loaded = try PackageLoader().load(from: result.packageURL)
        let assetURL = try XCTUnwrap(loaded.assetURLs[record.id])
        XCTAssertEqual(try Data(contentsOf: assetURL).count, 4096)

        // An asset modified after import blocks the export instead of shipping unknown content.
        try Data(repeating: 8, count: 4096).write(to: bundle.appendingPathComponent(record.relativePath))
        XCTAssertThrowsError(try PackageExporter().export(doc, version: SemanticVersion(1, 0, 1), projectBundle: bundle, to: out))
    }

    func testFinderMetadataIsTolerated() throws {
        let pkg = try exportSample().packageURL
        try Data([0]).write(to: pkg.appendingPathComponent(".DS_Store"))
        XCTAssertNoThrow(try PackageLoader().load(from: pkg))
    }
}
