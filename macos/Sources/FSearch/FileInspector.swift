import SwiftUI
import AppKit
import UniformTypeIdentifiers
import QuickLookThumbnailing

private struct FileMetadata: Sendable {
    let kind: String?
    let size: Int?
    let created: Date?
    let modified: Date?
    let accessed: Date?
    let tags: [String]
}

struct FileInspector: View {
    @ObservedObject private var language = LanguageSettings.shared
    let hit: SearchHit?
    @ObservedObject var model: SearchModel
    @ObservedObject var permissions: StoragePermissions
    @ObservedObject private var appearance = AppearanceSettings.shared
    let preview: (SearchHit) -> Void
    @StateObject private var details = FileDetails()
    @State private var copied = false
    @State private var copiedFile = false

    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.height < 740
            if let hit {
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: compact ? 14 : 20) {
                        summary(hit, compact: compact)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(L("信息")).font(.system(size: AppAppearance.sectionFontSize, weight: .semibold)).foregroundStyle(AppAppearance.muted).padding(.bottom, 6)
                            infoRow(L("种类"), details.kind)
                            infoRow(L("大小"), details.size ?? hit.sizeText)
                            infoRow(L("位置"), (hit.path as NSString).deletingLastPathComponent)
                            infoRow(L("创建时间"), details.created ?? hit.createdText)
                            infoRow(L("修改时间"), details.modified ?? hit.modifiedText)
                            infoRow(L("上次访问"), details.accessed ?? "—")
                            if !details.tags.isEmpty {
                                infoRow(L("标签"), details.tags.joined(separator: Localization.languageCode == "en" ? ", " : "、"))
                            }
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            Text(L("路径")).font(.system(size: AppAppearance.sectionFontSize, weight: .semibold)).foregroundStyle(AppAppearance.muted)
                            HStack(spacing: 8) {
                                Image(systemName: hit.isDirectory ? "folder" : "doc").foregroundStyle(AppAppearance.muted)
                                Text(hit.path).font(.system(size: AppAppearance.captionFontSize)).lineLimit(3).truncationMode(.middle)
                                    .textSelection(.enabled).help(hit.path)
                                Spacer(minLength: 0)
                                Button { copy(hit) } label: { Image(systemName: copied ? "checkmark" : "doc.on.doc") }
                                    .buttonStyle(.plain).foregroundStyle(AppAppearance.muted)
                                    .accessibilityLabel(copied ? L("已复制路径") : L("复制路径"))
                            }
                            .padding(10).floatingSurface(radius: AppAppearance.cardCorner)
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            Text(L("更多操作")).font(.system(size: AppAppearance.sectionFontSize, weight: .semibold)).foregroundStyle(AppAppearance.muted)
                            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                                openWithAction(hit)
                                action(L("在访达中显示"), symbol: "folder") { model.reveal(hit) }
                                action(L("快速查看"), symbol: "eye") { preview(hit) }
                                action(copied ? L("已复制路径") : L("复制路径"), symbol: copied ? "checkmark" : "doc.on.doc") { copy(hit) }
                                action(L("在终端中打开"), symbol: "terminal") { model.openTerminal(hit) }
                                action(L("移到废纸篓"), symbol: "trash", destructive: true) { model.trash(hit) }
                            }
                        }
                        if let error = details.error {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(error)
                                    .font(.system(size: AppAppearance.captionFontSize))
                                    .foregroundStyle(details.missingFullAccess ? AppAppearance.warning : .secondary)
                                if details.missingFullAccess {
                                    Button(L("打开系统设置"), action: permissions.requestFullAccess)
                                        .buttonStyle(FilterChipButtonStyle())
                                }
                            }
                        }
                    }
                    .padding(compact ? 14 : 18)
                }
            } else {
                VStack(spacing: 14) {
                    Image(systemName: "doc.text.magnifyingglass").font(.system(size: AppAppearance.scaled(38), weight: .ultraLight))
                    Text(L("选择文件查看详情")).font(.system(size: AppAppearance.bodyFontSize))
                }
                .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color.clear)
        .task(id: hit.map { "\($0.path):\($0.modified.timeIntervalSince1970):\(Localization.languageCode)" }) {
            copied = false
            copiedFile = false
            await details.load(hit)
        }
    }

    private func summary(_ hit: SearchHit, compact: Bool) -> some View {
        VStack(spacing: compact ? 8 : 10) {
            Group {
                if let image = details.image { Image(nsImage: image).resizable().scaledToFit() }
                else { Image(systemName: hit.isDirectory ? "folder.fill" : "doc.fill").resizable().scaledToFit().foregroundStyle(.secondary) }
            }
            .frame(width: compact ? 88 : 124, height: compact ? 88 : 124).padding(.top, 4).padding(.bottom, 2)
            .shadow(color: AppAppearance.shadow.opacity(0.4), radius: 5, x: 0, y: 2)
            Text(hit.name).font(.system(size: AppAppearance.titleFontSize, weight: .semibold)).lineLimit(2).truncationMode(.middle)
                .multilineTextAlignment(.center).textSelection(.enabled)
            Text("\(details.kind) · \(details.size ?? hit.sizeText)")
                .font(.system(size: AppAppearance.controlFontSize)).foregroundStyle(AppAppearance.muted).multilineTextAlignment(.center)
            HStack(spacing: 8) {
                Button { model.open(hit) } label: {
                    Label(L("打开"), systemImage: "arrow.up.forward.square").font(.system(size: AppAppearance.controlFontSize, weight: .medium))
                        .frame(maxWidth: .infinity).frame(height: AppAppearance.scaled(18))
                }.buttonStyle(FloatingButtonStyle(radius: AppAppearance.controlCorner, prominent: true))
                Button { copyFile(hit) } label: {
                    Text(copiedFile ? L("已复制") : L("复制")).font(.system(size: AppAppearance.controlFontSize, weight: .medium))
                        .frame(maxWidth: .infinity).frame(height: AppAppearance.scaled(18))
                }
                .buttonStyle(FloatingButtonStyle(radius: AppAppearance.controlCorner, elevated: true))
                .help(L("复制文件，可粘贴到访达或其他支持文件的软件"))
                .accessibilityLabel(copiedFile ? L("已复制文件") : L("复制文件"))
                PopupButton(actions: [
                    .submenu(L("打开方式")) { FileActions.makeOpenWithMenu(for: hit, model: model) },
                    PopupAction(L("快速查看")) { preview(hit) },
                    .separator,
                    PopupAction(L("在访达中显示")) { model.reveal(hit) },
                    PopupAction(L("复制文件")) { copyFile(hit) },
                    PopupAction(L("复制路径")) { copy(hit) },
                    PopupAction(L("在终端中打开")) { model.openTerminal(hit) },
                    .separator,
                    PopupAction(L("移到废纸篓")) { model.trash(hit) },
                    PopupAction(L("立即删除…"), alternate: true, modifierMask: [.option]) { model.deletePermanently(hit) }
                ], chevron: false, floatingRadius: AppAppearance.controlCorner, floatingElevated: true) {
                    Image(systemName: "ellipsis").font(.system(size: AppAppearance.controlFontSize, weight: .medium)).frame(width: AppAppearance.scaled(14), height: AppAppearance.scaled(18))
                }.fixedSize().accessibilityLabel(L("文件操作"))
            }.padding(.top, 4)
        }.padding(compact ? 12 : 14).frame(maxWidth: .infinity)
            .background(AppAppearance.settingsGroup, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(AppAppearance.border.opacity(0.75), lineWidth: 0.8)
                    .allowsHitTesting(false)
            )
    }

    private func infoRow(_ title: String, _ value: String) -> some View {
        VStack(spacing: 4) {
            HStack(alignment: .top, spacing: 8) {
                Text(title).foregroundStyle(AppAppearance.muted).fixedSize()
                Spacer(minLength: 0)
                Text(value).multilineTextAlignment(.trailing).textSelection(.enabled)
            }.font(.system(size: AppAppearance.captionFontSize)).padding(.top, 4)
            Rectangle().fill(AppAppearance.separator).frame(height: 0.5)
        }
    }

    private func action(_ title: String, symbol: String, destructive: Bool = false, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Label(title, systemImage: symbol).font(.system(size: AppAppearance.controlFontSize)).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: AppAppearance.scaled(16))
        }.buttonStyle(FloatingButtonStyle(radius: AppAppearance.controlCorner, destructive: destructive)).help(title)
    }

    private func openWithAction(_ hit: SearchHit) -> some View {
        PopupButton(menuBuilder: { FileActions.makeOpenWithMenu(for: hit, model: model) },
                    chevron: true, floatingRadius: AppAppearance.controlCorner) {
            Label(L("打开方式"), systemImage: "arrow.up.forward.app").font(.system(size: AppAppearance.controlFontSize)).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: AppAppearance.scaled(16))
        }
        .help(L("打开方式"))
        .accessibilityLabel(L("打开方式"))
    }

    private func copy(_ hit: SearchHit) { model.copyPath(hit); copied = true; copiedFile = false }
    private func copyFile(_ hit: SearchHit) {
        copiedFile = model.copyFile(hit)
        if copiedFile { copied = false }
    }
}

