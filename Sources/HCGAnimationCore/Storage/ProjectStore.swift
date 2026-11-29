import Foundation

public enum ProjectStoreError: Error, LocalizedError {
    case notAProject(URL)
    case tooLarge(String)
    case corrupt(String)
    case invalidDocument([String])
    case saveFailed(underlying: String)
    case verificationFailed
    case destinationExists(URL)
    case assetRejected(String)

    public var errorDescription: String? {
        switch self {
        case .notAProject(let url): return "“\(url.lastPathComponent)” is not an Animation Studio ⭐ project."
        case .tooLarge(let what): return "\(what) is larger than this build accepts."
        case .corrupt(let detail): return "The project file is damaged: \(detail)."
        case .invalidDocument(let problems): return "The project has inconsistencies: " + problems.prefix(5).joined(separator: " ")
        case .saveFailed(let u): return "The project could not be saved: \(u)"
        case .verificationFailed: return "The saved file did not read back correctly."
        case .destinationExists(let url): return "“\(url.lastPathComponent)” already exists."
        case .assetRejected(let reason): return "The asset was not imported: \(reason)"
        }
    }

    public var recoverySuggestion: String? {
        switch self {
        case .saveFailed, .verificationFailed:
            return "Your changes are still open and have not been lost. Free some disk space or choose Save As… to save to another location."
        case .corrupt:
            return "If a backup exists it is opened automatically. Otherwise restore the project from your own backups."
        case .destinationExists:
            return "Choose a different name or location."
        default:
            return nil
        }
    }
}

public struct LoadedProject {
    public var document: ProjectDocument
    public var recoveredFromBackup: Bool
    public var warnings: [String]
}

/// Reads and writes `.animstudio` project bundles.
///
/// Layout:
///
///     MyProject.animstudio/
///       project.json          the document (written atomically)
///       project.backup.json   the previous good version, kept for recovery
///       Assets/               imported files, referenced by relative path
///
/// Saving never leaves a half-written `project.json`: data is written to a temporary file and
/// renamed into place, then read back and compared. If anything fails the error says so and the
/// caller keeps its unsaved changes.
public struct ProjectStore {
    public static let bundleExtension = "animstudio"
    public static let documentFileName = "project.json"
    public static let backupFileName = "project.backup.json"
    public static let assetsDirectoryName = "Assets"
    public static let maxDocumentBytes = 64 * 1024 * 1024
    public static let maxAssetBytes: Int64 = 2 * 1024 * 1024 * 1024

    /// Writes data to a URL atomically. Replaceable for failure-injection tests.
    public var writeData: (Data, URL) throws -> Void = { data, url in try data.write(to: url, options: .atomic) }
    public var now: () -> Date = { Date() }

    public init() {}

    // MARK: Encoding

