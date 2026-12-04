import SwiftUI
import AppKit

enum ThemeColor: String, CaseIterable, Identifiable {
    case blue = "蓝色", purple = "紫色", cyan = "青色", orange = "橙色", rose = "玫红", graphite = "石墨", white = "白色"
    var id: String { rawValue }
    var light: UInt32 {
        switch self {
        case .blue: return 0x286BFA
        case .purple: return 0x7851C8
        case .cyan: return 0x087D95
        case .orange: return 0xAC5A12
        case .rose: return 0xBB3B70
        case .graphite: return 0x586278
        case .white: return 0x454545
        }
    }
    var dark: UInt32 {
        switch self {
        case .blue: return 0x0A84FF
        case .purple: return 0xB49AF5
        case .cyan: return 0x64CADF
        case .orange: return 0xEDAC70
        case .rose: return 0xEF91B7
        case .graphite: return 0xA7B2CA
        case .white: return 0xFFFFFF
        }
    }
}

enum AppearanceMode: String, CaseIterable, Identifiable {
    case system = "跟随系统", light = "浅色", dark = "深色"
    var id: String { rawValue }
    var nativeAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

enum InterfaceScale: String, CaseIterable, Identifiable {
    case small = "90%"
    case standard = "100%"
    case large = "110%"
    case extraLarge = "120%"
    var id: String { rawValue }
    var title: String { rawValue }
    var factor: CGFloat {
        switch self {
        case .small: return 0.90
        case .standard: return 1.00
        case .large: return 1.10
        case .extraLarge: return 1.20
        }
    }
}

final class AppearanceSettings: ObservableObject {
    static let shared = AppearanceSettings()
    private static let modeKey = "FSearch.appearanceMode"
    static let themeKey = "FSearch.themeColor"
    static let scaleKey = "FSearch.interfaceScale"

    @Published var mode: AppearanceMode {
        didSet {
            UserDefaults.standard.set(mode.rawValue, forKey: Self.modeKey)
            applyAppearance()
        }
    }
    @Published var theme: ThemeColor {
        didSet { UserDefaults.standard.set(theme.rawValue, forKey: Self.themeKey) }
    }

    @Published var compactRows: Bool {
        didSet { UserDefaults.standard.set(compactRows, forKey: "FSearch.compactRows") }
    }

    @Published var interfaceScale: InterfaceScale {
        didSet { UserDefaults.standard.set(interfaceScale.rawValue, forKey: Self.scaleKey) }
    }

    private init() {
        compactRows = UserDefaults.standard.bool(forKey: "FSearch.compactRows")
        mode = AppearanceMode(rawValue: UserDefaults.standard.string(forKey: Self.modeKey) ?? "") ?? .system
        theme = Self.savedTheme
        interfaceScale = Self.savedScale
    }

    static var savedTheme: ThemeColor {
        ThemeColor(rawValue: UserDefaults.standard.string(forKey: themeKey) ?? "") ?? .blue
    }
    static var savedScale: InterfaceScale {
        InterfaceScale(rawValue: UserDefaults.standard.string(forKey: scaleKey) ?? "") ?? .standard
    }
    func applyAppearance() {
        let target = mode.nativeAppearance
        if NSApp.appearance?.name != target?.name { NSApp.appearance = target }
    }
    func reset() { mode = .system; theme = .blue; compactRows = false; interfaceScale = .standard }
}

struct AppearanceSettingsView: View {
    @ObservedObject private var appearance = AppearanceSettings.shared
    @ObservedObject private var language = LanguageSettings.shared
    @AppStorage("FSearch.showSidebar") private var showSidebar = true
    @AppStorage("FSearch.showInspector") private var showInspector = true

