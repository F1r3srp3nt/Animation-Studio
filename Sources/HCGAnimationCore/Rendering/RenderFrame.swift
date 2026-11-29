import Foundation

/// One mesh to draw. Colours are sRGB-encoded; the renderer converts them to linear light.
public struct DrawItem: Sendable {
    public var nodeID: StableID
    public var mesh: MeshKind
    public var model: Mat4
    public var baseColor: ColorRGBA
    public var emissive: ColorRGBA
    public var metallic: Double
    public var roughness: Double
    public var highlighted: Bool
    /// Editor gizmos are drawn without lighting.
    public var unlit: Bool
}

public struct RenderLight: Sendable {
    public var isDirectional: Bool
    /// World position for point lights.
    public var position: Vec3
    /// Direction the light travels for directional lights (normalised).
    public var direction: Vec3
    public var color: ColorRGBA
    public var intensity: Double
    public var range: Double
}

public struct LineVertex: Sendable {
    public var position: Vec3
    public var color: ColorRGBA

    public init(_ position: Vec3, _ color: ColorRGBA) {
        self.position = position
        self.color = color
    }
}

/// Everything the GPU renderer needs for one frame. Built entirely in portable Swift.
public struct RenderFrame: Sendable {
    public static let maxLights = 4

    public var view: Mat4
    public var projection: Mat4
    public var cameraPosition: Vec3
    public var background: ColorRGBA
    public var ambient: ColorRGBA
    public var ambientIntensity: Double
    public var items: [DrawItem]
    public var lights: [RenderLight]
    /// Line list (pairs of vertices) for grid, axes and selection outlines.
    public var lines: [LineVertex]
}

public struct RenderOptions: Sendable {
    public var showEditorGizmos: Bool
    public var showGrid: Bool
    public var selectedNodeID: StableID?
    /// Adds a soft key light when the scene has none, so empty scenes stay readable in the editor.
    public var addDefaultLightIfNone: Bool

    public init(showEditorGizmos: Bool = false, showGrid: Bool = false, selectedNodeID: StableID? = nil, addDefaultLightIfNone: Bool = false) {
        self.showEditorGizmos = showEditorGizmos
        self.showGrid = showGrid
        self.selectedNodeID = selectedNodeID
        self.addDefaultLightIfNone = addDefaultLightIfNone
    }

    public static let player = RenderOptions(addDefaultLightIfNone: true)
    public static func editor(selection: StableID?) -> RenderOptions {
        RenderOptions(showEditorGizmos: true, showGrid: true, selectedNodeID: selection, addDefaultLightIfNone: true)
    }
}

public enum RenderFrameBuilder {
    public static let selectionColor = ColorRGBA.hcgCyan
    static let gizmoCameraColor = ColorRGBA(0.62, 0.55, 0.95)
    static let gizmoLightColor = ColorRGBA(0.98, 0.84, 0.42)

    /// The camera a player should use: the scene's camera node, or a default framing.
    public static func playerCamera(scene: AnimationScene, pose: ScenePose) -> CameraView {
        if let cam = scene.effectiveCamera, case .camera(let settings) = cam.content {
            return CameraView(world: pose.world(cam.id), settings: settings)
        }
        return OrbitCamera().cameraView
    }

