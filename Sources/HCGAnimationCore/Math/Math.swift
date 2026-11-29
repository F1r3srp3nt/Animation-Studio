import Foundation

/// A 3-component vector stored in double precision. Used for transforms in documents and packages.
public struct Vec3: Codable, Hashable, Sendable, CustomStringConvertible {
    public var x: Double
    public var y: Double
    public var z: Double

    public init(_ x: Double, _ y: Double, _ z: Double) {
        self.x = x
        self.y = y
        self.z = z
    }

    public static let zero = Vec3(0, 0, 0)
    public static let one = Vec3(1, 1, 1)
    public static let up = Vec3(0, 1, 0)

    // Encoded as a compact JSON array [x, y, z].
    public init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        x = try c.decode(Double.self)
        y = try c.decode(Double.self)
        z = try c.decode(Double.self)
        guard c.isAtEnd else {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "A vector must have exactly 3 components.")
        }
        guard x.isFinite, y.isFinite, z.isFinite else {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "Vector components must be finite numbers.")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.unkeyedContainer()
        try c.encode(x)
        try c.encode(y)
        try c.encode(z)
    }

    public subscript(i: Int) -> Double {
        get { i == 0 ? x : (i == 1 ? y : z) }
        set {
            switch i {
            case 0: x = newValue
            case 1: y = newValue
            default: z = newValue
            }
        }
    }

    public var length: Double { (x * x + y * y + z * z).squareRoot() }
    public var normalized: Vec3 {
        let l = length
        return l > 1e-12 ? self / l : Vec3(0, 0, 0)
    }
    public var isFinite: Bool { x.isFinite && y.isFinite && z.isFinite }

    public static func + (a: Vec3, b: Vec3) -> Vec3 { Vec3(a.x + b.x, a.y + b.y, a.z + b.z) }
    public static func - (a: Vec3, b: Vec3) -> Vec3 { Vec3(a.x - b.x, a.y - b.y, a.z - b.z) }
    public static func * (a: Vec3, s: Double) -> Vec3 { Vec3(a.x * s, a.y * s, a.z * s) }
    public static func * (s: Double, a: Vec3) -> Vec3 { a * s }
    public static func / (a: Vec3, s: Double) -> Vec3 { Vec3(a.x / s, a.y / s, a.z / s) }
    public static prefix func - (a: Vec3) -> Vec3 { Vec3(-a.x, -a.y, -a.z) }
    public static func hadamard(_ a: Vec3, _ b: Vec3) -> Vec3 { Vec3(a.x * b.x, a.y * b.y, a.z * b.z) }

    public func dot(_ b: Vec3) -> Double { x * b.x + y * b.y + z * b.z }
    public func cross(_ b: Vec3) -> Vec3 {
        Vec3(y * b.z - z * b.y, z * b.x - x * b.z, x * b.y - y * b.x)
    }

    public static func lerp(_ a: Vec3, _ b: Vec3, _ t: Double) -> Vec3 { a + (b - a) * t }

    public func isApproximatelyEqual(to other: Vec3, tolerance: Double = 1e-9) -> Bool {
        abs(x - other.x) <= tolerance && abs(y - other.y) <= tolerance && abs(z - other.z) <= tolerance
    }

    public var description: String { "(\(x), \(y), \(z))" }
}

/// A column-major 4x4 matrix (same convention as Metal/simd): `m[c][r]`.
public struct Mat4: Equatable, Sendable {
    /// 16 values, column-major.
    public var m: [Double]

    public init(columnMajor values: [Double]) {
        precondition(values.count == 16)
        m = values
    }

    public static let identity = Mat4(columnMajor: [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1])

    public subscript(column: Int, row: Int) -> Double {
        get { m[column * 4 + row] }
        set { m[column * 4 + row] = newValue }
    }

    public static func * (a: Mat4, b: Mat4) -> Mat4 {
        var r = [Double](repeating: 0, count: 16)
        for c in 0..<4 {
            for row in 0..<4 {
                var s = 0.0
                for k in 0..<4 { s += a.m[k * 4 + row] * b.m[c * 4 + k] }
                r[c * 4 + row] = s
            }
        }
        return Mat4(columnMajor: r)
    }

    public func transformPoint(_ p: Vec3) -> Vec3 {
        let x = m[0] * p.x + m[4] * p.y + m[8] * p.z + m[12]
        let y = m[1] * p.x + m[5] * p.y + m[9] * p.z + m[13]
        let z = m[2] * p.x + m[6] * p.y + m[10] * p.z + m[14]
        let w = m[3] * p.x + m[7] * p.y + m[11] * p.z + m[15]
        return abs(w) > 1e-12 && abs(w - 1) > 1e-12 ? Vec3(x / w, y / w, z / w) : Vec3(x, y, z)
    }

