import SwiftUI
import AppKit
import QuickLook

struct SearchView: View {
    @ObservedObject private var language = LanguageSettings.shared
    @ObservedObject var model: SearchModel
    @ObservedObject var permissions: StoragePermissions
    @ObservedObject private var appearance = AppearanceSettings.shared
    @State private var searchFocus = 0
    @State private var previewURL: URL?
    @State private var showScopeEditor = false
    @State private var showAdvancedFilters = false
    @State private var scopeDraft = ""
    @State private var dismissedAccessState: FullDiskAccessState?
    @FocusState private var extensionsFocused: Bool
    @AppStorage("FSearch.showSidebar") private var showSidebar = true
    @AppStorage("FSearch.showInspector") private var showInspector = true
    @AppStorage("FSearch.sidebarWidth") private var storedSidebarWidth: Double = 0
    @AppStorage("FSearch.inspectorWidth") private var storedInspectorWidth: Double = 0
    @AppStorage("FSearch.gridView") private var gridView = false

    private var isProtectedScope: Bool { permissions.isProtectedScope(model.scope) }
    private var showPermissionBanner: Bool {
        permissions.needsFullAccessReminder && dismissedAccessState != permissions.accessState
    }

    var body: some View {
        GeometryReader { geometry in
            let widths = SearchWindowLayout.resolve(totalWidth: geometry.size.width, showSidebar: showSidebar,
                storedSidebar: storedSidebarWidth, showInspector: showInspector, storedInspector: storedInspectorWidth)
            let (sidebarWidth, inspectorWidth) = (widths.sidebar, widths.inspector)
            let contentLeadingEdge = showSidebar ? sidebarWidth + 1 : 0
            let contentWidth = max(0, geometry.size.width - contentLeadingEdge - (inspectorWidth > 0 ? inspectorWidth + 1 : 0))
            let toolbarLeadingEdge = contentLeadingEdge + 12
            let contentTrailingEdge = contentLeadingEdge + contentWidth - 16
            HStack(alignment: .top, spacing: 0) {
                if showSidebar {
                    SearchSidebar(model: model, permissions: permissions).frame(width: sidebarWidth)
                    SidebarResizeDivider(currentWidth: sidebarWidth, direction: 1, onResize: { width in
                        storedSidebarWidth = Double(SearchWindowLayout.clampedSidebarWidth(
                            width, totalWidth: geometry.size.width, inspectorWidth: inspectorWidth))
                    }, onReset: { storedSidebarWidth = 0 })
                }
                VStack(spacing: 0) {
                    filterBar
                    Divider()
                    if showPermissionBanner {
                        FullDiskAccessBanner(permissions: permissions, isProtectedScope: isProtectedScope) {
                            dismissedAccessState = permissions.accessState
                        }
                        Divider()
                    }
                    results
                    Divider()
                    statusBar
                }
                .frame(width: contentWidth)
                .frame(maxHeight: .infinity)
                .background(AppAppearance.panel)
                if inspectorWidth > 0 {
                    SidebarResizeDivider(currentWidth: inspectorWidth, direction: -1, onResize: { width in
                        storedInspectorWidth = Double(SearchWindowLayout.clampedInspectorWidth(
                            width, totalWidth: geometry.size.width, sidebarWidth: sidebarWidth))
                    }, onReset: { storedInspectorWidth = 0 })
                    FileInspector(hit: model.selectedHit, model: model, permissions: permissions, preview: preview)
                        .frame(width: inspectorWidth)
                        .frame(maxHeight: .infinity)
                }
            }
            .toolbar {
                ToolbarItem(placement: .navigation) { sidebarToggle }
                ToolbarItem(placement: .navigation) {
                    ColumnAlignedToolbarItem(leadingEdge: toolbarLeadingEdge, trailingEdge: contentTrailingEdge,
                                             height: AppAppearance.searchHeight) {
                        HStack(spacing: 8) {
                            searchBar.frame(maxWidth: .infinity)
                            displayControls.fixedSize()
                        }
                    }
                    .frame(minWidth: 300, maxWidth: .infinity)
                    .layoutPriority(1)
                }
            }
        }
        .background(SearchBackdrop().ignoresSafeArea())
        .foregroundStyle(AppAppearance.text)
        .tint(AppAppearance.accent)
        .task { await permissions.refresh(verifyAccess: false, interactive: false) }
        .onAppear { model.search() }
        .onChange(of: model.scope) { scope in
            if permissions.isProtectedScope(scope), dismissedAccessState == .missingPermission {
                dismissedAccessState = nil
            }
        }
        .onChange(of: permissions.accessState) { state in
            if state == .granted { dismissedAccessState = nil }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await permissions.refresh(verifyAccess: false, interactive: false) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .focusSearchField)) { _ in searchFocus += 1 }
        .onReceive(NotificationCenter.default.publisher(for: .searchEngineReloaded)) { _ in model.search() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in model.search() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in model.search() }
        .quickLookPreview($previewURL)
        .onChange(of: model.selected) { _ in
            if previewURL != nil { previewURL = model.selectedHit.map { URL(fileURLWithPath: $0.path) } }
        }
        .alert(L("无法刷新索引"), isPresented: Binding(
            get: { model.folderIndexError != nil },
            set: { if !$0 { model.folderIndexError = nil } }
        )) {
            Button(L("好"), role: .cancel) {}
        } message: {
            Text(model.folderIndexError ?? "")
        }
        .background(Button("") { searchFocus += 1 }.keyboardShortcut("f").hidden())
        .background(Button("") { if let hit = model.selectedHit { model.open(hit) } }
            .keyboardShortcut(.return, modifiers: []).hidden())
    }

    private func preview(_ hit: SearchHit) { previewURL = URL(fileURLWithPath: hit.path) }

    private var sidebarToggle: some View {
        Button { showSidebar.toggle() } label: {
            Image(systemName: "sidebar.left").font(.system(size: AppAppearance.scaled(14), weight: .regular))
        }
        .buttonStyle(WindowToolbarButtonStyle(active: showSidebar))
        .help(showSidebar ? L("隐藏侧边栏") : L("显示侧边栏"))
        .accessibilityLabel(showSidebar ? L("隐藏侧边栏") : L("显示侧边栏"))
        .keyboardShortcut("s", modifiers: [.control, .command])
    }

    private var windowActions: some View {
        PopupButton(actions: [
            PopupAction(L("选择搜索文件夹…"), perform: model.chooseFolder),
            PopupAction(L("清除筛选"), perform: model.resetFilters),
            .separator,
            PopupAction(L("刷新结果"), perform: model.search),
            PopupAction(L("设置…")) { NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil) }
        ]) {
            Text(L("更多操作"))
        }
        .filterChip(active: false)
        .help(L("更多操作"))
        .accessibilityLabel(L("更多操作"))
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: AppAppearance.scaled(14))).foregroundStyle(AppAppearance.muted)
                .frame(width: AppAppearance.scaled(18)).accessibilityHidden(true)
            NativeSearchField(text: $model.query, focus: searchFocus,
                compositionChanged: model.setQueryComposition, submit: model.search)
                .frame(maxWidth: .infinity).frame(height: AppAppearance.scaled(22))
            if !model.query.isEmpty {
                Button { model.query = ""; searchFocus += 1 } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(AppAppearance.muted).frame(width: 20, height: 24)
                }
                .buttonStyle(.plain).help(L("清除搜索")).accessibilityLabel(L("清除搜索"))
            }
            Divider().frame(height: 16).padding(.horizontal, 2)
            Button { showAdvancedFilters.toggle() } label: {
                Text(L("高级筛选"))
            }
            .buttonStyle(AdvancedSearchButtonStyle(active: model.hasActiveFilters || showAdvancedFilters))
            .fixedSize()
            .help(L("设置文件名、类型、大小、修改时间和搜索位置"))
            .accessibilityValue(model.hasActiveFilters ? L("已启用筛选") : L("未启用筛选"))
            .popover(isPresented: $showAdvancedFilters, arrowEdge: .bottom) {
                AdvancedSearchView(model: model)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: AppAppearance.searchHeight)
        .background(AppAppearance.panel, in: RoundedRectangle(cornerRadius: AppAppearance.searchCorner, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: AppAppearance.searchCorner, style: .continuous)
            .strokeBorder(AppAppearance.border, lineWidth: 1.2)
            .allowsHitTesting(false))
    }

    private var filterBar: some View {
        HStack(spacing: 8) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    filterChoices.padding(.vertical, 2)
                }
                .onChange(of: model.category) { category in
                    extensionsFocused = category == .custom
                    if category == .custom { proxy.scrollTo("extensions", anchor: .trailing) }
                }
            }
            if model.customFolderPath != nil { refreshIndexButton.fixedSize() }
            directoriesFirstButton.fixedSize()
            sortButton.fixedSize()
        }
        .frame(height: AppAppearance.filterBarHeight)
        .padding(.horizontal, 12)
    }

    private var sortButton: some View {
        PopupButton(actions: sortActions) {
            Text(model.sort.map { "\($0.column.title) \($0.ascending ? "↑" : "↓")" } ?? L("按相关性"))
        }
        .filterChip(active: model.sort != nil)
        .help(L("对全部结果排序"))
        .accessibilityLabel(L("排序"))
    }

    private var sortActions: [PopupAction] {
        var actions = [PopupAction(L("相关性"), selected: model.sort == nil) { model.setSort(nil) }, .separator]
        actions += SearchSettings.sortColumns.map { column in
            PopupAction(column.title, selected: model.sort?.column == column) {
                let ascending = model.sort?.column == column
                    ? !(model.sort?.ascending ?? true)
                    : SearchSettings.defaultAscending(for: column)
                model.setSort(ResultSort(column: column, ascending: ascending))
            }
        }
        if let sort = model.sort {
            actions += [.separator, PopupAction(sort.ascending ? L("改为降序") : L("改为升序")) {
                model.setSort(ResultSort(column: sort.column, ascending: !sort.ascending))
            }]
        }
        return actions
    }

    private var filterChoices: some View {
        HStack(spacing: 6) {
            scopeButton
            PopupButton(actions: TimeFilter.allCases.map { filter in
                PopupAction(filter.rawValue.localized, selected: !model.advancedFilters.hasTime && model.timeFilter == filter) { model.timeFilter = filter }
            }) { Text(model.timeFilterTitle) }
            .filterChip(active: model.timeFilter != .any || model.advancedFilters.hasTime)
            PopupButton(actions: SizeFilter.allCases.map { filter in
                PopupAction(filter.rawValue.localized, selected: !model.advancedFilters.hasSize && model.sizeFilter == filter) { model.sizeFilter = filter }
            }) { Text(model.sizeFilterTitle) }
            .filterChip(active: model.sizeFilter != .any || model.advancedFilters.hasSize)
            PopupButton(actions: FileCategory.allCases.map { category in
                PopupAction(category.rawValue.localized, selected: model.category == category) { model.category = category }
            }) { Text(model.category == .all ? L("所有类型") : model.category.rawValue.localized) }
            .filterChip(active: model.category != .all)
            if model.category == .custom {
                TextField("pdf, docx, xlsx", text: $model.extensions)
                    .textFieldStyle(.plain).font(.system(size: AppAppearance.controlFontSize))
                    .focused($extensionsFocused)
                    .padding(.horizontal, 10).frame(width: AppAppearance.scaled(180), height: AppAppearance.controlHeight)
                    .background(AppAppearance.settingsGroup, in: RoundedRectangle(cornerRadius: AppAppearance.controlCorner, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: AppAppearance.controlCorner, style: .continuous)
                        .strokeBorder(extensionsFocused ? AppAppearance.accent : AppAppearance.border.opacity(0.8), lineWidth: 0.8)
                        .allowsHitTesting(false))
                    .accessibilityLabel(L("文件后缀，多个用逗号分隔"))
                    .onSubmit(model.search)
                    .id("extensions")
            }
            windowActions
        }
    }

    private var scopeButton: some View {
        PopupButton(actions: [
            PopupAction(L("这台 Mac"), selected: model.scope.isEmpty) { model.scope = "" },
            PopupAction(L("选择文件夹…"), perform: model.chooseFolder),
            PopupAction(L("输入文件夹路径…")) { scopeDraft = model.scope; showScopeEditor = true }
        ]) {
            Text(permissions.displayName(forScope: model.scope))
                .lineLimit(1).truncationMode(.middle).frame(maxWidth: 95)
        }
            .filterChip(active: !model.scope.isEmpty)
            .help(model.scope.isEmpty ? L("搜索所有已建立索引的位置") : model.scope)
            .popover(isPresented: $showScopeEditor) {
                VStack(alignment: .leading, spacing: 12) {
                    TextField(L("文件夹路径"), text: $scopeDraft)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { model.scope = scopeDraft; showScopeEditor = false }
                    HStack {
                        Button(L("选择文件夹…")) { showScopeEditor = false; model.chooseFolder() }
                        Spacer()
                        Button(L("搜索")) { model.scope = scopeDraft; showScopeEditor = false }.keyboardShortcut(.defaultAction)
                    }
                }.padding(16).frame(width: 360)
            }
    }

    private var refreshIndexButton: some View {
        Button(action: model.refreshFolderIndex) {
            if model.refreshingFolderIndex {
                HStack(spacing: 5) {
                    ProgressView().controlSize(.mini)
                    Text(L("正在刷新…"))
                }
            } else {
                Text(L("刷新索引"))
            }
        }
        .buttonStyle(FilterChipButtonStyle())
        .disabled(model.refreshingFolderIndex)
    }

    private var directoriesFirstButton: some View {
        Button { model.setDirectoriesFirst(!model.directoriesFirst) } label: {
            Text(L("目录优先"))
        }
        .buttonStyle(FilterChipButtonStyle(active: model.directoriesFirst))
        .accessibilityValue(model.directoriesFirst ? L("开启") : L("关闭"))
        .help(L("将目录排在文件前面"))
    }

    private var displayControls: some View {
        HStack(spacing: 4) {
            HStack(spacing: 0) {
                displayButton("list.bullet", title: L("列表视图"), selected: !gridView) { gridView = false }
                displayButton("square.grid.2x2", title: L("网格视图"), selected: gridView) { gridView = true }
            }
            inspectorToggle
        }
    }

    private var inspectorToggle: some View {
        Button { showInspector.toggle() } label: { Image(systemName: "sidebar.right") }
            .buttonStyle(WindowToolbarButtonStyle(active: showInspector))
            .help(showInspector ? L("隐藏文件详情") : L("显示文件详情"))
            .accessibilityLabel(showInspector ? L("隐藏文件详情") : L("显示文件详情"))
            .keyboardShortcut("i", modifiers: [.control, .command])
    }

    private func displayButton(_ symbol: String, title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
        }.buttonStyle(WindowToolbarButtonStyle(active: selected, selected: selected))
            .accessibilityLabel(title).accessibilityAddTraits(selected ? .isSelected : []).help(title)
    }

    private var results: some View {
        Group {
            if gridView { SearchResultsGrid(model: model, preview: preview) }
            else { SearchResultsTable(model: model, preview: preview) }
        }
        .overlay {
            if model.hits.isEmpty {
                VStack(spacing: 14) {
                    if let error = model.error {
                        Image(systemName: "exclamationmark.triangle").font(.system(size: AppAppearance.scaled(26)))
                        Text(error).multilineTextAlignment(.center).textSelection(.enabled)
                        Button(L("重试"), action: model.retrySearch)
                    } else if model.busy || model.loadingMore {
                        ProgressView().controlSize(.small)
                        Text(L("正在搜索…"))
                    } else {
                        Image(systemName: "magnifyingglass").font(.system(size: AppAppearance.scaled(30), weight: .light))
                        Text(model.category == .custom && model.extensions.isEmpty ? L("请输入文件后缀") : L("没有找到匹配的文件"))
                        Button(L("清除筛选"), action: model.resetFilters)
                        if !showPermissionBanner && permissions.needsFullAccessReminder {
                            FullDiskAccessEmptyHint(permissions: permissions)
                                .padding(.top, 4)
                        }
                    }
                }
                .font(.system(size: AppAppearance.bodyFontSize)).foregroundStyle(.secondary).padding(30).frame(maxWidth: 420)
            }
        }
    }

    private var statusBar: some View {
        HStack(spacing: 10) {
            if model.busy || model.sorting || model.preparingSort || model.loadingMore { ProgressView().controlSize(.mini) }
            if model.preparingSort { Text(L("正在准备排序索引…")).fixedSize() }
            else if model.sorting { Text(L("正在排序…")).fixedSize() }
            if !model.busy {
                Group {
                    if model.loadingMode == .onDemand && model.hasMore {
                        Text(L("已加载 \(String(describing: model.hits.count)) 项"))
                    } else { Text(L("共 \(String(describing: model.hits.count)) 项")) }
                }.fixedSize()
            }
            if model.loadingMore { Text(L("正在加载更多…")).fixedSize() }
            if model.folderIndexRefreshed { Text(L("索引已刷新")).fixedSize() }
            if !model.elapsed.isEmpty { Text(model.elapsed).foregroundStyle(.tertiary).fixedSize() }
            if let error = model.error, !model.hits.isEmpty {
                Text(error).lineLimit(1).help(error)
                Button(L("重试"), action: model.retrySearch).fixedSize()
            }
            Spacer(minLength: 8)
            if let hit = model.selectedHit {
                StatusBarPathButton(path: hit.path, isDirectory: hit.isDirectory) { model.reveal(hit) }
                    .layoutPriority(-1)
            }
        }
        .font(.system(size: AppAppearance.captionFontSize)).foregroundStyle(.secondary).buttonStyle(.borderless)
        .padding(.horizontal, 14).frame(height: AppAppearance.statusBarHeight)
    }
}

