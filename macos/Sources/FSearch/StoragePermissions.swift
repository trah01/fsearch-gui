import AppKit
import SwiftUI

extension Notification.Name {
    static let searchEngineReloaded = Notification.Name("FSearch.searchEngineReloaded")
    static let focusSearchField = Notification.Name("FSearch.focusSearchField")
}

struct StorageVolume: Identifiable, Equatable {
    let name: String
    let path: String
    let readable: Bool?
    let included: Bool
    let enabled: Bool
    let building: Bool
    let entries: Int?
    let updated: Date?
    let error: String?
    var id: String { path }
    var isCustomMount: Bool { !path.hasPrefix("/Volumes/") }

    var displayPath: String {
        let home = NSHomeDirectory()
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }

    var summary: String {
        if building { return L("正在重建索引…") }
        if readable == false { return L("无法读取") }
        var parts: [String] = []
        if enabled {
            parts.append(L("已建立索引"))
        } else if included {
            parts.append(L("已关闭"))
        } else {
            parts.append(readable == true ? L("未建立索引") : L("未授权"))
        }
        if let entries, included {
            parts.append(L("\(String(describing: entries.formatted())) 项"))
        }
        if let updated, included {
            parts.append(updated.formatted(date: .numeric, time: .shortened))
        }
        return parts.joined(separator: " · ")
    }
}

@MainActor
final class StoragePermissions: ObservableObject {
    @Published var fullAccess: Bool?
    @Published var activeAccess = false
    @Published private(set) var appFullAccess = StoragePermissions.checkAppFullDiskAccess()
    @Published private(set) var gatedPaths: [String] = StoragePermissions.defaultGatedPaths()
    @Published var volumes: [StorageVolume] = []
    @Published var busy = false
    @Published var pendingVolumes = Set<String>()
    @Published var internalBuilding = false
    @Published var internalCompleted: Date?
    @Published var internalError: String?
    @Published var internalEntries: Int?
    @Published var internalUpdated: Date?
    @Published private(set) var automatic = true
    /// The engine's own setting: false until it answers with one (an older engine).
    @Published private(set) var automaticActive = false
    @Published private(set) var excludedFolders: [String] = []
    @Published private(set) var volumeAliases: [String: String] = [:]
    @Published private(set) var supportsSettings = false
    @Published var error: String?
    private let client: SearchClient
    private let bookmarkKey = "FSearch.storageAccessBookmarks"
    private let aliasKey = "FSearch.volumeAliases"
    private var authorizedPaths = Set<String>()
    private var scopedURLs: [String: URL] = [:]
    private var refreshing = false
    private var reloadAttemptedWithAppAccess = false
    private var postReloadPollTask: Task<Void, Never>?
    var indexing: Bool { internalBuilding || volumes.contains { $0.building } }
    var needsPolling: Bool { indexing || (fullAccess != nil && internalUpdated == nil) }
    var iCloudAvailable: Bool { FileManager.default.fileExists(atPath: SearchModel.cloudPath) }
    var iCloudEnabled: Bool { iCloudAvailable && !excludedFolders.contains(SearchModel.cloudPath) }
    var visibleExcludedFolders: [String] { excludedFolders.filter { $0 != SearchModel.cloudPath } }

    var accessState: FullDiskAccessState {
        guard let fullAccess else { return .checking }
        if appFullAccess && fullAccess && activeAccess { return .granted }
        if appFullAccess && (!fullAccess || !activeAccess) && !reloadAttemptedWithAppAccess { return .reloadRequired }
        return .missingPermission
    }

