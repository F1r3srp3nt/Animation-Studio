# Architecture

## Stack choice

| Layer | Choice | Why |
| --- | --- | --- |
| App shell | Swift + SwiftUI (AppKit where needed: panels, alerts, mouse handling) | Native macOS, matches HCG Server's macOS app, and the code is shared by the editor and the sample player. |
| 3D rendering | **Metal**, through a small custom renderer (`HCGAnimationRenderer`) | Apple now treats **SceneKit** as soft-deprecated: it is in maintenance mode and Apple recommends RealityKit for new work ([WWDC25 session 288](https://developer.apple.com/videos/play/wwdc2025/288/), [Bringing your SceneKit projects to RealityKit](https://developer.apple.com/documentation/realitykit/bringing-your-scenekit-projects-to-realitykit)). On macOS 14, RealityKit has no good fit for editor overlays (grid, selection outlines, gizmos) or for deterministic picking. A small Metal renderer is stable, needs no dependencies, and leaves all scene math in portable Swift. |
| Engine, formats, playback | Foundation-only Swift modules | They build and test on Linux as well as macOS. Every rule about formats, validation and playback is checked in CI without a Mac. |
| Hashing | Portable SHA-256 (`ContentHash`) | Same results on every platform, with no CryptoKit or swift-crypto dependency. Covered by the FIPS test vectors. |

The package uses `swift-tools-version:5.9` and Swift 5 language mode. It has been compiled with Swift 6.0.3 on Linux. The macOS targets require macOS 14 and Xcode 16.

## Modules

```
HCGAnimationCore        document model · math · evaluation · picking · render-frame building ·
  │                     undo/redo editor session · atomic project store · safe paths · SHA-256 · sample
  ├── HCGAnimationPackage   manifest · exporter (staged + self-verified) · defensive loader
  │     └── HCGAnimationPlayback   PlaybackController (state machine) · AnimationPlayer (public API)
  │           └── HCGAnimationRenderer (macOS)  Metal renderer · SceneViewport · AnimationPlayerView
  │                 ├── AnimationStudio (macOS)         editor app
  │                 └── AnimationPlayerSample (macOS)   integration reference app
  └── hcganim                CLI over the same APIs
HCGServerBridge          HCG Server health probe + unavailable transfer/render adapters (no dependencies)
```

The concerns are separated as follows:

- **Project/document model:** `ProjectDocument`, `AnimationScene`, `SceneNode`, `SurfaceMaterial`, `AssetRecord`, `AnimationClip`. These are value types with stable identifiers.
- **Scene and animation evaluation:** `TransformTrack.value(at:)`, `SceneEvaluator` and `SceneValidator`. They are pure functions.
- **Rendering and playback engine:** `RenderFrameBuilder` (portable) turns a pose into draw items, and `MetalSceneRenderer` draws them. `PlaybackController` keeps time. `AnimationPlayer` combines them for host apps.
- **Editor interface:** `EditorSession` (portable; handles undo, dirty state, keyframing rules and selection), wrapped by the SwiftUI views in `AnimationStudio`.
- **Package import/export:** `PackageExporter` and `PackageLoader`.
- **Future server integration:** `HCGServerBridge`. See [HCG-INTEGRATION.md](HCG-INTEGRATION.md).

The editor and the sample player draw with the same `MetalSceneRenderer` and evaluate with the same `SceneEvaluator`. What you see in the editor through **Scene Camera** is what a player shows.

## Editor behaviour

- **Undo/redo:** every scene, keyframe, material, clip, parameter and event edit goes through `EditorSession.perform`, which stores a snapshot of the document before the edit. Continuous edits share a coalescing key, so dragging a value or a keyframe becomes one undo step.
- **Keyframing rule:** if a property is already animated in the active clip, or Auto Key is on, an edit records a keyframe at the playhead, snapped to the frame. Otherwise the edit changes the node's base pose.
- **Dirty state:** the open document is compared with the last saved document, ignoring save metadata. Undoing back to the saved state makes the project clean again.
- **Atomic saves and recovery:**
  1. The new `project.json` is written to a temporary file, renamed into place, read back and compared.
  2. The previous good version is kept as `project.backup.json`.
  3. If a save fails, the editor keeps the changes, shows the reason and offers **Save As…**.
  4. If `project.json` is damaged when a project is opened, the backup is opened and the user is told.
- **Keyboard shortcuts:** File (⌘N, ⌘O, ⌘S, ⇧⌘S, ⇧⌘W, ⌘E, ⇧⌘I), Edit (⌘Z, ⇧⌘Z, ⌘D, ⌘⌫), Object (⌥⌘1–7, ⇧⌘F, ⌥⌘C), Playback (Space, ⌥←, ⌥→, ⌥⌘←, ⌘L, ⌘K, ⇧⌘K). Space is passed to the text field when you are typing in one.

## Supported macOS versions

- **macOS 14 Sonoma and later** on Apple silicon and Intel Macs with Metal.
- The `macOS 14` floor comes from the SwiftUI APIs the editor uses: `onChange(of:)` with two parameters, `Window` scenes and `Canvas`.

## Rendering limitations (this milestone)

- Shading model `hcg.basic-lit.v1`: Blinn-Phong with a metallic/roughness approximation, an ambient term and an emissive term.
- **At most four lights** are drawn, either directional or point. Extra lights are ignored, and the inspector warns about this.
- **No shadows, no textures, no image-based lighting, no transparency** on meshes.
- Meshes are procedural only: cube, UV sphere and plane. Imported USDZ/OBJ files are stored and can be bundled into packages, but they are **not rendered**.
- Rotation is animated as **Euler angles in degrees** (X, then Y, then Z), interpolated per component. Large rotations interpolate as numbers, not along the shortest arc.
- Lines (grid, selection) are 1 px wide. MSAA is 4× where supported.
- Players use the scene camera's vertical field of view. The aspect ratio follows the host view.