    public static func build(
        scene: AnimationScene, materials: [SurfaceMaterial], pose: ScenePose, camera: CameraView, aspect: Double, options: RenderOptions
    ) -> RenderFrame {
        let materialsByID = Dictionary(materials.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var items: [DrawItem] = []
        var lights: [RenderLight] = []
        var lines: [LineVertex] = []

        for node in scene.nodes where pose.isVisible(node.id) {
            let world = pose.world(node.id)
            switch node.content {
            case .light(let l):
                if lights.count < RenderFrame.maxLights {
                    let intensity = pose.lightIntensityOverrides[node.id] ?? l.intensity
                    lights.append(RenderLight(
                        isDirectional: l.type == .directional, position: world.translation,
                        direction: (-world.column(2)).normalized, color: l.color, intensity: intensity, range: l.range
                    ))
                }
            default: break
            }
            guard let kind = Picker.meshKind(for: node, includeEditorGizmos: options.showEditorGizmos) else { continue }
            let selected = node.id == options.selectedNodeID
            switch kind {
            case .primitive:
                let m = materialsByID[node.materialID ?? SurfaceMaterial.defaultMaterial.id] ?? SurfaceMaterial.defaultMaterial
                let base = pose.materialBaseColorOverrides[m.id] ?? m.baseColor
                let e = m.emissive
                items.append(DrawItem(
                    nodeID: node.id, mesh: kind, model: world, baseColor: base,
                    emissive: ColorRGBA(e.r * m.emissiveIntensity, e.g * m.emissiveIntensity, e.b * m.emissiveIntensity),
                    metallic: m.metallic, roughness: m.roughness, highlighted: selected, unlit: false
                ))
            case .cameraGizmo, .lightGizmo:
                let color = kind == .cameraGizmo ? gizmoCameraColor : gizmoLightColor
                items.append(DrawItem(
                    nodeID: node.id, mesh: kind, model: world, baseColor: selected ? selectionColor : color,
                    emissive: .black, metallic: 0, roughness: 1, highlighted: selected, unlit: true
                ))
            }
            if selected { lines += boxLines(kind: kind, world: world, color: selectionColor) }
        }

        if lights.isEmpty && options.addDefaultLightIfNone {
            lights.append(RenderLight(
                isDirectional: true, position: .zero, direction: Vec3(-0.4, -1, -0.6).normalized,
                color: .white, intensity: 1, range: 0
            ))
        }
        if options.showGrid { lines = gridLines() + lines }

        return RenderFrame(
            view: camera.viewMatrix, projection: camera.projectionMatrix(aspect: aspect), cameraPosition: camera.eye,
            background: scene.environment.backgroundColor, ambient: scene.environment.ambientColor,
            ambientIntensity: scene.environment.ambientIntensity, items: items, lights: lights, lines: lines
        )
    }

    public static func boxLines(kind: MeshKind, world: Mat4, color: ColorRGBA) -> [LineVertex] {
        let b = MeshFactory.localBounds(for: kind)
        let pad = 0.02
        let lo = b.min - Vec3(pad, pad, pad), hi = b.max + Vec3(pad, pad, pad)
        let c = (0..<8).map { i in
            world.transformPoint(Vec3(i & 1 == 0 ? lo.x : hi.x, i & 2 == 0 ? lo.y : hi.y, i & 4 == 0 ? lo.z : hi.z))
        }
        let edges = [(0, 1), (2, 3), (4, 5), (6, 7), (0, 2), (1, 3), (4, 6), (5, 7), (0, 4), (1, 5), (2, 6), (3, 7)]
        return edges.flatMap { [LineVertex(c[$0.0], color), LineVertex(c[$0.1], color)] }
    }

    public static func gridLines(halfExtent: Int = 10) -> [LineVertex] {
        var lines: [LineVertex] = []
        let e = Double(halfExtent)
        let minor = ColorRGBA(1, 1, 1, 0.07), major = ColorRGBA(1, 1, 1, 0.14)
        for i in -halfExtent...halfExtent where i != 0 {
            let c = i % 5 == 0 ? major : minor
            let v = Double(i)
            lines += [LineVertex(Vec3(v, 0, -e), c), LineVertex(Vec3(v, 0, e), c)]
            lines += [LineVertex(Vec3(-e, 0, v), c), LineVertex(Vec3(e, 0, v), c)]
        }
        let xAxis = ColorRGBA(0.92, 0.38, 0.42, 0.8), zAxis = ColorRGBA(0.36, 0.6, 0.98, 0.8)
        lines += [LineVertex(Vec3(-e, 0, 0), xAxis), LineVertex(Vec3(e, 0, 0), xAxis)]
        lines += [LineVertex(Vec3(0, 0, -e), zAxis), LineVertex(Vec3(0, 0, e), zAxis)]
        return lines
    }
}
