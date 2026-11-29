# Playback integration contract

Animation Center (macOS) and the iOS Animation Center are meant to play Animation Studio packages through this API. So are the embedded players in other HCG apps. **AnimationPlayerSample** is the reference implementation: everything it does goes through the calls below.

> No existing HCG product consumes this contract yet. Animation Center's code was not available to this work, so its current formats have not been reconciled with `.hcganim`. Its iOS behaviour is unchanged.

## Dependencies

| Need | Product | Platforms |
| --- | --- | --- |
| Load, validate and drive playback; evaluate poses | `HCGAnimationPlayback` (+ `HCGAnimationPackage`, `HCGAnimationCore`) | Any platform with Foundation |
| Draw it | `HCGAnimationRenderer` (`AnimationPlayerView`, `SceneViewport`, `MetalSceneRenderer`) | macOS 14+ today |

The renderer uses AppKit's `NSViewRepresentable`. An iOS host needs a `UIViewRepresentable` twin of `SceneViewport`, which is small because the renderer itself uses only Metal and MetalKit. That twin is **pending**.

## API

```swift
// Load (runs every validation in FORMATS.md; throws PackageError with errorDescription + recoverySuggestion)
let player = try AnimationPlayer(contentsOf: url)

// Transport
try player.play()                                  // current clip
try player.play(clipID: id, loopMode: .once, restart: true)
try player.play(clipNamed: "Intro")
player.pause(); player.stop(); player.seek(to: 1.5); player.setLoopMode(.pingPong)
player.state, player.time, player.duration, player.currentClip, player.clips

// Parameters (type- and range-checked)
try player.setParameter("speed", .number(2))
try player.setParameter("accentColor", .color(ColorRGBA(0.36, 0.8, 0.56)))
player.resetParameters()

// Named events → declarative actions defined in the editor
try player.trigger("tap")
player.eventNames

// Events
player.onEvent = { event in
    switch event {
    case .started(let clip), .looped(let clip), .completed(let clip), .paused(let clip), .stopped(let clip): …
    case .seeked(let time): …
    case .parameterChanged(let key, let value): …
    case .eventTriggered(let name): …
    case .error(let error): …            // also thrown by the failing call
    }
}

// Frame loop (AnimationPlayerView does both for you)
player.update(deltaTime: dt)            // capped at maximumFrameDelta (0.25 s) to avoid jumps after stalls
let frame = player.renderFrame(aspect: w / h)
```

`AnimationPlayer` is not thread-safe. Use it from one thread, normally the main thread.

## Behaviour

- If the manifest asks for `autoplay`, loading starts the default clip.
- `.completed` is sent once when a clip played `once` reaches its end. Looping clips send `.looped` on every wrap. Ping-pong clips send `.looped` each time they return to the start.
- Unknown clips, events and parameters, wrong value types and out-of-range numbers emit `.error` and throw. Playback state does not change.
- The scene's active camera is used. If the scene has no camera, a default view is used.

## Rendering contract

Shading model `hcg.basic-lit.v1`, with the limits listed in [ARCHITECTURE.md](ARCHITECTURE.md#rendering-limitations-this-milestone). A host that implements its own renderer must use `RenderFrameBuilder`, which gives it the same draw list, camera and lights.
