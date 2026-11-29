import Foundation

/// A stable identifier for projects, scenes, nodes, materials, assets, clips, tracks and keyframes.
///
/// Identifiers are created once and never change, so references survive renames, reordering,
/// save/reopen and export. They are encoded as plain JSON strings of 1–64 characters drawn from
/// `[A-Za-z0-9._-]`; anything else is rejected while decoding.
public struct StableID: Hashable, Comparable, Codable, Sendable, CustomStringConvertible, ExpressibleByStringLiteral {
    public let rawValue: String

    /// Creates a new random identifier (lower-case UUID).
    public init() {
        rawValue = UUID().uuidString.lowercased()
    }

    /// Wraps an existing identifier. Use `StableID.validated(_:)` for untrusted input.
    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    public init(stringLiteral value: String) {
        self.init(value)
    }

    public static func isValid(_ raw: String) -> Bool {
        guard (1...64).contains(raw.utf8.count) else { return false }
        return raw.utf8.allSatisfy { b in
            (b >= 0x30 && b <= 0x39) || (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A) || b == 0x2E || b == 0x5F || b == 0x2D
        }
    }

    public static func validated(_ raw: String) -> StableID? {
        isValid(raw) ? StableID(raw) : nil
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        let raw = try c.decode(String.self)
        guard StableID.isValid(raw) else {
            throw DecodingError.dataCorruptedError(
                in: c,
                debugDescription: "Invalid identifier '\(raw.prefix(80))': use 1–64 characters from A–Z, a–z, 0–9, '.', '_' or '-'."
            )
        }
        rawValue = raw
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }

    public static func < (a: StableID, b: StableID) -> Bool { a.rawValue < b.rawValue }
    public var description: String { rawValue }
}
