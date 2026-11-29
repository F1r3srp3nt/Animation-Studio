import AppKit
import HCGAnimationCore
import SwiftUI

struct InspectorView: View {
    @ObservedObject var editor: EditorModel
    @ObservedObject var playhead: PlayheadModel

    var body: some View {
        VStack(spacing: 0) {
            PanelHeader(editor.selectedNode == nil ? "Scene Inspector" : "Inspector")
            ScrollView {
                VStack(spacing: 10) {
                    if let node = editor.selectedNode {
                        NodeInspector(editor: editor, node: node, time: playhead.time)
                    } else {
                        SceneInspector(editor: editor)
                    }
                }
                .padding(10)
            }
        }
    }
}

// MARK: - Node

struct NodeInspector: View {
    @ObservedObject var editor: EditorModel
    let node: SceneNode
    let time: Double
    @State private var name = ""

    private var session: EditorSession { editor.session }
    private var evaluated: Transform { session.evaluatedTransform(node.id) ?? node.transform }

    var body: some View {
        VStack(spacing: 10) {
            InspectorSection("Object") {
                HStack(spacing: 8) {
                    Image(systemName: node.iconName).foregroundColor(node.iconColor)
                    TextField("Name", text: $name)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { session.renameNode(node.id, to: name) }
                }
                LabeledRow("Type") { Text(typeDescription).foregroundColor(HCG.text).font(.system(size: 11)) }
                LabeledRow("Visible") {
                    Toggle("", isOn: Binding(get: { node.visible }, set: { v in session.updateNode(node.id, label: v ? "Show" : "Hide") { $0.visible = v } }))
                        .labelsHidden().toggleStyle(.switch).controlSize(.mini)
                }
                LabeledRow("Parent") {
                    Picker("", selection: Binding<StableID?>(get: { node.parentID }, set: { session.reparent(node.id, to: $0) })) {
                        Text("None (top level)").tag(StableID?.none)
                        ForEach(editor.scene.nodes.filter { $0.id != node.id && !editor.scene.descendants(of: node.id).contains($0.id) }) { n in
                            Text(n.name).tag(Optional(n.id))
                        }
                    }
                    .labelsHidden()
                }
            }
            .onAppear { name = node.name }
            .onChange(of: node.id) { _, _ in name = node.name }
            .onChange(of: node.name) { _, newName in name = newName }

            InspectorSection("Transform") {
                ForEach(TransformProperty.allCases, id: \.self) { property in
                    transformRow(property)
                }
                Text(transformHint)
                    .font(.system(size: 10))
                    .foregroundColor(HCG.textFaint)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button { editor.keySelection() } label: { Label("Key All", systemImage: "diamond.fill") }
                        .buttonStyle(HCGButtonStyle())
                        .help("Record position, rotation and scale at the playhead (⌘K)")
                    Toggle(isOn: Binding(get: { session.autoKey }, set: { _ in editor.toggleAutoKey() })) {
                        Text("Auto Key").font(.system(size: 11))
                    }
                    .toggleStyle(.checkbox)
                    .help("When on, every transform edit records a keyframe (⇧⌘K)")
                }
            }

            contentSection

            if let k = editor.selectedKeyframe, let track = editor.activeClip?.tracks.first(where: { $0.id == k.trackID }),
               track.nodeID == node.id, let key = track.keyframes.first(where: { $0.id == k.keyframeID }) {
                KeyframeInspector(editor: editor, track: track, key: key)
            }
        }
    }

    private var typeDescription: String {
        switch node.content {
        case .group: return "Group"
        case .mesh(let p): return "\(p.displayName) mesh"
        case .camera: return "Perspective camera"
        case .light(let l): return l.type == .directional ? "Directional light" : "Point light"
        }
    }

    private var transformHint: String {
        let t = String(format: "%.2fs", session.snapToFrame(time))
        if session.autoKey { return "Auto Key is on: edits record keyframes at \(t)." }
        if editor.activeClip == nil { return "Add a clip in the timeline to animate." }
        return "Values at the playhead (\(t)). Edits to animated properties (◆) record keyframes; others change the base pose."
    }

    @ViewBuilder
    private func transformRow(_ property: TransformProperty) -> some View {
        let animated = session.isAnimated(node.id, property)
        let keyHere = editor.activeClip?.track(for: node.id, property)?.keyframe(at: session.snapToFrame(time)) != nil
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(property.displayName).font(.system(size: 11)).foregroundColor(HCG.textDim)
                Spacer()
                Button {
                    session.setKeyframe(node.id, property, time: session.snapToFrame(time), value: evaluated[property])
                } label: {
                    Image(systemName: keyHere ? "diamond.fill" : "diamond")
                        .foregroundColor(keyHere ? HCG.cyan : (animated ? HCG.violet : HCG.textFaint))
                }
                .buttonStyle(.plain)
                .help(keyHere ? "Keyframe at the playhead — click to update it" : "Add a \(property.rawValue) keyframe at the playhead")
            }
            Vec3Editor(
                value: evaluated[property],
                step: property == .rotation ? 0.5 : 0.01,
                scrubKey: "\(node.id)-\(property.rawValue)",
                commit: { v, key in editor.setTransform(node.id, property, v, coalescingKey: key) },
                endScrub: { session.endCoalescing() }
            )
        }
    }

    @ViewBuilder
    private var contentSection: some View {
        switch node.content {
        case .mesh:
            InspectorSection("Material") {
                LabeledRow("Material") {
                    Picker("", selection: Binding<StableID?>(get: { node.materialID }, set: { id in session.updateNode(node.id, label: "Change Material") { $0.materialID = id } })) {
                        Text("Default").tag(StableID?.none)
                        ForEach(editor.document.materials) { m in
                            HStack {
                                Circle().fill(m.baseColor.color).frame(width: 8, height: 8)
                                Text(m.name)
                            }
                            .tag(Optional(m.id))
                        }
                    }
                    .labelsHidden()
                }
                if let m = editor.document.material(node.materialID) {
                    MaterialEditor(editor: editor, material: m)
                } else {
                    Text("Uses the default grey material. Create materials in Assets.").font(.system(size: 10)).foregroundColor(HCG.textFaint)
                }
            }
        case .camera(let cam):
            InspectorSection("Camera") {
                LabeledRow("Field of view") {
                    Slider(value: Binding(get: { cam.fieldOfView }, set: { v in setCamera { $0.fieldOfView = v } }), in: 10...120)
                    Text("\(Int(cam.fieldOfView))°").font(HCG.monoSmall).foregroundColor(HCG.textDim).frame(width: 34)
                }
                LabeledRow("Near / far") {
                    ScrubNumberField(label: "", labelColor: .clear, value: cam.near, step: 0.01, range: 0.01...10, scrubKey: "\(node.id)-near") { v, k in setCamera(k) { $0.near = v } }
                    ScrubNumberField(label: "", labelColor: .clear, value: cam.far, step: 1, range: 1...10000, fractionDigits: 0, scrubKey: "\(node.id)-far") { v, k in setCamera(k) { $0.far = max(v, cam.near + 0.1) } }
                }
                let active = editor.scene.effectiveCamera?.id == node.id
                HStack {
                    Image(systemName: active ? "checkmark.circle.fill" : "circle").foregroundColor(active ? HCG.ok : HCG.textFaint)
                    Text(active ? "Players view the scene through this camera." : "Not the active camera.").font(.system(size: 11)).foregroundColor(HCG.textDim)
                    Spacer()
                    if !active || editor.scene.activeCameraID != node.id {
                        Button("Make Active") { session.updateScene(label: "Set Active Camera") { $0.activeCameraID = node.id } }
                            .buttonStyle(HCGButtonStyle())
                    }
                }
                Button("Look Through Camera") { editor.viewpoint = .sceneCamera }.buttonStyle(HCGButtonStyle())
            }
        case .light(let light):
            InspectorSection("Light") {
                LabeledRow("Type") {
                    Picker("", selection: Binding(get: { light.type }, set: { t in setLight { $0.type = t } })) {
                        Text("Directional").tag(LightType.directional)
                        Text("Point").tag(LightType.point)
                    }
                    .pickerStyle(.segmented).labelsHidden()
                }
                LabeledRow("Colour") {
                    ColorPicker("", selection: Binding(get: { light.color.color }, set: { c in setLight("\(node.id)-light-color") { $0.color = ColorRGBA(c) } }), supportsOpacity: false)
                        .labelsHidden()
                }
                LabeledRow("Intensity") {
                    Slider(value: Binding(get: { light.intensity }, set: { v in setLight("\(node.id)-intensity") { $0.intensity = v } }), in: 0...5)
                    Text(String(format: "%.2f", light.intensity)).font(HCG.monoSmall).foregroundColor(HCG.textDim).frame(width: 34)
                }
                if light.type == .point {
                    LabeledRow("Range") {
                        Slider(value: Binding(get: { light.range }, set: { v in setLight("\(node.id)-range") { $0.range = v } }), in: 0.5...50)
                        Text(String(format: "%.1f", light.range)).font(HCG.monoSmall).foregroundColor(HCG.textDim).frame(width: 34)
                    }
                } else {
                    Text("Directional lights shine along the light's −Z axis; rotate the light to aim it.")
                        .font(.system(size: 10)).foregroundColor(HCG.textFaint)
                }
                if editor.scene.nodes.filter({ if case .light = $0.content { return true } else { return false } }).count > 4 {
                    Text("Only the first four lights are rendered.").font(.system(size: 10)).foregroundColor(HCG.warn)
                }
            }
        case .group:
            InspectorSection("Group") {
                Text("Groups organise objects. Children move, rotate and scale with their group.")
                    .font(.system(size: 11)).foregroundColor(HCG.textDim)
            }
        }
    }

    private func setCamera(_ key: String? = nil, _ body: @escaping (inout CameraSettings) -> Void) {
        session.updateNode(node.id, label: "Edit Camera", coalescingKey: key ?? "\(node.id)-camera") { n in
            if case .camera(var c) = n.content { body(&c); n.content = .camera(c) }
        }
    }

    private func setLight(_ key: String? = nil, _ body: @escaping (inout LightSettings) -> Void) {
        session.updateNode(node.id, label: "Edit Light", coalescingKey: key) { n in
            if case .light(var l) = n.content { body(&l); n.content = .light(l) }
        }
    }
}

