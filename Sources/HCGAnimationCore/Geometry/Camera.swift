import Foundation

public struct Ray: Sendable {
    public var origin: Vec3
    public var direction: Vec3

    public init(origin: Vec3, direction: Vec3) {
        self.origin = origin
        self.direction = direction
    }

    public func point(at t: Double) -> Vec3 { origin + direction * t }

    /// Slab test against an axis-aligned box. Returns the entry distance (in units of `direction`).
    public func intersectBox(min lo: Vec3, max hi: Vec3) -> Double? {
        var tMin = -Double.infinity
        var tMax = Double.infinity
        for i in 0..<3 {
            let o = origin[i], d = direction[i]
            if abs(d) < 1e-12 {
                if o < lo[i] || o > hi[i] { return nil }
            } else {
                var t0 = (lo[i] - o) / d
                var t1 = (hi[i] - o) / d
                if t0 > t1 { swap(&t0, &t1) }
                tMin = max(tMin, t0)
                tMax = min(tMax, t1)
                if tMin > tMax { return nil }
            }
        }
        if tMax < 0 { return nil }
        return tMin >= 0 ? tMin : tMax
    }

    /// Intersection with a sphere centred at `center`. Returns the nearest non-negative distance.
    public func intersectSphere(center: Vec3, radius: Double) -> Double? {
        let oc = origin - center
        let a = direction.dot(direction)
        let b = 2 * oc.dot(direction)
        let c = oc.dot(oc) - radius * radius
        let disc = b * b - 4 * a * c
        guard disc >= 0, a > 0 else { return nil }
        let s = disc.squareRoot()
        let t0 = (-b - s) / (2 * a), t1 = (-b + s) / (2 * a)
        if t0 >= 0 { return t0 }
        if t1 >= 0 { return t1 }
        return nil
    }
}

/// The editor's free orbit camera (not part of the scene).
public struct OrbitCamera: Codable, Hashable, Sendable {
    public var target: Vec3
    public var distance: Double
    public var yaw: Double
    public var pitch: Double
    public var fieldOfView: Double

    public init(target: Vec3 = Vec3(0, 0.5, 0), distance: Double = 9, yaw: Double = 35, pitch: Double = 24, fieldOfView: Double = 45) {
        self.target = target
        self.distance = distance
        self.yaw = yaw
        self.pitch = pitch
        self.fieldOfView = fieldOfView
    }

    public var eye: Vec3 {
        let y = yaw * .pi / 180, p = pitch * .pi / 180
        return target + Vec3(cos(p) * sin(y), sin(p), cos(p) * cos(y)) * distance
    }

    /// Orbits by a mouse delta in points.
    public mutating func orbit(deltaX: Double, deltaY: Double) {
        yaw -= deltaX * 0.4
        pitch = (pitch + deltaY * 0.4).clamped(to: -89...89)
        yaw = yaw.truncatingRemainder(dividingBy: 360)
    }

    public mutating func zoom(by factor: Double) {
        distance = (distance * factor).clamped(to: 0.5...200)
    }

    /// Pans the target in the view plane. `viewHeight` is the viewport height in points.
    public mutating func pan(deltaX: Double, deltaY: Double, viewHeight: Double) {
        let view = cameraView
        let unitsPerPoint = 2 * distance * tan(fieldOfView * .pi / 360) / max(viewHeight, 1)
        target = target - view.right * (deltaX * unitsPerPoint) + view.up * (deltaY * unitsPerPoint)
    }

    /// Frames a point so it is centred and comfortably visible.
    public mutating func focus(on point: Vec3, radius: Double = 1) {
        target = point
        distance = max(2.5, radius * 4)
    }

    public var cameraView: CameraView {
        CameraView(eye: eye, target: target, up: .up, fieldOfView: fieldOfView, near: 0.05, far: 500)
    }
}

/// A resolved perspective camera: position, orientation and lens.
public struct CameraView: Sendable {
    public var eye: Vec3
    public var forward: Vec3
    public var right: Vec3
    public var up: Vec3
    /// Vertical field of view in degrees.
    public var fieldOfView: Double
    public var near: Double
    public var far: Double

    public init(eye: Vec3, target: Vec3, up worldUp: Vec3, fieldOfView: Double, near: Double, far: Double) {
        self.eye = eye
        forward = (target - eye).normalized
        var r = forward.cross(worldUp).normalized
        if r.length < 1e-9 { r = Vec3(1, 0, 0) }
        right = r
        up = r.cross(forward)
        self.fieldOfView = fieldOfView
        self.near = near
        self.far = far
    }

    /// A camera at a node's world transform looking down its local −Z axis.
    public init(world: Mat4, settings: CameraSettings) {
        eye = world.translation
        forward = (-world.column(2)).normalized
        var r = world.column(0).normalized
        if r.length < 1e-9 { r = Vec3(1, 0, 0) }
        up = r.cross(forward).normalized
        right = forward.cross(up).normalized
        fieldOfView = settings.fieldOfView
        near = settings.near
        far = settings.far
    }

    public var viewMatrix: Mat4 { Mat4.lookAt(eye: eye, target: eye + forward, up: up) }

    public func projectionMatrix(aspect: Double) -> Mat4 {
        Mat4.perspective(fovYRadians: fieldOfView * .pi / 180, aspect: aspect, near: near, far: far)
    }

    /// A world-space ray through a point given in view coordinates with the origin at the top-left.
    public func ray(throughX x: Double, y: Double, viewWidth: Double, viewHeight: Double) -> Ray {
        let w = max(viewWidth, 1), h = max(viewHeight, 1)
        let ndcX = 2 * x / w - 1
        let ndcY = 1 - 2 * y / h
        let tanHalf = tan(fieldOfView * .pi / 360)
        let aspect = w / h
        let dir = forward + right * (ndcX * tanHalf * aspect) + up * (ndcY * tanHalf)
        return Ray(origin: eye, direction: dir.normalized)
    }
}

public enum Picker {
    /// The mesh kind used to draw (and pick) a node, if any.
    public static func meshKind(for node: SceneNode, includeEditorGizmos: Bool) -> MeshKind? {
        switch node.content {
        case .mesh(let p): return .primitive(p)
        case .camera: return includeEditorGizmos ? .cameraGizmo : nil
        case .light: return includeEditorGizmos ? .lightGizmo : nil
        case .group: return nil
        }
    }

    /// Returns the nearest visible node hit by the ray.
    public static func pick(ray: Ray, scene: AnimationScene, pose: ScenePose, includeEditorGizmos: Bool = true) -> StableID? {
        var best: (id: StableID, t: Double)?
        for node in scene.nodes where pose.isVisible(node.id) {
            guard let kind = meshKind(for: node, includeEditorGizmos: includeEditorGizmos),
                  let inv = pose.world(node.id).inverse else { continue }
            // Affine transforms keep the ray parameter, so distances compare across nodes.
            let local = Ray(origin: inv.transformPoint(ray.origin), direction: inv.transformDirection(ray.direction))
            let t: Double?
            if kind == .primitive(.sphere) {
                t = local.intersectSphere(center: .zero, radius: 0.5)
            } else {
                let b = MeshFactory.localBounds(for: kind)
                t = local.intersectBox(min: b.min, max: b.max)
            }
            if let t, t >= 0, t < (best?.t ?? .infinity) { best = (node.id, t) }
        }
        return best?.id
    }
}
