import Foundation

/// Procedurally built content: the starter materials for new projects and the “HCG Orbit” sample.
/// No external or proprietary assets are used.
public enum SampleContent {
    /// Starter materials. Pass fixed identifiers for reproducible content (the sample); new projects get fresh ones.
    public static func starterMaterials(ids: [StableID] = [StableID(), StableID(), StableID()]) -> [SurfaceMaterial] {
        [
            SurfaceMaterial(id: ids[0], name: "HCG Cyan", baseColor: .hcgCyan, metallic: 0.1, roughness: 0.35, emissive: .hcgCyan, emissiveIntensity: 0.08),
            SurfaceMaterial(id: ids[1], name: "HCG Violet", baseColor: .hcgViolet, metallic: 0.2, roughness: 0.3, emissive: .hcgViolet, emissiveIntensity: 0.08),
            SurfaceMaterial(id: ids[2], name: "Neutral", baseColor: ColorRGBA(0.22, 0.24, 0.28), metallic: 0, roughness: 0.85),
        ]
    }

    /// A new project with one empty scene, a 4-second “Main” clip and the starter materials.
    public static func newProject(named name: String, now: Date = Date()) -> ProjectDocument {
        var doc = ProjectDocument.empty(name: name, now: now)
        doc.materials = starterMaterials()
        doc.refreshRequiredFeatures()
        return doc
    }

