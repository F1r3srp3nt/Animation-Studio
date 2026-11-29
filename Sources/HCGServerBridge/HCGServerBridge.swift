import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// HCG Server integration boundary for Animation Studio ⭐.
//
// What exists in HCG Server today (inspected in F1r3srp3nt/HCG-Server, api/openapi-v1.yaml, agent 0.1.0):
//   • GET /healthz on the agent's loopback administration listener (default 127.0.0.1:7600),
//     unauthenticated, returning {"status":"ok","apiVersion":"v1","agentVersion":"…"}.
//   • A chunked, SHA-256-verified upload protocol and approved storage folders — but only for the
//     local administrator (bearer admin token) and for paired devices (mutual TLS).
//   • HCG Device Link (hcg.devicelink/1) for companion apps, which accepts the registered apps
//     hcg.sentinel, hcg.terminal and hcg.nexus. Animation Studio is not a registered Device Link app.
//   • No render-job contract.
//
// So this module implements exactly one live call — the health probe — and models asset transfer
// and render jobs as explicit, unavailable adapters with the reason. Nothing here signs in, stores
// credentials or reports a connected/synchronised state that was not observed.

/// What the user has configured. Nothing is configured by default.
public struct HCGServerConfiguration: Codable, Equatable, Sendable {
    /// Base URL of a local HCG Server agent, e.g. `http://127.0.0.1:7600`. Nil = not configured.
    public var agentBaseURL: URL?

    public init(agentBaseURL: URL? = nil) {
        self.agentBaseURL = agentBaseURL
    }

    /// The agent's documented default address, offered as a suggestion only (never used automatically).
    public static let documentedLocalAgentAddress = "http://127.0.0.1:7600"

    public enum ValidationError: Error, Equatable, LocalizedError {
        case invalidURL
        case notLoopback
        case hasCredentialsOrPath

        public var errorDescription: String? {
            switch self {
            case .invalidURL: return "Enter an address like http://127.0.0.1:7600."
            case .notLoopback: return "HCG Server's administration listener only accepts connections on this Mac (127.0.0.1, ::1 or localhost)."
            case .hasCredentialsOrPath: return "Enter only the scheme, host and port — no user name, password, path or query."
            }
        }
    }

    /// Parses and checks an address typed by the user.
    public static func validateAddress(_ text: String) throws -> URL {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let comps = URLComponents(string: trimmed), let scheme = comps.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = comps.host, !host.isEmpty, let url = comps.url
        else { throw ValidationError.invalidURL }
        guard comps.user == nil, comps.password == nil, comps.query == nil, comps.fragment == nil, comps.path.isEmpty || comps.path == "/" else {
            throw ValidationError.hasCredentialsOrPath
        }
        guard ["127.0.0.1", "localhost", "::1", "[::1]"].contains(host.lowercased()) else { throw ValidationError.notLoopback }
        return url
    }
}

/// The observed state of the configured agent. Only `reachable` means an agent actually answered.
public enum HCGServerConnectionState: Equatable, Sendable {
    case notConfigured
    case checking
    case reachable(agentVersion: String, apiVersion: String, checkedAt: Date)
    case unreachable(reason: String)
    case incompatible(reason: String)

    public var summary: String {
        switch self {
        case .notConfigured: return "Not configured"
        case .checking: return "Checking…"
        case .reachable(let agent, let api, _): return "Agent reachable — HCG Server \(agent), API \(api)"
        case .unreachable(let r): return "Not reachable: \(r)"
        case .incompatible(let r): return "Incompatible: \(r)"
        }
    }
}

/// Minimal HTTP abstraction so the probe can be tested without a network.
public protocol HCGServerTransport: Sendable {
    func get(_ url: URL, timeout: TimeInterval) async throws -> (data: Data, statusCode: Int)
}

public struct URLSessionTransport: HCGServerTransport {
    public init() {}

    public func get(_ url: URL, timeout: TimeInterval) async throws -> (data: Data, statusCode: Int) {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return try await withCheckedThrowingContinuation { continuation in
            let task = URLSession.shared.dataTask(with: request) { data, response, error in
                if let error { continuation.resume(throwing: error); return }
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                continuation.resume(returning: (data ?? Data(), status))
            }
            task.resume()
        }
    }
}

/// Probes `GET /healthz` — the only HCG Server call Animation Studio makes in this milestone.
public struct HCGServerProbe: Sendable {
    public static let supportedAPIVersion = "v1"
    public var transport: HCGServerTransport
    public var timeout: TimeInterval = 4

    public init(transport: HCGServerTransport = URLSessionTransport()) {
        self.transport = transport
    }

