import Foundation
import HCGAnimationCore

/// A package that passed every validation check and is ready to play.
public struct LoadedPackage: Sendable {
    public var rootURL: URL
    public var manifest: PackageManifest
    public var scene: AnimationScene
    public var materials: [SurfaceMaterial]
    /// Bundled asset files by asset id (already verified against the manifest hashes).
    public var assetURLs: [StableID: URL]
}

/// Reads `.hcganim` packages defensively.
///
/// Packages are treated as untrusted input. Loading checks, in order: the folder itself, the
/// manifest size and schema, format version and required features, every listed path (relative,
/// no traversal, no links), that no unlisted or disallowed files are present, each file's size and
/// SHA-256, and finally the scene's internal references. Nothing in a package is ever executed.
public struct PackageLoader {
    public var limits: PackageLimits

    public init(limits: PackageLimits = .standard) {
        self.limits = limits
    }

    /// File extensions allowed inside packages (besides `manifest.json`).
    public static let allowedExtensions: Set<String> = Set(AssetKind.allowedExtensions.keys).union(["json"])

    /// Reads and checks only the manifest (fast; for listings).
    public func readManifest(at root: URL) throws -> PackageManifest {
        try checkRoot(root)
        let url = root.appendingPathComponent(PackageManifest.fileName)
        let data = try readLimited(url, path: PackageManifest.fileName, limit: limits.maxManifestBytes, missing: .missingManifest)
        return try decodeManifest(data)
    }

    public func load(from root: URL) throws -> LoadedPackage {
        let manifest = try readManifest(at: root)
        try validateManifestStructure(manifest)

        // 1. The package may contain exactly the listed files plus the manifest.
        let listed = Set(manifest.files.map(\.path))
        for found in try enumerateFiles(root) where found != PackageManifest.fileName && !listed.contains(found) {
            throw PackageError.unlistedFile(found)
        }

        // 2. Each listed file must exist, be a regular file, and match its size and hash.
        var urls: [String: URL] = [:]
        for entry in manifest.files {
            let url: URL
            do { url = try SafePath.resolve(entry.path, under: root) } catch let e as SafePathError { throw PackageError.unsafePath(e) }
            let attrs: [FileAttributeKey: Any]
            do { attrs = try FileManager.default.attributesOfItem(atPath: url.path) } catch { throw PackageError.missingFile(entry.path) }
            guard (attrs[.type] as? FileAttributeType) == .typeRegular else { throw PackageError.notARegularFile(entry.path) }
            let size = (attrs[.size] as? NSNumber)?.int64Value ?? -1
            guard size == entry.size else { throw PackageError.sizeMismatch(path: entry.path, expected: entry.size, actual: size) }
            guard try ContentHash.hex(fileAt: url) == entry.sha256 else { throw PackageError.hashMismatch(entry.path) }
            urls[entry.path] = url
        }

        // 3. The scene file.
        guard let sceneURL = urls[manifest.entry] else { throw PackageError.missingFile(manifest.entry) }
        let sceneFile = try decodeScene(try Data(contentsOf: sceneURL))
        let problems = SceneValidator.problems(in: sceneFile.scene, materials: sceneFile.materials)
        guard problems.isEmpty else { throw PackageError.invalidScene(problems) }

        // 4. Cross-references between manifest and scene.
        var assetURLs: [StableID: URL] = [:]
        let assetEntries = Set(manifest.files.filter { $0.role == .asset }.map(\.path))
        for asset in sceneFile.assets {
            guard assetEntries.contains(asset.path), let url = urls[asset.path] else {
                throw PackageError.dependency("asset “\(asset.name)” refers to “\(asset.path)”, which is not a listed asset file")
            }
            assetURLs[asset.id] = url
        }
        for clip in manifest.clips where sceneFile.scene.clip(clip.id) == nil {
            throw PackageError.dependency("the manifest lists clip “\(clip.name)” but the scene does not contain it")
        }
        if let d = manifest.playback.defaultClipID, sceneFile.scene.clip(d) == nil {
            throw PackageError.dependency("the default clip does not exist")
        }
        let sceneEvents = Set(sceneFile.scene.eventMappings.map(\.event))
        for e in manifest.events where !sceneEvents.contains(e) {
            throw PackageError.dependency("the manifest lists event “\(e)” but the scene has no mapping for it")
        }
        let sceneKeys = Set(sceneFile.scene.parameters.map(\.key))
        for p in manifest.parameters where !sceneKeys.contains(p.key) {
            throw PackageError.dependency("the manifest lists parameter “\(p.key)” but the scene does not define it")
        }
        // The features actually used must have been declared, so hosts can rely on the manifest.
        let used = Feature.required(by: sceneFile.scene, materials: sceneFile.materials, bundledAssets: !sceneFile.assets.isEmpty)
        let undeclared = used.filter { !manifest.compatibility.requiredFeatures.contains($0) }
        guard undeclared.isEmpty else {
            throw PackageError.invalidManifest("the scene uses features the manifest does not declare: \(undeclared.joined(separator: ", "))")
        }

        return LoadedPackage(rootURL: root, manifest: manifest, scene: sceneFile.scene, materials: sceneFile.materials, assetURLs: assetURLs)
    }