struct MaterialEditor: View {
    @ObservedObject var editor: EditorModel
    let material: SurfaceMaterial

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            LabeledRow("Base colour") {
                ColorPicker("", selection: Binding(get: { material.baseColor.color }, set: { c in
                    editor.session.updateMaterial(material.id, coalescingKey: "\(material.id)-base") { $0.baseColor = ColorRGBA(c) }
                }), supportsOpacity: false)
                .labelsHidden()
            }
            LabeledRow("Metallic") {
                Slider(value: Binding(get: { material.metallic }, set: { v in editor.session.updateMaterial(material.id, coalescingKey: "\(material.id)-metal") { $0.metallic = v } }), in: 0...1)
            }
            LabeledRow("Roughness") {
                Slider(value: Binding(get: { material.roughness }, set: { v in editor.session.updateMaterial(material.id, coalescingKey: "\(material.id)-rough") { $0.roughness = v } }), in: 0...1)
            }
            LabeledRow("Glow") {
                Slider(value: Binding(get: { material.emissiveIntensity }, set: { v in
                    editor.session.updateMaterial(material.id, coalescingKey: "\(material.id)-glow") { m in
                        m.emissiveIntensity = v
                        if m.emissive == .black { m.emissive = m.baseColor }
                    }
                }), in: 0...1)
            }
            Text("Shared by every object using “\(material.name)”.").font(.system(size: 10)).foregroundColor(HCG.textFaint)
        }
    }
}

