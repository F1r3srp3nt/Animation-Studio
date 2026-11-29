import AppKit
import HCGAnimationCore
import SwiftUI

extension SceneNode {
    var iconName: String {
        switch content {
        case .group: return "folder.fill"
        case .mesh(.cube): return "cube.fill"
        case .mesh(.sphere): return "circle.fill"
        case .mesh(.plane): return "square.fill"
        case .camera: return "video.fill"
        case .light(let l): return l.type == .directional ? "sun.max.fill" : "lightbulb.fill"
        }
    }

    var iconColor: Color {
        switch content {
        case .camera: return HCG.violet
        case .light: return HCG.warn
        case .group: return HCG.textDim
        case .mesh: return HCG.cyan
        }
    }
}

struct HierarchyView: View {
    @ObservedObject var editor: EditorModel
    @State private var renaming: StableID?
    @State private var renameText = ""

    struct Row: Identifiable {
        let node: SceneNode
        let depth: Int
        var id: StableID { node.id }
    }

    private var rows: [Row] {
        let scene = editor.scene
        return SceneEvaluator.hierarchyOrder(scene).map { node in
            var depth = 0
            var parent = node.parentID
            var guardCount = 0
            while let p = parent, guardCount < 32 {
                depth += 1
                guardCount += 1
                parent = scene.node(p)?.parentID
            }
            return Row(node: node, depth: depth)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            PanelHeader("Scene Hierarchy") {
                Menu {
                    ForEach(NewNodeKind.allCases, id: \.self) { kind in
                        Button(kind.displayName) { editor.add(kind) }
                    }
                } label: { Image(systemName: "plus") }
                    .menuStyle(.borderlessButton)
                    .frame(width: 28)
                    .help("Add object")
            }
            if editor.scene.nodes.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "cube.transparent").font(.system(size: 30)).foregroundColor(HCG.textFaint)
                    Text("The scene is empty").foregroundColor(HCG.textDim)
                    Text("Add a cube, sphere, camera or light from the toolbar or the Object menu.")
                        .font(.caption).foregroundColor(HCG.textFaint).multilineTextAlignment(.center)
                    HStack {
                        Button("Cube") { editor.add(.cube) }
                        Button("Sphere") { editor.add(.sphere) }
                    }
                    .buttonStyle(HCGButtonStyle())
                    HStack {
                        Button("Camera") { editor.add(.camera) }
                        Button("Light") { editor.add(.directionalLight) }
                    }
                    .buttonStyle(HCGButtonStyle())
                }
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 1) {
                        ForEach(rows) { row in
                            nodeRow(row.node, depth: row.depth)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .onDeleteCommand { editor.deleteSelection() }
            }
        }
    }

    @ViewBuilder
    private func nodeRow(_ node: SceneNode, depth: Int) -> some View {
        let selected = editor.selection == node.id
        let animated = editor.activeClip?.tracks.contains { $0.nodeID == node.id } ?? false
        HStack(spacing: 6) {
            Image(systemName: node.iconName)
                .foregroundColor(node.iconColor)
                .frame(width: 16)
            if renaming == node.id {
                TextField("Name", text: $renameText, onCommit: {
                    editor.session.renameNode(node.id, to: renameText)
                    renaming = nil
                })
                .textFieldStyle(.plain)
                .foregroundColor(HCG.text)
            } else {
                Text(node.name)
                    .foregroundColor(node.visible ? HCG.text : HCG.textFaint)
                    .lineLimit(1)
            }
            if animated {
                Image(systemName: "diamond.fill").font(.system(size: 7)).foregroundColor(HCG.violet).help("Animated in the current clip")
            }
            if editor.scene.activeCameraID == node.id {
                Text("ACTIVE").font(.system(size: 8, weight: .bold)).foregroundColor(HCG.violet)
            }
            Spacer(minLength: 4)
            Button {
                editor.session.updateNode(node.id, label: node.visible ? "Hide \(node.name)" : "Show \(node.name)") { $0.visible.toggle() }
            } label: {
                Image(systemName: node.visible ? "eye" : "eye.slash")
                    .foregroundColor(node.visible ? HCG.textFaint : HCG.warn)
            }
            .buttonStyle(.plain)
            .help(node.visible ? "Hide" : "Show")
        }
        .font(.system(size: 12))
        .padding(.leading, 10 + CGFloat(depth) * 14)
        .padding(.trailing, 10)
        .frame(height: 24)
        .background(selected ? HCG.cyanDim : Color.clear)
        .overlay(Rectangle().fill(selected ? HCG.cyan : Color.clear).frame(width: 2), alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            renameText = node.name
            renaming = node.id
        }
        .onTapGesture {
            editor.selectedKeyframe = nil
            editor.select(node.id)
        }
        .contextMenu {
            Button("Rename") {
                renameText = node.name
                renaming = node.id
            }
            Button("Duplicate") {
                editor.select(node.id)
                editor.duplicateSelection()
            }
            Button("Add Keyframe at Playhead") {
                editor.select(node.id)
                editor.keySelection()
            }
            Divider()
            if node.parentID != nil {
                Button("Move to Top Level") { editor.session.reparent(node.id, to: nil) }
            }
            Menu("Move Into") {
                ForEach(editor.scene.nodes.filter { candidate in
                    candidate.id != node.id && candidate.id != node.parentID && !editor.scene.descendants(of: node.id).contains(candidate.id)
                }) { parent in
                    Button(parent.name) { editor.session.reparent(node.id, to: parent.id) }
                }
            }
            if case .camera = node.content {
                Button("Use as Active Camera") {
                    editor.session.updateScene(label: "Set Active Camera") { $0.activeCameraID = node.id }
                }
            }
            Divider()
            Button("Delete", role: .destructive) {
                editor.select(node.id)
                editor.selectedKeyframe = nil
                editor.deleteSelection()
            }
        }
    }
}
