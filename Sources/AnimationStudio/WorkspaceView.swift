import AppKit
import HCGAnimationCore
import HCGAnimationRenderer
import SwiftUI

/// The editor workspace: hierarchy and assets (left), viewport (centre), inspector (right),
/// timeline (bottom), status bar.
struct WorkspaceView: View {
    @EnvironmentObject var app: AppModel
    @ObservedObject var editor: EditorModel
    @State private var leftTab: LeftTab = .scene

    enum LeftTab: String, CaseIterable, Identifiable {
        case scene = "Scene"
        case assets = "Assets"
        var id: String { rawValue }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let banner = app.banner {
                BannerView(message: banner) { app.banner = nil }
            }
            HSplitView {
                VStack(spacing: 0) {
                    Picker("", selection: $leftTab) {
                        ForEach(LeftTab.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .padding(8)
                    .background(HCG.obsidianRaised)
                    switch leftTab {
                    case .scene: HierarchyView(editor: editor)
                    case .assets: AssetLibraryView(editor: editor)
                    }
                }
                .frame(minWidth: 220, idealWidth: 250, maxWidth: 360)
                .background(HCG.panel)

                VSplitView {
                    ViewportPanel(editor: editor)
                        .frame(minHeight: 260)
                    TimelineView(editor: editor, playhead: editor.playhead)
                        .frame(minHeight: 170, idealHeight: 230)
                }
                .frame(minWidth: 480)

                InspectorView(editor: editor, playhead: editor.playhead)
                    .frame(minWidth: 270, idealWidth: 300, maxWidth: 420)
                    .background(HCG.panel)
            }
            StatusBar(editor: editor)
        }
        .toolbar { toolbarContent }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button { app.closeProject() } label: { Label("Projects", systemImage: "square.grid.2x2") }
                .help("Close the project and return to the project browser")
        }
        ToolbarItemGroup(placement: .principal) {
            Button { editor.add(.cube) } label: { Label("Cube", systemImage: "cube.fill") }.help("Add cube (⌥⌘1)")
            Button { editor.add(.sphere) } label: { Label("Sphere", systemImage: "circle.fill") }.help("Add sphere (⌥⌘2)")
            Button { editor.add(.plane) } label: { Label("Plane", systemImage: "square.fill") }.help("Add plane (⌥⌘3)")
            Button { editor.add(.camera) } label: { Label("Camera", systemImage: "video.fill") }.help("Add camera (⌥⌘4)")
            Menu {
                Button("Directional Light") { editor.add(.directionalLight) }
                Button("Point Light") { editor.add(.pointLight) }
            } label: { Label("Light", systemImage: "lightbulb.fill") }
                .help("Add light")
            Button { editor.add(.group) } label: { Label("Group", systemImage: "folder.fill") }.help("Add group (⌥⌘7)")
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button { editor.undo() } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                .disabled(!editor.session.canUndo)
                .help(editor.session.undoLabel.map { "Undo \($0) (⌘Z)" } ?? "Nothing to undo")
            Button { editor.redo() } label: { Label("Redo", systemImage: "arrow.uturn.forward") }
                .disabled(!editor.session.canRedo)
                .help(editor.session.redoLabel.map { "Redo \($0) (⇧⌘Z)" } ?? "Nothing to redo")
            Button { editor.save() } label: { Label("Save", systemImage: editor.isDirty ? "square.and.arrow.down.fill" : "square.and.arrow.down") }
                .help("Save (⌘S)")
            Button { app.showExportSheet = true } label: { Label("Export", systemImage: "shippingbox.fill") }
                .help("Export a versioned animation package (⌘E)")
            Button { app.showServerPanel = true } label: { Label("HCG Server", systemImage: "server.rack") }
                .help("HCG Server connection (not configured by default)")
        }
    }
}

struct BannerView: View {
    let message: StatusMessage
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: message.icon).foregroundColor(message.color)
            Text(message.text).foregroundColor(HCG.text).font(.callout).lineLimit(3)
            Spacer()
            Button("Dismiss", action: dismiss).buttonStyle(HCGButtonStyle())
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(message.color.opacity(0.12))
        .overlay(Rectangle().fill(message.color.opacity(0.4)).frame(height: 1), alignment: .bottom)
    }
}

struct StatusBar: View {
    @ObservedObject var editor: EditorModel

    var body: some View {
        HStack(spacing: 14) {
            saveState
            Divider().frame(height: 14)
            if let s = editor.status {
                Label(s.text, systemImage: s.icon).foregroundColor(s.color).lineLimit(1)
            }
            Spacer()
            Text("\(editor.scene.nodes.count) objects · \(editor.scene.clips.count) clips · \(Int(editor.scene.playback.frameRate)) fps")
                .foregroundColor(HCG.textFaint)
            if editor.session.autoKey {
                Label("Auto Key", systemImage: "record.circle").foregroundColor(HCG.err)
            }
        }
        .font(.system(size: 11))
        .padding(.horizontal, 12)
        .frame(height: 24)
        .background(HCG.obsidianRaised)
        .overlay(Rectangle().fill(HCG.edge).frame(height: 1), alignment: .top)
    }

    @ViewBuilder private var saveState: some View {
        if editor.saveError != nil {
            Label("Save failed — changes not saved", systemImage: "exclamationmark.octagon.fill").foregroundColor(HCG.err)
        } else if editor.bundleURL == nil {
            Label("Not saved yet", systemImage: "circle.dashed").foregroundColor(HCG.warn)
        } else if editor.isDirty {
            Label("Unsaved changes", systemImage: "circle.fill").foregroundColor(HCG.warn)
        } else {
            Label(editor.lastSaved.map { "Saved \($0.formatted(date: .omitted, time: .shortened))" } ?? "Saved", systemImage: "checkmark.circle.fill")
                .foregroundColor(HCG.ok)
        }
    }
}

/// The 3D viewport with its overlay controls.
struct ViewportPanel: View {
    @ObservedObject var editor: EditorModel

    var body: some View {
        ZStack(alignment: .topLeading) {
            GeometryReader { geo in
                SceneViewport(
                    frame: { size in editor.renderFrame(size: size) },
                    onTick: { dt in editor.tick(dt) },
                    onClick: { point, size in editor.click(at: point, size: size) },
                    onDrag: { d in editor.drag(d, viewHeight: Double(geo.size.height)) },
                    onScroll: { dx, dy, precise in editor.scroll(dx: dx, dy: dy, precise: precise) },
                    onMagnify: { m in editor.magnify(m) }
                )
            }
            HStack(spacing: 8) {
                Picker("", selection: $editor.viewpoint) {
                    ForEach(ViewpointMode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 220)
                if editor.viewpoint == .sceneCamera && editor.scene.effectiveCamera == nil {
                    Text("No camera in the scene — showing the default player view.")
                        .font(.caption).foregroundColor(HCG.warn)
                }
                Spacer()
                Button { editor.frameSelection() } label: { Image(systemName: "scope") }
                    .buttonStyle(IconButtonStyle())
                    .help("Frame selection (⇧⌘F)")
            }
            .padding(8)
            VStack {
                Spacer()
                HStack {
                    Text(editor.viewpoint == .editor
                         ? "Click to select · drag to orbit · ⇧-drag or right-drag to pan · scroll to zoom"
                         : "Viewing through the scene camera (what players show)")
                        .font(.system(size: 10))
                        .foregroundColor(HCG.textFaint)
                        .padding(6)
                    Spacer()
                }
            }
        }
        .background(Color.black)
    }
}
