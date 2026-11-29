import AppKit
import HCGAnimationCore
import HCGAnimationPlayback
import MetalKit
import SwiftUI

/// A mouse drag inside the viewport, in points.
public struct ViewportDrag {
    public enum Button { case primary, secondary, other }
    public var deltaX: Double
    public var deltaY: Double
    public var button: Button
    public var modifiers: NSEvent.ModifierFlags
}

/// MTKView subclass that reports clicks, drags, scrolls and pinches with top-left coordinates.
final class InteractiveMTKView: MTKView {
    var onClick: ((CGPoint, CGSize) -> Void)?
    var onDrag: ((ViewportDrag) -> Void)?
    var onDragEnded: (() -> Void)?
    var onScroll: ((Double, Double, Bool) -> Void)?
    var onMagnify: ((Double) -> Void)?

    private var downLocation: CGPoint?
    private var dragged = false

    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func topLeft(_ event: NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow, from: nil)
        return CGPoint(x: p.x, y: bounds.height - p.y)
    }

    override func mouseDown(with event: NSEvent) {
        downLocation = topLeft(event)
        dragged = false
    }

    override func mouseDragged(with event: NSEvent) { drag(event, .primary) }
    override func rightMouseDown(with event: NSEvent) { dragged = false }
    override func rightMouseDragged(with event: NSEvent) { drag(event, .secondary) }
    override func otherMouseDown(with event: NSEvent) { dragged = false }
    override func otherMouseDragged(with event: NSEvent) { drag(event, .other) }
    override func rightMouseUp(with event: NSEvent) { if dragged { onDragEnded?() } }
    override func otherMouseUp(with event: NSEvent) { if dragged { onDragEnded?() } }

    private func drag(_ event: NSEvent, _ button: ViewportDrag.Button) {
        if !dragged, let start = downLocation, button == .primary {
            let p = topLeft(event)
            if hypot(p.x - start.x, p.y - start.y) < 3 { return }
        }
        dragged = true
        onDrag?(ViewportDrag(deltaX: Double(event.deltaX), deltaY: Double(event.deltaY), button: button, modifiers: event.modifierFlags))
    }

    override func mouseUp(with event: NSEvent) {
        if !dragged { onClick?(topLeft(event), bounds.size) } else { onDragEnded?() }
        downLocation = nil
        dragged = false
    }

    override func scrollWheel(with event: NSEvent) {
        onScroll?(Double(event.scrollingDeltaX), Double(event.scrollingDeltaY), event.hasPreciseScrollingDeltas)
    }

    override func magnify(with event: NSEvent) {
        onMagnify?(Double(event.magnification))
    }
}

/// SwiftUI wrapper around the Metal renderer. Frames are pulled from `frame` on every display
/// refresh, so the view always shows the current model without SwiftUI having to re-render.
public struct SceneViewport: NSViewRepresentable {
    /// Named `frameProvider` (not `frame`) so it never shadows SwiftUI's `.frame(...)` modifier.
    public var frameProvider: (CGSize) -> RenderFrame?
    public var onTick: ((Double) -> Void)?
    public var onClick: ((CGPoint, CGSize) -> Void)?
    public var onDrag: ((ViewportDrag) -> Void)?
    public var onDragEnded: (() -> Void)?
    /// (deltaX, deltaY, isTrackpad)
    public var onScroll: ((Double, Double, Bool) -> Void)?
    public var onMagnify: ((Double) -> Void)?

    public init(
        frame: @escaping (CGSize) -> RenderFrame?,
        onTick: ((Double) -> Void)? = nil,
        onClick: ((CGPoint, CGSize) -> Void)? = nil,
        onDrag: ((ViewportDrag) -> Void)? = nil,
        onDragEnded: (() -> Void)? = nil,
        onScroll: ((Double, Double, Bool) -> Void)? = nil,
        onMagnify: ((Double) -> Void)? = nil
    ) {
        self.frameProvider = frame
        self.onTick = onTick
        self.onClick = onClick
        self.onDrag = onDrag
        self.onDragEnded = onDragEnded
        self.onScroll = onScroll
        self.onMagnify = onMagnify
    }

    public final class Coordinator {
        var parent: SceneViewport
        var renderer: MetalSceneRenderer?
        init(_ parent: SceneViewport) { self.parent = parent }
    }

    public func makeCoordinator() -> Coordinator { Coordinator(self) }

    public func makeNSView(context: Context) -> NSView {
        guard let device = MTLCreateSystemDefaultDevice() else {
            return Self.messageView(RendererError.metalUnavailable.localizedDescription)
        }
        let samples = MetalSceneRenderer.preferredSampleCount(for: device)
        let renderer: MetalSceneRenderer
        do { renderer = try MetalSceneRenderer(device: device, sampleCount: samples) } catch {
            return Self.messageView(error.localizedDescription)
        }
        let view = InteractiveMTKView(frame: .zero, device: device)
        renderer.configure(view, sampleCount: samples)
        let coordinator = context.coordinator
        coordinator.renderer = renderer
        renderer.frameProvider = { [weak coordinator] size in coordinator?.parent.frameProvider(size) }
        renderer.onTick = { [weak coordinator] dt in coordinator?.parent.onTick?(dt) }
        view.onClick = { [weak coordinator] p, s in coordinator?.parent.onClick?(p, s) }
        view.onDrag = { [weak coordinator] d in coordinator?.parent.onDrag?(d) }
        view.onDragEnded = { [weak coordinator] in coordinator?.parent.onDragEnded?() }
        view.onScroll = { [weak coordinator] x, y, precise in coordinator?.parent.onScroll?(x, y, precise) }
        view.onMagnify = { [weak coordinator] m in coordinator?.parent.onMagnify?(m) }
        return view
    }

    public func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.parent = self
    }

    static func messageView(_ text: String) -> NSView {
        let label = NSTextField(wrappingLabelWithString: text)
        label.alignment = .center
        label.textColor = .secondaryLabelColor
        return label
    }
}

/// Drop-in SwiftUI view for HCG apps: renders an `AnimationPlayer` from its scene camera and
/// advances it with the display refresh. Control playback through the player object itself.
///
/// ```swift
/// AnimationPlayerView(player: player)
///     .onTapGesture { try? player.trigger("tap") }
/// ```
public struct AnimationPlayerView: View {
    public let player: AnimationPlayer
    public var advancesPlayback: Bool

    public init(player: AnimationPlayer, advancesPlayback: Bool = true) {
        self.player = player
        self.advancesPlayback = advancesPlayback
    }

    public var body: some View {
        SceneViewport(
            frame: { size in player.renderFrame(aspect: Double(size.width / max(size.height, 1))) },
            onTick: advancesPlayback ? { dt in player.update(deltaTime: dt) } : nil
        )
    }
}
