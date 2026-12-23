# Animation Studio ⭐

> **Read first — this is a parallel duplicate, frozen as a reference.** The established Animation Studio ⭐ lives in
> [`F1r3srp3nt/animation-centre`](https://github.com/F1r3srp3nt/animation-centre), branch
> `claude/animation-studio-center-macos` (`Apps/AnimationStudio`). It is verified on macOS and shares its package
> format with Animation Center - macOS. This repository's `.hcganim` format is **incompatible** with that one, so do
> not ship, install or register this build. The founder has not yet decided whether to archive it. See
> [docs/HANDOFF-LOCAL-MAC.md](docs/HANDOFF-LOCAL-MAC.md).

Animation Studio ⭐ is the native macOS app in the Hakmi Capital Group ecosystem for creating HCG animations. You build 3D scenes and transform animations in it, keep models, materials and media files in an asset library, and export versioned **animation packages**. Animation Center (macOS and iOS) and other HCG apps will play those packages with the same playback engine.

> **Status:** development build `0.1.0` (first working milestone). The engine, the formats, and their tests build and pass on Linux. The macOS editor, the Metal renderer and the sample player are written but have **not yet been compiled or launched on a Mac**. See [docs/STATUS.md](docs/STATUS.md). Nothing is signed for distribution, published or uploaded to HCG Store.

## What's in the repository

| Part | Path | Platforms |
| --- | --- | --- |
| Document model, math, evaluation, picking, undo, atomic project storage | `Sources/HCGAnimationCore` | macOS, Linux |
| Versioned runtime package export and validated import | `Sources/HCGAnimationPackage` | macOS, Linux |
| Playback state machine and the embeddable `AnimationPlayer` API | `Sources/HCGAnimationPlayback` | macOS, Linux |
| HCG Server adapter boundary (unconfigured by default) | `Sources/HCGServerBridge` | macOS, Linux |
| Metal renderer, `SceneViewport` and `AnimationPlayerView` | `Sources/HCGAnimationRenderer` | macOS 14+ |
| The editor app | `Sources/AnimationStudio` | macOS 14+ |
| Sample player app (the integration reference) | `Sources/AnimationPlayerSample` | macOS 14+ |
| `hcganim` command-line tool: sample, export, validate, simulate, workflow | `Sources/hcganim` | macOS, Linux |
| Tests (73) | `Tests/` | macOS, Linux |

## Requirements

- macOS 14 Sonoma or later and a Mac that supports Metal.
- Xcode 16 or later (Swift 6 toolchain; the package uses Swift 5 language mode).

## Build and run on a Mac

Open the package in Xcode. The shared schemes are **AnimationStudio**, **AnimationPlayerSample** and **AnimationStudio-Package** (all targets and tests):

```bash
open Package.swift
```

Or build both apps as `.app` bundles into `./build`:

```bash
scripts/build-apps.sh
```

```bash
open build/AnimationStudio.app
```

Run the tests and the headless end-to-end workflow:

```bash
scripts/test.sh
```

### The milestone workflow, by hand

1. Click **New Project**.
2. Use the toolbar (or the **Object** menu, ⌥⌘1–7) to add a cube, a sphere, a camera and a light.
3. Click an object in the viewport or in the hierarchy to select it.
4. Edit Position, Rotation and Scale in the inspector. You can type a value or drag the X/Y/Z label.
5. Move the playhead and press **⌘K**, or click a ◆ in the inspector, to add a keyframe. Turn on **Auto Key** (⇧⌘K) to record every edit.
6. Press **Space** to play or pause. Drag the ruler to scrub, use ⌥←/⌥→ to step one frame, and press ⌘L to change the loop mode.
7. Save with **⌘S**. Then close (⇧⌘W) and reopen the project from **Recent Projects**.
8. **Export…** (⌘E) writes `Name-1.0.0.hcganim`.
9. Click **Open in Sample Player** in the export result, or open the package from AnimationPlayerSample.
10. In the player, click **Play** or **Trigger “tap”**.

### Without a Mac (Linux CI, containers)

```bash
swift build && scripts/test.sh
```

```bash
.build/debug/hcganim workflow /tmp/demo
```

`hcganim workflow` runs steps 1–10 headlessly against the same engine APIs the editor uses. It checks viewport picking through a camera ray, keyframing, save and reopen, export, package validation, and triggered playback through to completion.

## Embedding playback in an HCG app

```swift
import HCGAnimationPlayback
import HCGAnimationRenderer

let player = try AnimationPlayer(contentsOf: packageURL)   // validates everything first
player.onEvent = { event in
    if case .completed(let clip) = event { print("finished", clip) }
}
try player.trigger("tap")                                  // named event → declarative actions
try player.setParameter("speed", .number(1.5))

AnimationPlayerView(player: player)                        // SwiftUI, Metal, display-linked
```

[docs/PLAYER-INTEGRATION.md](docs/PLAYER-INTEGRATION.md) has the full contract. Animation Center (macOS and iOS) **does not consume it yet**. See the status document.

## Documentation

| Document | Contents |
| --- | --- |
| [docs/STATUS.md](docs/STATUS.md) | What is implemented, verified and pending |
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | Stack choice, modules, supported macOS versions, rendering limitations |
| [docs/FORMATS.md](docs/FORMATS.md) | `.animstudio` project and `.hcganim` package formats, validation rules, compatibility |
| [docs/PLAYER-INTEGRATION.md](docs/PLAYER-INTEGRATION.md) | Playback API for Animation Center and other HCG apps |
| [docs/HCG-INTEGRATION.md](docs/HCG-INTEGRATION.md) | HCG Server, HCG Connect and ERP: what exists, the adapter contract, and what is pending |

## Identity

Creating, editing, exporting and playing work offline, without an HCG sign-in. Identity, roles, licensing and App Access stay with HCG Connect and the central ERP. Animation Studio has no account system of its own.
