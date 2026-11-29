import AppKit
import HCGAnimationCore
import SwiftUI

struct TimelineView: View {
    @ObservedObject var editor: EditorModel
    @ObservedObject var playhead: PlayheadModel
    static let labelWidth: CGFloat = 170
    static let rowHeight: CGFloat = 20

    var body: some View {
        VStack(spacing: 0) {
            TransportBar(editor: editor, playhead: playhead)
            if let clip = editor.activeClip {
                TimelineTracks(editor: editor, clip: clip, time: playhead.time)
            } else {
                Text("This scene has no clips.").foregroundColor(HCG.textDim).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(HCG.panel)
    }
}

struct TransportBar: View {
    @ObservedObject var editor: EditorModel
    @ObservedObject var playhead: PlayheadModel

    var body: some View {
        HStack(spacing: 6) {
            Picker("", selection: Binding(get: { editor.activeClip?.id ?? "" }, set: { editor.setActiveClip($0) })) {
                ForEach(editor.scene.clips) { clip in
                    Text(clip.name + (editor.scene.playback.defaultClipID == clip.id ? " ★" : "")).tag(clip.id)
                }
            }
            .labelsHidden()
            .frame(width: 150)
            .help("Clip being edited")
            Button { editor.session.addClip(); editor.setActiveClip(editor.session.activeClipID ?? "") } label: { Image(systemName: "plus") }
                .buttonStyle(IconButtonStyle())
                .help("Add a clip")

            Divider().frame(height: 18)

            Button { editor.stop() } label: { Image(systemName: "backward.end.fill") }
                .buttonStyle(IconButtonStyle()).help("Stop and return to start (⌥⌘←)")
            Button { editor.step(frames: -1) } label: { Image(systemName: "backward.frame.fill") }
                .buttonStyle(IconButtonStyle()).help("Previous frame (⌥←)")
            Button { editor.togglePlay() } label: { Image(systemName: playhead.isPlaying ? "pause.fill" : "play.fill") }
                .buttonStyle(IconButtonStyle(active: playhead.isPlaying)).help(playhead.isPlaying ? "Pause (Space)" : "Play (Space)")
            Button { editor.step(frames: 1) } label: { Image(systemName: "forward.frame.fill") }
                .buttonStyle(IconButtonStyle()).help("Next frame (⌥→)")
            Picker("", selection: Binding(get: { playhead.loopMode }, set: { editor.setLoopMode($0) })) {
                Label("Once", systemImage: "arrow.right.to.line").tag(LoopMode.once)
                Label("Loop", systemImage: "repeat").tag(LoopMode.loop)
                Label("Ping-pong", systemImage: "arrow.left.arrow.right").tag(LoopMode.pingPong)
            }
            .labelsHidden()
            .frame(width: 110)
            .help("Preview loop mode (⌘L). The exported default is set in the Scene inspector.")

            Divider().frame(height: 18)

            let fps = editor.session.frameRate
            Text(String(format: "%6.2f / %.2f s", playhead.time, editor.activeClip?.duration ?? 0))
                .font(HCG.mono).foregroundColor(HCG.text)
            Text("frame \(Int((playhead.time * fps).rounded()))")
                .font(HCG.monoSmall).foregroundColor(HCG.textFaint)

            Spacer()

            Button { editor.keySelection() } label: { Label("Key", systemImage: "diamond.fill") }
                .buttonStyle(HCGButtonStyle())
                .disabled(editor.selection == nil)
                .help("Keyframe position, rotation and scale of the selection (⌘K)")
            Button { editor.toggleAutoKey() } label: { Label("Auto Key", systemImage: "record.circle") }
                .buttonStyle(HCGButtonStyle(destructive: editor.session.autoKey))
                .help("Record keyframes for every transform edit (⇧⌘K)")
        }
        .padding(.horizontal, 8)
        .frame(height: 36)
        .background(HCG.obsidianRaised)
        .overlay(Rectangle().fill(HCG.edge).frame(height: 1), alignment: .bottom)
    }
}

struct TimelineTracks: View {
    @ObservedObject var editor: EditorModel
    let clip: AnimationClip
    let time: Double
    @State private var dragOrigin: (id: StableID, time: Double)?

    private struct TrackGroup: Identifiable {
        let node: SceneNode
        let tracks: [TransformTrack]
        var id: StableID { node.id }
    }

    private var groups: [TrackGroup] {
        SceneEvaluator.hierarchyOrder(editor.scene).compactMap { node in
            let tracks = clip.tracks.filter { $0.nodeID == node.id }.sorted { $0.property.sortIndex < $1.property.sortIndex }
            return tracks.isEmpty ? nil : TrackGroup(node: node, tracks: tracks)
        }
    }

    var body: some View {
        GeometryReader { geo in
            let laneWidth = max(geo.size.width - TimelineView.labelWidth - 16, 50)
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    Text(clip.name).font(.system(size: 11, weight: .semibold)).foregroundColor(HCG.textDim)
                        .frame(width: TimelineView.labelWidth, alignment: .leading).padding(.leading, 8)
                    Ruler(duration: clip.duration, fps: editor.session.frameRate, time: time, width: laneWidth) { t in editor.seek(to: t) }
                        .frame(width: laneWidth, height: 24)
                    Spacer(minLength: 0)
                }
                .background(HCG.obsidianRaised)
                if groups.isEmpty {
                    VStack(spacing: 6) {
                        Text("No keyframes in “\(clip.name)” yet.").foregroundColor(HCG.textDim)
                        Text("Select an object, move the playhead, then press ⌘K or click a ◆ in the inspector. Turn on Auto Key to record every edit.")
                            .font(.caption).foregroundColor(HCG.textFaint).multilineTextAlignment(.center)
                    }
                    .padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView(.vertical) {
                        VStack(spacing: 0) {
                            ForEach(groups) { group in
                                groupHeader(group.node, laneWidth: laneWidth)
                                ForEach(group.tracks) { track in
                                    trackRow(track, node: group.node, laneWidth: laneWidth)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func x(for t: Double, width: CGFloat) -> CGFloat {
        clip.duration > 0 ? CGFloat(t / clip.duration) * width : 0
    }

    private func groupHeader(_ node: SceneNode, laneWidth: CGFloat) -> some View {
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: node.iconName).foregroundColor(node.iconColor).font(.system(size: 10))
                Text(node.name).font(.system(size: 11, weight: .semibold)).foregroundColor(editor.selection == node.id ? HCG.cyan : HCG.text).lineLimit(1)
            }
            .frame(width: TimelineView.labelWidth, alignment: .leading)
            .padding(.leading, 8)
            ZStack(alignment: .leading) {
                Rectangle().fill(Color.clear)
                playheadLine(laneWidth)
            }
            .frame(width: laneWidth)
            Spacer(minLength: 0)
        }
        .frame(height: TimelineView.rowHeight)
        .background(HCG.obsidianRaised.opacity(0.6))
        .contentShape(Rectangle())
        .onTapGesture { editor.select(node.id) }
    }

    private func trackRow(_ track: TransformTrack, node: SceneNode, laneWidth: CGFloat) -> some View {
        HStack(spacing: 0) {
            Text(track.property.displayName)
                .font(.system(size: 11)).foregroundColor(HCG.textDim)
                .frame(width: TimelineView.labelWidth, alignment: .leading)
                .padding(.leading, 26)
            ZStack(alignment: .leading) {
                Rectangle().fill(HCG.obsidian.opacity(0.6))
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                        editor.seek(to: Double(g.location.x / laneWidth) * clip.duration)
                    })
                if track.keyframes.count > 1 {
                    Rectangle().fill(HCG.violet.opacity(0.25))
                        .frame(width: max(0, x(for: track.keyframes.last!.time, width: laneWidth) - x(for: track.keyframes.first!.time, width: laneWidth)), height: 2)
                        .offset(x: x(for: track.keyframes.first!.time, width: laneWidth))
                        .allowsHitTesting(false)
                }
                playheadLine(laneWidth)
                ForEach(track.keyframes) { key in
                    diamond(track: track, key: key, laneWidth: laneWidth)
                }
            }
            .frame(width: laneWidth, height: TimelineView.rowHeight)
            Spacer(minLength: 0)
        }
        .frame(height: TimelineView.rowHeight)
        .overlay(Rectangle().fill(HCG.edge).frame(height: 1), alignment: .bottom)
    }

    private func playheadLine(_ laneWidth: CGFloat) -> some View {
        Rectangle().fill(HCG.cyan)
            .frame(width: 1)
            .offset(x: x(for: time, width: laneWidth))
            .allowsHitTesting(false)
    }

    private func diamond(track: TransformTrack, key: TransformKeyframe, laneWidth: CGFloat) -> some View {
        let selected = editor.selectedKeyframe == KeyframeSelection(trackID: track.id, keyframeID: key.id)
        let beyondEnd = key.time > clip.duration + 1e-9
        return Image(systemName: key.interpolation == .step ? "square.fill" : "diamond.fill")
            .font(.system(size: selected ? 12 : 10))
            .foregroundColor(selected ? HCG.cyan : (beyondEnd ? HCG.textFaint : HCG.violet))
            .frame(width: 14, height: 14)
            .contentShape(Rectangle())
            .offset(x: min(x(for: key.time, width: laneWidth), laneWidth) - 7)
            .help(String(format: "%@ at %.3fs · %@", track.property.displayName, key.time, key.interpolation.displayName))
            .onTapGesture { editor.selectKeyframe(KeyframeSelection(trackID: track.id, keyframeID: key.id)) }
            .gesture(
                DragGesture(minimumDistance: 3)
                    .onChanged { g in
                        if dragOrigin?.id != key.id { dragOrigin = (key.id, key.time) }
                        let origin = dragOrigin?.time ?? key.time
                        let t = origin + Double(g.translation.width / laneWidth) * clip.duration
                        editor.session.moveKeyframe(trackID: track.id, keyframeID: key.id, to: t, coalescingKey: "move-\(key.id)")
                        editor.selectedKeyframe = KeyframeSelection(trackID: track.id, keyframeID: key.id)
                    }
                    .onEnded { _ in
                        dragOrigin = nil
                        editor.session.endCoalescing()
                    }
            )
            .contextMenu {
                ForEach(KeyInterpolation.allCases, id: \.self) { mode in
                    Button(mode.displayName) { editor.session.setKeyframeInterpolation(trackID: track.id, keyframeID: key.id, mode) }
                }
                Divider()
                Button("Delete Keyframe") { editor.session.deleteKeyframe(trackID: track.id, keyframeID: key.id) }
            }
    }
}

struct Ruler: View {
    let duration: Double
    let fps: Double
    let time: Double
    let width: CGFloat
    let seek: (Double) -> Void

    var body: some View {
        Canvas { ctx, size in
            guard duration > 0 else { return }
            let pxPerSecond = size.width / CGFloat(duration)
            let frameStep = 1 / max(fps, 1)
            let showFrames = pxPerSecond * CGFloat(frameStep) > 6
            var t = 0.0
            while t <= duration + 1e-9 {
                let x = CGFloat(t) * pxPerSecond
                let whole = abs(t - t.rounded()) < 1e-6
                if whole || showFrames {
                    var p = Path()
                    p.move(to: CGPoint(x: x, y: size.height))
                    p.addLine(to: CGPoint(x: x, y: whole ? size.height * 0.35 : size.height * 0.7))
                    ctx.stroke(p, with: .color(.white.opacity(whole ? 0.35 : 0.15)), lineWidth: 1)
                }
                if whole {
                    ctx.draw(Text("\(Int(t.rounded()))s").font(.system(size: 9)).foregroundColor(HCG.textDim), at: CGPoint(x: x + 3, y: 2), anchor: .topLeading)
                }
                t += showFrames ? frameStep : 0.5
            }
            let px = CGFloat(time) * pxPerSecond
            var head = Path()
            head.move(to: CGPoint(x: px - 5, y: 0))
            head.addLine(to: CGPoint(x: px + 5, y: 0))
            head.addLine(to: CGPoint(x: px, y: 8))
            head.closeSubpath()
            ctx.fill(head, with: .color(HCG.cyan))
            var line = Path()
            line.move(to: CGPoint(x: px, y: 0))
            line.addLine(to: CGPoint(x: px, y: size.height))
            ctx.stroke(line, with: .color(HCG.cyan), lineWidth: 1)
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { g in
            seek(min(max(0, Double(g.location.x / max(width, 1)) * duration), duration))
        })
        .help("Drag to scrub")
    }
}

extension TransformProperty {
    var sortIndex: Int {
        switch self {
        case .position: return 0
        case .rotation: return 1
        case .scale: return 2
        }
    }
}
