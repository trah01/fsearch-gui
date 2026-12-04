import SwiftUI
import AppKit

enum AppAppearance {
    static func native(_ light: UInt32, _ dark: UInt32, alpha: CGFloat = 1) -> NSColor {
        NSColor(name: nil) { appearance in
            let value = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((value >> 16) & 255) / 255,
                green: CGFloat((value >> 8) & 255) / 255, blue: CGFloat(value & 255) / 255, alpha: alpha)
        }
    }

    static let background = Color(nsColor: native(0xFFFFFF, 0x1C1C1E))
    static var secondary: Color { Color(nsColor: native(0xFFFFFF, 0x303030)) }
    static var panel: Color { Color(nsColor: native(0xFFFFFF, 0x252525)) }
    static let text = Color(nsColor: native(0x202020, 0xF2F2F2))
    static let muted = Color(nsColor: native(0x6E6E73, 0xA1A1A6))
    static let separator = Color(nsColor: native(0xA6A6AB, 0x808085, alpha: 0.22))
    static var accent: Color { Color(nsColor: nativeAccent) }
    static var onAccent: Color { Color(nsColor: nativeOnAccent) }
    static var nativeOnAccent: NSColor {
        AppearanceSettings.savedTheme == .white ? native(0xFFFFFF, 0x202020) : .white
    }
    static var nativeAccent: NSColor {
        let theme = AppearanceSettings.savedTheme
        return native(theme.light, theme.dark)
    }
    static var nativeAccentHighlight: NSColor {
        let theme = AppearanceSettings.savedTheme
        return native(theme.light, theme.dark, alpha: 0.13)
    }
    static var nativeSelectionHighlight: NSColor {
        AppearanceSettings.savedTheme == .white
            ? native(0xFFFFFF, 0x202020, alpha: 0.22)
            : NSColor.white.withAlphaComponent(0.22)
    }
    static var selection: Color { Color(nsColor: nativeSelection) }
    static var nativeSelection: NSColor { nativeAccent }
    static var resultSelection: Color { selection }
    static var nativeOnResultSelection: NSColor { nativeOnAccent }
    static var onResultSelection: Color { onAccent }
    static let sidebarSelection = Color(nsColor: native(0xE4E4E6, 0x3A3A3C))
    static let settingsSidebar = Color(nsColor: native(0xF5F5F7, 0x222224))
    static let settingsGroup = Color(nsColor: native(0xF7F7F8, 0x262628))
    static let controlHover = Color(nsColor: native(0xECECEE, 0x323234))
    static let iconBadgeMuted = Color(nsColor: native(0xE5E5EA, 0x3A3A3C))
    static let destructive = Color(nsColor: .systemRed)
    static let warning = Color(nsColor: native(0xB45309, 0xF59E0B))

    static let border = Color(nsColor: native(0xDADCE0, 0x48484A))
    static let shadow = Color(nsColor: native(0x000000, 0x000000, alpha: 0.13))
    static var scale: CGFloat { AppearanceSettings.savedScale.factor }
    static func scaled(_ base: CGFloat) -> CGFloat { (base * scale * 2).rounded() / 2 }

    // Unified 5-tier typography hierarchy across all windows & panels.
    static var titleFontSize: CGFloat { scaled(15) }
    static var bodyFontSize: CGFloat { scaled(13) }
    static var controlFontSize: CGFloat { scaled(12) }
    static var sectionFontSize: CGFloat { scaled(11.5) }
    static var captionFontSize: CGFloat { scaled(11) }

    static let corner: CGFloat = 22
    static let cardCorner: CGFloat = 10
    static let controlCorner: CGFloat = 8
    static let searchCorner: CGFloat = 9
    static var controlHeight: CGFloat { scaled(28) }
    static var filterBarHeight: CGFloat { scaled(38) }
    static var statusBarHeight: CGFloat { scaled(28) }
    static var searchHeight: CGFloat { scaled(34) }
    static var searchFontSize: CGFloat { bodyFontSize }
    static var sidebarFontSize: CGFloat { bodyFontSize }
    static var sidebarRowHeight: CGFloat { scaled(30) }
    static var rowHeight: CGFloat { scaled(UserDefaults.standard.bool(forKey: "FSearch.compactRows") ? 42 : 52) }
    static let rowAlternate = native(0xE5E5EA, 0x2C2C2E, alpha: 0.22)
    static let nativeText = native(0x202020, 0xF2F2F2)
    static let nativeMuted = native(0x6E6E73, 0xA1A1A6)
}

