import AppKit
import SwiftUI

struct AboutSettingsView: View {
    @ObservedObject private var language = LanguageSettings.shared
    @ObservedObject private var updater = AppUpdater.shared
    @ObservedObject private var appearance = AppearanceSettings.shared

    var body: some View {
        SettingsPane {
            SettingsGroupCard {
                HStack(spacing: 12) {
                    if let icon = NSApp.applicationIconImage {
                        Image(nsImage: icon)
                            .resizable()
                            .frame(width: AppAppearance.scaled(46), height: AppAppearance.scaled(46))
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("FSearch")
                            .font(.system(size: AppAppearance.titleFontSize, weight: .semibold))
                            .foregroundStyle(AppAppearance.text)
                        Text(L("版本 \(String(describing: AppInformation.version))"))
                            .font(.system(size: AppAppearance.controlFontSize))
                            .foregroundStyle(AppAppearance.muted)
                    }
                    Spacer(minLength: 12)
                    if updater.isBusy {
                        ProgressView().controlSize(.small)
                    }
                    Button(L("检查更新…"), action: updater.checkForUpdates)
                        .disabled(!updater.canCheckForUpdates)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)

                if let status = updater.status {
                    SettingsDivider()
                    HStack(spacing: 12) {
                        Text(status)
                            .font(.system(size: AppAppearance.controlFontSize))
                            .foregroundStyle(AppAppearance.muted)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        if updater.hasUpdateAction {
                            Button(updater.actionTitle, action: updater.performUpdateAction)
                                .controlSize(.small)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(L("软件更新"))
                    .font(.system(size: AppAppearance.sectionFontSize, weight: .semibold))
                    .foregroundStyle(AppAppearance.muted)
                    .padding(.leading, 4)
                SettingsGroupCard {
                    SettingsRow(L("自动检查更新")) {
                        Toggle(L("自动检查更新"), isOn: $updater.automaticallyChecksForUpdates)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .disabled(!updater.isConfigured)
                    }
                    SettingsDivider()
                    SettingsRow(L("自动下载更新")) {
                        Toggle(L("自动下载更新"), isOn: $updater.automaticallyDownloadsUpdates)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .disabled(!updater.isConfigured || !updater.automaticallyChecksForUpdates)
                    }
                }
                if updater.isConfigured {
                    SettingsNote(L("更新在应用内下载并校验，安装后重新启动即可使用新版本。"))
                } else {
                    HStack(spacing: 8) {
                        SettingsNote(L("此构建暂不支持自动更新，可前往 GitHub 下载新版本。"))
                        Spacer(minLength: 8)
                        Link(L("下载更新"), destination: AppInformation.releasesURL)
                            .font(.system(size: AppAppearance.captionFontSize))
                    }
                }
            }

            SettingsSection(
                L("项目信息"),
                footer: L("基于 Noah Dunnagan 的 fsearch 开发，感谢原作者及贡献者。")
            ) {
                SettingsRow(L("项目主页")) {
                    externalLink("trah01/fsearch-gui", destination: AppInformation.projectURL)
                }
                SettingsDivider()
                SettingsRow(L("原项目")) {
                    externalLink("noahdunnagan/fsearch", destination: AppInformation.upstreamURL)
                }
                SettingsDivider()
                SettingsRow(L("开源许可")) {
                    Text("MIT")
                        .font(.system(size: AppAppearance.controlFontSize))
                        .foregroundStyle(AppAppearance.muted)
                }
            }
        }
    }

    private func externalLink(_ title: String, destination: URL) -> some View {
        Link(destination: destination) {
            HStack(spacing: 4) {
                Text(title).font(.system(size: AppAppearance.controlFontSize))
                Image(systemName: "arrow.up.forward").font(.system(size: AppAppearance.scaled(10), weight: .semibold))
            }
        }
    }
}
