import Foundation

public enum SafePathError: Error, LocalizedError, Equatable {
    case invalid(String, reason: String)
    case symbolicLink(String)
    case escapesRoot(String)

    public var errorDescription: String? {
        switch self {
        case .invalid(let p, let reason): return "The path “\(p.prefix(120))” is not allowed: \(reason)."
        case .symbolicLink(let p): return "“\(p.prefix(120))” is a symbolic link. Links are not followed for safety."
        case .escapesRoot(let p): return "“\(p.prefix(120))” points outside its folder."
        }
    }
}

/// Validation for relative paths read from documents and packages.
///
/// Accepted paths are relative, use “/” as the separator, and contain only ordinary names: no
/// empty, “.” or “..” components, no backslashes, colons, control characters or leading “~”.
/// Resolution refuses symbolic links anywhere along the path.
public enum SafePath {
    public static let maxPathLength = 512
    public static let maxComponentLength = 128
    public static let maxDepth = 8

    @discardableResult
    public static func validateRelative(_ path: String) throws -> [String] {
        guard !path.isEmpty else { throw SafePathError.invalid(path, reason: "it is empty") }
        guard path.utf8.count <= maxPathLength else { throw SafePathError.invalid(path, reason: "it is too long") }
        guard !path.hasPrefix("/") else { throw SafePathError.invalid(path, reason: "absolute paths are not allowed") }
        guard !path.hasPrefix("~") else { throw SafePathError.invalid(path, reason: "home-relative paths are not allowed") }
        for scalar in path.unicodeScalars {
            if scalar.value < 0x20 || scalar.value == 0x7F { throw SafePathError.invalid(path, reason: "it contains control characters") }
            if scalar == "\\" { throw SafePathError.invalid(path, reason: "backslashes are not allowed") }
            if scalar == ":" { throw SafePathError.invalid(path, reason: "colons are not allowed") }
        }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count <= maxDepth else { throw SafePathError.invalid(path, reason: "it is nested too deeply") }
        for p in parts {
            if p.isEmpty { throw SafePathError.invalid(path, reason: "it contains an empty component") }
            if p == "." || p == ".." { throw SafePathError.invalid(path, reason: "“.” and “..” are not allowed") }
            if p.utf8.count > maxComponentLength { throw SafePathError.invalid(path, reason: "a name is too long") }
        }
        return parts
    }

    public static func isSymbolicLink(_ url: URL) -> Bool {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) else { return false }
        return (attrs[.type] as? FileAttributeType) == .typeSymbolicLink
    }

    /// Resolves a validated relative path below `root`, refusing links and escapes.
    public static func resolve(_ relative: String, under root: URL) throws -> URL {
        let parts = try validateRelative(relative)
        if isSymbolicLink(root) { throw SafePathError.symbolicLink(root.lastPathComponent) }
        var url = root
        for p in parts {
            url.appendPathComponent(p)
            if isSymbolicLink(url) { throw SafePathError.symbolicLink(relative) }
        }
        let rootPath = root.standardizedFileURL.path
        let resolvedPath = url.standardizedFileURL.path
        guard resolvedPath.hasPrefix(rootPath.hasSuffix("/") ? rootPath : rootPath + "/") else { throw SafePathError.escapesRoot(relative) }
        return url
    }

    /// Turns a user-visible name into a safe single file name component.
    public static func sanitizeFileName(_ name: String, fallback: String = "Untitled") -> String {
        var out = ""
        for ch in name.unicodeScalars {
            if CharacterSet.alphanumerics.contains(ch) || ch == "-" || ch == "_" || ch == "." || ch == " " {
                out.unicodeScalars.append(ch)
            } else {
                out.append("-")
            }
        }
        out = out.trimmingCharacters(in: CharacterSet(charactersIn: " .-"))
        while out.contains("..") { out = out.replacingOccurrences(of: "..", with: ".") }
        if out.isEmpty { out = fallback }
        if out.utf8.count > 80 { out = String(out.prefix(80)) }
        return out
    }
}

extension DecodingError {
    /// A short readable description with the JSON location of the problem.
    public var readableDescription: String {
        func path(_ ctx: Context) -> String {
            let p = ctx.codingPath.map { $0.intValue.map { "[\($0)]" } ?? ".\($0.stringValue)" }.joined()
            return p.isEmpty ? "the top level" : String(p.drop { $0 == "." })
        }
        switch self {
        case .dataCorrupted(let ctx): return "\(ctx.debugDescription) (at \(path(ctx)))"
        case .keyNotFound(let key, let ctx): return "Missing “\(key.stringValue)” (at \(path(ctx)))"
        case .typeMismatch(_, let ctx): return "Unexpected value type: \(ctx.debugDescription) (at \(path(ctx)))"
        case .valueNotFound(_, let ctx): return "Missing value (at \(path(ctx)))"
        @unknown default: return localizedDescription
        }
    }
}
