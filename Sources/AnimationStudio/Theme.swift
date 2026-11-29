import SwiftUI

/// HCG dark visual language (shared palette with HCG Server), with restrained cyan/violet accents.
enum HCG {
    static let obsidian = Color(red: 0.031, green: 0.039, blue: 0.051)
    static let obsidianRaised = Color(red: 0.063, green: 0.075, blue: 0.094)
    static let obsidianHigh = Color(red: 0.094, green: 0.110, blue: 0.133)
    static let panel = Color(red: 0.047, green: 0.055, blue: 0.071)
    static let edge = Color.white.opacity(0.09)
    static let edgeStrong = Color.white.opacity(0.16)
    static let cyan = Color(red: 0.36, green: 0.84, blue: 0.91)
    static let cyanDim = Color(red: 0.36, green: 0.84, blue: 0.91).opacity(0.16)
    static let violet = Color(red: 0.58, green: 0.45, blue: 0.95)
    static let violetDim = Color(red: 0.58, green: 0.45, blue: 0.95).opacity(0.18)
    static let text = Color(white: 0.93)
    static let textDim = Color(white: 0.62)
    static let textFaint = Color(white: 0.45)
    static let ok = Color(red: 0.36, green: 0.80, blue: 0.56)
    static let warn = Color(red: 0.92, green: 0.72, blue: 0.30)
    static let err = Color(red: 0.95, green: 0.45, blue: 0.45)

    static let mono = Font.system(.body, design: .monospaced)
    static let monoSmall = Font.system(.caption, design: .monospaced)
    static let sectionTitle = Font.system(size: 11, weight: .semibold)
}

/// Small uppercase header used at the top of panels.
struct PanelHeader<Trailing: View>: View {
    let title: String
    let trailing: Trailing

    init(_ title: String, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 6) {
            Text(title.uppercased())
                .font(HCG.sectionTitle)
                .tracking(0.8)
                .foregroundColor(HCG.textDim)
            Spacer(minLength: 4)
            trailing
        }
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(HCG.obsidianRaised)
        .overlay(Rectangle().fill(HCG.edge).frame(height: 1), alignment: .bottom)
    }
}

extension PanelHeader where Trailing == EmptyView {
    init(_ title: String) { self.init(title) { EmptyView() } }
}

/// Grouped section inside the inspector.
struct InspectorSection<Content: View>: View {
    let title: String
    let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(HCG.sectionTitle)
                .foregroundColor(HCG.textDim)
            content
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(HCG.obsidianRaised))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(HCG.edge))
    }
}

struct HCGButtonStyle: ButtonStyle {
    var prominent = false
    var destructive = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .foregroundColor(destructive ? HCG.err : (prominent ? Color.black : HCG.text))
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(prominent ? HCG.cyan.opacity(configuration.isPressed ? 0.7 : 1) : HCG.obsidianHigh.opacity(configuration.isPressed ? 0.6 : 1))
            )
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(prominent ? Color.clear : HCG.edgeStrong))
    }
}

struct IconButtonStyle: ButtonStyle {
    var active = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .frame(width: 26, height: 24)
            .foregroundColor(active ? HCG.cyan : HCG.text)
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(active ? HCG.cyanDim : (configuration.isPressed ? HCG.obsidianHigh : Color.clear))
            )
            .contentShape(Rectangle())
    }
}

/// Status message shown in the status bar and banners.
struct StatusMessage: Identifiable, Equatable {
    enum Kind { case info, success, warning, error }
    let id = UUID()
    var kind: Kind
    var text: String

    var color: Color {
        switch kind {
        case .info: return HCG.textDim
        case .success: return HCG.ok
        case .warning: return HCG.warn
        case .error: return HCG.err
        }
    }

    var icon: String {
        switch kind {
        case .info: return "info.circle"
        case .success: return "checkmark.circle"
        case .warning: return "exclamationmark.triangle"
        case .error: return "xmark.octagon"
        }
    }
}