    /// “HCG Orbit”: a cube rising and spinning, an orbiting sphere, camera, two lights, two clips,
    /// three exposed parameters and three event mappings. Deterministic identifiers make it usable as
    /// a fixture in tests and in other HCG apps.
    public static func orbitSample(now: Date = Date()) -> ProjectDocument {
        let mats = starterMaterials(ids: ["material-cyan", "material-violet", "material-neutral"])
        let cyan = mats[0], violet = mats[1], neutral = mats[2]

        let floor = SceneNode(id: "node-floor", name: "Floor", transform: Transform(scale: Vec3(8, 1, 8)), content: .mesh(.plane), materialID: neutral.id)
        let pivot = SceneNode(id: "node-pivot", name: "Orbit Pivot", transform: Transform(position: Vec3(0, 1, 0)), content: .group)
        let cube = SceneNode(id: "node-cube", name: "Cube", transform: Transform(position: Vec3(0, 0.5, 0)), content: .mesh(.cube), materialID: cyan.id)
        let sphere = SceneNode(id: "node-sphere", name: "Sphere", parentID: pivot.id,
                               transform: Transform(position: Vec3(2, 0, 0), scale: Vec3(0.6, 0.6, 0.6)), content: .mesh(.sphere), materialID: violet.id)
        let camera = SceneNode(id: "node-camera", name: "Camera", transform: Transform(position: Vec3(0, 2.6, 7.5), rotation: Vec3(-14, 0, 0)),
                               content: .camera(CameraSettings(fieldOfView: 45)))
        let key = SceneNode(id: "node-key-light", name: "Key Light", transform: Transform(position: Vec3(3, 5, 3), rotation: Vec3(-55, 35, 0)),
                            content: .light(LightSettings(type: .directional, color: .white, intensity: 1.1)))
        let rim = SceneNode(id: "node-rim-light", name: "Violet Rim", transform: Transform(position: Vec3(-2.5, 2.5, -1.5)),
                            content: .light(LightSettings(type: .point, color: .hcgViolet, intensity: 2.5, range: 9)))

        let intro = AnimationClip(id: "clip-intro", name: "Intro", duration: 2, tracks: [
            TransformTrack(id: "track-intro-cube-pos", nodeID: cube.id, property: .position, keyframes: [
                TransformKeyframe(id: "k-ip0", time: 0, value: Vec3(0, -0.6, 0), interpolation: .easeInOut),
                TransformKeyframe(id: "k-ip1", time: 1.2, value: Vec3(0, 0.9, 0), interpolation: .easeInOut),
                TransformKeyframe(id: "k-ip2", time: 2, value: Vec3(0, 0.5, 0), interpolation: .linear),
            ]),
            TransformTrack(id: "track-intro-cube-scale", nodeID: cube.id, property: .scale, keyframes: [
                TransformKeyframe(id: "k-is0", time: 0, value: Vec3(0.1, 0.1, 0.1), interpolation: .easeInOut),
                TransformKeyframe(id: "k-is1", time: 1.2, value: Vec3(1.15, 1.15, 1.15), interpolation: .easeInOut),
                TransformKeyframe(id: "k-is2", time: 2, value: Vec3(1, 1, 1), interpolation: .linear),
            ]),
            TransformTrack(id: "track-intro-cube-rot", nodeID: cube.id, property: .rotation, keyframes: [
                TransformKeyframe(id: "k-ir0", time: 0, value: Vec3(0, -180, 0), interpolation: .easeInOut),
                TransformKeyframe(id: "k-ir1", time: 2, value: Vec3(0, 0, 0), interpolation: .linear),
            ]),
        ])

        let idle = AnimationClip(id: "clip-idle", name: "Idle Orbit", duration: 4, tracks: [
            TransformTrack(id: "track-idle-pivot-rot", nodeID: pivot.id, property: .rotation, keyframes: [
                TransformKeyframe(id: "k-pr0", time: 0, value: Vec3(0, 0, 0)),
                TransformKeyframe(id: "k-pr1", time: 4, value: Vec3(0, 360, 0)),
            ]),
            TransformTrack(id: "track-idle-cube-rot", nodeID: cube.id, property: .rotation, keyframes: [
                TransformKeyframe(id: "k-cr0", time: 0, value: Vec3(0, 0, 0)),
                TransformKeyframe(id: "k-cr1", time: 4, value: Vec3(0, -90, 0)),
            ]),
            TransformTrack(id: "track-idle-cube-pos", nodeID: cube.id, property: .position, keyframes: [
                TransformKeyframe(id: "k-cp0", time: 0, value: Vec3(0, 0.5, 0), interpolation: .easeInOut),
                TransformKeyframe(id: "k-cp1", time: 2, value: Vec3(0, 0.85, 0), interpolation: .easeInOut),
                TransformKeyframe(id: "k-cp2", time: 4, value: Vec3(0, 0.5, 0), interpolation: .easeInOut),
            ]),
        ])

        let scene = AnimationScene(
            id: "scene-main", name: "Orbit",
            nodes: [floor, cube, pivot, sphere, camera, key, rim],
            clips: [intro, idle],
            environment: SceneEnvironment(backgroundColor: ColorRGBA(0.035, 0.043, 0.06), ambientIntensity: 0.2),
            playback: PlaybackSettings(frameRate: 30, defaultClipID: idle.id, loopMode: .loop, autoplay: true, speed: 1),
            activeCameraID: camera.id,
            parameters: [
                ExposedParameter(id: "param-speed", key: "speed", displayName: "Speed", binding: .playbackSpeed,
                                 defaultValue: .number(1), minimum: 0.1, maximum: 4),
                ExposedParameter(id: "param-accent", key: "accentColor", displayName: "Accent colour",
                                 binding: .materialBaseColor(cyan.id), defaultValue: .color(.hcgCyan)),
                ExposedParameter(id: "param-show-sphere", key: "showSphere", displayName: "Show sphere",
                                 binding: .nodeVisible(sphere.id), defaultValue: .bool(true)),
            ],
            eventMappings: [
                EventMapping(id: "event-tap", event: "tap", actions: [.play(clipID: intro.id, loopMode: .once, restart: true)]),
                EventMapping(id: "event-idle", event: "idle", actions: [.play(clipID: idle.id, loopMode: .loop, restart: false)]),
                EventMapping(id: "event-success", event: "success", actions: [
                    .setParameter(key: "accentColor", value: .color(ColorRGBA(0.36, 0.8, 0.56))),
                    .play(clipID: intro.id, loopMode: .once, restart: true),
                ]),
            ]
        )
        var doc = ProjectDocument(id: "project-hcg-orbit-sample", name: "HCG Orbit", scene: scene, materials: mats, now: now)
        doc.exportSettings = ExportSettings(packageID: "hcg.sample.orbit")
        doc.refreshRequiredFeatures()
        return doc
    }
}