struct SearchBackdrop: View {
    var body: some View {
        AppAppearance.background.allowsHitTesting(false)
    }
}

extension View {
    func floatingSurface(radius: CGFloat = AppAppearance.cardCorner, shadow: Bool = false) -> some View {
        self.background(AppAppearance.settingsGroup, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(AppAppearance.border.opacity(0.75), lineWidth: 0.8)
                .allowsHitTesting(false))
            .shadow(color: shadow ? AppAppearance.shadow.opacity(0.45) : .clear, radius: 6, x: 0, y: 2)
    }
}

struct FilterChipButtonStyle: ButtonStyle {
    var active = false

    func makeBody(configuration: Configuration) -> some View {
        BodyView(configuration: configuration, active: active)
    }

    private struct BodyView: View {
        let configuration: Configuration
        let active: Bool
        @State private var hovered = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: AppAppearance.controlCorner, style: .continuous)
            let fill: Color = active
                ? AppAppearance.selection
                : (hovered || configuration.isPressed ? AppAppearance.controlHover : AppAppearance.settingsGroup)
            let stroke: Color = active
                ? AppAppearance.accent.opacity(0.25)
                : AppAppearance.border.opacity(hovered ? 0.95 : 0.78)
            configuration.label
                .font(.system(size: AppAppearance.controlFontSize, weight: active ? .medium : .regular))
                .foregroundStyle(active ? AppAppearance.onAccent : enabled ? AppAppearance.text : AppAppearance.muted)
                .padding(.horizontal, AppAppearance.scaled(10))
                .frame(height: AppAppearance.controlHeight)
                .background(fill, in: shape)
                .overlay(shape.strokeBorder(stroke, lineWidth: 0.8).allowsHitTesting(false))
                .contentShape(shape)
                .opacity(enabled ? (configuration.isPressed ? 0.82 : 1) : 0.5)
                .onHover { hovered = $0 }
        }
    }
}

struct FloatingButtonStyle: ButtonStyle {
    var radius: CGFloat = AppAppearance.controlCorner
    var prominent = false
    var destructive = false
    var elevated = false

    func makeBody(configuration: Configuration) -> some View {
        BodyView(configuration: configuration, radius: radius, prominent: prominent, destructive: destructive, elevated: elevated)
    }

    private struct BodyView: View {
        let configuration: Configuration
        let radius: CGFloat
        let prominent: Bool
        let destructive: Bool
        let elevated: Bool
        @State private var hovered = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            let baseFill = elevated ? AppAppearance.secondary : AppAppearance.settingsGroup
            let fill: Color = prominent
                ? AppAppearance.accent
                : (hovered || configuration.isPressed ? AppAppearance.controlHover : baseFill)
            let stroke: Color = prominent
                ? Color.clear
                : destructive ? AppAppearance.destructive.opacity(hovered ? 0.5 : 0.32) : AppAppearance.border.opacity(hovered ? 0.95 : 0.75)
            configuration.label
                .foregroundStyle(prominent ? AppAppearance.onAccent : destructive ? AppAppearance.destructive : AppAppearance.text)
                .padding(.horizontal, AppAppearance.scaled(10)).padding(.vertical, AppAppearance.scaled(7))
                .background(fill, in: shape)
                .overlay(shape.strokeBorder(stroke, lineWidth: 0.8).allowsHitTesting(false))
                .contentShape(shape)
                .opacity(enabled ? (configuration.isPressed ? 0.78 : prominent && hovered ? 0.92 : 1) : 0.45)
                .onHover { hovered = $0 }
        }
    }
}
