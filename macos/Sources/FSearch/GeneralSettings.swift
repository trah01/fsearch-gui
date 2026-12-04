import AppKit
import SwiftUI
import ServiceManagement
import Carbon

enum SearchHotKey: String, CaseIterable, Identifiable {
    case disabled, optionSpace, controlOptionSpace, commandShiftSpace
    var id: String { rawValue }
    var title: String {
        switch self {
        case .disabled: return L("关闭")
        case .optionSpace: return L("⌥ 空格")
        case .controlOptionSpace: return L("⌃ ⌥ 空格")
        case .commandShiftSpace: return L("⇧ ⌘ 空格")
        }
    }
    var modifiers: UInt32 {
        switch self {
        case .disabled: return 0
        case .optionSpace: return UInt32(optionKey)
        case .controlOptionSpace: return UInt32(controlKey | optionKey)
        case .commandShiftSpace: return UInt32(cmdKey | shiftKey)
        }
    }
}

/// Carbon hot keys work across apps without monitoring keyboard input or
/// requiring Accessibility permission. Registration failures keep the old key.
@MainActor
private final class GlobalSearchHotKey {
    static let shared = GlobalSearchHotKey()
    private var handler: EventHandlerRef?
    private var hotKey: EventHotKeyRef?
    var action: (() -> Void)?

    func register(_ choice: SearchHotKey) throws {
        if choice == .disabled {
            if let hotKey { UnregisterEventHotKey(hotKey) }
            hotKey = nil
            return
        }
        if handler == nil {
            var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            let status = InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                Task { @MainActor in GlobalSearchHotKey.shared.action?() }
                return noErr
            }, 1, &event, nil, &handler)
            guard status == noErr else { throw ClientError.message(L("无法启用全局快捷键，请重新打开应用后重试。")) }
        }
        var registered: EventHotKeyRef?
        let identifier = EventHotKeyID(signature: 0x46535243, id: 1)
        let status = RegisterEventHotKey(UInt32(kVK_Space), choice.modifiers, identifier, GetApplicationEventTarget(), 0, &registered)
        guard status == noErr else { throw ClientError.message(L("此快捷键已被占用，请选择其他组合。")) }
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = registered
    }
}

@MainActor
final class GeneralSettings: ObservableObject {
    static let shared = GeneralSettings()
    @Published private(set) var hotKey: SearchHotKey
    @Published private(set) var loginEnabled = false
    @Published private(set) var loginNeedsApproval = false
    @Published var error: String?
    @Published var quitWhenClosed: Bool {
        didSet { UserDefaults.standard.set(quitWhenClosed, forKey: "FSearch.quitWhenClosed") }
    }

    private init() {
        hotKey = SearchHotKey(rawValue: UserDefaults.standard.string(forKey: "FSearch.globalHotKey") ?? "") ?? .disabled
        quitWhenClosed = UserDefaults.standard.bool(forKey: "FSearch.quitWhenClosed")
    }

    func activate(action: @escaping () -> Void) {
        GlobalSearchHotKey.shared.action = action
        do { try GlobalSearchHotKey.shared.register(hotKey) }
        catch { self.error = error.localizedDescription }
    }

    func setHotKey(_ value: SearchHotKey) {
        guard value != hotKey else { return }
        do {
            try GlobalSearchHotKey.shared.register(value)
            hotKey = value
            UserDefaults.standard.set(value.rawValue, forKey: "FSearch.globalHotKey")
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    func refreshLoginStatus() {
        let status = SMAppService.mainApp.status
        let enabled = status == .enabled || status == .requiresApproval
        let needsApproval = status == .requiresApproval
        if loginEnabled != enabled { loginEnabled = enabled }
        if loginNeedsApproval != needsApproval { loginNeedsApproval = needsApproval }
    }

    func setLoginEnabled(_ value: Bool) {
        do {
            if value { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            error = nil
        } catch { self.error = L("无法修改登录启动设置：\(String(describing: error.localizedDescription))") }
        refreshLoginStatus()
    }
}

struct GeneralSettingsView: View {
    @ObservedObject private var language = LanguageSettings.shared
    @ObservedObject private var settings = GeneralSettings.shared
    @ObservedObject private var appearance = AppearanceSettings.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        SettingsPane {
            SettingsSection(L("启动与唤起")) {
                SettingsRow(L("全局搜索快捷键")) {
                    Picker(L("全局搜索快捷键"), selection: Binding(get: { settings.hotKey }, set: settings.setHotKey)) {
                        ForEach(SearchHotKey.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                SettingsDivider()
                SettingsRow(L("登录时启动")) {
                    Toggle(L("登录时启动"), isOn: Binding(get: { settings.loginEnabled }, set: settings.setLoginEnabled))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                if settings.loginNeedsApproval {
                    SettingsDivider()
                    HStack(spacing: 12) {
                        Text(L("请在系统设置中允许 FSearch 登录时启动。"))
                            .font(.system(size: AppAppearance.controlFontSize))
                            .foregroundStyle(AppAppearance.muted)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Button(L("打开系统设置")) { SMAppService.openSystemSettingsLoginItems() }
                            .controlSize(.small)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
            }
            SettingsSection(L("窗口")) {
                SettingsRow(L("关闭窗口后")) {
                    Picker(L("关闭窗口后"), selection: $settings.quitWhenClosed) {
                        Text(L("保持后台运行")).tag(false)
                        Text(L("退出应用")).tag(true)
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }
            if let error = settings.error {
                Text(error)
                    .font(.system(size: AppAppearance.controlFontSize))
                    .foregroundStyle(AppAppearance.destructive)
                    .padding(.horizontal, 4)
            }
        }
        .onAppear { settings.refreshLoginStatus() }
        .onChange(of: scenePhase) { phase in
            if phase == .active { settings.refreshLoginStatus() }
        }
    }
}