    init(client: SearchClient = SearchClient()) {
        self.client = client
        self.volumeAliases = UserDefaults.standard.dictionary(forKey: aliasKey) as? [String: String] ?? [:]
        let bookmarks = UserDefaults.standard.dictionary(forKey: bookmarkKey) as? [String: Data] ?? [:]
        for data in bookmarks.values {
            var stale = false
            let scoped = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI, .withoutMounting], relativeTo: nil, bookmarkDataIsStale: &stale)
            let resolved = scoped ?? (try? URL(resolvingBookmarkData: data, options: [.withoutUI, .withoutMounting], relativeTo: nil, bookmarkDataIsStale: &stale))
            if let url = resolved {
                authorizedPaths.insert(url.standardizedFileURL.path)
                if url.startAccessingSecurityScopedResource() { scopedURLs[url.path] = url }
            }
        }
    }

    private func set<Value: Equatable>(_ keyPath: ReferenceWritableKeyPath<StoragePermissions, Value>, to value: Value) {
        if self[keyPath: keyPath] != value { self[keyPath: keyPath] = value }
    }

    func refresh(verifyAccess: Bool = true, interactive: Bool = true) async {
        guard !busy, !refreshing else { return }
        refreshing = true
        if interactive {
            busy = true
            set(\.error, to: nil)
        }
        let wasIndexing = indexing
        defer {
            refreshing = false
            if interactive { busy = false }
        }
        await readStatus(verifyAccess: verifyAccess, recheckReadable: interactive, reportError: interactive || fullAccess == nil)
        if wasIndexing && !indexing {
            NotificationCenter.default.post(name: .searchEngineReloaded, object: nil)
        }
    }

    private func checked(_ request: [String: Any]) async throws -> [String: Any] {
        let response = try await client.request(request)
        guard response["ok"] as? Bool == true else {
            throw ClientError.message(response["error"] as? String ?? L("操作失败，请重试。"))
        }
        return response
    }

    private func readStatus(verifyAccess: Bool = false, recheckReadable: Bool = false, reportError: Bool = true) async {
        let currentAppAccess = Self.checkAppFullDiskAccess()
        set(\.appFullAccess, to: currentAppAccess)
        do {
            let response = try await checked(["op": "storage"])
            let newFullAccess = response["full_disk_access"] as? Bool
            let newActiveAccess = response["active_full_disk_access"] as? Bool ?? false
            if !currentAppAccess || (newFullAccess == true && newActiveAccess) { reloadAttemptedWithAppAccess = false }
            let internalIndex = response["internal"] as? [String: Any] ?? [:]
            let automaticValue = internalIndex["automatic"] as? Bool
            let settings = response["settings"] as? [String: Any]
            var rows: [StorageVolume] = []
            for value in response["volumes"] as? [[String: Any]] ?? [] {
                guard let path = value["path"] as? String else { continue }
                let name = Self.resolveVolumeName(value["name"] as? String, path: path)
                var readable = value["readable"] as? Bool
                let shouldCheck = verifyAccess && (authorizedPaths.contains(path) || newActiveAccess) && (recheckReadable || readable != true)
                if shouldCheck {
                    do {
                        _ = try await checked(["op": "storage-access", "path": path])
                        readable = true
                    } catch { readable = false }
                }
                let included = value["included"] as? Bool ?? false
                let enabled = value["enabled"] as? Bool ?? included
                rows.append(StorageVolume(name: name, path: path, readable: readable,
                    included: included, enabled: enabled,
                    building: value["building"] as? Bool ?? false,
                    entries: value["entries"] as? Int,
                    updated: (value["indexed_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) },
                    error: value["error"] as? String))
            }
            set(\.fullAccess, to: newFullAccess)
            set(\.activeAccess, to: newActiveAccess)
            if let gated = response["gated_paths"] as? [String], !gated.isEmpty { set(\.gatedPaths, to: gated) }
            set(\.internalBuilding, to: internalIndex["building"] as? Bool ?? false)
            set(\.internalError, to: internalIndex["error"] as? String)
            set(\.internalEntries, to: internalIndex["entries"] as? Int)
            set(\.internalUpdated, to: (internalIndex["updated_at"] as? NSNumber).flatMap { $0.doubleValue > 0 ? Date(timeIntervalSince1970: $0.doubleValue) : nil })
            set(\.internalCompleted, to: (internalIndex["indexed_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) })
            set(\.automaticActive, to: automaticValue != nil)
            if let automaticValue { set(\.automatic, to: automaticValue) }
            set(\.supportsSettings, to: settings != nil)
            if let excluded = settings?["excluded"] as? [String] { set(\.excludedFolders, to: excluded) }
            set(\.volumes, to: rows)
            set(\.error, to: nil)
        } catch {
            if !currentAppAccess && fullAccess == nil { set(\.fullAccess, to: false) }
            if reportError { set(\.error, to: error.localizedDescription) }
        }
    }

    private static func resolveVolumeName(_ reported: String?, path: String) -> String {
        let fallback = (path as NSString).lastPathComponent
        if let reported, !reported.isEmpty, reported != fallback { return reported }
        let keys: Set<URLResourceKey> = [.volumeLocalizedNameKey, .volumeNameKey]
        if let values = try? URL(fileURLWithPath: path).resourceValues(forKeys: keys),
           let localized = values.volumeLocalizedName ?? values.volumeName, !localized.isEmpty {
            return localized
        }
        return (reported?.isEmpty == false ? reported! : fallback)
    }

    func reload() async {
        guard !busy, !indexing else { return }
        let wasInactive = !activeAccess
        let previousEntries = internalEntries ?? 0
        busy = true
        set(\.error, to: nil)
        defer { busy = false }
        do {
            try await client.restartEngine()
            await readStatus(verifyAccess: true)
            if appFullAccess && (fullAccess != true || !activeAccess) { reloadAttemptedWithAppAccess = true }
            NotificationCenter.default.post(name: .searchEngineReloaded, object: nil)
            if wasInactive && activeAccess { schedulePostReloadRefresh(previousEntries: previousEntries) }
        } catch { set(\.error, to: error.localizedDescription) }
    }

    private func schedulePostReloadRefresh(previousEntries: Int) {
        postReloadPollTask?.cancel()
        postReloadPollTask = Task { [weak self] in
            var seen = previousEntries
            for seconds in [1 as UInt64, 2, 3] {
                try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
                guard let self, !Task.isCancelled else { return }
                await self.refresh(verifyAccess: false, interactive: false)
                if let current = self.internalEntries, current != seen {
                    seen = current
                    NotificationCenter.default.post(name: .searchEngineReloaded, object: nil)
                }
            }
        }
    }

    func setVolumeEnabled(_ volume: StorageVolume, enabled: Bool) {
        guard !busy, !pendingVolumes.contains(volume.path), !volume.building else { return }
        if enabled && volume.readable != true {
            requestVolumeAccess(volume, rebuildAfter: true)
            return
        }
        pendingVolumes.insert(volume.path)
        set(\.error, to: nil)
        Task {
            defer { pendingVolumes.remove(volume.path) }
            do {
                let reply = try await checked(["op": "volume-enabled", "path": volume.path, "enabled": enabled])
                await readStatus()
                if reply["building"] as? Bool != true {
                    NotificationCenter.default.post(name: .searchEngineReloaded, object: nil)
                }
            } catch { set(\.error, to: error.localizedDescription) }
        }
    }

    func refreshVolume(_ volume: StorageVolume) {
        guard !busy, !pendingVolumes.contains(volume.path), !volume.building else { return }
        if volume.readable != true {
            requestVolumeAccess(volume, rebuildAfter: true)
            return
        }
        Task { await rebuild(volume) }
    }

    func requestVolumeAccess(_ volume: StorageVolume, rebuildAfter: Bool = false) {
        guard !busy, !pendingVolumes.contains(volume.path) else { return }
        let panel = NSOpenPanel()
        panel.title = L("允许访问磁盘“\(String(describing: volume.name))”")
        panel.message = L("请选择此磁盘的根目录，以允许 FSearch 读取其中的文件。")
        panel.directoryURL = URL(fileURLWithPath: volume.path)
        panel.showsHiddenFiles = volume.isCustomMount
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = L("允许访问")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let selectedPath = url.standardizedFileURL.path
        let resolvedMatch = url.standardizedFileURL.resolvingSymlinksInPath().path
            == URL(fileURLWithPath: volume.path).resolvingSymlinksInPath().path
        guard selectedPath == volume.path || resolvedMatch else {
            set(\.error, to: L("请选择磁盘“\(String(describing: volume.name))”的根目录。"))
            return
        }
        do {
            if scopedURLs[volume.path] == nil, url.startAccessingSecurityScopedResource() { scopedURLs[volume.path] = url }
            let scoped = try? url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess], includingResourceValuesForKeys: nil, relativeTo: nil)
            let data = try scoped ?? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
            var bookmarks = UserDefaults.standard.dictionary(forKey: bookmarkKey) as? [String: Data] ?? [:]
            bookmarks[volume.path] = data
            UserDefaults.standard.set(bookmarks, forKey: bookmarkKey)
            authorizedPaths.insert(volume.path)
        } catch { set(\.error, to: error.localizedDescription); return }
        pendingVolumes.insert(volume.path)
        set(\.error, to: nil)
        Task {
            defer { pendingVolumes.remove(volume.path) }
            do {
                _ = try await checked(["op": "storage-access", "path": volume.path])
                if rebuildAfter {
                    _ = try await checked(["op": "rebuild-index", "target": "external", "path": volume.path])
                }
                await readStatus()
            } catch { set(\.error, to: error.localizedDescription) }
        }
    }

    func rebuild(_ volume: StorageVolume? = nil) async {
        let key = volume?.path ?? "/"
        guard !busy, !pendingVolumes.contains(key) else { return }
        pendingVolumes.insert(key)
        set(\.error, to: nil)
        defer { pendingVolumes.remove(key) }
        var request: [String: Any] = ["op": "rebuild-index", "target": volume == nil ? "internal" : "external"]
        if let volume { request["path"] = volume.path }
        do {
            _ = try await checked(request)
            await readStatus()
            if !indexing { NotificationCenter.default.post(name: .searchEngineReloaded, object: nil) }
        } catch { set(\.error, to: error.localizedDescription) }
    }

    func requestFullAccess() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") else { return }
        NSWorkspace.shared.open(url)
    }

    func displayName(for volume: StorageVolume) -> String {
        if let alias = volumeAliases[volume.path], !alias.isEmpty { return alias }
        return volume.name
    }

    func displayName(forScope path: String) -> String {
        if path.isEmpty { return L("这台 Mac") }
        if path == SearchModel.cloudPath { return L("iCloud 云盘") }
        if let alias = volumeAliases[path], !alias.isEmpty { return alias }
        if let volume = volumes.first(where: { $0.path == path }) { return volume.name }
        return (path as NSString).lastPathComponent
    }

    func hasAlias(for volume: StorageVolume) -> Bool {
        if let alias = volumeAliases[volume.path], !alias.isEmpty { return true }
        return false
    }

    func setAlias(_ alias: String?, for volume: StorageVolume) {
        let trimmed = alias?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var updated = volumeAliases
        if trimmed.isEmpty || trimmed == volume.name {
            updated.removeValue(forKey: volume.path)
        } else {
            updated[volume.path] = trimmed
        }
        guard updated != volumeAliases else { return }
        volumeAliases = updated
        UserDefaults.standard.set(updated, forKey: aliasKey)
    }

    func promptAlias(for volume: StorageVolume) {
        let alert = NSAlert()
        alert.messageText = L("设置别名")
        alert.informativeText = volume.name
        alert.addButton(withTitle: L("好"))
        alert.addButton(withTitle: L("取消"))
        let hadAlias = hasAlias(for: volume)
        if hadAlias {
            alert.addButton(withTitle: L("恢复原名"))
        }
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.placeholderString = volume.name
        field.stringValue = volumeAliases[volume.path] ?? ""
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        alert.accessoryView = field
        alert.layout()
        alert.window.initialFirstResponder = field
        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            setAlias(field.stringValue, for: volume)
        } else if hadAlias && response == .alertThirdButtonReturn {
            setAlias(nil, for: volume)
        }
    }

    func showApplication() { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }

    func setAutomatic(_ enabled: Bool) { updateSettings(automatic: enabled, excluded: excludedFolders) }

    func setICloudEnabled(_ enabled: Bool) {
        let path = SearchModel.cloudPath
        guard !busy, supportsSettings, !pendingVolumes.contains(path) else { return }
        let nextExcluded = enabled
            ? excludedFolders.filter { $0 != path }
            : Array(Set(excludedFolders + [path])).sorted()
        guard nextExcluded != excludedFolders else { return }
        pendingVolumes.insert(path)
        set(\.error, to: nil)
        Task {
            defer { pendingVolumes.remove(path) }
            do {
                _ = try await checked(["op": "index-settings", "settings": ["automatic": automatic, "excluded": nextExcluded]])
                await readStatus()
                NotificationCenter.default.post(name: .searchEngineReloaded, object: nil)
            } catch { set(\.error, to: error.localizedDescription) }
        }
    }

    func addExcludedFolders() {
        let panel = NSOpenPanel()
        panel.title = L("排除文件夹")
        panel.prompt = L("排除")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = false
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        let paths = panel.urls.map { $0.standardizedFileURL.path }
        updateSettings(automatic: automatic, excluded: Array(Set(excludedFolders + paths)).sorted())
    }

    func removeExcludedFolder(_ path: String) {
        updateSettings(automatic: automatic, excluded: excludedFolders.filter { $0 != path })
    }

    private func updateSettings(automatic: Bool, excluded: [String]) {
        guard !busy, supportsSettings else { return }
        busy = true
        set(\.error, to: nil)
        Task {
            defer { busy = false }
            do {
                _ = try await checked(["op": "index-settings", "settings": ["automatic": automatic, "excluded": excluded]])
                await readStatus()
                NotificationCenter.default.post(name: .searchEngineReloaded, object: nil)
            } catch { set(\.error, to: error.localizedDescription) }
        }
    }
}
