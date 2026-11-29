import AppKit
import HCGAnimationCore
import HCGAnimationPackage
import HCGAnimationPlayback
import HCGAnimationRenderer
import SwiftUI
import UniformTypeIdentifiers

// AnimationPlayerSample — the reference integration for Animation Center (macOS) and other HCG apps.
//
// Everything this app does goes through the public playback API:
//   AnimationPlayer(contentsOf:)  → validated load
//   play / pause / stop / seek / setLoopMode
//   setParameter(_:_:)            → exposed parameters
//   trigger(_:)                   → named event mappings
//   onEvent                       → started / completed / looped / error …
//   AnimationPlayerView           → Metal rendering + display-linked updates

final class PlayerAppDelegate: NSObject, NSApplicationDelegate {
    weak var model: PlayerModel?

    func application(_ application: NSApplication, open urls: [URL]) {
        if let url = urls.first(where: { $0.pathExtension == PackageExporter.fileExtension }) { model?.load(url) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        NSApp.appearance = NSAppearance(named: .darkAqua)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct AnimationPlayerSampleApp: App {
    @NSApplicationDelegateAdaptor(PlayerAppDelegate.self) private var delegate
    @StateObject private var model = PlayerModel()

    var body: some Scene {
        Window("Animation Player (Sample)", id: "player") {
            PlayerRootView(model: model)
                .frame(minWidth: 900, minHeight: 560)
                .preferredColorScheme(.dark)
                .onAppear {
                    delegate.model = model
                    model.loadFromCommandLine()
                }
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open Package…") { model.showOpenPanel() }.keyboardShortcut("o")
            }
        }
    }
}

final class PlayerModel: ObservableObject {
    @Published private(set) var player: AnimationPlayer?
    @Published private(set) var time: Double = 0
    @Published private(set) var state: PlaybackState = .stopped
    @Published private(set) var log: [LogLine] = []
    @Published var loadError: String?
    @Published private(set) var parameterValues: [String: ParameterValue] = [:]
    private var sincePublish = 0.0

    struct LogLine: Identifiable {
        let id = UUID()
        let date = Date()
        let text: String
        let isError: Bool
    }

    func loadFromCommandLine() {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--package"), i + 1 < args.count { load(URL(fileURLWithPath: args[i + 1])) }
    }

    func showOpenPanel() {
        let panel = NSOpenPanel()
        panel.title = "Open Animation Package"
        panel.message = "Choose an .hcganim package exported from Animation Studio ⭐."
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.treatsFilePackagesAsDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        load(url)
    }

    func load(_ url: URL) {
        do {
            let p = try AnimationPlayer(contentsOf: url)
            p.onEvent = { [weak self] e in self?.handle(e) }
            player = p
            loadError = nil
            parameterValues = p.parameterValues
            append("Loaded \(p.manifest.name) \(p.manifest.packageVersion.description) (\(url.lastPathComponent)) — all checks passed.")
            refresh()
        } catch {
            player = nil
            loadError = [error.localizedDescription, (error as? LocalizedError)?.recoverySuggestion].compactMap { $0 }.joined(separator: "\n")
            append("Refused \(url.lastPathComponent): \(error.localizedDescription)", isError: true)
        }
    }

    func tick(_ dt: Double) {
        player?.update(deltaTime: dt)
        sincePublish += dt
        if sincePublish >= 1.0 / 30.0 {
            sincePublish = 0
            refresh()
        }
    }

    func refresh() {
        guard let p = player else { return }
        if time != p.time { time = p.time }
        if state != p.state { state = p.state }
    }

    func run(_ action: (AnimationPlayer) throws -> Void) {
        guard let p = player else { return }
        do { try action(p) } catch { /* reported through onEvent(.error) */ }
        parameterValues = p.parameterValues
        refresh()
    }

    private func handle(_ event: AnimationPlayerEvent) {
        let clipName: (StableID) -> String = { [weak self] id in self?.player?.scene.clip(id)?.name ?? id.rawValue }
        switch event {
        case .started(let c): append("▶︎ started “\(clipName(c))”")
        case .paused(let c): append("⏸ paused “\(clipName(c))”")
        case .stopped(let c): append("⏹ stopped “\(clipName(c))”")
        case .looped(let c): append("↻ looped “\(clipName(c))”")
        case .completed(let c): append("✓ completed “\(clipName(c))”")
        case .seeked(let t): append(String(format: "seek to %.2fs", t))
        case .parameterChanged(let k, _): append("parameter \(k) changed")
        case .eventTriggered(let n): append("event “\(n)” triggered")
        case .error(let e): append("error: \(e.localizedDescription)", isError: true)
        }
    }

    private func append(_ text: String, isError: Bool = false) {
        log.append(LogLine(text: text, isError: isError))
        if log.count > 200 { log.removeFirst(log.count - 200) }
    }
}

private let cyan = Color(red: 0.36, green: 0.84, blue: 0.91)
private let violet = Color(red: 0.58, green: 0.45, blue: 0.95)
private let panel = Color(red: 0.047, green: 0.055, blue: 0.071)
private let raised = Color(red: 0.063, green: 0.075, blue: 0.094)

struct PlayerRootView: View {
    @ObservedObject var model: PlayerModel

    var body: some View {
        HStack(spacing: 0) {
            ZStack {
                Color.black
                if let player = model.player {
                    SceneViewport(
                        frame: { size in player.renderFrame(aspect: Double(size.width / max(size.height, 1))) },
                        onTick: { dt in model.tick(dt) },
                        onClick: { _, _ in model.run { p in if p.eventNames.contains("tap") { try p.trigger("tap") } } }
                    )
                    .id(ObjectIdentifier(player))
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "play.rectangle").font(.system(size: 40)).foregroundColor(.secondary)
                        Text(model.loadError == nil ? "Open an .hcganim package to play it." : "The package was not loaded.")
                            .foregroundColor(.secondary)
                        if let e = model.loadError {
                            Text(e).font(.callout).foregroundColor(Color(red: 0.95, green: 0.45, blue: 0.45)).multilineTextAlignment(.center).frame(maxWidth: 420)
                        }
                        Button("Open Package…") { model.showOpenPanel() }
                    }
                    .padding()
                }
            }
            .frame(minWidth: 480)

            SidePanel(model: model)
                .frame(width: 320)
                .background(panel)
        }
    }
}