    public func transformDirection(_ d: Vec3) -> Vec3 {
        Vec3(
            m[0] * d.x + m[4] * d.y + m[8] * d.z,
            m[1] * d.x + m[5] * d.y + m[9] * d.z,
            m[2] * d.x + m[6] * d.y + m[10] * d.z
        )
    }

    public var translation: Vec3 { Vec3(m[12], m[13], m[14]) }
    public func column(_ c: Int) -> Vec3 { Vec3(m[c * 4], m[c * 4 + 1], m[c * 4 + 2]) }

    public var transposed: Mat4 {
        var r = [Double](repeating: 0, count: 16)
        for c in 0..<4 { for row in 0..<4 { r[row * 4 + c] = m[c * 4 + row] } }
        return Mat4(columnMajor: r)
    }

    public static func translation(_ t: Vec3) -> Mat4 {
        Mat4(columnMajor: [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, t.x, t.y, t.z, 1])
    }

    public static func scale(_ s: Vec3) -> Mat4 {
        Mat4(columnMajor: [s.x, 0, 0, 0, 0, s.y, 0, 0, 0, 0, s.z, 0, 0, 0, 0, 1])
    }

    public static func rotationX(_ a: Double) -> Mat4 {
        let c = cos(a), s = sin(a)
        return Mat4(columnMajor: [1, 0, 0, 0, 0, c, s, 0, 0, -s, c, 0, 0, 0, 0, 1])
    }

    public static func rotationY(_ a: Double) -> Mat4 {
        let c = cos(a), s = sin(a)
        return Mat4(columnMajor: [c, 0, -s, 0, 0, 1, 0, 0, s, 0, c, 0, 0, 0, 0, 1])
    }

    public static func rotationZ(_ a: Double) -> Mat4 {
        let c = cos(a), s = sin(a)
        return Mat4(columnMajor: [c, s, 0, 0, -s, c, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1])
    }

    /// Euler rotation in degrees, applied X first, then Y, then Z (R = Rz · Ry · Rx).
    public static func rotationEulerDegrees(_ e: Vec3) -> Mat4 {
        let r = Double.pi / 180
        return rotationZ(e.z * r) * rotationY(e.y * r) * rotationX(e.x * r)
    }

    /// Right-handed look-at view matrix.
    public static func lookAt(eye: Vec3, target: Vec3, up: Vec3) -> Mat4 {
        let z = (eye - target).normalized
        var x = up.cross(z).normalized
        if x.length < 1e-9 { x = Vec3(1, 0, 0) }
        let y = z.cross(x)
        return Mat4(columnMajor: [
            x.x, y.x, z.x, 0,
            x.y, y.y, z.y, 0,
            x.z, y.z, z.z, 0,
            -x.dot(eye), -y.dot(eye), -z.dot(eye), 1,
        ])
    }

    /// Right-handed perspective projection with depth mapped to [0, 1] (Metal convention).
    public static func perspective(fovYRadians: Double, aspect: Double, near: Double, far: Double) -> Mat4 {
        let ys = 1 / tan(fovYRadians * 0.5)
        let xs = ys / max(aspect, 1e-6)
        let zs = far / (near - far)
        return Mat4(columnMajor: [xs, 0, 0, 0, 0, ys, 0, 0, 0, 0, zs, -1, 0, 0, zs * near, 0])
    }

