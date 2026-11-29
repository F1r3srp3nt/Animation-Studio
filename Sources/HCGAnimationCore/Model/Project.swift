import Foundation

public enum AssetKind: String, Codable, CaseIterable, Sendable {
    case image, video, audio, model, data

    public var displayName: String {
        switch self {
        case .image: return "Image"
        case .video: return "Video"
        case .audio: return "Audio"
        case .model: return "3D model"
        case .data: return "Data"
        }
    }

    /// File extensions accepted for each kind. Nothing executable or scriptable is accepted.
    public static let allowedExtensions: [String: AssetKind] = [
        "png": .image, "jpg": .image, "jpeg": .image, "heic": .image, "tif": .image, "tiff": .image,
        "mp4": .video, "mov": .video, "m4v": .video,
        "wav": .audio, "m4a": .audio, "aac": .audio, "mp3": .audio,
        "usdz": .model, "obj": .model,
        "json": .data, "txt": .data,
    ]

    public static func forExtension(_ ext: String) -> AssetKind? { allowedExtensions[ext.lowercased()] }
}

/// A file stored inside the project bundle and referenced by a relative path.
public struct AssetRecord: Codable, Hashable, Identifiable, Sendable {
    public var id: StableID
    public var name: String
    public var kind: AssetKind
    /// Path relative to the project bundle, always below `Assets/`.
    public var relativePath: String
    public var sha256: String
    public var byteSize: Int64
    /// Whether the file is copied into exported runtime packages.
    public var includeInPackage: Bool

    public init(id: StableID = StableID(), name: String, kind: AssetKind, relativePath: String, sha256: String, byteSize: Int64, includeInPackage: Bool = false) {
        self.id = id
        self.name = name
        self.kind = kind
        self.relativePath = relativePath
        self.sha256 = sha256
        self.byteSize = byteSize
        self.includeInPackage = includeInPackage
    }
}

public struct ExportSettings: Codable, Hashable, Sendable {
    /// Stable package identifier reused for every export of this project, so players can recognise updates.
    public var packageID: StableID
    public var lastExportedVersion: SemanticVersion?

    public init(packageID: StableID = StableID(), lastExportedVersion: SemanticVersion? = nil) {
        self.packageID = packageID
        self.lastExportedVersion = lastExportedVersion
    }
}

/// The editable project document (`project.json` inside a `.animstudio` bundle).
///
/// Editable projects are distinct from runtime packages: they keep editor-only data and every
/// imported asset, while packages contain only what a player needs.
public struct ProjectDocument: Codable, Hashable, Sendable {
    public static let formatIdentifier = "hcg.animationstudio.project"
    public static let currentSchemaVersion = 1

    public var format: String
    public var schemaVersion: Int
    public var requiredFeatures: [String]
    public var id: StableID
    public var name: String
    public var createdAt: Date
    public var modifiedAt: Date
    public var generator: GeneratorInfo
    public var scenes: [AnimationScene]
    public var activeSceneID: StableID
    public var materials: [SurfaceMaterial]
    public var assets: [AssetRecord]
    public var exportSettings: ExportSettings

    public init(id: StableID = StableID(), name: String, scene: AnimationScene, materials: [SurfaceMaterial] = [], assets: [AssetRecord] = [], now: Date = Date()) {
        let whole = Date(timeIntervalSince1970: now.timeIntervalSince1970.rounded(.down))
        format = ProjectDocument.formatIdentifier
        schemaVersion = ProjectDocument.currentSchemaVersion
        requiredFeatures = []
        self.id = id
        self.name = name
        createdAt = whole
        modifiedAt = whole
        generator = .current
        scenes = [scene]
        activeSceneID = scene.id
        self.materials = materials
        self.assets = assets
        exportSettings = ExportSettings()
        refreshRequiredFeatures()
    }

    /// A new, empty project with one scene and one empty clip.
    public static func empty(name: String, now: Date = Date()) -> ProjectDocument {
        let clip = AnimationClip(name: "Main", duration: 4)
        var scene = AnimationScene(name: "Scene 1", clips: [clip])
        scene.playback.defaultClipID = clip.id
        return ProjectDocument(name: name, scene: scene, materials: [], now: now)
    }

    public var activeScene: AnimationScene {
        get { scenes.first { $0.id == activeSceneID } ?? scenes[0] }
        set {
            if let i = scenes.firstIndex(where: { $0.id == newValue.id }) { scenes[i] = newValue }
        }
    }

    public func material(_ id: StableID?) -> SurfaceMaterial? {
        guard let id else { return nil }
        return materials.first { $0.id == id }
    }

    public func asset(_ id: StableID) -> AssetRecord? { assets.first { $0.id == id } }

    /// The document with fields that only change when saving reset, for dirty-state comparison.
    public var withoutSaveMetadata: ProjectDocument {
        var d = self
        d.modifiedAt = Date(timeIntervalSince1970: 0)
        d.generator = .current
        d.requiredFeatures = []
        return d
    }

    public mutating func refreshRequiredFeatures() {
        var set = Set<String>()
        for s in scenes {
            set.formUnion(Feature.required(by: s, materials: materials, bundledAssets: assets.contains { $0.includeInPackage }))
        }
        requiredFeatures = set.sorted()
    }
}

/// A `major.minor.patch` version for exported packages.
public struct SemanticVersion: Codable, Hashable, Comparable, Sendable, CustomStringConvertible {
    public var major: Int
    public var minor: Int
    public var patch: Int

    public init(_ major: Int, _ minor: Int, _ patch: Int) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    public init?(_ string: String) {
        let parts = string.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, let a = Int(parts[0]), let b = Int(parts[1]), let c = Int(parts[2]), a >= 0, b >= 0, c >= 0,
              parts.allSatisfy({ $0.count <= 6 && $0.allSatisfy(\.isNumber) })
        else { return nil }
        self.init(a, b, c)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        let s = try c.decode(String.self)
        guard let v = SemanticVersion(s) else {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "Invalid version “\(s.prefix(20))”; expected major.minor.patch.")
        }
        self = v
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(description)
    }

    public var description: String { "\(major).\(minor).\(patch)" }
    public var nextPatch: SemanticVersion { SemanticVersion(major, minor, patch + 1) }

    public static func < (a: SemanticVersion, b: SemanticVersion) -> Bool {
        (a.major, a.minor, a.patch) < (b.major, b.minor, b.patch)
    }
}
