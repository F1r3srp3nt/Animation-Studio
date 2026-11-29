import AppKit
import HCGAnimationCore
import SwiftUI

/// Reusable building blocks: primitive models, materials and imported files.
struct AssetLibraryView: View {
    @ObservedObject var editor: EditorModel
    @State private var editingMaterial: StableID?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                section("Models") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: 8)], spacing: 8) {
                        tile("Cube", "cube.fill") { editor.add(.cube) }
                        tile("Sphere", "circle.fill") { editor.add(.sphere) }
                        tile("Plane", "square.fill") { editor.add(.plane) }
                        tile("Camera", "video.fill") { editor.add(.camera) }
                        tile("Sun", "sun.max.fill") { editor.add(.directionalLight) }
                        tile("Point", "lightbulb.fill") { editor.add(.pointLight) }
                    }
                    Text("Procedural primitives. Importing external 3D models is not supported yet.")
                        .font(.system(size: 10)).foregroundColor(HCG.textFaint)
                }

                section("Materials", trailing: AnyView(
                    Button { editingMaterial = editor.session.addMaterial(named: "Material \(editor.document.materials.count + 1)") } label: { Image(systemName: "plus") }
                        .buttonStyle(IconButtonStyle()).help("New material")
                )) {
                    ForEach(editor.document.materials) { m in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                RoundedRectangle(cornerRadius: 4).fill(m.baseColor.color).frame(width: 18, height: 18)
                                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(HCG.edgeStrong))
                                Text(m.name).foregroundColor(HCG.text).font(.system(size: 12))
                                Spacer()
                                let users = editor.scene.nodes.filter { $0.materialID == m.id }.count
                                Text("\(users) use\(users == 1 ? "" : "s")").font(.system(size: 10)).foregroundColor(HCG.textFaint)
                                Button { editingMaterial = editingMaterial == m.id ? nil : m.id } label: { Image(systemName: "slider.horizontal.3") }
                                    .buttonStyle(IconButtonStyle(active: editingMaterial == m.id)).help("Edit material")
                                if let node = editor.selectedNode, node.content.isMesh {
                                    Button { editor.session.updateNode(node.id, label: "Apply Material") { $0.materialID = m.id } } label: { Image(systemName: "paintbrush.fill") }
                                        .buttonStyle(IconButtonStyle()).help("Apply to \(node.name)")
                                }
                            }
                            if editingMaterial == m.id {
                                TextField("Name", text: Binding(get: { m.name }, set: { n in
                                    editor.session.updateMaterial(m.id, label: "Rename Material", coalescingKey: "\(m.id)-name") { $0.name = String(n.prefix(80)) }
                                }))
                                .textFieldStyle(.roundedBorder)
                                MaterialEditor(editor: editor, material: m)
                            }
                        }
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: 6).fill(HCG.obsidianRaised))
                    }
                }

                section("Files", trailing: AnyView(
                    Button { editor.importAssets() } label: { Image(systemName: "square.and.arrow.down") }
                        .buttonStyle(IconButtonStyle()).help("Import images, video, audio or data files (⇧⌘I)")
                )) {
                    if editor.document.assets.isEmpty {
                        Text("Import images, video, audio, USDZ/OBJ or JSON files to keep them with the project and optionally bundle them into packages for host apps. Files are copied into the project folder and hashed; nothing is executed.")
                            .font(.system(size: 10)).foregroundColor(HCG.textFaint).fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(editor.document.assets) { asset in
                        AssetRow(editor: editor, asset: asset)
                    }
                }
            }
            .padding(10)
        }
    }

    private func section<C: View>(_ title: String, trailing: AnyView? = nil, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title.uppercased()).font(HCG.sectionTitle).tracking(0.8).foregroundColor(HCG.textDim)
                Spacer()
                if let trailing { trailing }
            }
            content()
        }
    }

    private func tile(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 18)).foregroundColor(HCG.cyan)
                Text(title).font(.system(size: 10)).foregroundColor(HCG.textDim)
            }
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(RoundedRectangle(cornerRadius: 8).fill(HCG.obsidianRaised))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(HCG.edge))
        }
        .buttonStyle(.plain)
        .help("Add \(title.lowercased()) to the scene")
    }
}

private struct AssetRow: View {
    @ObservedObject var editor: EditorModel
    let asset: AssetRecord

    private var icon: String {
        switch asset.kind {
        case .image: return "photo"
        case .video: return "film"
        case .audio: return "waveform"
        case .model: return "cube.transparent"
        case .data: return "doc.text"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: icon).foregroundColor(HCG.violet).frame(width: 16)
                VStack(alignment: .leading, spacing: 1) {
                    Text(asset.name).font(.system(size: 12)).foregroundColor(HCG.text).lineLimit(1)
                    Text("\(asset.kind.displayName) · \(ByteCountFormatter.string(fromByteCount: asset.byteSize, countStyle: .file)) · \(asset.sha256.prefix(10))…")
                        .font(.system(size: 10)).foregroundColor(HCG.textFaint)
                }
                Spacer()
                Menu {
                    if let url = editor.assetURL(asset) {
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    }
                    Button("Remove from Project") { editor.session.removeAsset(asset.id) }
                } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton)
                    .frame(width: 26)
            }
            Toggle(isOn: Binding(get: { asset.includeInPackage }, set: { editor.session.setAssetIncluded(asset.id, $0) })) {
                Text("Include in exported package").font(.system(size: 11)).foregroundColor(HCG.textDim)
            }
            .toggleStyle(.checkbox)
            if asset.kind == .model {
                Text("Stored and bundled only — this build does not render imported models.").font(.system(size: 10)).foregroundColor(HCG.warn)
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 6).fill(HCG.obsidianRaised))
    }
}
