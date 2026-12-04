import SwiftUI

enum SettingsSectionTab: String, CaseIterable, Identifiable {
    case general, search, storage, appearance, about
    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return L("通用")
        case .search: return L("搜索")
        case .storage: return L("索引")
        case .appearance: return L("外观")
        case .about: return L("关于")
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .search: return "magnifyingglass"
        case .storage: return "externaldrive"
        case .appearance: return "paintpalette"
        case .about: return "info.circle"
        }
    }
}

struct AppSettingsView: View {
    @ObservedObject private var language = LanguageSettings.shared
    let permissions: StoragePermissions
    @ObservedObject private var appearance = AppearanceSettings.shared
    @State private var selection: SettingsSectionTab = .general

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle().fill(AppAppearance.separator).frame(width: 1)
            detail
        }
        .frame(width: 680, height: 500)
        .background(AppAppearance.background)
        .foregroundStyle(AppAppearance.text)
        .tint(AppAppearance.accent)
        .onAppear { appearance.applyAppearance() }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach([SettingsSectionTab.general, .search, .storage, .appearance]) { tab in
                SettingsNavItem(tab: tab, selected: selection == tab) { selection = tab }
            }
            Divider().padding(.vertical, 6).padding(.horizontal, 6)
            SettingsNavItem(tab: .about, selected: selection == .about) { selection = .about }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 14)
        .frame(width: 176)
        .frame(maxHeight: .infinity)
        .background(AppAppearance.settingsSidebar)
    }

    @ViewBuilder
    private var detail: some View {
        switch selection {
        case .general: GeneralSettingsView()
        case .search: SearchSettingsView()
        case .storage: StorageSettingsView(permissions: permissions)
        case .appearance: AppearanceSettingsView()
        case .about: AboutSettingsView()
        }
    }
}

private struct SettingsNavItem: View {
    let tab: SettingsSectionTab
    let selected: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(selected ? AppAppearance.accent : AppAppearance.iconBadgeMuted)
                    .frame(width: 22, height: 22)
                    .overlay {
                        Image(systemName: tab.symbol)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(selected ? AppAppearance.onAccent : AppAppearance.muted)
                    }
                    .accessibilityHidden(true)
                Text(tab.title)
                    .font(.system(size: 13, weight: selected ? .medium : .regular))
                    .foregroundStyle(AppAppearance.text)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 34)
            .background(
                selected ? AppAppearance.sidebarSelection : hovered ? AppAppearance.separator.opacity(0.6) : .clear,
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct SettingsPane<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) { content }
                .padding(.horizontal, 22)
                .padding(.vertical, 18)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppAppearance.background)
    }
}

struct SettingsSection<Content: View>: View {
    let title: String?
    let footer: String?
    let warningFooter: Bool
    @ViewBuilder var content: Content

    init(_ title: String? = nil, footer: String? = nil, warningFooter: Bool = false, @ViewBuilder content: () -> Content) {
        self.title = title
        self.footer = footer
        self.warningFooter = warningFooter
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let title {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(AppAppearance.muted)
                    .padding(.leading, 4)
            }
            SettingsGroupCard { content }
            if let footer {
                SettingsNote(footer, warning: warningFooter)
            }
        }
    }
}

struct SettingsGroupCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppAppearance.settingsGroup, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(AppAppearance.border.opacity(0.75), lineWidth: 0.8)
                    .allowsHitTesting(false)
            )
    }
}

struct SettingsRow<Content: View>: View {
    let title: String
    let subtitle: String?
    @ViewBuilder var content: Content

    init(_ title: String, subtitle: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.content = content()
    }

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(AppAppearance.text)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(AppAppearance.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            content
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .frame(minHeight: 42)
    }
}

struct SettingsDivider: View {
    var leading: CGFloat = 14
    var body: some View {
        Divider().padding(.leading, leading)
    }
}

struct SettingsNote: View {
    let text: String
    var warning = false

    init(_ text: String, warning: Bool = false) {
        self.text = text
        self.warning = warning
    }

    var body: some View {
        Text(text)
            .font(.system(size: 11.5))
            .foregroundStyle(warning ? AppAppearance.warning : AppAppearance.muted)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
    }
}