    private struct Healthz: Decodable {
        var status: String
        var apiVersion: String
        var agentVersion: String
    }

    public func check(_ configuration: HCGServerConfiguration, now: Date = Date()) async -> HCGServerConnectionState {
        guard let base = configuration.agentBaseURL else { return .notConfigured }
        let url = base.appendingPathComponent("healthz")
        let result: (data: Data, statusCode: Int)
        do {
            result = try await transport.get(url, timeout: timeout)
        } catch {
            return .unreachable(reason: "no answer from \(base.absoluteString) (\(error.localizedDescription)). Is HCG Server running on this Mac?")
        }
        guard result.statusCode == 200 else { return .unreachable(reason: "the agent answered with HTTP \(result.statusCode)") }
        guard result.data.count <= 64 * 1024, let health = try? JSONDecoder().decode(Healthz.self, from: result.data) else {
            return .incompatible(reason: "the response is not an HCG Server health report")
        }
        guard health.status == "ok" else { return .unreachable(reason: "the agent reports status “\(health.status.prefix(40))”") }
        guard health.apiVersion == HCGServerProbe.supportedAPIVersion else {
            return .incompatible(reason: "the agent speaks API \(health.apiVersion.prefix(10)); Animation Studio supports \(HCGServerProbe.supportedAPIVersion)")
        }
        return .reachable(agentVersion: String(health.agentVersion.prefix(32)), apiVersion: health.apiVersion, checkedAt: now)
    }
}

// MARK: - Planned capabilities (adapter contracts; no live implementation)

public enum CapabilityAvailability: Equatable, Sendable {
    case available
    case unavailable(reason: String, whatIsNeeded: String)
}

/// Contract for moving approved animation packages to and from HCG Server storage.
///
/// A future implementation is expected to map onto HCG Server's existing upload protocol
/// (create session → PUT chunks with X-HCG-Chunk-SHA256 → commit with the package SHA-256) through
/// an identity and channel HCG approves for Animation Studio. See docs/HCG-INTEGRATION.md.
public protocol AnimationAssetTransferAdapter: Sendable {
    var availability: CapabilityAvailability { get }
    func upload(packageAt url: URL, logicalFolder: String) async throws -> String
    func download(remoteReference: String, to directory: URL) async throws -> URL
}

/// Contract for future render-job coordination (submit, observe, fetch results).
public protocol RenderJobAdapter: Sendable {
    var availability: CapabilityAvailability { get }
    func submit(packageReference: String, settings: [String: String]) async throws -> String
    func status(jobID: String) async throws -> String
}

public struct CapabilityUnavailableError: Error, LocalizedError, Equatable {
    public let reason: String
    public var errorDescription: String? { reason }
}

/// The asset-transfer adapter used in this build: always unavailable, with the reason.
public struct UnavailableAssetTransfer: AnimationAssetTransferAdapter {
    public init() {}

    public var availability: CapabilityAvailability {
        .unavailable(
            reason: "HCG Server does not yet accept transfers from Animation Studio ⭐.",
            whatIsNeeded: "HCG must register Animation Studio as an approved client (HCG Device Link app identity with HCG Connect and ERP App Access) before packages can be uploaded or downloaded."
        )
    }

    public func upload(packageAt url: URL, logicalFolder: String) async throws -> String {
        throw CapabilityUnavailableError(reason: "Asset upload to HCG Server is not available in this build.")
    }

    public func download(remoteReference: String, to directory: URL) async throws -> URL {
        throw CapabilityUnavailableError(reason: "Asset download from HCG Server is not available in this build.")
    }
}

/// The render-job adapter used in this build: always unavailable, because no contract exists.
public struct UnavailableRenderJobs: RenderJobAdapter {
    public init() {}

    public var availability: CapabilityAvailability {
        .unavailable(
            reason: "HCG Server has no render-job API yet.",
            whatIsNeeded: "A render-job contract must be defined in HCG Server (api/openapi) before Animation Studio can submit jobs."
        )
    }

    public func submit(packageReference: String, settings: [String: String]) async throws -> String {
        throw CapabilityUnavailableError(reason: "Render jobs are not available in this build.")
    }

    public func status(jobID: String) async throws -> String {
        throw CapabilityUnavailableError(reason: "Render jobs are not available in this build.")
    }
}

/// HCG Connect / ERP status as Animation Studio reports it: never signed in, by design.
public enum HCGIdentityStatus {
    public static let summary = "Not signed in — sign-in is not part of this build"
    public static let detail = "Creating, editing, exporting and playing animations work offline without an HCG account. Identity, roles, licensing and App Access remain with HCG Connect and the central ERP; Animation Studio ⭐ has no separate account system."
}
