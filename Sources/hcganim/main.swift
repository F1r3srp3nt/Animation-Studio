import Foundation
import HCGAnimationCore
import HCGAnimationPackage
import HCGAnimationPlayback

// hcganim — command-line companion to Animation Studio ⭐.
// Uses exactly the same engine modules as the editor and the sample player, so every command here
// exercises shipping code paths (project storage, export, validation, playback).

let usage = """
hcganim \(AnimationStudioVersion.string) — Animation Studio ⭐ command-line tool

USAGE
  hcganim sample <folder>                          Create the procedural “HCG Orbit” sample project
  hcganim new <name> <folder>                      Create an empty project
  hcganim inspect <project.animstudio>             Summarise a project
  hcganim export <project.animstudio> <folder> [--version 1.2.3]
                                                   Export a versioned .hcganim package (records the version in the project)
  hcganim validate <package.hcganim>               Run every package check a player runs
  hcganim simulate <package.hcganim> [--event NAME]... [--set KEY=VALUE]... [--seconds S] [--step S]
                                                   Play a package headlessly and print events and node positions
  hcganim workflow <folder>                        Run the whole milestone workflow headlessly:
                                                   new project → add cube/sphere/camera/light → keyframes → save → reopen → export → play

Values for --set: numbers (1.5), booleans (true/false) or colours (#RRGGBB).
"""

struct CLIError: Error, CustomStringConvertible {
    var description: String
    init(_ d: String) { description = d }
}

func describe(_ error: Error) -> String {
    if let e = error as? LocalizedError, let d = e.errorDescription {
        return [d, e.recoverySuggestion].compactMap { $0 }.joined(separator: "\n  ")
    }
    return "\(error)"
}

func option(_ name: String, in args: [String]) -> [String] {
    var values: [String] = []
    var i = 0
    while i < args.count {
        if args[i] == name, i + 1 < args.count { values.append(args[i + 1]); i += 2 } else { i += 1 }
    }
    return values
}

func parseValue(_ s: String) throws -> ParameterValue {
    if s == "true" { return .bool(true) }
    if s == "false" { return .bool(false) }
    if s.hasPrefix("#"), s.count == 7, let v = Int(s.dropFirst(), radix: 16) {
        return .color(ColorRGBA(Double((v >> 16) & 0xFF) / 255, Double((v >> 8) & 0xFF) / 255, Double(v & 0xFF) / 255))
    }
    if let d = Double(s), d.isFinite { return .number(d) }
    throw CLIError("Cannot read value “\(s)”. Use a number, true/false or #RRGGBB.")
}

func fmt(_ v: Vec3) -> String { String(format: "(%.3f, %.3f, %.3f)", v.x, v.y, v.z) }

func printProject(_ doc: ProjectDocument, url: URL) {
    print("Project   \(doc.name)  [\(doc.id)]")
    print("Location  \(url.path)")
    for scene in doc.scenes {
        print("Scene     \(scene.name)  [\(scene.id)]  \(scene.nodes.count) nodes, \(scene.clips.count) clips, \(scene.playback.frameRate) fps")
        for node in SceneEvaluator.hierarchyOrder(scene) {
            var depth = 0
            var p = node.parentID
            while let pp = p, depth < 16 { depth += 1; p = scene.node(pp)?.parentID }
            print("  " + String(repeating: "  ", count: depth) + "• \(node.name) (\(node.content.typeName)) pos \(fmt(node.transform.position))")
        }
        for clip in scene.clips {
            let keys = clip.tracks.reduce(0) { $0 + $1.keyframes.count }
            print("  clip “\(clip.name)” \(clip.duration)s, \(clip.tracks.count) tracks, \(keys) keyframes")
        }
    }
    print("Assets    \(doc.assets.count)   Materials \(doc.materials.count)   Last export \(doc.exportSettings.lastExportedVersion?.description ?? "none")")
}

