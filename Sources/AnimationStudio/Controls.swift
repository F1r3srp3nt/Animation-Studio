import AppKit
import HCGAnimationCore
import SwiftUI

extension ColorRGBA {
    var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: a) }

    init(_ color: Color) {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? NSColor.white
        self.init(
            Double(ns.redComponent).clamped01, Double(ns.greenComponent).clamped01,
            Double(ns.blueComponent).clamped01, Double(ns.alphaComponent).clamped01
        )
    }
}

extension Double {
    var clamped01: Double { Swift.min(Swift.max(self, 0), 1) }
}

/// A compact numeric field. Typing commits on Return or when focus leaves; dragging the label
/// scrubs the value continuously (merged into one undo step).
struct ScrubNumberField: View {
    let label: String
    let labelColor: Color
    let value: Double
    var step: Double = 0.01
    var range: ClosedRange<Double>? = nil
    var fractionDigits = 3
    let scrubKey: String
    let commit: (Double, String?) -> Void
    var endScrub: () -> Void = {}

    @State private var text = ""
    @State private var dragStart: Double?
    @FocusState private var focused: Bool

    private func format(_ v: Double) -> String {
        String(format: "%.\(fractionDigits)f", v)
    }

    private func clamp(_ v: Double) -> Double {
        guard let range else { return v }
        return Swift.min(Swift.max(v, range.lowerBound), range.upperBound)
    }

    var body: some View {
        HStack(spacing: 3) {
            if !label.isEmpty {
                Text(label)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(labelColor)
                    .frame(width: 11)
                    .contentShape(Rectangle())
                    .onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
                    .gesture(
                        DragGesture(minimumDistance: 1)
                            .onChanged { g in
                                if dragStart == nil { dragStart = value }
                                commit(clamp((dragStart ?? value) + Double(g.translation.width) * step), scrubKey)
                            }
                            .onEnded { _ in
                                dragStart = nil
                                endScrub()
                            }
                    )
                    .help("Drag to adjust")
            }
            TextField("", text: $text)
                .textFieldStyle(.plain)
                .font(HCG.monoSmall)
                .foregroundColor(HCG.text)
                .multilineTextAlignment(.trailing)
                .padding(.horizontal, 5)
                .padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 4).fill(HCG.obsidian))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(focused ? HCG.cyan.opacity(0.7) : HCG.edge))
                .focused($focused)
                .onSubmit(commitText)
        }
        .onAppear { text = format(value) }
        .onChange(of: value) { _, newValue in if !focused { text = format(newValue) } }
        .onChange(of: focused) { _, isFocused in if !isFocused { commitText() } }
    }

    private func commitText() {
        let cleaned = text.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
        if let v = Double(cleaned), v.isFinite {
            let c = clamp(v)
            if abs(c - value) > 1e-12 { commit(c, nil) }
            text = format(c)
        } else {
            text = format(value)
            NSSound.beep()
        }
    }
}

/// Three fields for a vector, with X/Y/Z labels in axis colours.
struct Vec3Editor: View {
    let value: Vec3
    var step: Double = 0.01
    let scrubKey: String
    let commit: (Vec3, String?) -> Void
    var endScrub: () -> Void = {}

    private static let axisColors = [Color(red: 0.92, green: 0.38, blue: 0.42), Color(red: 0.45, green: 0.85, blue: 0.5), Color(red: 0.36, green: 0.6, blue: 0.98)]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { axis in
                ScrubNumberField(
                    label: ["X", "Y", "Z"][axis], labelColor: Vec3Editor.axisColors[axis], value: value[axis], step: step,
                    scrubKey: "\(scrubKey)-\(axis)",
                    commit: { v, key in
                        var nv = value
                        nv[axis] = v
                        commit(nv, key)
                    },
                    endScrub: endScrub
                )
            }
        }
    }
}

/// Labelled row used throughout the inspector.
struct LabeledRow<Content: View>: View {
    let label: String
    let content: Content

    init(_ label: String, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(label).font(.system(size: 11)).foregroundColor(HCG.textDim).frame(width: 78, alignment: .leading)
            content.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
