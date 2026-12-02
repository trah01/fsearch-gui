import SwiftUI
import AppKit

private struct SidebarVolume: Identifiable, Equatable {
    let url: URL
    let name: String
    var id: String { url.path }
}

struct SearchSidebar: View {
    @ObservedObject private var language = LanguageSettings.shared
    @ObservedObject var model: SearchModel
    @ObservedObject private var appearance = AppearanceSettings.shared
    @State private var volumes: [SidebarVolume] = []

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(FileCategory.sidebar) { category in
                    row(category.rawValue.localized, symbol: category.symbol, selected: model.category == category) {
                        model.category = category
                    }
                }
                section(L("位置"))
                row(L("这台 Mac"), symbol: "desktopcomputer", selected: model.scope.isEmpty) { model.scope = "" }
                if FileManager.default.fileExists(atPath: SearchModel.cloudPath) {
                    row(L("iCloud 云盘"), symbol: "icloud", selected: model.scope == SearchModel.cloudPath) {
                        model.scope = SearchModel.cloudPath
                    }
                }
                ForEach(volumes) { volume in
                    row(volume.name, symbol: "externaldrive", selected: model.scope == volume.url.path, truncation: .middle) {
                        model.scope = volume.url.path
                    }
                    .help(volume.url.path)
                }
                row(L("选择文件夹…"), symbol: "folder.badge.plus", selected: false, action: model.chooseFolder)
                if !model.scope.isEmpty {
                    HStack(spacing: 6) {
                        Text(model.scope).font(.system(size: 11)).lineLimit(2).truncationMode(.middle).help(model.scope)
                        Button { model.scope = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).accessibilityLabel(L("清除位置限制"))
                    }
                    .foregroundStyle(.secondary).padding(.horizontal, 10).padding(.vertical, 6)
                }
                section(L("快捷筛选"))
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
            .padding(.horizontal, 12).padding(.vertical, 4)
        }
        .padding(.vertical, 8)
        .onAppear(perform: refreshVolumes)
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in refreshVolumes() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in refreshVolumes() }
    }

    private func section(_ title: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Divider()
            Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(AppAppearance.muted)
        }.padding(.horizontal, 10).padding(.top, 14).padding(.bottom, 6)
    }

    private func row(_ title: String, symbol: String, selected: Bool, truncation: Text.TruncationMode = .tail, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: symbol).font(.system(size: 15)).foregroundStyle(iconColor(symbol))
                    .frame(width: 20)
                Text(title).font(.system(size: AppAppearance.sidebarFontSize, weight: selected ? .medium : .regular))
                    .lineLimit(1).truncationMode(truncation)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).frame(height: AppAppearance.sidebarRowHeight)
            .background(selected ? AppAppearance.sidebarSelection : Color.clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func iconColor(_ symbol: String) -> Color {
        if symbol == "music.note" { return Color(red: 0.94, green: 0.30, blue: 0.44) }
        return FileCategory.sidebar.contains(where: { $0.symbol == symbol }) ? AppAppearance.accent : AppAppearance.text.opacity(0.75)
    }

    private func refreshVolumes() {
        let keys: [URLResourceKey] = [.volumeLocalizedNameKey, .volumeNameKey, .volumeIsRootFileSystemKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        let next = urls.compactMap { url -> SidebarVolume? in
            let path = url.standardizedFileURL.path
            guard path != "/",
                  path != "/dev", !path.hasPrefix("/dev/"),
                  path != "/System/Volumes", !path.hasPrefix("/System/Volumes/"),
                  !path.hasPrefix("/private/var/run/"),
                  path != "/private/var/vm", !path.hasPrefix("/private/var/vm/"),
                  !path.hasPrefix("/Volumes/.timemachine"),
                  !path.hasPrefix("/Library/Developer/CoreSimulator/Volumes/") else { return nil }
            let values = try? url.resourceValues(forKeys: Set(keys))
            if values?.volumeIsRootFileSystem == true { return nil }
            let raw = values?.volumeLocalizedName ?? values?.volumeName ?? ""
            let name = raw.isEmpty ? url.lastPathComponent : raw
            return SidebarVolume(url: url, name: name)
        }
        .sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.url.path.localizedStandardCompare($1.url.path) == .orderedAscending : order == .orderedAscending
        }
        if volumes != next { volumes = next }
    }
}