private struct SidePanel: View {
    @ObservedObject var model: PlayerModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.player?.manifest.name ?? "No package").font(.headline)
                        if let m = model.player?.manifest {
                            Text("v\(m.packageVersion.description) · \(m.packageID.rawValue)").font(.caption).foregroundColor(.secondary)
                        }
                    }
                    Spacer()
                    Button("Open…") { model.showOpenPanel() }
                }
                if let player = model.player {
                    transport(player)
                    clips(player)
                    events(player)
                    parameters(player)
                }
                eventLog
            }
            .padding(14)
        }
    }

    private func box<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(.system(size: 10, weight: .semibold)).foregroundColor(.secondary)
            content()
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(raised))
    }

    private func transport(_ p: AnimationPlayer) -> some View {
        box("Playback") {
            HStack {
                Button {
                    model.run { p in
                        if p.state == .playing { p.pause() } else { try p.play() }
                    }
                } label: {
                    Label(model.state == .playing ? "Pause" : "Play", systemImage: model.state == .playing ? "pause.fill" : "play.fill")
                        .frame(minWidth: 80)
                }
                .controlSize(.large)
                .keyboardShortcut(.space, modifiers: [])
                Button { model.run { $0.stop() } } label: { Image(systemName: "stop.fill") }
                Picker("", selection: Binding(get: { p.loopMode }, set: { mode in model.run { $0.setLoopMode(mode) } })) {
                    ForEach(LoopMode.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                .labelsHidden()
            }
            Slider(value: Binding(get: { model.time }, set: { t in model.run { $0.seek(to: t) } }), in: 0...max(p.duration, 0.01))
            Text(String(format: "%@ · %.2f / %.2f s · %@", p.currentClip?.name ?? "-", model.time, p.duration, model.state.rawValue))
                .font(.system(.caption, design: .monospaced)).foregroundColor(.secondary)
        }
    }

    private func clips(_ p: AnimationPlayer) -> some View {
        box("Clips") {
            ForEach(p.clips) { clip in
                HStack {
                    Text(clip.name)
                    Text(String(format: "%.1fs", clip.duration)).font(.caption).foregroundColor(.secondary)
                    Spacer()
                    Button("Play") { model.run { try $0.play(clipID: clip.id, restart: true) } }
                }
            }
        }
    }

    private func events(_ p: AnimationPlayer) -> some View {
        box("Events") {
            if p.eventNames.isEmpty {
                Text("This package defines no events.").font(.caption).foregroundColor(.secondary)
            }
            ForEach(p.eventNames, id: \.self) { name in
                Button { model.run { try $0.trigger(name) } } label: {
                    Label("Trigger “\(name)”", systemImage: "bolt.fill").frame(maxWidth: .infinity, alignment: .leading)
                }
                .tint(violet)
            }
            if p.eventNames.contains("tap") {
                Text("Clicking the animation also sends “tap”.").font(.caption2).foregroundColor(.secondary)
            }
        }
    }

    private func parameters(_ p: AnimationPlayer) -> some View {
        box("Parameters") {
            if p.parameters.isEmpty {
                Text("This package exposes no parameters.").font(.caption).foregroundColor(.secondary)
            }
            ForEach(p.parameters) { param in
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(param.displayName) (\(param.key))").font(.caption)
                    parameterControl(param)
                }
            }
            if !p.parameters.isEmpty {
                Button("Reset Parameters") { model.run { $0.resetParameters() } }
            }
        }
    }

    @ViewBuilder
    private func parameterControl(_ param: ExposedParameter) -> some View {
        switch model.parameterValues[param.key] ?? param.defaultValue {
        case .number(let v):
            HStack {
                Slider(value: Binding(get: { v }, set: { nv in model.run { try $0.setParameter(param.key, .number(nv)) } }),
                       in: (param.minimum ?? 0)...(param.maximum ?? max(10, v)))
                Text(String(format: "%.2f", v)).font(.system(.caption, design: .monospaced)).frame(width: 40)
            }
        case .bool(let b):
            Toggle("", isOn: Binding(get: { b }, set: { nb in model.run { try $0.setParameter(param.key, .bool(nb)) } }))
                .labelsHidden().toggleStyle(.switch)
        case .color(let c):
            ColorPicker("", selection: Binding(
                get: { Color(.sRGB, red: c.r, green: c.g, blue: c.b, opacity: c.a) },
                set: { nc in
                    let ns = NSColor(nc).usingColorSpace(.sRGB) ?? .white
                    let rgba = ColorRGBA(min(max(Double(ns.redComponent), 0), 1), min(max(Double(ns.greenComponent), 0), 1), min(max(Double(ns.blueComponent), 0), 1))
                    model.run { try $0.setParameter(param.key, .color(rgba)) }
                }
            ), supportsOpacity: false)
            .labelsHidden()
        }
    }

    private var eventLog: some View {
        box("Event log") {
            if model.log.isEmpty {
                Text("Events from the player appear here.").font(.caption).foregroundColor(.secondary)
            }
            ForEach(model.log.suffix(14).reversed()) { line in
                Text(line.text)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundColor(line.isError ? Color(red: 0.95, green: 0.45, blue: 0.45) : (line.text.hasPrefix("✓") ? cyan : .primary))
                    .lineLimit(2)
            }
        }
    }
}
