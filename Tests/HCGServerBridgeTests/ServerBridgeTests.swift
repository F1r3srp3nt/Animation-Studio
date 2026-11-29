import XCTest
@testable import HCGServerBridge

struct FakeTransport: HCGServerTransport {
    var result: Result<(Data, Int), Error>
    func get(_ url: URL, timeout: TimeInterval) async throws -> (data: Data, statusCode: Int) {
        XCTAssertEqual(url.path, "/healthz")
        let (d, s) = try result.get()
        return (d, s)
    }
}

struct Offline: Error, LocalizedError { var errorDescription: String? { "connection refused" } }

final class ServerBridgeTests: XCTestCase {
    let base = HCGServerConfiguration(agentBaseURL: URL(string: "http://127.0.0.1:7600")!)

    func testUnconfiguredByDefault() async {
        let state = await HCGServerProbe(transport: FakeTransport(result: .failure(Offline()))).check(HCGServerConfiguration())
        XCTAssertEqual(state, .notConfigured)
    }

    func testAddressValidationAllowsOnlyLoopbackWithoutCredentials() throws {
        XCTAssertNoThrow(try HCGServerConfiguration.validateAddress("http://127.0.0.1:7600"))
        XCTAssertNoThrow(try HCGServerConfiguration.validateAddress(" http://localhost:7600 "))
        XCTAssertThrowsError(try HCGServerConfiguration.validateAddress("http://example.com:7600")) {
            XCTAssertEqual($0 as? HCGServerConfiguration.ValidationError, .notLoopback)
        }
        XCTAssertThrowsError(try HCGServerConfiguration.validateAddress("http://user:pw@127.0.0.1:7600"))
        XCTAssertThrowsError(try HCGServerConfiguration.validateAddress("http://127.0.0.1:7600/api/v1?token=x"))
        XCTAssertThrowsError(try HCGServerConfiguration.validateAddress("ftp://127.0.0.1"))
        XCTAssertThrowsError(try HCGServerConfiguration.validateAddress("not a url"))
    }

    func testReachableOnlyWhenTheAgentAnswersCorrectly() async {
        let now = Date(timeIntervalSince1970: 100)
        let ok = Data(#"{"status":"ok","apiVersion":"v1","agentVersion":"0.1.0"}"#.utf8)
        var state = await HCGServerProbe(transport: FakeTransport(result: .success((ok, 200)))).check(base, now: now)
        XCTAssertEqual(state, .reachable(agentVersion: "0.1.0", apiVersion: "v1", checkedAt: now))

        state = await HCGServerProbe(transport: FakeTransport(result: .failure(Offline()))).check(base)
        guard case .unreachable(let reason) = state else { return XCTFail("\(state)") }
        XCTAssertTrue(reason.contains("connection refused"))

        state = await HCGServerProbe(transport: FakeTransport(result: .success((ok, 503)))).check(base)
        XCTAssertEqual(state, .unreachable(reason: "the agent answered with HTTP 503"))

        state = await HCGServerProbe(transport: FakeTransport(result: .success((Data("<html>".utf8), 200)))).check(base)
        guard case .incompatible = state else { return XCTFail("\(state)") }

        let v2 = Data(#"{"status":"ok","apiVersion":"v2","agentVersion":"9"}"#.utf8)
        state = await HCGServerProbe(transport: FakeTransport(result: .success((v2, 200)))).check(base)
        guard case .incompatible = state else { return XCTFail("\(state)") }
    }

    func testPlannedCapabilitiesAreExplicitlyUnavailable() async {
        let transfer = UnavailableAssetTransfer()
        guard case .unavailable(let reason, let needed) = transfer.availability else { return XCTFail() }
        XCTAssertFalse(reason.isEmpty)
        XCTAssertTrue(needed.contains("HCG Connect"))
        do {
            _ = try await transfer.upload(packageAt: URL(fileURLWithPath: "/tmp/x.hcganim"), logicalFolder: "ecosystem/animations")
            XCTFail("upload must not pretend to succeed")
        } catch {}
        guard case .unavailable = UnavailableRenderJobs().availability else { return XCTFail() }
        do {
            _ = try await UnavailableRenderJobs().submit(packageReference: "x", settings: [:])
            XCTFail("render jobs must not pretend to succeed")
        } catch {}
    }
}