    // MARK: - Steps

    func checkRoot(_ root: URL) throws {
        var isDir: ObjCBool = false
        guard !SafePath.isSymbolicLink(root), FileManager.default.fileExists(atPath: root.path, isDirectory: &isDir), isDir.boolValue else {
            throw PackageError.notAPackage(root.lastPathComponent)
        }
    }

    func readLimited(_ url: URL, path: String, limit: Int64, missing: PackageError) throws -> Data {
        if SafePath.isSymbolicLink(url) { throw PackageError.unsafePath(.symbolicLink(path)) }
        let attrs: [FileAttributeKey: Any]
        do { attrs = try FileManager.default.attributesOfItem(atPath: url.path) } catch { throw missing }
        guard (attrs[.type] as? FileAttributeType) == .typeRegular else { throw PackageError.notARegularFile(path) }
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        guard size <= limit else { throw PackageError.tooLarge(path: path, limit: limit) }
        return try Data(contentsOf: url)
    }

    private struct ManifestHeader: Decodable {
        struct Compat: Decodable { var minimumEngineVersion: Int?; var requiredFeatures: [String]? }
        var format: String
        var formatVersion: Int
        var compatibility: Compat?
    }

    func decodeManifest(_ data: Data) throws -> PackageManifest {
        let d = PackageJSON.decoder()
        let header: ManifestHeader
        do { header = try d.decode(ManifestHeader.self, from: data) } catch let e as DecodingError {
            throw PackageError.invalidManifest(e.readableDescription)
        } catch {
            throw PackageError.invalidManifest("not valid JSON")
        }
        guard header.format == PackageManifest.formatIdentifier else {
            throw PackageError.incompatible(CompatibilityError(.wrongFormat(found: header.format, expected: PackageManifest.formatIdentifier), fileDescription: "an HCG animation package"))
        }
        guard header.formatVersion <= PackageManifest.currentFormatVersion else {
            throw PackageError.incompatible(CompatibilityError(.newerSchema(found: header.formatVersion, supported: PackageManifest.currentFormatVersion), fileDescription: "package"))
        }
        if let minEngine = header.compatibility?.minimumEngineVersion, minEngine > PackageManifest.engineVersion {
            throw PackageError.incompatible(CompatibilityError(.newerSchema(found: minEngine, supported: PackageManifest.engineVersion), fileDescription: "package's playback engine requirement"))
        }
        let missing = (header.compatibility?.requiredFeatures ?? []).filter { !Feature.supported.contains($0) }
        guard missing.isEmpty else { throw PackageError.incompatible(CompatibilityError(.unsupportedFeatures(missing), fileDescription: "package")) }
        do { return try d.decode(PackageManifest.self, from: data) } catch let e as DecodingError {
            throw PackageError.invalidManifest(e.readableDescription)
        }
    }

