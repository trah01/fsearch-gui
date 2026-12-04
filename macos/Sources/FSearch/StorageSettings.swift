import AppKit
import SwiftUI

struct StorageSettingsView: View {
    @ObservedObject private var language = LanguageSettings.shared
    @ObservedObject var permissions: StoragePermissions
    @ObservedObject private var appearance = AppearanceSettings.shared
    @State private var selectedExclusion: String?

    var body: some View {
        SettingsPane {
            localSection
            if !permissions.volumes.isEmpty {
                externalSection
            }
            exclusionsSection
            permissionSection
            if let error = permissions.error {
                Text(error).font(.system(size: AppAppearance.controlFontSize)).foregroundStyle(.red).textSelection(.enabled)
            }
        }
        .task {
            await permissions.refresh(verifyAccess: true, interactive: false)
        }
        .task(id: permissions.needsPolling) {
            guard permissions.needsPolling else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 2_000_000_000) } catch { return }
                await permissions.refresh(verifyAccess: false, interactive: false)
            }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in
            Task { await permissions.refresh(verifyAccess: true, interactive: false) }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in
            Task { await permissions.refresh(verifyAccess: false, interactive: false) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await permissions.refresh(verifyAccess: true, interactive: false) }
        }
    }

    private var localSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(permissions.volumes.isEmpty ? L("磁盘") : L("本机位置"))
                    .font(.system(size: AppAppearance.sectionFontSize, weight: .semibold))
                    .foregroundStyle(AppAppearance.muted)
                    .padding(.leading, 4)
                Spacer()
                if permissions.busy { ProgressView().controlSize(.mini) }
                Button(L("刷新")) { Task { await permissions.refresh() } }
                    .controlSize(.small)
                    .disabled(permissions.busy)
            }
            SettingsGroupCard {
                diskRow(
                    title: L("内置硬盘"),
                    detail: internalSummary,
                    error: permissions.internalError,
                    help: "/",
                    symbol: "internaldrive",
                    active: permissions.automatic,
                    loading: permissions.internalBuilding || permissions.pendingVolumes.contains("/"),
                    refreshDisabled: permissions.busy || permissions.internalBuilding || permissions.pendingVolumes.contains("/"),
                    toggleDisabled: permissions.busy || !permissions.supportsSettings,
                    isOn: Binding(get: { permissions.automatic }, set: permissions.setAutomatic),
                    onRefresh: { Task { await permissions.rebuild(nil) } }
                )
                if permissions.iCloudAvailable {
                    SettingsDivider(leading: AppAppearance.scaled(54))
                    let iCloudPending = permissions.pendingVolumes.contains(SearchModel.cloudPath)
                    diskRow(
                        title: L("iCloud 云盘"),
                        detail: iCloudSummary,
                        error: nil,
                        help: SearchModel.cloudPath,
                        symbol: "icloud",
                        active: permissions.iCloudEnabled,
                        loading: (permissions.iCloudEnabled && permissions.internalBuilding) || iCloudPending,
                        refreshDisabled: permissions.busy || !permissions.iCloudEnabled || permissions.internalBuilding || iCloudPending,
                        toggleDisabled: permissions.busy || !permissions.supportsSettings || iCloudPending,
                        isOn: Binding(get: { permissions.iCloudEnabled }, set: permissions.setICloudEnabled),
                        onRefresh: { Task { await permissions.rebuild(nil) } }
                    )
                }
            }
            if (!permissions.supportsSettings || !permissions.automaticActive) && !permissions.busy && permissions.fullAccess != nil {
                HStack {
                    SettingsNote(L("当前搜索引擎需要重新载入，才能使用新的索引设置。"))
                    Spacer()
                    Button(L("重新载入")) { Task { await permissions.reload() } }
                        .controlSize(.small)
                        .disabled(permissions.indexing)
                }
            }
        }
    }

    private var externalSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("外置与挂载磁盘"))
                .font(.system(size: AppAppearance.sectionFontSize, weight: .semibold))
                .foregroundStyle(AppAppearance.muted)
                .padding(.leading, 4)
            SettingsGroupCard {
                ForEach(Array(permissions.volumes.enumerated()), id: \.element.id) { index, volume in
                    if index > 0 { SettingsDivider(leading: AppAppearance.scaled(54)) }
                    let pending = permissions.pendingVolumes.contains(volume.path)
                    let displayTitle = permissions.displayName(for: volume)
                    let tooltip = permissions.hasAlias(for: volume) ? "\(volume.name)\n\(volume.path)" : volume.path
                    diskRow(
                        title: displayTitle,
                        detail: volume.summary,
                        error: volume.error,
                        help: tooltip,
                        symbol: "externaldrive",
                        active: volume.enabled || volume.building,
                        loading: volume.building || pending,
                        refreshDisabled: permissions.busy || volume.building || pending,
                        toggleDisabled: permissions.busy || volume.building || pending,
                        isOn: Binding(
                            get: { volume.enabled || volume.building },
                            set: { permissions.setVolumeEnabled(volume, enabled: $0) }
                        ),
                        onRefresh: { permissions.refreshVolume(volume) }
                    )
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
        }
    }

    private var internalSummary: String {
        if permissions.internalBuilding { return L("正在更新…") }
        let status: String
        if permissions.internalUpdated == nil {
            status = L("尚未就绪")
        } else if !permissions.automaticActive {
            status = L("需要重新载入")
        } else {
            status = permissions.automatic ? L("实时更新") : L("已暂停自动更新")
        }
        var parts = [status]
        if let entries = permissions.internalEntries {
            parts.append(L("\(String(describing: entries.formatted())) 项"))
        }
        if let updated = permissions.internalUpdated ?? permissions.internalCompleted {
            parts.append(updated.formatted(date: .numeric, time: .shortened))
        }
        return parts.joined(separator: " · ")
    }

    private var iCloudSummary: String {
        if permissions.pendingVolumes.contains(SearchModel.cloudPath) { return L("正在更新…") }
        if !permissions.iCloudEnabled { return L("已关闭") }
        if permissions.internalBuilding { return L("正在更新…") }
        if permissions.fullAccess == false { return L("未允许") }
        return permissions.automatic ? L("实时更新") : L("已暂停自动更新")
    }

    private func diskRow(
        title: String,
        detail: String,
        error: String?,
        help: String,
        symbol: String,
        active: Bool,
        loading: Bool,
        refreshDisabled: Bool,
        toggleDisabled: Bool,
        isOn: Binding<Bool>,
        onRefresh: @escaping () -> Void
    ) -> some View {
        let badgeSize = AppAppearance.scaled(28)
        return HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(active ? AppAppearance.accent : AppAppearance.iconBadgeMuted)
                .frame(width: badgeSize, height: badgeSize)
                .overlay {
                    Image(systemName: symbol)
                        .font(.system(size: AppAppearance.scaled(13.5), weight: .medium))
                        .foregroundStyle(active ? AppAppearance.onAccent : AppAppearance.muted)
                }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: AppAppearance.bodyFontSize, weight: .medium))
                    .foregroundStyle(AppAppearance.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(detail)
                    .font(.system(size: AppAppearance.controlFontSize))
                    .foregroundStyle(AppAppearance.muted)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if let error {
                    Text(error)
                        .font(.system(size: AppAppearance.captionFontSize))
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 14)
            HStack(spacing: 8) {
                RefreshIconButton(loading: loading, disabled: refreshDisabled, action: onRefresh)
                Toggle(title, isOn: isOn)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .disabled(toggleDisabled)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, AppAppearance.scaled(9))
        .frame(minHeight: AppAppearance.scaled(52))
        .help(help)
    }

    private var exclusionsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(L("排除文件夹"))
                    .font(.system(size: AppAppearance.sectionFontSize, weight: .semibold))
                    .foregroundStyle(AppAppearance.muted)
                    .padding(.leading, 4)
                Spacer()
                Button(L("移除")) {
                    if let selectedExclusion { permissions.removeExcludedFolder(selectedExclusion); self.selectedExclusion = nil }
                }
                .controlSize(.small)
                .disabled(selectedExclusion == nil || permissions.busy || !permissions.supportsSettings)
                Button(L("添加…"), action: permissions.addExcludedFolders)
                    .controlSize(.small)
                    .disabled(permissions.busy || !permissions.supportsSettings)
            }
            SettingsGroupCard {
                if permissions.visibleExcludedFolders.isEmpty {
                    Text(L("未排除任何文件夹"))
                        .font(.system(size: AppAppearance.controlFontSize))
                        .foregroundStyle(AppAppearance.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, AppAppearance.scaled(11))
                } else {
                    ForEach(Array(permissions.visibleExcludedFolders.enumerated()), id: \.element) { index, path in
                        if index > 0 { SettingsDivider(leading: AppAppearance.scaled(38)) }
                        Button { selectedExclusion = path } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "folder")
                                    .font(.system(size: AppAppearance.controlFontSize))
                                    .foregroundStyle(selectedExclusion == path ? AppAppearance.onAccent.opacity(0.85) : AppAppearance.muted)
                                Text(path)
                                    .font(.system(size: AppAppearance.controlFontSize))
                                    .lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 0)
                            }
                            .foregroundStyle(selectedExclusion == path ? AppAppearance.onAccent : AppAppearance.text)
                            .padding(.horizontal, 14)
                            .frame(height: AppAppearance.scaled(34))
                            .background(selectedExclusion == path ? AppAppearance.selection : .clear)
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain).help(path)
                            .accessibilityAddTraits(selectedExclusion == path ? .isSelected : [])
                    }
                }
            }
            SettingsNote(L("排除后立即从搜索结果隐藏，并停止扫描文件夹内的内容。移除排除项后，请更新所在磁盘的索引。"))
        }
    }

    private var permissionSection: some View {
        let granted = permissions.accessState == .granted
        let reloadNeeded = permissions.accessState == .reloadRequired || (permissions.fullAccess == true && !permissions.activeAccess)
        let badgeSize = AppAppearance.scaled(28)
        return SettingsSection(
            L("访问权限"),
            footer: L("开启“完全磁盘访问权限”后，FSearch 才能索引和读取桌面、文稿、下载及微信等应用容器中的文件。")
        ) {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(granted ? AppAppearance.accent : AppAppearance.iconBadgeMuted)
                    .frame(width: badgeSize, height: badgeSize)
                    .overlay {
                        Image(systemName: "lock.shield")
                            .font(.system(size: AppAppearance.scaled(13.5), weight: .medium))
                            .foregroundStyle(granted ? AppAppearance.onAccent : AppAppearance.muted)
                    }
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("完全磁盘访问"))
                        .font(.system(size: AppAppearance.bodyFontSize, weight: .medium))
                        .foregroundStyle(AppAppearance.text)
                    Text(permissions.accessState == .checking ? L("正在检查…") : (granted || reloadNeeded) ? L("已允许") : L("未允许"))
                        .font(.system(size: AppAppearance.controlFontSize))
                        .foregroundStyle(AppAppearance.muted)
                }
                Spacer(minLength: 12)
                if granted {
                    Menu(L("权限选项")) {
                        Button(L("检查权限")) { Task { await permissions.refresh() } }
                        Button(L("显示应用位置"), action: permissions.showApplication)
                        Button(L("重新载入权限")) { Task { await permissions.reload() } }
                    }.fixedSize().disabled(permissions.busy || permissions.indexing)
                } else {
                    Button(L("打开系统设置"), action: permissions.requestFullAccess)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, AppAppearance.scaled(10))

            if !granted {
                SettingsDivider()
                HStack(spacing: 8) {
                    Text(reloadNeeded ? L("权限已更新，请重新载入。") : L("权限操作"))
                        .font(.system(size: AppAppearance.controlFontSize))
                        .foregroundStyle(AppAppearance.muted)
                    Spacer(minLength: 12)
                    Button(L("显示应用位置"), action: permissions.showApplication)
                        .controlSize(.small)
                    Button(L("重新载入权限")) { Task { await permissions.reload() } }
                        .controlSize(.small)
                        .disabled(permissions.busy || permissions.indexing)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, AppAppearance.scaled(9))
            }
        }
    }
}

private struct RefreshIconButton: View {
    let loading: Bool
    let disabled: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Group {
            if loading {
                ProgressView().controlSize(.small)
            } else {
                Button(action: action) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: AppAppearance.scaled(12.5), weight: .medium))
                        .foregroundStyle(hovered && !disabled ? AppAppearance.text : AppAppearance.muted)
                        .frame(width: AppAppearance.scaled(26), height: AppAppearance.scaled(26))
                        .background(hovered && !disabled ? AppAppearance.separator : .clear, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(disabled)
                .opacity(disabled ? 0.4 : 1)
                .onHover { hovered = $0 }
                .help(L("更新索引"))
                .accessibilityLabel(L("更新索引"))
            }
        }
        .frame(width: AppAppearance.scaled(26), height: AppAppearance.scaled(26))
    }
}