private struct StatusBarPathButton: View {
    let path: String
    let isDirectory: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: isDirectory ? "folder" : "doc").font(.system(size: AppAppearance.scaled(10.5)))
                Text((path as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.middle)
            }
            .foregroundStyle(hovered ? AppAppearance.text : AppAppearance.muted)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(hovered ? AppAppearance.controlHover : Color.clear, in: shape)
            .contentShape(shape)
        }
        .buttonStyle(.plain).onHover { hovered = $0 }
        .help(path).accessibilityLabel(L("在访达中显示")).accessibilityValue(path)
    }
}

private struct AdvancedSearchButtonStyle: ButtonStyle {
    let active: Bool
    @State private var hovered = false
    @Environment(\.isFocused) private var focused
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: AppAppearance.controlFontSize, weight: .medium))
            .foregroundStyle(active ? AppAppearance.onAccent : AppAppearance.text)
            .padding(.horizontal, 8).frame(height: AppAppearance.scaled(24))
            .background(active ? AppAppearance.selection : Color.primary.opacity(configuration.isPressed ? 0.14 : hovered ? 0.08 : 0),
                        in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5)
                .strokeBorder(focused ? AppAppearance.accent : .clear, lineWidth: 1))
            .opacity(enabled ? (active && configuration.isPressed ? 0.8 : 1) : 0.4)
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
    }
}

private extension PopupButton {
    func filterChip(active: Bool, emphasized: Bool = false) -> some View {
        var button = self
        button.chipActive = active
        button.emphasized = emphasized
        return button
    }
}
