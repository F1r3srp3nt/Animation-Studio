import Foundation

/// Named capabilities that documents and packages declare in `requiredFeatures`.
///
/// A reader refuses any file that requires a feature it does not list in its supported set and
/// tells the user exactly which feature is missing and what to do about it. New capabilities are
/// added here with a new identifier; existing identifiers never change meaning.
public enum Feature {
    public static let sceneHierarchy = "scene.hierarchy.v1"
    public static let primitiveCube = "mesh.primitive.cube"
    public static let primitiveSphere = "mesh.primitive.sphere"
    public static let primitivePlane = "mesh.primitive.plane"
    public static let camera = "camera.perspective.v1"
    public static let lightDirectional = "light.directional.v1"
    public static let lightPoint = "light.point.v1"
    public static let materialBasic = "material.basic-lit.v1"
    public static let transformTracks = "animation.transform-tracks.v1"
    public static let interpolationLinear = "animation.interpolation.linear"
    public static let interpolationStep = "animation.interpolation.step"
    public static let interpolationEaseInOut = "animation.interpolation.ease-in-out"
    public static let parameters = "playback.parameters.v1"
    public static let eventMappings = "playback.event-mappings.v1"
    public static let bundledAssets = "assets.bundled-files.v1"

    /// Everything this build can read, edit and play.
    public static let supported: Set<String> = [
        sceneHierarchy, primitiveCube, primitiveSphere, primitivePlane, camera, lightDirectional, lightPoint,
        materialBasic, transformTracks, interpolationLinear, interpolationStep, interpolationEaseInOut,
        parameters, eventMappings, bundledAssets,
    ]

    /// Human-readable descriptions for compatibility messages.
    public static func describe(_ feature: String) -> String {
        switch feature {
        case sceneHierarchy: return "scene hierarchy"
        case primitiveCube: return "cube meshes"
        case primitiveSphere: return "sphere meshes"
        case primitivePlane: return "plane meshes"
        case camera: return "perspective cameras"
        case lightDirectional: return "directional lights"
        case lightPoint: return "point lights"
        case materialBasic: return "basic lit materials"
        case transformTracks: return "transform animation tracks"
        case interpolationLinear: return "linear interpolation"
        case interpolationStep: return "step interpolation"
        case interpolationEaseInOut: return "ease-in-out interpolation"
        case parameters: return "exposed playback parameters"
        case eventMappings: return "named event mappings"
        case bundledAssets: return "bundled asset files"
        default: return "“\(feature)”"
        }
    }

    /// Returns the features a scene actually uses, so files only declare what they need.
    public static func required(by scene: AnimationScene, materials: [SurfaceMaterial], bundledAssets: Bool) -> [String] {
        var set: Set<String> = [sceneHierarchy]
        for node in scene.nodes {
            switch node.content {
            case .group: break
            case .mesh(let p):
                switch p {
                case .cube: set.insert(primitiveCube)
                case .sphere: set.insert(primitiveSphere)
                case .plane: set.insert(primitivePlane)
                }
            case .camera: set.insert(camera)
            case .light(let l): set.insert(l.type == .directional ? lightDirectional : lightPoint)
            }
        }
        if !materials.isEmpty { set.insert(materialBasic) }
        for clip in scene.clips where !clip.tracks.isEmpty {
            set.insert(transformTracks)
            for track in clip.tracks {
                for k in track.keyframes {
                    switch k.interpolation {
                    case .linear: set.insert(interpolationLinear)
                    case .step: set.insert(interpolationStep)
                    case .easeInOut: set.insert(interpolationEaseInOut)
                    }
                }
            }
        }
        if !scene.parameters.isEmpty { set.insert(parameters) }
        if !scene.eventMappings.isEmpty { set.insert(eventMappings) }
        if bundledAssets { set.insert(Feature.bundledAssets) }
        return set.sorted()
    }
}

/// A file that cannot be opened by this build, with an actionable explanation.
public struct CompatibilityError: Error, LocalizedError, Equatable {
    public enum Kind: Equatable {
        case wrongFormat(found: String, expected: String)
        case newerSchema(found: Int, supported: Int)
        case unsupportedFeatures([String])
    }

    public let kind: Kind
    public let fileDescription: String

    public init(_ kind: Kind, fileDescription: String) {
        self.kind = kind
        self.fileDescription = fileDescription
    }

    public var errorDescription: String? {
        switch kind {
        case .wrongFormat(let found, let expected):
            return "This is not \(fileDescription) (format “\(found)”, expected “\(expected)”)."
        case .newerSchema(let found, let supported):
            return "This \(fileDescription) uses schema version \(found), but this build understands up to version \(supported)."
        case .unsupportedFeatures(let features):
            let list = features.map(Feature.describe).joined(separator: ", ")
            return "This \(fileDescription) needs features this build does not support: \(list)."
        }
    }

    public var recoverySuggestion: String? {
        switch kind {
        case .wrongFormat:
            return "Choose a file created by Animation Studio ⭐."
        case .newerSchema, .unsupportedFeatures:
            return "Update Animation Studio ⭐ (or the player) to a version that supports it, or re-export the content from the newer version with those features removed."
        }
    }
}

/// Generator metadata written into every file.
public struct GeneratorInfo: Codable, Hashable, Sendable {
    public var name: String
    public var version: String

    public init(name: String, version: String) {
        self.name = name
        self.version = version
    }

    public static let current = GeneratorInfo(name: "Animation Studio", version: AnimationStudioVersion.string)
}

public enum AnimationStudioVersion {
    public static let string = "0.1.0"
    public static let displayName = "Animation Studio ⭐"
}
