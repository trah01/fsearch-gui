import AppKit
import Darwin
import SwiftUI
import UniformTypeIdentifiers

struct OpenWithApp: Identifiable, Sendable {
    let url: URL
    let name: String
    let isDefault: Bool
    var id: String { url.path }

    @MainActor
    var icon: NSImage {
        let image = NSWorkspace.shared.icon(forFile: url.path)
        let sized = (image.copy() as? NSImage) ?? image
        sized.size = NSSize(width: 16, height: 16)
        return sized
    }
}

@MainActor
enum FileActions {
    static func openWithApps(for hit: SearchHit) -> [OpenWithApp] {
        let fileURL = hit.fileURL
        let workspace = NSWorkspace.shared
        let defaultURL = workspace.urlForApplication(toOpen: fileURL)?.standardizedFileURL
        var candidates = workspace.urlsForApplications(toOpen: fileURL).map(\.standardizedFileURL)
        if let defaultURL, !candidates.contains(defaultURL) {
            candidates.insert(defaultURL, at: 0)
        }

        var seenPaths = Set<String>()
        var uniqueURLs: [URL] = []
        for url in candidates where seenPaths.insert(url.path).inserted {
            uniqueURLs.append(url)
        }

        let baseNames = uniqueURLs.map { displayName(for: $0) }
        var nameCounts: [String: Int] = [:]
        for name in baseNames { nameCounts[name, default: 0] += 1 }

        let apps = zip(uniqueURLs, baseNames).map { url, baseName in
            let label: String
            if nameCounts[baseName, default: 0] > 1, let version = shortVersion(for: url) {
                label = "\(baseName) (\(version))"
            } else {
                label = baseName
            }
            return OpenWithApp(url: url, name: label, isDefault: url == defaultURL)
        }

        return apps.sorted { lhs, rhs in
            if lhs.isDefault != rhs.isDefault { return lhs.isDefault }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    static func makeOpenWithMenu(for hit: SearchHit, model: SearchModel) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        populateOpenWithMenu(menu, for: hit, model: model)
        return menu
    }

    static func populateOpenWithMenu(_ menu: NSMenu, for hit: SearchHit?, model: SearchModel) {
        menu.removeAllItems()
        menu.autoenablesItems = false
        guard let hit else { return }

        let apps = openWithApps(for: hit)
        let defaultApp = apps.first(where: \.isDefault)
        let otherApps = apps.filter { !$0.isDefault }

        if let defaultApp {
            let item = ClosureMenuItem(title: L("\(defaultApp.name)（默认）")) {
                model.open(hit, with: defaultApp.url)
            }
            item.image = defaultApp.icon
            menu.addItem(item)
            if !otherApps.isEmpty { menu.addItem(.separator()) }
        }

        for app in otherApps {
            let item = ClosureMenuItem(title: app.name) {
                model.open(hit, with: app.url)
            }
            item.image = app.icon
            menu.addItem(item)
        }

        if apps.isEmpty {
            let empty = NSMenuItem(title: L("无可用应用程序"), action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        }

        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(title: L("其他…")) {
            model.openWithOtherApp(hit)
        })
    }

    static func open(_ hit: SearchHit, with applicationURL: URL, onError: @escaping @MainActor (String) -> Void) {
        NSWorkspace.shared.open([hit.fileURL], withApplicationAt: applicationURL,
                                configuration: NSWorkspace.OpenConfiguration()) { _, error in
            guard error != nil else { return }
            Task { @MainActor in
                onError(L("无法使用所选应用程序打开文件，请确认文件仍在原位置且应用可用。"))
            }
        }
    }

    static func chooseApplicationAndOpen(_ hit: SearchHit, onError: @escaping @MainActor (String) -> Void) {
        let panel = NSOpenPanel()
        panel.title = L("选择应用程序")
        panel.prompt = L("打开")
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        guard panel.runModal() == .OK, let appURL = panel.url else { return }
        open(hit, with: appURL, onError: onError)
    }

    static func confirmMoveToTrash(_ hit: SearchHit) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L("确定要将“\(hit.name)”移到废纸篓吗？")
        alert.informativeText = hit.path
        let confirm = alert.addButton(withTitle: L("移到废纸篓"))
        confirm.hasDestructiveAction = true
        alert.addButton(withTitle: L("取消"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    static func confirmDeletePermanently(_ hit: SearchHit) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = L("确定要立即删除“\(hit.name)”吗？")
        alert.informativeText = L("此项目将被立即删除，无法撤销。\n\(hit.path)")
        let confirm = alert.addButton(withTitle: L("立即删除"))
        confirm.hasDestructiveAction = true
        alert.addButton(withTitle: L("取消"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    static func existsOnDisk(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0
    }

    static func moveToTrash(_ hit: SearchHit) async throws {
        guard existsOnDisk(hit.path) else { return }
        let fileURL = hit.fileURL
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            NSWorkspace.shared.recycle([fileURL]) { _, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            }
        }
    }

    static func deletePermanently(_ hit: SearchHit) async throws {
        guard existsOnDisk(hit.path) else { return }
        let fileURL = hit.fileURL
        try await Task.detached(priority: .userInitiated) {
            try FileManager.default.removeItem(at: fileURL)
        }.value
    }

    private static func displayName(for appURL: URL) -> String {
        let raw = FileManager.default.displayName(atPath: appURL.path)
        return raw.hasSuffix(".app") ? String(raw.dropLast(4)) : raw
    }

    private static func shortVersion(for appURL: URL) -> String? {
        guard let bundle = Bundle(url: appURL) else { return nil }
        return (bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String)
    }
}

struct OpenWithContextSubmenu: View {
    let hit: SearchHit
    let model: SearchModel

    var body: some View {
        let apps = FileActions.openWithApps(for: hit)
        let defaultApp = apps.first(where: \.isDefault)
        let otherApps = apps.filter { !$0.isDefault }

        Menu(L("打开方式")) {
            if let defaultApp {
                Button { model.open(hit, with: defaultApp.url) } label: {
                    Label { Text(L("\(defaultApp.name)（默认）")) } icon: { Image(nsImage: defaultApp.icon) }
                }
                if !otherApps.isEmpty { Divider() }
            }
            ForEach(otherApps) { app in
                Button { model.open(hit, with: app.url) } label: {
                    Label { Text(app.name) } icon: { Image(nsImage: app.icon) }
                }
            }
            if apps.isEmpty {
                Text(L("无可用应用程序"))
            }
            Divider()
            Button(L("其他…")) { model.openWithOtherApp(hit) }
        }
    }
}