    var body: some View {
        SettingsPane {
            SettingsSection(
                L("语言与外观"),
                footer: L("部分系统窗口将在重新启动后使用新语言。")
            ) {
                SettingsRow(L("语言")) {
                    Picker(L("语言"), selection: $language.selection) {
                        ForEach(AppLanguage.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                SettingsDivider()
                HStack(alignment: .center, spacing: 14) {
                    Text(L("外观"))
                        .font(.system(size: AppAppearance.bodyFontSize))
                        .foregroundStyle(AppAppearance.text)
                    Spacer(minLength: 12)
                    HStack(spacing: 10) {
                        ForEach(AppearanceMode.allCases) { mode in
                            AppearanceModeCard(mode: mode, selected: appearance.mode == mode) {
                                appearance.mode = mode
                            }
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                SettingsDivider()
                SettingsRow(L("强调色")) {
                    HStack(spacing: 6) {
                        ForEach(ThemeColor.allCases) { themeSwatch($0) }
                    }
                }
            }
            SettingsSection(L("界面布局")) {
                SettingsRow(L("界面缩放")) {
                    Picker(L("界面缩放"), selection: $appearance.interfaceScale) {
                        ForEach(InterfaceScale.allCases) { scale in
                            Text(scale.title).tag(scale)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: AppAppearance.scaled(220))
                }
                SettingsDivider()
                SettingsRow(L("列表行距")) {
                    Picker(L("列表行距"), selection: $appearance.compactRows) {
                        Text(L("标准")).tag(false)
                        Text(L("紧凑")).tag(true)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: AppAppearance.scaled(148))
                }
                SettingsDivider()
                SettingsRow(L("显示左侧栏")) {
                    Toggle(L("显示左侧栏"), isOn: $showSidebar)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                SettingsDivider()
                SettingsRow(L("显示文件详情")) {
                    Toggle(L("显示文件详情"), isOn: $showInspector)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            }
            HStack {
                Spacer()
                Button(L("恢复外观默认设置")) {
                    appearance.reset()
                    showSidebar = true
                    showInspector = true
                }
                .controlSize(.small)
            }
        }
    }

    private func themeSwatch(_ theme: ThemeColor) -> some View {
        let selected = appearance.theme == theme
        let fill = theme == .white ? Color.white : Color(nsColor: AppAppearance.native(theme.light, theme.dark))
        let checkColor = theme == .white ? Color(nsColor: NSColor(srgbRed: 0.13, green: 0.13, blue: 0.13, alpha: 1)) : Color.white
        return Button { appearance.theme = theme } label: {
            Circle()
                .fill(fill)
                .frame(width: 20, height: 20)
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.8))
                .overlay {
                    if selected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(checkColor)
                    }
                }
                .padding(3)
                .overlay(Circle().strokeBorder(selected ? AppAppearance.accent.opacity(0.8) : .clear, lineWidth: 1.5))
                .frame(width: 28, height: 28)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(theme.rawValue.localized)
        .accessibilityLabel(theme.rawValue.localized)
        .accessibilityValue(selected ? L("已选择") : L("未选择"))
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}

private struct AppearanceModeCard: View {
    let mode: AppearanceMode
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                preview
                    .frame(width: 66, height: 42)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(selected ? AppAppearance.accent : AppAppearance.border, lineWidth: selected ? 2 : 1)
                    )
                Text(mode.rawValue.localized)
                    .font(.system(size: AppAppearance.captionFontSize, weight: selected ? .medium : .regular))
                    .foregroundStyle(selected ? AppAppearance.text : AppAppearance.muted)
                    .lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    @ViewBuilder
    private var preview: some View {
        switch mode {
        case .light:
            miniWindow(dark: false)
        case .dark:
            miniWindow(dark: true)
        case .system:
            HStack(spacing: 0) {
                miniWindow(dark: false).frame(width: 33, alignment: .leading).clipped()
                miniWindow(dark: true).frame(width: 33, alignment: .trailing).clipped()
            }
        }
    }

    private func miniWindow(dark: Bool) -> some View {
        let bg = dark ? Color(red: 0.12, green: 0.12, blue: 0.13) : Color.white
        let bar = dark ? Color(red: 0.18, green: 0.18, blue: 0.20) : Color(red: 0.94, green: 0.94, blue: 0.96)
        let line = dark ? Color.white.opacity(0.22) : Color.black.opacity(0.14)
        let dot = dark ? Color.white.opacity(0.32) : Color.black.opacity(0.20)
        return HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 2) {
                    Circle().fill(dot).frame(width: 3.5, height: 3.5)
                    Circle().fill(dot).frame(width: 3.5, height: 3.5)
                }
                RoundedRectangle(cornerRadius: 1).fill(line).frame(width: 12, height: 2.5)
                RoundedRectangle(cornerRadius: 1).fill(line).frame(width: 10, height: 2.5)
                Spacer(minLength: 0)
            }
            .padding(4)
            .frame(width: 20, height: 42, alignment: .topLeading)
            .background(bar)

            VStack(alignment: .leading, spacing: 4) {
                RoundedRectangle(cornerRadius: 1.5).fill(line).frame(width: 30, height: 3.5)
                RoundedRectangle(cornerRadius: 1.5).fill(line.opacity(0.7)).frame(width: 24, height: 3)
                RoundedRectangle(cornerRadius: 1.5).fill(line.opacity(0.7)).frame(width: 28, height: 3)
                Spacer(minLength: 0)
            }
            .padding(6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(bg)
        }
        .frame(width: 66, height: 42)
    }
}
