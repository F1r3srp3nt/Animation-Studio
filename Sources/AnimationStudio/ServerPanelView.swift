import HCGServerBridge
import SwiftUI

/// HCG Server connection panel. Explicitly unconfigured by default; never shows a connected or
/// synchronised state that was not observed.
struct ServerPanelView: View {
    @ObservedObject var model: ServerPanelModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "server.rack").font(.system(size: 22)).foregroundColor(HCG.violet)
                VStack(alignment: .leading, spacing: 2) {
                    Text("HCG Server").font(.title3.weight(.semibold))
                    Text("Optional. Animation Studio ⭐ works fully offline.").font(.caption).foregroundColor(HCG.textDim)
                }
                Spacer()
                stateBadge
            }

            InspectorSection("Local agent") {
                Text("Enter the address of the HCG Server agent on this Mac to check that it is running. Only its public health check is called; no token is sent or stored.")
                    .font(.caption).foregroundColor(HCG.textDim).fixedSize(horizontal: false, vertical: true)
                HStack {
                    TextField(HCGServerConfiguration.documentedLocalAgentAddress, text: $model.addressText)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { model.check() }
                    Button("Check") { model.check() }.buttonStyle(HCGButtonStyle(prominent: true))
                    Button("Clear") { model.clear() }.buttonStyle(HCGButtonStyle())
                }
                if let e = model.addressError {
                    Text(e).font(.caption).foregroundColor(HCG.err)
                }
                Text(model.state.summary).font(.callout).foregroundColor(stateColor).fixedSize(horizontal: false, vertical: true)
                if case .reachable(_, _, let at) = model.state {
                    Text("Checked \(at.formatted(date: .omitted, time: .standard)). Reachability only — no files are synchronised.")
                        .font(.caption).foregroundColor(HCG.textFaint)
                }
            }

            InspectorSection("Identity and access") {
                Label(HCGIdentityStatus.summary, systemImage: "person.crop.circle.badge.questionmark").foregroundColor(HCG.text).font(.callout)
                Text(HCGIdentityStatus.detail).font(.caption).foregroundColor(HCG.textDim).fixedSize(horizontal: false, vertical: true)
            }

            InspectorSection("Planned capabilities") {
                capability("Asset upload and download", UnavailableAssetTransfer().availability)
                capability("Render jobs", UnavailableRenderJobs().availability)
            }

            HStack {
                Text("See docs/HCG-INTEGRATION.md for the adapter contract.").font(.caption).foregroundColor(HCG.textFaint)
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 560)
    }

    private var stateColor: Color {
        switch model.state {
        case .notConfigured, .checking: return HCG.textDim
        case .reachable: return HCG.ok
        case .unreachable: return HCG.warn
        case .incompatible: return HCG.err
        }
    }

    private var stateBadge: some View {
        let (text, color): (String, Color) = {
            switch model.state {
            case .notConfigured: return ("Not configured", HCG.textDim)
            case .checking: return ("Checking…", HCG.textDim)
            case .reachable: return ("Agent reachable", HCG.ok)
            case .unreachable: return ("Not reachable", HCG.warn)
            case .incompatible: return ("Incompatible", HCG.err)
            }
        }()
        return Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(color)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Capsule().fill(color.opacity(0.15)))
    }

    private func capability(_ title: String, _ availability: CapabilityAvailability) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title).font(.system(size: 12, weight: .medium)).foregroundColor(HCG.text)
                Spacer()
                if case .available = availability {
                    Text("Available").font(.caption).foregroundColor(HCG.ok)
                } else {
                    Text("Not available").font(.caption).foregroundColor(HCG.textFaint)
                }
            }
            if case .unavailable(let reason, let needed) = availability {
                Text("\(reason) \(needed)").font(.caption).foregroundColor(HCG.textDim).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
