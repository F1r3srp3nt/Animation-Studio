import AppKit
import HCGAnimationCore
import SwiftUI

struct RootView: View {
    @EnvironmentObject var app: AppModel

    var body: some View {
        Group {
            if let editor = app.editor {
                WorkspaceView(editor: editor)
                    .navigationTitle(editor.displayName + (editor.isDirty ? " — Edited" : ""))
                    .navigationSubtitle(editor.bundleURL?.deletingLastPathComponent().path ?? "Not saved yet")
            } else {
                StartView()
                    .navigationTitle(AnimationStudioVersion.displayName)
            }
        }
        .background(HCG.obsidian)
        .sheet(isPresented: $app.showNewProjectSheet) { NewProjectSheet().environmentObject(app) }
        .sheet(isPresented: $app.showServerPanel) { ServerPanelView(model: app.server) }
        .sheet(isPresented: $app.showExportSheet) {
            if let editor = app.editor { ExportSheet(editor: editor).environmentObject(app) }
        }
    }
}

/// Project browser shown when no project is open.
struct StartView: View {
    @EnvironmentObject var app: AppModel
    @State private var recents: [URL] = RecentProjects.urls

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12)
                            .fill(LinearGradient(colors: [HCG.cyan, HCG.violet], startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 52, height: 52)
                        Image(systemName: "cube.transparent").font(.system(size: 24, weight: .semibold)).foregroundColor(.black)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(AnimationStudioVersion.displayName).font(.system(size: 26, weight: .semibold)).foregroundColor(HCG.text)
                        Text("Hakmi Capital Group · version \(AnimationStudioVersion.string)").font(.callout).foregroundColor(HCG.textDim)
                    }
                }
                Text("Create 3D scenes and transform animations, then export versioned packages that HCG apps play with the shared playback engine.")
                    .foregroundColor(HCG.textDim)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: 10) {
                    StartAction(icon: "plus.square.fill", title: "New Project", detail: "An empty scene with a 4-second clip.") { app.showNewProjectSheet = true }
                    StartAction(icon: "folder.fill", title: "Open Project…", detail: "Open an .animstudio project folder.") { app.showOpenPanel() }
                    StartAction(icon: "sparkles", title: "Open Sample: HCG Orbit", detail: "Procedural cube, orbiting sphere, camera, lights, two clips and events.") { app.openSample() }
                }
                Spacer()
                HStack(spacing: 8) {
                    Image(systemName: "wifi.slash").foregroundColor(HCG.textFaint)
                    Text("Works offline. No HCG sign-in is needed to create, edit, export or play.")
                        .font(.caption).foregroundColor(HCG.textFaint)
                    Spacer()
                    Button("HCG Server…") { app.showServerPanel = true }.buttonStyle(HCGButtonStyle())
                }
            }
            .padding(32)
            .frame(width: 440)
            .frame(maxHeight: .infinity)
            .background(HCG.panel)
            .overlay(Rectangle().fill(HCG.edge).frame(width: 1), alignment: .trailing)

            VStack(alignment: .leading, spacing: 0) {
                PanelHeader("Recent Projects")
                if recents.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "clock").font(.system(size: 28)).foregroundColor(HCG.textFaint)
                        Text("No recent projects").foregroundColor(HCG.textDim)
                        Text("Projects you save or open appear here.").font(.caption).foregroundColor(HCG.textFaint)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 6) {
                            ForEach(recents, id: \.self) { url in
                                RecentRow(url: url, open: { app.openProject(at: url) }, remove: {
                                    RecentProjects.remove(url)
                                    recents = RecentProjects.urls
                                })
                            }
                        }
                        .padding(12)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear { recents = RecentProjects.urls }
    }
}

private struct StartAction: View {
    let icon: String
    let title: String
    let detail: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 18)).foregroundColor(HCG.cyan).frame(width: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 14, weight: .semibold)).foregroundColor(HCG.text)
                    Text(detail).font(.caption).foregroundColor(HCG.textDim)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundColor(HCG.textFaint)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10).fill(hovering ? HCG.obsidianHigh : HCG.obsidianRaised))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(hovering ? HCG.cyan.opacity(0.5) : HCG.edge))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

private struct RecentRow: View {
    let url: URL
    let open: () -> Void
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "cube.fill").foregroundColor(HCG.violet)
            VStack(alignment: .leading, spacing: 2) {
                Text(url.deletingPathExtension().lastPathComponent).foregroundColor(HCG.text)
                Text(url.deletingLastPathComponent().path).font(.caption).foregroundColor(HCG.textFaint).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Button("Open", action: open).buttonStyle(HCGButtonStyle())
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(HCG.obsidianRaised))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(HCG.edge))
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: open)
        .contextMenu {
            Button("Open", action: open)
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Button("Remove from Recents", action: remove)
        }
    }
}

struct NewProjectSheet: View {
    @EnvironmentObject var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var name = "Untitled Animation"

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("New Project").font(.title2.weight(.semibold))
            Text("The project starts in memory. Choose where to store it the first time you save.")
                .font(.callout).foregroundColor(HCG.textDim)
            TextField("Project name", text: $name)
                .textFieldStyle(.roundedBorder)
                .onSubmit(create)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Create", action: create).keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 420)
    }

    private func create() {
        dismiss()
        app.newProject(named: name)
    }
}
