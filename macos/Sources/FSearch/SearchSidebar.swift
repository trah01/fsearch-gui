import SwiftUI
import AppKit

struct SearchSidebar: View {
    @ObservedObject private var language = LanguageSettings.shared
    @ObservedObject var model: SearchModel
    @ObservedObject var permissions: StoragePermissions
    @ObservedObject private var appearance = AppearanceSettings.shared
    @AppStorage("FSearch.sidebar.locationsExpanded") private var locationsExpanded = true
    @AppStorage("FSearch.sidebar.quickFiltersExpanded") private var quickFiltersExpanded = true

    private var enabledVolumes: [StorageVolume] {
        permissions.volumes
            .filter(\.enabled)
            .sorted {
                let order = permissions.displayName(for: $0).localizedStandardCompare(permissions.displayName(for: $1))
                return order == .orderedSame ? $0.path.localizedStandardCompare($1.path) == .orderedAscending : order == .orderedAscending
            }
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(FileCategory.sidebar) { category in
                    row(category.rawValue.localized, symbol: category.symbol, selected: model.category == category) {
                        model.category = category
                    }
                }
                SearchSidebarSectionHeader(title: L("位置"), expanded: $locationsExpanded)
                if locationsExpanded {
                    row(L("这台 Mac"), symbol: "desktopcomputer", selected: model.scope.isEmpty) { model.scope = "" }
                    if permissions.iCloudEnabled {
                        row(L("iCloud 云盘"), symbol: "icloud", selected: model.scope == SearchModel.cloudPath) {
                            model.scope = SearchModel.cloudPath
                        }
                    }
                    ForEach(enabledVolumes) { volume in
                        let title = permissions.displayName(for: volume)
                        let tooltip = permissions.hasAlias(for: volume) ? "\(volume.name)\n\(volume.path)" : volume.path
                        row(title, symbol: "externaldrive", selected: model.scope == volume.path, truncation: .middle) {
                            model.scope = volume.path
                        }
                        .help(tooltip)
                        .contextMenu {
                            Button(L("设置别名…")) { permissions.promptAlias(for: volume) }
                            if permissions.hasAlias(for: volume) {
                                Button(L("恢复原名")) { permissions.setAlias(nil, for: volume) }
                            }
                            Divider()
                            Button(L("在访达中显示")) {
                                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: volume.path)])
                            }
                        }
                    }
                }
                SearchSidebarSectionHeader(title: L("快捷筛选"), expanded: $quickFiltersExpanded)
                if quickFiltersExpanded {
                    row(L("最近修改"), symbol: "clock", selected: model.timeFilter == .week && model.sort?.column == .modified) {
                        model.timeFilter = .week
                        model.setSort(ResultSort(column: .modified, ascending: false))
                    }
                    row(L("大文件（>100 MB）"), symbol: "doc", selected: model.sizeFilter == .large) {
                        model.sizeFilter = model.sizeFilter == .large ? .any : .large
                    }
                    row(L("小文件（<1 MB）"), symbol: "doc", selected: model.sizeFilter == .small) {
                        model.sizeFilter = model.sizeFilter == .small ? .any : .small
                    }
                    ForEach([TimeFilter.today, .week, .month]) { filter in
                        row(filter.rawValue.localized, symbol: "calendar", selected: model.timeFilter == filter) {
                            model.timeFilter = model.timeFilter == filter ? .any : filter
                        }
                    }
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 4)
        }
        .padding(.vertical, 8)
        .frame(maxHeight: .infinity)
        .background(AppAppearance.settingsSidebar.ignoresSafeArea(edges: .top))
        .task {
            await permissions.refresh(verifyAccess: false, interactive: false)
        }
        .onChange(of: permissions.iCloudEnabled) { enabled in
            if !enabled && model.scope == SearchModel.cloudPath { model.scope = "" }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in
            Task { await permissions.refresh(verifyAccess: false, interactive: false) }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in
            Task { await permissions.refresh(verifyAccess: false, interactive: false) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await permissions.refresh(verifyAccess: false, interactive: false) }
        }
    }

    private func row(_ title: String, symbol: String, selected: Bool, truncation: Text.TruncationMode = .tail, action: @escaping () -> Void) -> some View {
        SearchSidebarRow(title: title, symbol: symbol, iconColor: iconColor(symbol), selected: selected, truncation: truncation, action: action)
    }

    private func iconColor(_ symbol: String) -> Color {
        if symbol == "music.note" { return Color(red: 0.94, green: 0.30, blue: 0.44) }
        return FileCategory.sidebar.contains(where: { $0.symbol == symbol }) ? AppAppearance.accent : AppAppearance.text.opacity(0.75)
    }
}

private struct SearchSidebarSectionHeader: View {
    let title: String
    @Binding var expanded: Bool
    @State private var hovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider().padding(.horizontal, 10)
            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    expanded.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: AppAppearance.sectionFontSize, weight: .semibold))
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: AppAppearance.scaled(9.5), weight: .semibold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .opacity(hovered ? 0.9 : 0.55)
                }
                .foregroundStyle(hovered ? AppAppearance.text.opacity(0.85) : AppAppearance.muted)
                .padding(.horizontal, 10)
                .frame(height: AppAppearance.scaled(24))
                .background(
                    hovered ? AppAppearance.separator.opacity(0.45) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            .onHover { hovered = $0 }
            .accessibilityLabel(title)
            .accessibilityValue(expanded ? L("已展开") : L("已收起"))
        }
        .padding(.top, 10)
        .padding(.bottom, 2)
    }
}

private struct SearchSidebarRow: View {
    let title: String
    let symbol: String
    let iconColor: Color
    let selected: Bool
    let truncation: Text.TruncationMode
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: symbol).font(.system(size: AppAppearance.scaled(14))).foregroundStyle(iconColor)
                    .frame(width: AppAppearance.scaled(20))
                Text(title).font(.system(size: AppAppearance.sidebarFontSize, weight: selected ? .medium : .regular))
                    .foregroundStyle(AppAppearance.text)
                    .lineLimit(1).truncationMode(truncation)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).frame(height: AppAppearance.sidebarRowHeight)
            .background(
                selected ? AppAppearance.sidebarSelection : hovered ? AppAppearance.separator.opacity(0.6) : Color.clear,
                in: RoundedRectangle(cornerRadius: AppAppearance.controlCorner, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: AppAppearance.controlCorner, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
