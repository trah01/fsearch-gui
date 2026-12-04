import AppKit
import Darwin
import SwiftUI

enum FullDiskAccessState: Equatable {
    case checking
    case granted
    case missingPermission
    case reloadRequired
}

extension StoragePermissions {
    var needsFullAccessReminder: Bool {
        accessState == .missingPermission || accessState == .reloadRequired
    }

    nonisolated static func checkAppFullDiskAccess() -> Bool {
        if ProcessInfo.processInfo.environment["FSEARCH_RESTRICT"] != nil { return false }
        let fd = Darwin.open("/Library/Application Support/com.apple.TCC/TCC.db", O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { return false }
        Darwin.close(fd)
        return true
    }

    nonisolated static func defaultGatedPaths(home: String = NSHomeDirectory()) -> [String] {
        let base = home.hasSuffix("/") ? String(home.dropLast()) : home
        return [
            "Desktop", "Documents", "Downloads", "Library/Mobile Documents", "Library/Containers",
            "Library/Group Containers", "Library/CloudStorage", "Pictures/Photos Library.photoslibrary",
            "Music/Music", "Movies/TV"
        ].map { "\(base)/\($0)" }
    }

    func isProtectedScope(_ rawScope: String) -> Bool {
        var text = rawScope.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.count >= 2, let quote = text.first, (quote == "\"" || quote == "'"), text.last == quote {
            text = String(text.dropFirst().dropLast())
        }
        guard !text.isEmpty else { return false }
        let path = ((text as NSString).expandingTildeInPath as NSString).standardizingPath
        if path == (NSHomeDirectory() as NSString).appendingPathComponent("Library") { return true }
        return gatedPaths.contains { path == $0 || path.hasPrefix($0 + "/") }
    }
}

struct FullDiskAccessBanner: View {
    @ObservedObject private var language = LanguageSettings.shared
    @ObservedObject var permissions: StoragePermissions
    @ObservedObject private var appearance = AppearanceSettings.shared
    let isProtectedScope: Bool
    let onDismiss: () -> Void
    @State private var dismissHovered = false

    private var isReloadRequired: Bool { permissions.accessState == .reloadRequired }

    private var message: String {
        if isReloadRequired {
            return L("已开启“完全磁盘访问权限”，请重新载入权限以索引受保护文件夹。")
        }
        if isProtectedScope {
            return L("当前位置受系统保护，需开启“完全磁盘访问权限”才能读取其中的文件。")
        }
        return L("未开启“完全磁盘访问权限”，桌面、文稿、下载及微信等应用容器中的文件无法读取。")
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: isReloadRequired ? "arrow.clockwise.circle" : "lock.shield")
                .font(.system(size: AppAppearance.scaled(13.5), weight: .medium))
                .foregroundStyle(isReloadRequired ? AppAppearance.accent : AppAppearance.warning)
                .frame(width: AppAppearance.scaled(18))
                .accessibilityHidden(true)
            Text(message)
                .font(.system(size: AppAppearance.controlFontSize))
                .foregroundStyle(AppAppearance.text)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            actionButton
                .fixedSize()
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: AppAppearance.scaled(10.5), weight: .semibold))
                    .foregroundStyle(dismissHovered ? AppAppearance.text : AppAppearance.muted)
                    .frame(width: AppAppearance.scaled(24), height: AppAppearance.scaled(24))
                    .background(
                        dismissHovered ? AppAppearance.controlHover : Color.clear,
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            .onHover { dismissHovered = $0 }
            .help(L("关闭提醒"))
            .accessibilityLabel(L("关闭提醒"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, AppAppearance.scaled(7))
        .frame(minHeight: AppAppearance.filterBarHeight)
        .background(AppAppearance.settingsGroup)
    }

    @ViewBuilder
    private var actionButton: some View {
        if isReloadRequired {
            Button {
                Task { await permissions.reload() }
            } label: {
                if permissions.busy {
                    HStack(spacing: 5) {
                        ProgressView().controlSize(.mini)
                        Text(L("正在重新载入…"))
                    }
                } else {
                    Text(L("重新载入权限"))
                }
            }
            .buttonStyle(FilterChipButtonStyle(active: true))
            .disabled(permissions.busy || permissions.indexing)
        } else {
            Button(L("打开系统设置"), action: permissions.requestFullAccess)
                .buttonStyle(FilterChipButtonStyle(active: true))
        }
    }
}

struct FullDiskAccessEmptyHint: View {
    @ObservedObject private var language = LanguageSettings.shared
    @ObservedObject var permissions: StoragePermissions
    @ObservedObject private var appearance = AppearanceSettings.shared

    private var isReloadRequired: Bool { permissions.accessState == .reloadRequired }

    var body: some View {
        VStack(spacing: 10) {
            Text(isReloadRequired
                ? L("已开启“完全磁盘访问权限”，请重新载入权限以索引受保护文件夹。")
                : L("未开启“完全磁盘访问权限”，桌面、文稿、下载及微信等应用容器中的文件无法读取。"))
                .font(.system(size: AppAppearance.captionFontSize))
                .foregroundStyle(AppAppearance.muted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if isReloadRequired {
                Button(permissions.busy ? L("正在重新载入…") : L("重新载入权限")) {
                    Task { await permissions.reload() }
                }
                .buttonStyle(FilterChipButtonStyle(active: true))
                .disabled(permissions.busy || permissions.indexing)
            } else {
                Button(L("打开系统设置"), action: permissions.requestFullAccess)
                    .buttonStyle(FilterChipButtonStyle())
            }
        }
        .padding(12)
        .frame(maxWidth: 360)
        .floatingSurface(radius: AppAppearance.cardCorner)
    }
}