struct KeyframeInspector: View {
    @ObservedObject var editor: EditorModel
    let track: TransformTrack
    let key: TransformKeyframe

    var body: some View {
        InspectorSection("Selected Keyframe") {
            LabeledRow("Property") { Text(track.property.displayName).font(.system(size: 11)).foregroundColor(HCG.text) }
            LabeledRow("Time") {
                ScrubNumberField(label: "", labelColor: .clear, value: key.time, step: 1 / editor.session.frameRate, range: 0...(editor.activeClip?.duration ?? 3600), fractionDigits: 3, scrubKey: "\(key.id)-time") { v, k in
                    editor.session.moveKeyframe(trackID: track.id, keyframeID: key.id, to: v, coalescingKey: k)
                }
            }
            LabeledRow("Value") {
                Vec3Editor(value: key.value, step: track.property == .rotation ? 0.5 : 0.01, scrubKey: "\(key.id)-value") { v, k in
                    editor.session.setKeyframe(track.nodeID, track.property, time: key.time, value: v, coalescingKey: k)
                }
            }
            LabeledRow("Easing") {
                Picker("", selection: Binding(get: { key.interpolation }, set: { editor.session.setKeyframeInterpolation(trackID: track.id, keyframeID: key.id, $0) })) {
                    ForEach(KeyInterpolation.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                .labelsHidden()
            }
            Text("Easing applies from this keyframe to the next one.").font(.system(size: 10)).foregroundColor(HCG.textFaint)
            Button(role: .destructive) { editor.deleteSelection() } label: { Label("Delete Keyframe", systemImage: "trash") }
                .buttonStyle(HCGButtonStyle(destructive: true))
        }
    }
}

// MARK: - Scene

struct SceneInspector: View {
    @ObservedObject var editor: EditorModel
    @State private var projectName = ""
    @State private var clipName = ""

    private var session: EditorSession { editor.session }
    private var scene: AnimationScene { editor.scene }

    var body: some View {
        VStack(spacing: 10) {
            InspectorSection("Project") {
                TextField("Project name", text: $projectName)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { session.renameProject(projectName) }
                Text("Select an object in the viewport or hierarchy to edit it.").font(.system(size: 10)).foregroundColor(HCG.textFaint)
            }
            .onAppear { projectName = editor.document.name; clipName = editor.activeClip?.name ?? "" }
            .onChange(of: editor.document.name) { _, n in projectName = n }
            .onChange(of: editor.activeClip?.id) { _, _ in clipName = editor.activeClip?.name ?? "" }

            if let clip = editor.activeClip {
                InspectorSection("Clip") {
                    LabeledRow("Name") {
                        TextField("Clip name", text: $clipName)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit {
                                let n = clipName.trimmingCharacters(in: .whitespaces)
                                if !n.isEmpty { session.updateClip(clip.id, label: "Rename Clip") { $0.name = String(n.prefix(80)) } }
                            }
                    }
                    LabeledRow("Duration (s)") {
                        ScrubNumberField(label: "", labelColor: .clear, value: clip.duration, step: 0.05, range: 0.1...600, fractionDigits: 2, scrubKey: "\(clip.id)-duration") { v, k in
                            session.updateClip(clip.id, label: "Change Duration", coalescingKey: k) { $0.duration = v }
                        }
                    }
                    if clip.lastKeyframeTime > clip.duration {
                        Text("Some keyframes are after the end of the clip and will not play.").font(.system(size: 10)).foregroundColor(HCG.warn)
                    }
                    HStack {
                        if scene.playback.defaultClipID == clip.id {
                            Label("Default clip", systemImage: "star.fill").font(.system(size: 11)).foregroundColor(HCG.violet)
                        } else {
                            Button("Make Default") { session.updateScene(label: "Set Default Clip") { $0.playback.defaultClipID = clip.id } }
                                .buttonStyle(HCGButtonStyle())
                        }
                        Spacer()
                        Button(role: .destructive) { session.deleteClip(clip.id) } label: { Text("Delete Clip") }
                            .buttonStyle(HCGButtonStyle(destructive: true))
                            .disabled(scene.clips.count < 2)
                    }
                }
            }

            InspectorSection("Playback (exported)") {
                LabeledRow("Frame rate") {
                    Picker("", selection: Binding(get: { scene.playback.frameRate }, set: { v in session.updateScene(label: "Change Frame Rate") { $0.playback.frameRate = v } })) {
                        ForEach([24.0, 25.0, 30.0, 50.0, 60.0], id: \.self) { Text("\(Int($0)) fps").tag($0) }
                    }
                    .labelsHidden()
                }
                LabeledRow("Loop") {
                    Picker("", selection: Binding(get: { scene.playback.loopMode }, set: { v in session.updateScene(label: "Change Loop Mode") { $0.playback.loopMode = v } })) {
                        ForEach(LoopMode.allCases, id: \.self) { Text($0.displayName).tag($0) }
                    }
                    .labelsHidden()
                }
                LabeledRow("Autoplay") {
                    Toggle("", isOn: Binding(get: { scene.playback.autoplay }, set: { v in session.updateScene(label: "Toggle Autoplay") { $0.playback.autoplay = v } }))
                        .labelsHidden().toggleStyle(.switch).controlSize(.mini)
                }
                LabeledRow("Speed") {
                    ScrubNumberField(label: "", labelColor: .clear, value: scene.playback.speed, step: 0.01, range: 0.05...10, fractionDigits: 2, scrubKey: "scene-speed") { v, k in
                        session.updateScene(label: "Change Speed", coalescingKey: k) { $0.playback.speed = v }
                    }
                }
                LabeledRow("Camera") {
                    Picker("", selection: Binding<StableID?>(get: { scene.activeCameraID }, set: { v in session.updateScene(label: "Set Active Camera") { $0.activeCameraID = v } })) {
                        Text(scene.effectiveCamera.map { "Automatic (\($0.name))" } ?? "Automatic (none)").tag(StableID?.none)
                        ForEach(scene.nodes.filter { if case .camera = $0.content { return true } else { return false } }) { Text($0.name).tag(Optional($0.id)) }
                    }
                    .labelsHidden()
                }
            }

            InspectorSection("Environment") {
                LabeledRow("Background") {
                    ColorPicker("", selection: Binding(get: { scene.environment.backgroundColor.color }, set: { c in
                        session.updateScene(label: "Change Background", coalescingKey: "scene-bg") { $0.environment.backgroundColor = ColorRGBA(c) }
                    }), supportsOpacity: false).labelsHidden()
                }
                LabeledRow("Ambient") {
                    Slider(value: Binding(get: { scene.environment.ambientIntensity }, set: { v in
                        session.updateScene(label: "Change Ambient Light", coalescingKey: "scene-ambient") { $0.environment.ambientIntensity = v }
                    }), in: 0...1)
                }
            }

            ParametersSection(editor: editor)
            EventsSection(editor: editor)
        }
    }
}

struct ParametersSection: View {
    @ObservedObject var editor: EditorModel

    var body: some View {
        InspectorSection("Exposed Parameters") {
            Text("Values host apps may change at runtime. Declarative only — nothing in a package executes code.")
                .font(.system(size: 10)).foregroundColor(HCG.textFaint).fixedSize(horizontal: false, vertical: true)
            ForEach(editor.scene.parameters) { p in
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(p.key).font(HCG.monoSmall).foregroundColor(HCG.cyan)
                        Text(describe(p)).font(.system(size: 10)).foregroundColor(HCG.textDim)
                    }
                    Spacer()
                    Button { editor.session.removeParameter(key: p.key) } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.plain).foregroundColor(HCG.textFaint)
                }
            }
            Menu("Add Parameter") {
                Button("Playback speed") {
                    editor.session.addParameter(ExposedParameter(key: uniqueKey("speed"), displayName: "Speed", binding: .playbackSpeed, defaultValue: .number(1), minimum: 0.1, maximum: 4))
                }
                Menu("Visibility of") {
                    ForEach(editor.scene.nodes) { n in
                        Button(n.name) {
                            editor.session.addParameter(ExposedParameter(key: uniqueKey("show" + keyPart(n.name)), displayName: "Show \(n.name)", binding: .nodeVisible(n.id), defaultValue: .bool(n.visible)))
                        }
                    }
                }
                Menu("Colour of material") {
                    ForEach(editor.document.materials) { m in
                        Button(m.name) {
                            editor.session.addParameter(ExposedParameter(key: uniqueKey(keyPart(m.name, lowerFirst: true) + "Color"), displayName: "\(m.name) colour", binding: .materialBaseColor(m.id), defaultValue: .color(m.baseColor)))
                        }
                    }
                }
                Menu("Intensity of light") {
                    ForEach(editor.scene.nodes.filter { if case .light = $0.content { return true } else { return false } }) { n in
                        Button(n.name) {
                            let current: Double = { if case .light(let l) = n.content { return l.intensity } else { return 1 } }()
                            editor.session.addParameter(ExposedParameter(key: uniqueKey(keyPart(n.name, lowerFirst: true) + "Intensity"), displayName: "\(n.name) intensity", binding: .lightIntensity(n.id), defaultValue: .number(current), minimum: 0, maximum: 10))
                        }
                    }
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
    }

    private func describe(_ p: ExposedParameter) -> String {
        switch p.binding {
        case .playbackSpeed: return "Playback speed multiplier"
        case .nodeVisible(let id): return "Shows/hides \(editor.scene.node(id)?.name ?? "?")"
        case .materialBaseColor(let id): return "Colour of \(editor.document.material(id)?.name ?? "?")"
        case .lightIntensity(let id): return "Intensity of \(editor.scene.node(id)?.name ?? "?")"
        }
    }

    private func keyPart(_ s: String, lowerFirst: Bool = false) -> String {
        let words = s.split { !$0.isLetter && !$0.isNumber }.map { $0.prefix(1).uppercased() + $0.dropFirst() }
        var joined = words.joined()
        if lowerFirst, let f = joined.first { joined = f.lowercased() + joined.dropFirst() }
        return joined.isEmpty ? "param" : String(joined.prefix(48))
    }

    private func uniqueKey(_ base: String) -> String {
        let keys = Set(editor.scene.parameters.map(\.key))
        if !keys.contains(base) { return base }
        var i = 2
        while keys.contains("\(base)\(i)") { i += 1 }
        return "\(base)\(i)"
    }
}

struct EventsSection: View {
    @ObservedObject var editor: EditorModel
    @State private var eventName = ""
    @State private var clipID: StableID?
    @State private var loopMode: LoopMode = .once
    @State private var error: String?

    var body: some View {
        InspectorSection("Event Mappings") {
            Text("Host apps trigger named events (for example “tap”); each event runs the mapped actions.")
                .font(.system(size: 10)).foregroundColor(HCG.textFaint).fixedSize(horizontal: false, vertical: true)
            ForEach(editor.scene.eventMappings) { m in
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(m.event).font(HCG.monoSmall).foregroundColor(HCG.violet)
                        Text(m.actions.map(describe).joined(separator: ", ")).font(.system(size: 10)).foregroundColor(HCG.textDim)
                    }
                    Spacer()
                    Button { editor.session.removeEventMapping(m.id) } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.plain).foregroundColor(HCG.textFaint)
                }
            }
            Divider()
            HStack(spacing: 6) {
                TextField("event name", text: $eventName).textFieldStyle(.roundedBorder).frame(width: 90)
                Picker("", selection: $clipID) {
                    Text("Play…").tag(StableID?.none)
                    ForEach(editor.scene.clips) { Text($0.name).tag(Optional($0.id)) }
                }
                .labelsHidden()
                Picker("", selection: $loopMode) {
                    ForEach(LoopMode.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                .labelsHidden()
                .frame(width: 84)
            }
            HStack {
                if let error { Text(error).font(.system(size: 10)).foregroundColor(HCG.err) }
                Spacer()
                Button("Add Event") { add() }.buttonStyle(HCGButtonStyle()).disabled(eventName.isEmpty || clipID == nil)
            }
        }
    }

    private func add() {
        let name = eventName.trimmingCharacters(in: .whitespaces)
        guard NameRules.isValidKey(name) else {
            error = "Use letters, digits, “.”, “_” or “-”."
            return
        }
        guard let clipID else { return }
        if editor.session.setEventMapping(EventMapping(event: name, actions: [.play(clipID: clipID, loopMode: loopMode, restart: true)])) {
            eventName = ""
            error = nil
        }
    }

    private func describe(_ a: EventAction) -> String {
        switch a {
        case .play(let c, let loop, _): return "play \(editor.scene.clip(c)?.name ?? "?")\(loop.map { " (\($0.displayName.lowercased()))" } ?? "")"
        case .pause: return "pause"
        case .stop: return "stop"
        case .seek(let t): return String(format: "seek %.2fs", t)
        case .setParameter(let k, _): return "set \(k)"
        }
    }
}