    func validateManifestStructure(_ m: PackageManifest) throws {
        guard m.files.count <= limits.maxFiles else { throw PackageError.invalidManifest("it lists more than \(limits.maxFiles) files") }
        var seen = Set<String>()
        var total: Int64 = 0
        for f in m.files {
            do { try SafePath.validateRelative(f.path) } catch let e as SafePathError { throw PackageError.unsafePath(e) }
            guard f.path != PackageManifest.fileName else { throw PackageError.invalidManifest("the manifest may not list itself") }
            guard seen.insert(f.path.lowercased()).inserted else { throw PackageError.invalidManifest("“\(f.path)” is listed twice") }
            guard PackageJSON.isSHA256Hex(f.sha256) else { throw PackageError.invalidManifest("“\(f.path)” has an invalid SHA-256") }
            guard f.size >= 0 else { throw PackageError.invalidManifest("“\(f.path)” has a negative size") }
            let ext = (f.path as NSString).pathExtension.lowercased()
            guard PackageLoader.allowedExtensions.contains(ext) else { throw PackageError.disallowedFileType(f.path) }
            let limit = f.role == .scene ? limits.maxSceneBytes : limits.maxAssetBytes
            guard f.size <= limit else { throw PackageError.tooLarge(path: f.path, limit: limit) }
            if f.role == .scene && ext != "json" { throw PackageError.invalidManifest("the scene file must be JSON") }
            total += f.size
        }
        guard total <= limits.maxTotalBytes else { throw PackageError.tooLarge(path: "The package", limit: limits.maxTotalBytes) }
        guard let entry = m.files.first(where: { $0.path == m.entry }), entry.role == .scene else {
            throw PackageError.invalidManifest("the entry “\(m.entry.prefix(80))” is not a listed scene file")
        }
        guard m.files.filter({ $0.role == .scene }).count == 1 else { throw PackageError.invalidManifest("exactly one scene file is required") }
        guard m.playback.speed > 0 && m.playback.speed <= 10, m.playback.frameRate >= 1 && m.playback.frameRate <= 240 else {
            throw PackageError.invalidManifest("playback settings are out of range")
        }
        for e in m.events where !NameRules.isValidKey(e) { throw PackageError.invalidManifest("event name “\(e.prefix(40))” is not valid") }
    }

    /// Lists every entry below `root` as relative paths, refusing links and special files.
    func enumerateFiles(_ root: URL) throws -> [String] {
        let fm = FileManager.default
        var result: [String] = []
        var stack: [(url: URL, rel: String, depth: Int)] = [(root, "", 0)]
        var visited = 0
        while let (dir, rel, depth) = stack.popLast() {
            let names = try fm.contentsOfDirectory(atPath: dir.path)
            for name in names.sorted() {
                visited += 1
                let childRel = rel.isEmpty ? name : rel + "/" + name
                guard visited <= limits.maxFiles * 4 else { throw PackageError.invalidManifest("the package contains too many entries") }
                let url = dir.appendingPathComponent(name)
                let attrs = try fm.attributesOfItem(atPath: url.path)
                switch attrs[.type] as? FileAttributeType {
                case .typeSymbolicLink?:
                    throw PackageError.unsafePath(.symbolicLink(childRel))
                case .typeDirectory?:
                    guard depth + 1 < SafePath.maxDepth else { throw PackageError.unsafePath(.invalid(childRel, reason: "it is nested too deeply")) }
                    stack.append((url, childRel, depth + 1))
                case .typeRegular?:
                    // macOS Finder metadata is harmless and commonly added when copying.
                    if name == ".DS_Store" { continue }
                    result.append(childRel)
                default:
                    throw PackageError.notARegularFile(childRel)
                }
            }
        }
        return result
    }

    func decodeScene(_ data: Data) throws -> PackageSceneFile {
        struct Header: Decodable { var format: String; var schemaVersion: Int }
        let d = PackageJSON.decoder()
        do {
            let h = try d.decode(Header.self, from: data)
            guard h.format == PackageSceneFile.formatIdentifier else {
                throw PackageError.incompatible(CompatibilityError(.wrongFormat(found: h.format, expected: PackageSceneFile.formatIdentifier), fileDescription: "a package scene"))
            }
            guard h.schemaVersion <= PackageSceneFile.currentSchemaVersion else {
                throw PackageError.incompatible(CompatibilityError(.newerSchema(found: h.schemaVersion, supported: PackageSceneFile.currentSchemaVersion), fileDescription: "package scene"))
            }
            return try d.decode(PackageSceneFile.self, from: data)
        } catch let e as DecodingError {
            throw PackageError.invalidScene([e.readableDescription])
        }
    }
}

extension PackageManifest {
    /// Version of the playback engine in this build. Packages declare the minimum they need.
    public static let engineVersion = 1
}