    /// General inverse. Returns nil for singular matrices (e.g. zero scale).
    public var inverse: Mat4? {
        let a = m
        var inv = [Double](repeating: 0, count: 16)
        inv[0] = a[5] * a[10] * a[15] - a[5] * a[11] * a[14] - a[9] * a[6] * a[15] + a[9] * a[7] * a[14] + a[13] * a[6] * a[11] - a[13] * a[7] * a[10]
        inv[4] = -a[4] * a[10] * a[15] + a[4] * a[11] * a[14] + a[8] * a[6] * a[15] - a[8] * a[7] * a[14] - a[12] * a[6] * a[11] + a[12] * a[7] * a[10]
        inv[8] = a[4] * a[9] * a[15] - a[4] * a[11] * a[13] - a[8] * a[5] * a[15] + a[8] * a[7] * a[13] + a[12] * a[5] * a[11] - a[12] * a[7] * a[9]
        inv[12] = -a[4] * a[9] * a[14] + a[4] * a[10] * a[13] + a[8] * a[5] * a[14] - a[8] * a[6] * a[13] - a[12] * a[5] * a[10] + a[12] * a[6] * a[9]
        inv[1] = -a[1] * a[10] * a[15] + a[1] * a[11] * a[14] + a[9] * a[2] * a[15] - a[9] * a[3] * a[14] - a[13] * a[2] * a[11] + a[13] * a[3] * a[10]
        inv[5] = a[0] * a[10] * a[15] - a[0] * a[11] * a[14] - a[8] * a[2] * a[15] + a[8] * a[3] * a[14] + a[12] * a[2] * a[11] - a[12] * a[3] * a[10]
        inv[9] = -a[0] * a[9] * a[15] + a[0] * a[11] * a[13] + a[8] * a[1] * a[15] - a[8] * a[3] * a[13] - a[12] * a[1] * a[11] + a[12] * a[3] * a[9]
        inv[13] = a[0] * a[9] * a[14] - a[0] * a[10] * a[13] - a[8] * a[1] * a[14] + a[8] * a[2] * a[13] + a[12] * a[1] * a[10] - a[12] * a[2] * a[9]
        inv[2] = a[1] * a[6] * a[15] - a[1] * a[7] * a[14] - a[5] * a[2] * a[15] + a[5] * a[3] * a[14] + a[13] * a[2] * a[7] - a[13] * a[3] * a[6]
        inv[6] = -a[0] * a[6] * a[15] + a[0] * a[7] * a[14] + a[4] * a[2] * a[15] - a[4] * a[3] * a[14] - a[12] * a[2] * a[7] + a[12] * a[3] * a[6]
        inv[10] = a[0] * a[5] * a[15] - a[0] * a[7] * a[13] - a[4] * a[1] * a[15] + a[4] * a[3] * a[13] + a[12] * a[1] * a[7] - a[12] * a[3] * a[5]
        inv[14] = -a[0] * a[5] * a[14] + a[0] * a[6] * a[13] + a[4] * a[1] * a[14] - a[4] * a[2] * a[13] - a[12] * a[1] * a[6] + a[12] * a[2] * a[5]
        inv[3] = -a[1] * a[6] * a[11] + a[1] * a[7] * a[10] + a[5] * a[2] * a[11] - a[5] * a[3] * a[10] - a[9] * a[2] * a[7] + a[9] * a[3] * a[6]
        inv[7] = a[0] * a[6] * a[11] - a[0] * a[7] * a[10] - a[4] * a[2] * a[11] + a[4] * a[3] * a[10] + a[8] * a[2] * a[7] - a[8] * a[3] * a[6]
        inv[11] = -a[0] * a[5] * a[11] + a[0] * a[7] * a[9] + a[4] * a[1] * a[11] - a[4] * a[3] * a[9] - a[8] * a[1] * a[7] + a[8] * a[3] * a[5]
        inv[15] = a[0] * a[5] * a[10] - a[0] * a[6] * a[9] - a[4] * a[1] * a[10] + a[4] * a[2] * a[9] + a[8] * a[1] * a[6] - a[8] * a[2] * a[5]
        let det = a[0] * inv[0] + a[1] * inv[4] + a[2] * inv[8] + a[3] * inv[12]
        guard abs(det) > 1e-14 else { return nil }
        return Mat4(columnMajor: inv.map { $0 / det })
    }

    /// Single-precision values (column-major) for GPU upload.
    public var floats: [Float] { m.map(Float.init) }
}

/// An RGBA colour with components in 0...1 (sRGB encoded).
public struct ColorRGBA: Codable, Hashable, Sendable {
    public var r: Double
    public var g: Double
    public var b: Double
    public var a: Double

    public init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) {
        self.r = r
        self.g = g
        self.b = b
        self.a = a
    }

    public init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        r = try c.decode(Double.self)
        g = try c.decode(Double.self)
        b = try c.decode(Double.self)
        a = c.isAtEnd ? 1 : try c.decode(Double.self)
        guard c.isAtEnd else {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "A colour must have 3 or 4 components.")
        }
        for v in [r, g, b, a] where !(v.isFinite && v >= 0 && v <= 1) {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "Colour components must be between 0 and 1.")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.unkeyedContainer()
        try c.encode(r)
        try c.encode(g)
        try c.encode(b)
        try c.encode(a)
    }

    public static let white = ColorRGBA(1, 1, 1)
    public static let black = ColorRGBA(0, 0, 0)
    /// HCG accent cyan.
    public static let hcgCyan = ColorRGBA(0.36, 0.84, 0.91)
    /// HCG accent violet.
    public static let hcgViolet = ColorRGBA(0.58, 0.45, 0.95)
    public static let hcgObsidian = ColorRGBA(0.031, 0.039, 0.051)

    public static func lerp(_ a: ColorRGBA, _ b: ColorRGBA, _ t: Double) -> ColorRGBA {
        ColorRGBA(a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t, a.a + (b.a - a.a) * t)
    }

    /// Converts sRGB-encoded components to linear light.
    public var linear: ColorRGBA {
        func f(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return ColorRGBA(f(r), f(g), f(b), a)
    }
}

extension Double {
    func clamped(to range: ClosedRange<Double>) -> Double { Swift.min(Swift.max(self, range.lowerBound), range.upperBound) }
}