func runSimulation(player: AnimationPlayer, events: [String], sets: [String], seconds: Double, step: Double) throws {
    player.onEvent = { e in print("  event: \(e)") }
    player.maximumFrameDelta = step
    for s in sets {
        let parts = s.split(separator: "=", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { throw CLIError("--set expects KEY=VALUE") }
        try player.setParameter(parts[0], try parseValue(parts[1]))
    }
    if events.isEmpty, player.state != .playing { try player.play() }
    for e in events { try player.trigger(e) }
    var t = 0.0
    let tracked = player.scene.nodes.filter { $0.content.isMesh }
    while t <= seconds + 1e-9 {
        let pose = player.pose()
        let positions = tracked.map { "\($0.name)=\(fmt(pose.world($0.id).translation))\(pose.isVisible($0.id) ? "" : " hidden")" }
        print(String(format: "t=%.2fs clip=%@ time=%.3f state=%@ ", t, player.currentClip?.name ?? "-", player.time, player.state.rawValue) + positions.joined(separator: " "))
        player.update(deltaTime: step)
        t += step
    }
}

/// The milestone workflow, end to end, using the same APIs as the editor UI.
func runWorkflow(folder: URL) throws {
    let fm = FileManager.default
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    let store = ProjectStore()

    print("1. Create project")
    let doc = SampleContent.newProject(named: "Workflow Demo")
    let bundle = try store.create(doc, in: folder)
    let session = EditorSession(document: try store.load(from: bundle).document, bundleURL: bundle, isSaved: true)
    print("   \(bundle.path)")

    print("2. Add cube, sphere, camera and light")
    let cube = session.addNode(.cube)
    let sphere = session.addNode(.sphere)
    let camera = session.addNode(.camera)
    let light = session.addNode(.directionalLight)
    print("   nodes: \(session.scene.nodes.map(\.name).joined(separator: ", "))")

    print("3. Select through hierarchy and viewport picking")
    session.selection = sphere
    let pose = session.pose
    let view = CameraView(eye: Vec3(0, 0.5, 8), target: Vec3(0, 0.5, 0), up: .up, fieldOfView: 45, near: 0.05, far: 100)
    let ray = view.ray(throughX: 400, y: 300, viewWidth: 800, viewHeight: 600)
    session.selection = Picker.pick(ray: ray, scene: session.scene, pose: pose)
    guard session.selection == cube else { throw CLIError("Viewport picking did not select the cube.") }
    print("   picked: \(session.scene.node(cube)!.name)")

    print("4. Edit position, rotation and scale")
    session.setTransform(cube, .scale, to: Vec3(1.2, 1.2, 1.2))
    session.setTransform(light, .rotation, to: Vec3(-45, 30, 0))
    session.setTransform(camera, .position, to: Vec3(0, 2, 9))

    print("5. Add transform keyframes")
    session.currentTime = 0
    session.keyAllProperties(cube)
    session.currentTime = 1
    session.setTransform(cube, .position, to: Vec3(0, 2, 0))
    session.setTransform(cube, .rotation, to: Vec3(0, 180, 0))
    session.currentTime = 2
    session.setTransform(cube, .position, to: Vec3(0, 0.5, 0))
    session.autoKey = true
    session.currentTime = 0
    session.setTransform(sphere, .position, to: Vec3(1.5, 0.5, 0))
    session.currentTime = 2
    session.setTransform(sphere, .position, to: Vec3(-1.5, 0.5, 0))
    let keys = session.activeClip!.tracks.reduce(0) { $0 + $1.keyframes.count }
    print("   \(session.activeClip!.tracks.count) tracks, \(keys) keyframes")

    print("6. Play, pause, scrub and loop (playback controller)")
    var controller = PlaybackController(duration: session.activeClip!.duration, loopMode: .loop)
    controller.play()
    controller.advance(by: 0.5)
    controller.pause()
    controller.seek(to: 1.0)
    let mid = SceneEvaluator.evaluate(session.scene, clip: session.activeClip, time: controller.time).localTransforms[cube]!.position
    print("   cube at t=1.0: \(fmt(mid))")
    controller.play()
    let looped = controller.advance(by: 4.2)
    print("   after 4.2s more: time=\(String(format: "%.2f", controller.time)) transitions=\(looped)")

    print("7. Save, close and reopen")
    let saved = try store.save(session.document, to: bundle)
    session.markSaved(saved, at: bundle)
    let reopened = try store.load(from: bundle)
    guard reopened.document.withoutSaveMetadata == session.document.withoutSaveMetadata else { throw CLIError("Reopened project differs from the saved one.") }
    print("   reopened identical (\(reopened.document.activeScene.nodes.count) nodes), dirty=\(session.isDirty)")

    print("8. Export versioned package")
    let version = PackageExporter.suggestedVersion(for: reopened.document)
    let result = try PackageExporter().export(reopened.document, version: version, projectBundle: bundle, to: folder, replaceExisting: true)
    print("   \(result.packageURL.lastPathComponent): \(result.manifest.files.count) files, \(result.totalBytes) bytes")
    for w in result.warnings { print("   warning: \(w)") }

    print("9. Load package with the shared playback engine")
    let player = try AnimationPlayer(contentsOf: result.packageURL)
    print("   clips: \(player.clips.map(\.name)), autoplay state: \(player.state.rawValue)")

    print("10. Trigger playback (as the player's button does)")
    var completed = false
    player.onEvent = { if case .completed = $0 { completed = true }; print("   event: \($0)") }
    try player.play(clipID: player.clips[0].id, loopMode: .once, restart: true)
    for _ in 0..<150 { player.update(deltaTime: 1.0 / 30) }
    guard completed else { throw CLIError("Playback did not complete.") }
    print("Workflow complete.")
}

let args = Array(CommandLine.arguments.dropFirst())
do {
    guard let command = args.first else { print(usage); exit(0) }
    let rest = Array(args.dropFirst())
    let store = ProjectStore()
    switch command {
    case "sample":
        guard let folder = rest.first else { throw CLIError("sample needs a folder") }
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let url = try store.create(SampleContent.orbitSample(), in: URL(fileURLWithPath: folder))
        print("Created \(url.path)")
    case "new":
        guard rest.count >= 2 else { throw CLIError("new needs a name and a folder") }
        try FileManager.default.createDirectory(atPath: rest[1], withIntermediateDirectories: true)
        let url = try store.create(SampleContent.newProject(named: rest[0]), in: URL(fileURLWithPath: rest[1]))
        print("Created \(url.path)")
    case "inspect":
        guard let path = rest.first else { throw CLIError("inspect needs a project") }
        let url = URL(fileURLWithPath: path)
        let loaded = try store.load(from: url)
        printProject(loaded.document, url: url)
        if loaded.recoveredFromBackup { print("NOTE: opened from backup") }
        for w in loaded.warnings { print("warning: \(w)") }
    case "export":
        guard rest.count >= 2 else { throw CLIError("export needs a project and a folder") }
        let projectURL = URL(fileURLWithPath: rest[0])
        let loaded = try store.load(from: projectURL)
        let version: SemanticVersion
        if let v = option("--version", in: rest).last {
            guard let parsed = SemanticVersion(v) else { throw CLIError("--version must look like 1.2.3") }
            version = parsed
        } else {
            version = PackageExporter.suggestedVersion(for: loaded.document)
        }
        try FileManager.default.createDirectory(atPath: rest[1], withIntermediateDirectories: true)
        let result = try PackageExporter().export(loaded.document, version: version, projectBundle: projectURL, to: URL(fileURLWithPath: rest[1]))
        var doc = loaded.document
        doc.exportSettings.lastExportedVersion = version
        _ = try store.save(doc, to: projectURL)
        print("Exported \(result.packageURL.path)")
        print("  version \(version), \(result.manifest.files.count) files, \(result.totalBytes) bytes, features: \(result.manifest.compatibility.requiredFeatures.joined(separator: ", "))")
        for w in result.warnings { print("  warning: \(w)") }
    case "validate":
        guard let path = rest.first else { throw CLIError("validate needs a package") }
        let pkg = try PackageLoader().load(from: URL(fileURLWithPath: path))
        let m = pkg.manifest
        print("VALID  \(m.name) \(m.packageVersion)  [\(m.packageID)]")
        print("  format \(m.format) v\(m.formatVersion), engine ≥ \(m.compatibility.minimumEngineVersion), renderer \(m.compatibility.renderer)")
        print("  files: " + m.files.map { "\($0.path) (\($0.size) B)" }.joined(separator: ", "))
        print("  clips: " + m.clips.map { "\($0.name) \($0.duration)s" }.joined(separator: ", "))
        print("  parameters: " + (m.parameters.isEmpty ? "none" : m.parameters.map { "\($0.key):\($0.kind)" }.joined(separator: ", ")))
        print("  events: " + (m.events.isEmpty ? "none" : m.events.joined(separator: ", ")))
    case "simulate":
        guard let path = rest.first else { throw CLIError("simulate needs a package") }
        let player = try AnimationPlayer(contentsOf: URL(fileURLWithPath: path))
        let seconds = Double(option("--seconds", in: rest).last ?? "") ?? 3
        let step = Double(option("--step", in: rest).last ?? "") ?? 0.5
        guard seconds > 0, seconds <= 600, step > 0 else { throw CLIError("--seconds must be 0–600 and --step > 0") }
        try runSimulation(player: player, events: option("--event", in: rest), sets: option("--set", in: rest), seconds: seconds, step: step)
    case "workflow":
        guard let folder = rest.first else { throw CLIError("workflow needs a folder") }
        try runWorkflow(folder: URL(fileURLWithPath: folder))
    case "help", "--help", "-h":
        print(usage)
    default:
        throw CLIError("Unknown command “\(command)”.\n\n\(usage)")
    }
} catch {
    FileHandle.standardError.write(Data("error: \(describe(error))\n".utf8))
    exit(1)
}
