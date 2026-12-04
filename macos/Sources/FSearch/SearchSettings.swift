import AppKit
import SwiftUI

enum ResultLoadingMode: String, CaseIterable, Identifiable {
    case onDemand = "on-demand", full = "full"
    var id: String { rawValue }
    var title: String { self == .onDemand ? L("滚动时继续加载") : L("一次加载全部") }
}

final class SearchSettings: ObservableObject {
    static let shared = SearchSettings()
    private static let modeKey = "FSearch.resultLoadingMode"
    private static let sortColumnKey = "FSearch.default.sortColumn"
    private static let sortAscendingKey = "FSearch.default.sortAscending"
    static let sortColumns: [ResultColumn] = [.name, .kind, .size, .modified]

    @Published var loadingMode: ResultLoadingMode {
        didSet { UserDefaults.standard.set(loadingMode.rawValue, forKey: Self.modeKey) }
    }
    @Published var defaultScope: String {
        didSet { UserDefaults.standard.set(defaultScope, forKey: "FSearch.default.scope") }
    }
    /// The sort used by every new search and restored on the next launch.
    /// Header clicks and the sort menu write here too, so the choice sticks.
    @Published private(set) var sort: ResultSort? {
        didSet {
            let defaults = UserDefaults.standard
            defaults.set(sort?.column.rawValue ?? "", forKey: Self.sortColumnKey)
            defaults.set(sort?.ascending ?? true, forKey: Self.sortAscendingKey)
        }
    }
    @Published var directoriesFirst: Bool {
        didSet { UserDefaults.standard.set(directoriesFirst, forKey: "FSearch.default.directoriesFirst") }
    }
    @Published var rememberFilters: Bool {
        didSet { UserDefaults.standard.set(rememberFilters, forKey: "FSearch.rememberFilters") }
    }

    private init() {
        let defaults = UserDefaults.standard
        loadingMode = ResultLoadingMode(rawValue: defaults.string(forKey: Self.modeKey) ?? "") ?? .onDemand
        defaultScope = defaults.string(forKey: "FSearch.default.scope") ?? ""
        directoriesFirst = defaults.bool(forKey: "FSearch.default.directoriesFirst")
        rememberFilters = defaults.bool(forKey: "FSearch.rememberFilters")
        sort = Self.loadSort(defaults)
    }

    func setSort(_ value: ResultSort?) {
        guard sort != value else { return }
        sort = value
    }

    /// Newest/largest first by default; names and kinds read naturally ascending.
    static func defaultAscending(for column: ResultColumn) -> Bool {
        switch column {
        case .size, .modified, .created: return false
        default: return true
        }
    }

    private static func loadSort(_ defaults: UserDefaults) -> ResultSort? {
        let sort: ResultSort?
        if defaults.object(forKey: sortColumnKey) != nil {
            let raw = defaults.string(forKey: sortColumnKey) ?? ""
            sort = ResultColumn(rawValue: raw).map {
                ResultSort(column: $0, ascending: defaults.object(forKey: sortAscendingKey) as? Bool ?? defaultAscending(for: $0))
            }
        } else if defaults.bool(forKey: "FSearch.rememberFilters"),
                  let saved = defaults.dictionary(forKey: "FSearch.savedFilters"),
                  let raw = saved["sort"] as? String {
            // Carry over the sort saved by the previous "remember filters" option.
            sort = ResultColumn(rawValue: raw).map {
                ResultSort(column: $0, ascending: saved["ascending"] as? Bool ?? true)
            }
        } else {
            switch defaults.string(forKey: "FSearch.default.sort") {
            case "name": sort = ResultSort(column: .name, ascending: true)
            case "modified": sort = ResultSort(column: .modified, ascending: false)
            case "size": sort = ResultSort(column: .size, ascending: false)
            default: sort = nil
            }
        }
        defaults.set(sort?.column.rawValue ?? "", forKey: sortColumnKey)
        defaults.set(sort?.ascending ?? true, forKey: sortAscendingKey)
        return sort
    }

    func chooseDefaultFolder() {
        let panel = NSOpenPanel()
        panel.title = L("默认搜索位置")
        panel.prompt = L("选择")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = false
        if panel.runModal() == .OK, let url = panel.url { defaultScope = url.path }
    }
}

struct SearchSettingsView: View {
    @ObservedObject private var language = LanguageSettings.shared
    @ObservedObject private var settings = SearchSettings.shared
    @ObservedObject private var appearance = AppearanceSettings.shared

    var body: some View {
        SettingsPane {
            SettingsSection(
                L("默认搜索"),
                footer: L("新搜索和下次打开时使用此排序；点击结果列表的表头或工具栏排序按钮也会同步更新。")
            ) {
                SettingsRow(L("默认搜索位置")) {
                    HStack(spacing: 8) {
                        Text(settings.defaultScope.isEmpty ? L("这台 Mac") : (settings.defaultScope as NSString).lastPathComponent)
                            .font(.system(size: AppAppearance.controlFontSize))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(AppAppearance.muted)
                            .help(settings.defaultScope)
                        Menu(L("更改…")) {
                            Button(L("这台 Mac")) { settings.defaultScope = "" }
                            Button(L("选择文件夹…"), action: settings.chooseDefaultFolder)
                        }
                        .fixedSize()
                    }
                }
                SettingsDivider()
                SettingsRow(L("默认排序")) {
                    HStack(spacing: 6) {
                        Picker(L("默认排序"), selection: sortColumn) {
                            Text(L("相关性")).tag(ResultColumn?.none)
                            ForEach(SearchSettings.sortColumns, id: \.self) { column in
                                Text(column.title).tag(ResultColumn?.some(column))
                            }
                        }
                        .labelsHidden()
                        .fixedSize()
                        Picker(L("排序方向"), selection: sortAscending) {
                            Text(L("升序")).tag(true)
                            Text(L("降序")).tag(false)
                        }
                        .labelsHidden()
                        .fixedSize()
                        .disabled(settings.sort == nil)
                    }
                }
                SettingsDivider()
                SettingsRow(L("文件夹优先")) {
                    Toggle(L("文件夹优先"), isOn: $settings.directoriesFirst)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                SettingsDivider()
                SettingsRow(L("记住上次筛选")) {
                    Toggle(L("记住上次筛选"), isOn: $settings.rememberFilters)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            }
            SettingsSection(
                L("性能"),
                footer: settings.loadingMode == .onDemand
                    ? L("先显示 3000 项，滚动时继续加载。筛选和排序对全部匹配结果生效。")
                    : L("一次显示全部匹配结果，内存占用可能超过 1 GB，不推荐开启。建议选择“滚动时继续加载”。"),
                warningFooter: settings.loadingMode == .full
            ) {
                SettingsRow(L("搜索结果加载")) {
                    Picker(L("搜索结果加载"), selection: $settings.loadingMode) {
                        ForEach(ResultLoadingMode.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }
        }
    }

    private var sortColumn: Binding<ResultColumn?> {
        Binding(get: { settings.sort?.column }, set: { column in
            guard let column else { settings.setSort(nil); return }
            settings.setSort(ResultSort(column: column, ascending: SearchSettings.defaultAscending(for: column)))
        })
    }

    private var sortAscending: Binding<Bool> {
        Binding(get: { settings.sort?.ascending ?? true }, set: { ascending in
            guard let column = settings.sort?.column else { return }
            settings.setSort(ResultSort(column: column, ascending: ascending))
        })
    }
}