    public static func encode(_ document: ProjectDocument) throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return try e.encode(document)
    }

    private struct Header: Decodable {
        var format: String
        var schemaVersion: Int
        var requiredFeatures: [String]?
    }

    public static func decode(_ data: Data) throws -> ProjectDocument {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        let header: Header
        do {
            header = try d.decode(Header.self, from: data)
        } catch let e as DecodingError {
            throw ProjectStoreError.corrupt(e.readableDescription)
        } catch {
            throw ProjectStoreError.corrupt("not valid JSON")
        }
        guard header.format == ProjectDocument.formatIdentifier else {
            throw CompatibilityError(.wrongFormat(found: header.format, expected: ProjectDocument.formatIdentifier), fileDescription: "an Animation Studio ⭐ project")
        }
        guard header.schemaVersion <= ProjectDocument.currentSchemaVersion else {
            throw CompatibilityError(.newerSchema(found: header.schemaVersion, supported: ProjectDocument.currentSchemaVersion), fileDescription: "project")
        }
        let missing = (header.requiredFeatures ?? []).filter { !Feature.supported.contains($0) }
        guard missing.isEmpty else { throw CompatibilityError(.unsupportedFeatures(missing), fileDescription: "project") }
        do {
            let doc = try d.decode(ProjectDocument.self, from: data)
            guard !doc.scenes.isEmpty else { throw ProjectStoreError.corrupt("the project has no scenes") }
            return doc
        } catch let e as DecodingError {
            throw ProjectStoreError.corrupt(e.readableDescription)
        }
    }

    // MARK: Create / save

    /// Creates a new bundle `<parent>/<name>.animstudio` and saves `document` into it.
    public func create(_ document: ProjectDocument, in parent: URL) throws -> URL {
        let url = parent.appendingPathComponent(SafePath.sanitizeFileName(document.name) + "." + ProjectStore.bundleExtension)
        if FileManager.default.fileExists(atPath: url.path) { throw ProjectStoreError.destinationExists(url) }
        _ = try save(document, to: url)
        return url
    }

    /// Saves atomically and returns the document as saved (with an updated modification date).
    public func save(_ document: ProjectDocument, to bundle: URL) throws -> ProjectDocument {
        var doc = document
        let problems = doc.scenes.flatMap { SceneValidator.problems(in: $0, materials: doc.materials) }
        guard problems.isEmpty else { throw ProjectStoreError.invalidDocument(problems) }
        doc.modifiedAt = Date(timeIntervalSince1970: now().timeIntervalSince1970.rounded(.down))
        doc.generator = .current
        doc.refreshRequiredFeatures()

        let fm = FileManager.default
        do {
            if SafePath.isSymbolicLink(bundle) { throw SafePathError.symbolicLink(bundle.lastPathComponent) }
            try fm.createDirectory(at: bundle.appendingPathComponent(ProjectStore.assetsDirectoryName), withIntermediateDirectories: true)
            let data = try ProjectStore.encode(doc)
            let docURL = bundle.appendingPathComponent(ProjectStore.documentFileName)
            // Keep the previous good version as a backup before replacing it.
            if let previous = try? Data(contentsOf: docURL), (try? ProjectStore.decode(previous)) != nil {
                try writeData(previous, bundle.appendingPathComponent(ProjectStore.backupFileName))
            }
            try writeData(data, docURL)
            guard let readBack = try? Data(contentsOf: docURL), readBack == data else { throw ProjectStoreError.verificationFailed }
        } catch let e as ProjectStoreError {
            throw e
        } catch {
            throw ProjectStoreError.saveFailed(underlying: error.localizedDescription)
        }
        return doc
    }

    /// Saves to a new bundle, copying imported assets from `source` when given. The new bundle is
    /// assembled next to the destination and moved into place only when complete.
    public func saveAs(_ document: ProjectDocument, from source: URL?, to destination: URL, replaceExisting: Bool) throws -> ProjectDocument {
        let fm = FileManager.default
        if fm.fileExists(atPath: destination.path) && !replaceExisting { throw ProjectStoreError.destinationExists(destination) }
        let staging = destination.deletingLastPathComponent()
            .appendingPathComponent(".\(destination.lastPathComponent).saving-\(UUID().uuidString.prefix(8))")
        do {
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            let stagingAssets = staging.appendingPathComponent(ProjectStore.assetsDirectoryName)
            try fm.createDirectory(at: stagingAssets, withIntermediateDirectories: true)
            if let source, source.standardizedFileURL != destination.standardizedFileURL {
                for asset in document.assets {
                    let from = try SafePath.resolve(asset.relativePath, under: source)
                    guard fm.fileExists(atPath: from.path) else { continue }
                    let to = try SafePath.resolve(asset.relativePath, under: staging)
                    try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try fm.copyItem(at: from, to: to)
                }
            }
            let saved = try save(document, to: staging)
            if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
            try fm.moveItem(at: staging, to: destination)
            return saved
        } catch {
            try? fm.removeItem(at: staging)
            if let e = error as? ProjectStoreError { throw e }
            throw ProjectStoreError.saveFailed(underlying: error.localizedDescription)
        }
    }

    // MARK: Load

    public func load(from bundle: URL) throws -> LoadedProject {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: bundle.path, isDirectory: &isDir), isDir.boolValue, !SafePath.isSymbolicLink(bundle) else {
            throw ProjectStoreError.notAProject(bundle)
        }
        let docURL = bundle.appendingPathComponent(ProjectStore.documentFileName)
        let backupURL = bundle.appendingPathComponent(ProjectStore.backupFileName)

        func read(_ url: URL) throws -> ProjectDocument {
            if SafePath.isSymbolicLink(url) { throw SafePathError.symbolicLink(url.lastPathComponent) }
            let attrs = (try? fm.attributesOfItem(atPath: url.path)) ?? [:]
            let size = (attrs[.size] as? NSNumber)?.intValue ?? 0
            guard size <= ProjectStore.maxDocumentBytes else { throw ProjectStoreError.tooLarge("The project file") }
            return try ProjectStore.decode(try Data(contentsOf: url))
        }

        var warnings: [String] = []
        var recovered = false
        var document: ProjectDocument
        do {
            guard fm.fileExists(atPath: docURL.path) || fm.fileExists(atPath: backupURL.path) else { throw ProjectStoreError.notAProject(bundle) }
            document = try read(docURL)
        } catch let compat as CompatibilityError {
            throw compat
        } catch ProjectStoreError.notAProject(let url) {
            throw ProjectStoreError.notAProject(url)
        } catch {
            // The main file is missing or damaged: fall back to the last good version.
            guard fm.fileExists(atPath: backupURL.path), let backup = try? read(backupURL) else { throw error }
            document = backup
            recovered = true
            warnings.append("project.json could not be read (\(error.localizedDescription)). The last good version, saved \(ISO8601DateFormatter().string(from: backup.modifiedAt)), was opened instead. Save to repair the project.")
        }

        for scene in document.scenes {
            warnings += SceneValidator.problems(in: scene, materials: document.materials)
        }
        if !document.scenes.contains(where: { $0.id == document.activeSceneID }) {
            document.activeSceneID = document.scenes[0].id
        }
        for asset in document.assets {
            do {
                let url = try SafePath.resolve(asset.relativePath, under: bundle)
                if !fm.fileExists(atPath: url.path) { warnings.append("Asset “\(asset.name)” is missing from the project folder.") }
            } catch {
                warnings.append("Asset “\(asset.name)” has an unsafe path and will be ignored: \(error.localizedDescription)")
            }
        }
        return LoadedProject(document: document, recoveredFromBackup: recovered, warnings: warnings)
    }

    // MARK: Assets

    /// Copies a file into the bundle's `Assets/` folder and returns its record (not yet added to the document).
    public func importAsset(from file: URL, into bundle: URL) throws -> AssetRecord {
        let fm = FileManager.default
        guard let kind = AssetKind.forExtension(file.pathExtension) else {
            throw ProjectStoreError.assetRejected("“.\(file.pathExtension)” files are not supported. Supported: \(AssetKind.allowedExtensions.keys.sorted().joined(separator: ", ")).")
        }
        guard !SafePath.isSymbolicLink(file) else { throw ProjectStoreError.assetRejected("symbolic links are not imported.") }
        let attrs = try fm.attributesOfItem(atPath: file.path)
        guard (attrs[.type] as? FileAttributeType) == .typeRegular else { throw ProjectStoreError.assetRejected("only regular files can be imported.") }
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        guard size <= ProjectStore.maxAssetBytes else { throw ProjectStoreError.assetRejected("the file is larger than 2 GB.") }

        let id = StableID()
        let name = SafePath.sanitizeFileName(file.deletingPathExtension().lastPathComponent, fallback: "asset")
        let relative = "\(ProjectStore.assetsDirectoryName)/\(id.rawValue.prefix(8))-\(name).\(file.pathExtension.lowercased())"
        let dest = try SafePath.resolve(relative, under: bundle)
        try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.copyItem(at: file, to: dest)
        let hash = try ContentHash.hex(fileAt: dest)
        return AssetRecord(id: id, name: file.lastPathComponent, kind: kind, relativePath: relative, sha256: hash, byteSize: size)
    }
}
