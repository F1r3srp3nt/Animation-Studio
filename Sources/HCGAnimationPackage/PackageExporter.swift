import Foundation
import HCGAnimationCore

public struct ExportResult: Sendable {
    public var packageURL: URL
    public var manifest: PackageManifest
    public var totalBytes: Int64
    public var warnings: [String]
}

/// Writes versioned `.hcganim` runtime packages from an editable project.
///
/// The package is assembled in a hidden staging folder next to the destination, verified by
/// loading it back with `PackageLoader` (the same checks every player runs), and only then renamed
/// to its final name. A failed export never leaves a partial package behind.
public struct PackageExporter {
    public static let fileExtension = "hcganim"
    public var now: () -> Date = { Date() }

    public init() {}

    public static func fileName(projectName: String, version: SemanticVersion) -> String {
        "\(SafePath.sanitizeFileName(projectName, fallback: "Animation"))-\(version).\(fileExtension)"
    }

    /// The version suggested for the next export of a project.
    public static func suggestedVersion(for document: ProjectDocument) -> SemanticVersion {
        document.exportSettings.lastExportedVersion?.nextPatch ?? SemanticVersion(1, 0, 0)
    }

    public func export(
        _ document: ProjectDocument, sceneID: StableID? = nil, version: SemanticVersion, projectBundle: URL?,
        to directory: URL, replaceExisting: Bool = false
    ) throws -> ExportResult {
        let fm = FileManager.default
        var warnings: [String] = []
        guard let scene = document.scenes.first(where: { $0.id == (sceneID ?? document.activeSceneID) }) else {
            throw PackageError.exportFailed("the scene to export does not exist.")
        }
        let problems = SceneValidator.problems(in: scene, materials: document.materials)
        guard problems.isEmpty else { throw PackageError.invalidScene(problems) }
        if scene.clips.allSatisfy({ $0.tracks.isEmpty }) { warnings.append("The scene has no keyframes; the package will play a still scene.") }
        if scene.effectiveCamera == nil { warnings.append("The scene has no camera; players will use a default view.") }
        if let last = document.exportSettings.lastExportedVersion, version <= last {
            warnings.append("Version \(version) is not newer than the last export (\(last)); hosts that cache packages may not pick it up.")
        }

        let finalURL = directory.appendingPathComponent(PackageExporter.fileName(projectName: document.name, version: version))
        if fm.fileExists(atPath: finalURL.path) && !replaceExisting { throw PackageError.destinationExists(finalURL.lastPathComponent) }

        let staging = directory.appendingPathComponent(".\(finalURL.lastPathComponent).partial-\(UUID().uuidString.prefix(8))")
        do {
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: staging) }

            // Only materials used by the scene (or by its parameters) are exported.
            let usedMaterialIDs = Set(scene.nodes.compactMap(\.materialID)).union(scene.parameters.compactMap {
                if case .materialBaseColor(let id) = $0.binding { return id } else { return nil }
            })
            let materials = document.materials.filter { usedMaterialIDs.contains($0.id) }

            var entries: [PackageManifest.FileEntry] = []
            var assetRefs: [PackageSceneFile.AssetReference] = []
            for asset in document.assets where asset.includeInPackage {
                guard let projectBundle else { throw PackageError.exportFailed("save the project before exporting bundled assets.") }
                let source = try SafePath.resolve(asset.relativePath, under: projectBundle)
                guard fm.fileExists(atPath: source.path) else { throw PackageError.exportFailed("asset “\(asset.name)” is missing from the project.") }
                let hash = try ContentHash.hex(fileAt: source)
                guard hash == asset.sha256 else { throw PackageError.exportFailed("asset “\(asset.name)” changed on disk since it was imported. Re-import it.") }
                let ext = (asset.relativePath as NSString).pathExtension.lowercased()
                let rel = "assets/\(asset.id.rawValue).\(ext)"
                let dest = try SafePath.resolve(rel, under: staging)
                try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.copyItem(at: source, to: dest)
                entries.append(.init(path: rel, role: .asset, size: asset.byteSize, sha256: hash))
                assetRefs.append(.init(id: asset.id, name: asset.name, kind: asset.kind, path: rel))
            }

            var runtimeScene = scene
            runtimeScene.playback.defaultClipID = scene.playback.defaultClipID ?? scene.clips.first?.id
            let sceneFile = PackageSceneFile(
                format: PackageSceneFile.formatIdentifier, schemaVersion: PackageSceneFile.currentSchemaVersion,
                scene: runtimeScene, materials: materials, assets: assetRefs
            )
            let sceneData = try PackageJSON.encoder().encode(sceneFile)
            try sceneData.write(to: staging.appendingPathComponent(PackageSceneFile.fileName), options: .atomic)
            entries.insert(.init(path: PackageSceneFile.fileName, role: .scene, size: Int64(sceneData.count), sha256: ContentHash.hex(sceneData)), at: 0)

            let manifest = PackageManifest(
                format: PackageManifest.formatIdentifier,
                formatVersion: PackageManifest.currentFormatVersion,
                packageID: document.exportSettings.packageID,
                packageVersion: version,
                name: document.name,
                createdAt: Date(timeIntervalSince1970: now().timeIntervalSince1970.rounded(.down)),
                generator: .current,
                source: .init(projectID: document.id, sceneID: scene.id),
                compatibility: .init(
                    minimumEngineVersion: PackageManifest.engineVersion,
                    requiredFeatures: Feature.required(by: runtimeScene, materials: materials, bundledAssets: !assetRefs.isEmpty),
                    renderer: "hcg.basic-lit.v1"
                ),
                entry: PackageSceneFile.fileName,
                files: entries,
                playback: .init(
                    defaultClipID: runtimeScene.playback.defaultClipID, autoplay: scene.playback.autoplay,
                    loopMode: scene.playback.loopMode, speed: scene.playback.speed, frameRate: scene.playback.frameRate
                ),
                clips: scene.clips.map { .init(id: $0.id, name: $0.name, duration: $0.duration) },
                parameters: scene.parameters.map {
                    .init(key: $0.key, displayName: $0.displayName, kind: $0.binding.expectedKind, defaultValue: $0.defaultValue,
                          minimum: $0.minimum, maximum: $0.maximum)
                },
                events: scene.eventMappings.map(\.event)
            )
            try PackageJSON.encoder().encode(manifest).write(to: staging.appendingPathComponent(PackageManifest.fileName), options: .atomic)

            // Verify with the same loader players use before publishing the package.
            _ = try PackageLoader().load(from: staging)

            if fm.fileExists(atPath: finalURL.path) { try fm.removeItem(at: finalURL) }
            try fm.moveItem(at: staging, to: finalURL)
            let total = entries.reduce(Int64(0)) { $0 + $1.size }
            return ExportResult(packageURL: finalURL, manifest: manifest, totalBytes: total, warnings: warnings)
        } catch let e as PackageError {
            throw e
        } catch let e as SafePathError {
            throw PackageError.unsafePath(e)
        } catch {
            throw PackageError.exportFailed(error.localizedDescription)
        }
    }
}
