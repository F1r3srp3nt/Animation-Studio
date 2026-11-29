import Foundation

/// Meshes the renderer knows how to draw. All primitives are unit-sized and centred on the origin.
public enum MeshKind: Hashable, Sendable {
    case primitive(MeshPrimitive)
    /// Editor-only marker for camera nodes (a small pyramid pointing down −Z).
    case cameraGizmo
    /// Editor-only marker for light nodes (a small octahedron).
    case lightGizmo
}

/// Interleaved triangle mesh: position (3 floats) + normal (3 floats) per vertex.
public struct MeshData: Sendable {
    public var vertices: [Float]
    public var indices: [UInt32]

    public static let floatsPerVertex = 6
    public var vertexCount: Int { vertices.count / MeshData.floatsPerVertex }

    public init(vertices: [Float] = [], indices: [UInt32] = []) {
        self.vertices = vertices
        self.indices = indices
    }

    mutating func addVertex(_ p: Vec3, _ n: Vec3) -> UInt32 {
        let index = UInt32(vertexCount)
        vertices += [Float(p.x), Float(p.y), Float(p.z), Float(n.x), Float(n.y), Float(n.z)]
        return index
    }

    mutating func addFlatTriangle(_ a: Vec3, _ b: Vec3, _ c: Vec3) {
        let n = (b - a).cross(c - a).normalized
        let i0 = addVertex(a, n), i1 = addVertex(b, n), i2 = addVertex(c, n)
        indices += [i0, i1, i2]
    }
}

public enum MeshFactory {
    public static func mesh(for kind: MeshKind) -> MeshData {
        switch kind {
        case .primitive(.cube): return cube()
        case .primitive(.sphere): return sphere(segments: 32, rings: 16)
        case .primitive(.plane): return plane()
        case .cameraGizmo: return cameraGizmo()
        case .lightGizmo: return lightGizmo()
        }
    }

    /// Unit cube from −0.5 to 0.5 with per-face normals (counter-clockwise front faces).
    public static func cube() -> MeshData {
        var m = MeshData()
        let faces: [(n: Vec3, u: Vec3, v: Vec3)] = [
            (Vec3(1, 0, 0), Vec3(0, 0, -1), Vec3(0, 1, 0)),
            (Vec3(-1, 0, 0), Vec3(0, 0, 1), Vec3(0, 1, 0)),
            (Vec3(0, 1, 0), Vec3(1, 0, 0), Vec3(0, 0, -1)),
            (Vec3(0, -1, 0), Vec3(1, 0, 0), Vec3(0, 0, 1)),
            (Vec3(0, 0, 1), Vec3(1, 0, 0), Vec3(0, 1, 0)),
            (Vec3(0, 0, -1), Vec3(-1, 0, 0), Vec3(0, 1, 0)),
        ]
        for f in faces {
            let c = f.n * 0.5
            let corners = [c - f.u * 0.5 - f.v * 0.5, c + f.u * 0.5 - f.v * 0.5, c + f.u * 0.5 + f.v * 0.5, c - f.u * 0.5 + f.v * 0.5]
            let base = corners.map { m.addVertex($0, f.n) }
            m.indices += [base[0], base[1], base[2], base[0], base[2], base[3]]
        }
        return m
    }

    /// UV sphere of radius 0.5.
    public static func sphere(segments: Int, rings: Int) -> MeshData {
        var m = MeshData()
        for r in 0...rings {
            let phi = Double.pi * Double(r) / Double(rings)
            for s in 0...segments {
                let theta = 2 * Double.pi * Double(s) / Double(segments)
                let n = Vec3(sin(phi) * cos(theta), cos(phi), -sin(phi) * sin(theta))
                _ = m.addVertex(n * 0.5, n)
            }
        }
        let stride = UInt32(segments + 1)
        for r in 0..<UInt32(rings) {
            for s in 0..<UInt32(segments) {
                let a = r * stride + s, b = a + stride
                m.indices += [a, b, a + 1, a + 1, b, b + 1]
            }
        }
        return m
    }

    /// Unit plane on XZ facing +Y, double-sided by duplicating faces.
    public static func plane() -> MeshData {
        var m = MeshData()
        let p = [Vec3(-0.5, 0, 0.5), Vec3(0.5, 0, 0.5), Vec3(0.5, 0, -0.5), Vec3(-0.5, 0, -0.5)]
        m.addFlatTriangle(p[0], p[1], p[2])
        m.addFlatTriangle(p[0], p[2], p[3])
        m.addFlatTriangle(p[2], p[1], p[0])
        m.addFlatTriangle(p[3], p[2], p[0])
        return m
    }

    public static func cameraGizmo() -> MeshData {
        var m = MeshData()
        let apex = Vec3(0, 0, 0)
        let d = -0.45, w = 0.22, h = 0.16
        let c = [Vec3(-w, -h, d), Vec3(w, -h, d), Vec3(w, h, d), Vec3(-w, h, d)]
        for i in 0..<4 { m.addFlatTriangle(apex, c[i], c[(i + 1) % 4]) }
        m.addFlatTriangle(c[0], c[2], c[1])
        m.addFlatTriangle(c[0], c[3], c[2])
        // Small body behind the lens.
        let b = 0.12
        let back = [Vec3(-b, -b, 0.05), Vec3(b, -b, 0.05), Vec3(b, b, 0.05), Vec3(-b, b, 0.05)]
        let backFar = back.map { Vec3($0.x, $0.y, 0.3) }
        for i in 0..<4 {
            let j = (i + 1) % 4
            m.addFlatTriangle(back[i], back[j], backFar[j])
            m.addFlatTriangle(back[i], backFar[j], backFar[i])
        }
        m.addFlatTriangle(backFar[0], backFar[1], backFar[2])
        m.addFlatTriangle(backFar[0], backFar[2], backFar[3])
        return m
    }

    public static func lightGizmo() -> MeshData {
        var m = MeshData()
        let r = 0.18
        let top = Vec3(0, r, 0), bottom = Vec3(0, -r, 0)
        let ring = [Vec3(r, 0, 0), Vec3(0, 0, -r), Vec3(-r, 0, 0), Vec3(0, 0, r)]
        for i in 0..<4 {
            let j = (i + 1) % 4
            m.addFlatTriangle(top, ring[i], ring[j])
            m.addFlatTriangle(bottom, ring[j], ring[i])
        }
        return m
    }

    /// Local-space bounds used for picking and selection outlines.
    public static func localBounds(for kind: MeshKind) -> (min: Vec3, max: Vec3) {
        switch kind {
        case .primitive(.cube), .primitive(.sphere): return (Vec3(-0.5, -0.5, -0.5), Vec3(0.5, 0.5, 0.5))
        case .primitive(.plane): return (Vec3(-0.5, -0.02, -0.5), Vec3(0.5, 0.02, 0.5))
        case .cameraGizmo: return (Vec3(-0.25, -0.2, -0.5), Vec3(0.25, 0.2, 0.32))
        case .lightGizmo: return (Vec3(-0.2, -0.2, -0.2), Vec3(0.2, 0.2, 0.2))
        }
    }
}
