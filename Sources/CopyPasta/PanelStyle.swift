import AppKit
import SwiftUI

// Shared by the menu, the editors and the floating dictation controls.
enum PanelStyle {
    static let violet = adaptive(light: 0x6541BE, dark: 0xC1A6FF)
    static let orange = adaptive(light: 0xAD490B, dark: 0xFFAD69)
    static let success = adaptive(light: 0x16704F, dark: 0x6EDBB1)
    static let secondary = adaptive(light: 0x60606B, dark: 0xBDBAC6)
    static let surface = adaptive(light: 0xFAFAFC, dark: 0x222127)
    static let key = adaptive(light: 0xFFFFFF, dark: 0x39383F)
    static let hairline = Color.primary.opacity(0.11)

    private static func adaptive(light: Int, dark: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let value = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(value >> 16) / 255,
                           green: CGFloat((value >> 8) & 255) / 255,
                           blue: CGFloat(value & 255) / 255, alpha: 1)
        })
    }

    static func change(_ reduced: Bool) -> Animation {
        reduced ? .easeOut(duration: 0.1) : .timingCurve(0.18, 0.8, 0.24, 1, duration: 0.21)
    }

    static func slide(_ distance: CGFloat, reduced: Bool) -> AnyTransition {
        reduced ? .opacity : .offset(x: distance).combined(with: .opacity)
    }
}

struct SectionTitle: View {
    let text: String
    let symbol: String
    var tint: Color
    init(_ text: String, symbol: String, tint: Color = PanelStyle.violet) {
        self.text = text
        self.symbol = symbol
        self.tint = tint
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 18)
                .accessibilityHidden(true)
            Text(text)
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .accessibilityAddTraits(.isHeader)
        }
        .frame(minHeight: 26)
    }
}

struct PanelButtonStyle: ButtonStyle {
    var tint = PanelStyle.secondary
    var filled = false

    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration, tint: tint, filled: filled)
    }

    private struct Face: View {
        let configuration: ButtonStyle.Configuration
        let tint: Color
        let filled: Bool
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduced
        @State private var hovered = false

        var body: some View {
            configuration.label
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(tint)
                .padding(.horizontal, 5)
                .frame(minWidth: 26, minHeight: 26)
                .background(tint.opacity(configuration.isPressed ? 0.23 : hovered && enabled ? 0.15 : filled ? 0.10 : 0),
                            in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
                .opacity(enabled ? 1 : 0.4)
                .scaleEffect(configuration.isPressed && !reduced ? 0.96 : 1)
                .animation(.easeOut(duration: 0.11), value: hovered)
                .animation(.easeOut(duration: 0.10), value: configuration.isPressed)
                .onHover { hovered = $0 }
        }
    }
}

struct KeyLabel: View {
    let shortcut: Shortcut

    var body: some View {
        HStack(spacing: 4) {
            if !shortcut.modifierSymbols.isEmpty {
                Text(shortcut.modifierSymbols)
            }
            Text(shortcut.key).frame(minWidth: 12)
        }
        .font(.system(size: 12, weight: .medium, design: .rounded))
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

struct KeySurface: ViewModifier {
    var active = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        content
            .padding(.horizontal, 7)
            .frame(minHeight: 22)
            .foregroundStyle(active ? PanelStyle.violet : .primary)
            .background(active ? PanelStyle.violet.opacity(0.09) : PanelStyle.key, in: shape)
            .overlay(shape.strokeBorder(active ? PanelStyle.violet.opacity(0.55) : PanelStyle.hairline))
            .shadow(color: .black.opacity(0.07), radius: 0.6, y: 1)
    }
}

struct PanelDivider: View {
    var body: some View {
        Rectangle().fill(PanelStyle.hairline).frame(height: 1)
    }
}

struct EditorField: ViewModifier {
    let focused: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8)
        content
            .background(PanelStyle.key, in: shape)
            .overlay(shape.strokeBorder(focused ? PanelStyle.violet : PanelStyle.hairline,
                                        lineWidth: focused ? 1.5 : 1))
            .animation(.easeOut(duration: 0.12), value: focused)
    }
}

/// The left-hand glyph turns into a hand-drawn tick without shifting the text.
struct CopyCheck: View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var drawn = false

    var body: some View {
        Circle().fill(PanelStyle.success)
            .frame(width: 15, height: 15)
            .overlay {
                Path { path in
                    path.move(to: CGPoint(x: 3.8, y: 7.7))
                    path.addLine(to: CGPoint(x: 6.5, y: 10.2))
                    path.addLine(to: CGPoint(x: 11.3, y: 4.9))
                }
                .trim(from: 0, to: reduced || drawn ? 1 : 0)
                .stroke(PanelStyle.surface, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
            }
            .onAppear {
                if !reduced { withAnimation(.easeOut(duration: 0.18)) { drawn = true } }
            }
    }
}
