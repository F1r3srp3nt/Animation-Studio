# Status — development build 0.1.0

Last updated: 2026-11-29.

Terms used below:

- **Verified** means it ran and passed.
- **Implemented** means the code is written. For the macOS apps, it has not yet been compiled.
- **Pending** means it is not done.

## Verification environment

- The work was done in a Linux container (Ubuntu 24.04, Swift 6.0.3). No Mac was available.
- **Verified on Linux:**
  - `swift build` of every Foundation-only module and the `hcganim` CLI.
  - All **73 XCTest tests**.
  - `scripts/test.sh`, which runs the tests, then the headless milestone workflow (`hcganim workflow`), then sample export and validation.
- **Checked on Linux:** every macOS-only source file (renderer, editor, sample player) passes `swiftc -parse` (syntax only). They have **not been type-checked, compiled, launched or tested on macOS**.
- **Pending (native verification):**
  1. `scripts/build-apps.sh` on macOS 14+ with Xcode 16.
  2. Launch both apps.
  3. Run the milestone steps 1–10 by hand in the editor and the player.
  4. Run `swift test` in Xcode.

  Expect to fix small compile errors in the SwiftUI and Metal code on the first native build.

## Milestone checklist

| # | Step | Engine (portable) | macOS UI |
| --- | --- | --- | --- |
| 1 | Create a project | Verified (tests, `hcganim workflow`) | Implemented: start screen, New Project sheet, ⌘N |
| 2 | Add cube, sphere, camera, light | Verified | Implemented: toolbar, Object menu (⌥⌘1–7), hierarchy menu, asset tiles |
| 3 | Select via viewport or hierarchy | Verified (ray picking through a camera, nearest hit, hidden nodes skipped, gizmos) | Implemented: click-to-pick in the Metal viewport, hierarchy rows |
| 4 | Edit position, rotation, scale | Verified (base edits vs keyed edits, coalescing) | Implemented: inspector fields (type or drag the axis label) |
| 5 | Transform keyframes on a timeline | Verified (upsert, move, delete, easing, frame snapping, undo) | Implemented: ⌘K, ◆ buttons, Auto Key, timeline lanes with drag/select/delete/easing menu |
| 6 | Play, pause, scrub, loop | Verified (`PlaybackController`: once, loop, ping-pong, speed, seek) | Implemented: transport bar, Space, ⌥←/→, ruler scrubbing, loop picker |
| 7 | Save, close, reopen without losing edits | Verified (field-for-field round trip, atomic write, failed-save injection, backup recovery) | Implemented: ⌘S, Save As, unsaved-changes prompts on close and quit, recents |
| 8 | Export a versioned package | Verified (manifest, hashes, staged export with self-verification, version naming) | Implemented: Export sheet with result, warnings, Show in Finder |
| 9 | Load the package in a separate player with the shared engine | Verified (`AnimationPlayer` loads exporter output; CLI `simulate`) | Implemented: AnimationPlayerSample (`AnimationPlayerView`, Open…, `--package`) |
| 10 | Trigger playback from a button in the player | Verified (trigger → started → completed events) | Implemented: Play button, per-clip Play, per-event Trigger buttons, click sends “tap” |

## Implemented features

- **Document model:**
  - Stable identifiers.
  - Hierarchy with groups, parents and cycle protection.
  - Cube, sphere and plane meshes; perspective cameras; directional and point lights; basic lit materials.
  - Clips with transform tracks; linear, step and ease-in-out interpolation.
  - Exposed parameters and event mappings.
  - Assets stored by relative path.
- **Editor session:**
  - Snapshot undo/redo with labels and coalescing.
  - Dirty state compared with the saved document.
  - Duplicate (copies animation), delete (cleans up tracks, parameters, events and the active camera), reparent, rename, clips, materials, assets, parameters and events.
- **Project storage:**
  - `.animstudio` bundles.
  - Atomic, verified writes with a backup.
  - Recovery from a damaged main file.
  - Save As through a staging folder.
  - Asset import with an extension allow-list, symbolic-link refusal and hashing.
  - Compatibility errors for newer schemas or unknown features, with the JSON location of decoding errors.
- **Package format:**
  - Versioned manifest; SHA-256 and size for every file; required features, minimum engine version and renderer id.
  - Playback settings, clips, parameters and events.
  - Optional bundled assets.
  - The full validation pipeline in [FORMATS.md](FORMATS.md).
- **Playback:**
  - `PlaybackController` and the `AnimationPlayer` API: load, play, pause, stop, seek, loop modes, speed, parameters, named events and an event callback.
  - Frame-delta cap.
- **Renderer (macOS, not yet compiled):**
  - Metal with MSAA and an sRGB drawable.
  - Up to four lights, emissive, selection rim, unlit gizmos.
  - Grid, axes and selection boxes.
  - `SceneViewport` and `AnimationPlayerView`.
- **Editor UI (macOS, not yet compiled):**
  - Dark HCG theme with cyan/violet accents.
  - Start screen with recents and the sample.
  - Hierarchy, asset library (models, materials, files), viewport with editor and scene-camera views, inspector (object, transform, material, camera, light, keyframe, scene, playback, environment, parameters, events), timeline, status bar with save state, banners and alerts.
  - Menus and shortcuts.
- **Sample player (macOS, not yet compiled):**
  - Open a package, play/pause/stop, loop mode, scrubber, clip list, event trigger buttons, parameter controls, event log.
  - Clear refusal messages for invalid packages.
- **HCG Server panel:**
  - Unconfigured by default.
  - Health probe only.
  - Explicit "not available" states for asset transfer and render jobs.
  - Identity left to HCG Connect and ERP.
- **CLI `hcganim`:** `sample`, `new`, `inspect`, `export`, `validate`, `simulate`, `workflow`.
- **Packaging:**
  - Shared Xcode schemes (`.swiftpm/xcode/xcshareddata/xcschemes`).
  - `Packaging/*/Info.plist` with document types and UTIs.
  - `Packaging/AppPackaging.json` (`hcg-app-packaging/1`).
  - `scripts/build-apps.sh` (ad-hoc signed, local use only).

## Pending

- **Native macOS build, launch and manual run of the milestone** (see above).
- UI automation tests for the editor and player.
- **Integration with Animation Center:**
  - Its repository was not accessible in this session, so its formats were not inspected.
  - Neither Animation Center (macOS) nor the iOS Animation Center consumes `.hcganim` yet.
  - An iOS `UIViewRepresentable` viewport is not written.
- **HCG Server transfer and render jobs:** they need a client identity, HCG Connect registration and an ERP App Access feature from HCG, plus a render-job API in HCG Server. See [HCG-INTEGRATION.md](HCG-INTEGRATION.md).
- **Rendering:** shadows, textures, transparency, imported model rendering (USDZ/OBJ), quaternion (shortest-arc) rotation interpolation, more than four lights.
- **Editing:**
  - Move/rotate/scale manipulators in the viewport (transforms are edited in the inspector).
  - Drag-and-drop reparenting in the hierarchy (use the context menu or the Parent picker).
  - Multiple selection, copy/paste, curve editor.
  - Multiple scenes in the UI (the model supports them; the UI edits the active scene).
- **Robustness:**
  - Periodic autosave and crash-recovery snapshots of unsaved documents.
  - A single-file package archive (packages are folder bundles today).
- App icon, Developer ID signing, notarization. None of these are done, and no release has been published.