@MainActor
private final class FileDetails: ObservableObject {
    @Published var image: NSImage?
    @Published var kind = L("文件")
    @Published var size: String?
    @Published var created: String?
    @Published var modified: String?
    @Published var accessed: String?
    @Published var tags: [String] = []
    @Published var error: String?
    @Published var missingFullAccess = false

    func load(_ hit: SearchHit?) async {
        image = nil; size = nil; created = nil; modified = nil; accessed = nil; tags = []; error = nil; missingFullAccess = false
        guard let hit else { return }
        let url = URL(fileURLWithPath: hit.path)
        kind = hit.kindText
        let values: FileMetadata? = await Task.detached(priority: .userInitiated) {
            guard let values = try? url.resourceValues(forKeys: [.localizedTypeDescriptionKey, .fileSizeKey, .creationDateKey,
                .contentModificationDateKey, .contentAccessDateKey, .tagNamesKey]) else { return nil }
            return FileMetadata(kind: values.localizedTypeDescription, size: values.fileSize,
                created: values.creationDate, modified: values.contentModificationDate,
                accessed: values.contentAccessDate, tags: values.tagNames ?? [])
        }.value
        guard !Task.isCancelled else { return }
        image = NSWorkspace.shared.icon(forFile: hit.path)
        if let values {
            kind = values.kind ?? hit.kindText
            size = hit.isDirectory ? "—" : values.size.map { SearchFormatting.size(Int64($0)) }
            created = values.created?.formatted(SearchFormatting.date)
            modified = values.modified?.formatted(SearchFormatting.date)
            accessed = values.accessed?.formatted(SearchFormatting.date)
            tags = values.tags
        } else {
            let hasAccess = StoragePermissions.checkAppFullDiskAccess()
            missingFullAccess = !hasAccess
            error = hasAccess
                ? L("无法读取文件信息，文件可能已移动或没有访问权限。")
                : L("无法读取文件信息。未开启“完全磁盘访问权限”，请在系统设置中授权后重试。")
        }
        guard !hit.isDirectory else { return }
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 200, height: 200), scale: 2, representationTypes: .thumbnail)
        await withTaskCancellationHandler {
            let thumbnail: NSImage? = await withCheckedContinuation { continuation in
                QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { representation, _ in
                    continuation.resume(returning: representation?.nsImage)
                }
            }
            if !Task.isCancelled, let thumbnail { image = thumbnail }
        } onCancel: {
            QLThumbnailGenerator.shared.cancel(request)
        }
    }
}
