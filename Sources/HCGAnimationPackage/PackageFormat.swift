import Foundation
import HCGAnimationCore

/// `manifest.json` at the root of a `.hcganim` runtime package.
///
/// The manifest is the only file a host app needs to read to decide whether it can play a package:
/// it lists every file with its size and SHA-256, the features required, and what the host can
/// control (clips, parameters, events). See docs/FORMATS.md.
public struct PackageManifest: Codable, Hashable, Sendable {
    public static let formatIdentifier = "hcg.animation.package"
    public static let currentFormatVersion = 1
    public static let fileName = "manifest.json"

    public struct Source: Codable, Hashable, Sendable {
        public var projectID: StableID
        public var sceneID: StableID
    }

    public struct Compatibility: Codable, Hashable, Sendable {
        /// Minimum `AnimationPlayer.engineVersion` able to play this package.
        public var minimumEngineVersion: Int
        public var requiredFeatures: [String]
        /// Shading model the content was authored for.
        public var renderer: String
    }

    public enum FileRole: String, Codable, Sendable {
        case scene, asset
    }

    public struct FileEntry: Codable, Hashable, Sendable {
        public var path: String
        public var role: FileRole
        public var size: Int64
        public var sha256: String
    }

    public struct Playback: Codable, Hashable, Sendable {
        public var defaultClipID: StableID?
        public var autoplay: Bool
        public var loopMode: LoopMode
        public var speed: Double
        public var frameRate: Double
    }

    public struct ClipSummary: Codable, Hashable, Sendable {
        public var id: StableID
        public var name: String
        public var duration: Double
    }

    public struct ParameterSummary: Codable, Hashable, Sendable {
        public var key: String
        public var displayName: String
        public var kind: String
        public var defaultValue: ParameterValue
        public var minimum: Double?
        public var maximum: Double?
    }

    public var format: String
    public var formatVersion: Int
    public var packageID: StableID
    public var packageVersion: SemanticVersion
    public var name: String
    public var createdAt: Date
    public var generator: GeneratorInfo
    public var source: Source
    public var compatibility: Compatibility
    /// Path of the scene file (role `scene`).
    public var entry: String
    public var files: [FileEntry]
    public var playback: Playback
    public var clips: [ClipSummary]
    public var parameters: [ParameterSummary]
    public var events: [String]
}

/// `scene.json`: the runtime scene. Contains no editor-only state.
public struct PackageSceneFile: Codable, Hashable, Sendable {
    public static let formatIdentifier = "hcg.animation.scene"
    public static let currentSchemaVersion = 1
    public static let fileName = "scene.json"

    public struct AssetReference: Codable, Hashable, Sendable {
        public var id: StableID
        public var name: String
        public var kind: AssetKind
        /// Path relative to the package root (listed in the manifest with role `asset`).
        public var path: String
    }

    public var format: String
    public var schemaVersion: Int
    public var scene: AnimationScene
    public var materials: [SurfaceMaterial]
    public var assets: [AssetReference]
}

/// Hard limits enforced when reading packages from untrusted sources.
public struct PackageLimits: Sendable {
    public var maxManifestBytes: Int64 = 1 << 20
    public var maxSceneBytes: Int64 = 32 << 20
    public var maxAssetBytes: Int64 = 512 << 20
    public var maxTotalBytes: Int64 = 2 << 30
    public var maxFiles = 512

    public init() {}
    public static let standard = PackageLimits()
}

public enum PackageError: Error, LocalizedError {
    case notAPackage(String)
    case missingManifest
    case tooLarge(path: String, limit: Int64)
    case invalidManifest(String)
    case incompatible(CompatibilityError)
    case unsafePath(SafePathError)
    case missingFile(String)
    case notARegularFile(String)
    case sizeMismatch(path: String, expected: Int64, actual: Int64)
    case hashMismatch(String)
    case unlistedFile(String)
    case disallowedFileType(String)
    case invalidScene([String])
    case dependency(String)
    case exportFailed(String)
    case destinationExists(String)

    public var errorDescription: String? {
        switch self {
        case .notAPackage(let n): return "“\(n)” is not an HCG animation package (.hcganim folder)."
        case .missingManifest: return "The package has no manifest.json."
        case .tooLarge(let p, let limit): return "“\(p)” is larger than the \(PackageJSON.megabytes(limit)) limit."
        case .invalidManifest(let d): return "The package manifest is invalid: \(d)."
        case .incompatible(let c): return c.errorDescription
        case .unsafePath(let e): return e.errorDescription
        case .missingFile(let p): return "The package is missing “\(p)”, which its manifest lists."
        case .notARegularFile(let p): return "“\(p)” is not a regular file."
        case .sizeMismatch(let p, let e, let a): return "“\(p)” is \(a) bytes but the manifest says \(e). The package is damaged or was modified."
        case .hashMismatch(let p): return "“\(p)” does not match its SHA-256 in the manifest. The package is damaged or was modified."
        case .unlistedFile(let p): return "“\(p)” is in the package but not in its manifest. Packages may only contain listed files."
        case .disallowedFileType(let p): return "“\(p)” has a file type packages may not contain. Packages hold declarative data and media only; scripts and executables are refused."
        case .invalidScene(let problems): return "The package scene is inconsistent: " + problems.prefix(5).joined(separator: " ")
        case .dependency(let d): return "A package reference is broken: \(d)."
        case .exportFailed(let d): return "Export failed: \(d)"
        case .destinationExists(let n): return "“\(n)” already exists."
        }
    }

    public var recoverySuggestion: String? {
        switch self {
        case .incompatible(let c): return c.recoverySuggestion
        case .destinationExists: return "Choose a new version number or a different folder."
        case .exportFailed: return "Check that the destination folder is writable and has free space, then export again."
        default: return "Export the package again from Animation Studio ⭐ and copy it without modification."
        }
    }
}

enum PackageJSON {
    static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }

    static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    static func megabytes(_ bytes: Int64) -> String {
        bytes >= 1 << 20 ? "\(bytes >> 20) MB" : "\(bytes) bytes"
    }

    static func isSHA256Hex(_ s: String) -> Bool {
        s.utf8.count == 64 && s.utf8.allSatisfy { ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) }
    }
}
