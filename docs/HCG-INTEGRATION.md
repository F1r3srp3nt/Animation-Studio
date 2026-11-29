# HCG integration

## Principles

- Creating, editing, exporting and playing work **offline** and need no HCG sign-in.
- **HCG Connect** and the **central ERP** keep authority for identity, roles, licensing and App Access. Animation Studio has no account system, stores no credentials, and makes no access decisions.
- The app shows a connection state only after it has observed it. There are no placeholder "connected" or "synchronised" states.

## What exists in HCG Server today

This was inspected in `F1r3srp3nt/HCG-Server` (agent 0.1.0, `api/openapi-v1.yaml`, `docs/API.md`, `docs/DEVICE-LINK.md`):

| Capability | Contract | Usable by Animation Studio now? |
| --- | --- | --- |
| Health probe | `GET /healthz` on the loopback administration listener (default `127.0.0.1:7600`). It is unauthenticated and returns `{status:"ok", apiVersion:"v1", agentVersion}`. | **Yes.** This is the only call Animation Studio makes. |
| Verified file upload | `POST /api/v1/devices/{dev}/files/uploads` → `PUT …?offset=` with `X-HCG-Chunk-SHA256` → `POST …/commit` (whole-file SHA-256), and approved folders resolved by `logicalName` | **No.** The administration API needs the per-installation admin token (bearer). Paired-device access uses mutual TLS. A third-party app should not hold the owner's admin token. |
| Companion apps | HCG Device Link `hcg.devicelink/1` on `/peer/v1/link/…`: signed requests, HCG Connect token verification, ERP App Access check | **No.** It accepts only the registered apps `hcg.sentinel`, `hcg.terminal` and `hcg.nexus`. |
| Render jobs | — | **No.** No contract exists. |
| HCG Connect | Adapter boundary in HCG Server, "not configured". No issuer, client ID or endpoints have been issued. | **No.** |

## What Animation Studio implements (`HCGServerBridge`)

- `HCGServerConfiguration`: the agent address is **empty by default**. It accepts only loopback `http(s)` addresses with no credentials, path or query.
- `HCGServerProbe.check(_:)` → `HCGServerConnectionState`:
  - `.notConfigured`
  - `.checking`
  - `.reachable(agentVersion, apiVersion, checkedAt)`, only after a valid `200` health report for API `v1`
  - `.unreachable(reason)`
  - `.incompatible(reason)`
- `AnimationAssetTransferAdapter` and `RenderJobAdapter`: protocol contracts. The shipped implementations, `UnavailableAssetTransfer` and `UnavailableRenderJobs`, report `.unavailable(reason, whatIsNeeded)` and throw if they are called.
- The **HCG Server** panel (toolbar, **HCG** menu) shows the address field, the observed state, the identity status ("Not signed in — sign-in is not part of this build") and both planned capabilities with their reasons.

## Adapter contract for asset transfer (planned)

```swift
protocol AnimationAssetTransferAdapter: Sendable {
    var availability: CapabilityAvailability { get }
    func upload(packageAt url: URL, logicalFolder: String) async throws -> String   // returns a remote reference
    func download(remoteReference: String, to directory: URL) async throws -> URL
}
```

The intended mapping onto HCG Server's existing protocol, once HCG approves an identity for Animation Studio:

1. Resolve the destination with `GET storage/resolve?logicalName=ecosystem/animations`. The logical name is to be agreed with HCG.
2. Upload each package file, or a single archive once one is defined, using `uploads` → `PUT` chunks with `X-HCG-Chunk-SHA256` → `commit` with the SHA-256 from the manifest.
3. Store the package under `<packageID>/<packageVersion>/`. Versions are immutable, and the commit's `409 exists` protects them.
4. Downloads verify every file against `manifest.json` with `PackageLoader` before use.

**Needed from HCG before this can be built:**

- A client identity for Animation Studio: a Device Link app id, or another channel HCG chooses.
- HCG Connect client registration.
- An ERP App Access feature for "upload animation packages".
- The logical folder name.

## Render jobs (planned)

```swift
protocol RenderJobAdapter: Sendable {
    var availability: CapabilityAvailability { get }
    func submit(packageReference: String, settings: [String: String]) async throws -> String
    func status(jobID: String) async throws -> String
}
```

There is nothing to implement until HCG Server defines a render-job API. This milestone deliberately stops at local editing and playback.
