// 右侧检视预览面板（中英文双语）：图片/PDF/文本代码预览、详细属性、Finder 标签与双哈希校验

import AppKit
import PDFKit
import SwiftUI
import WayfinderCore

/// 可折叠右侧检视与预览面板
public struct InspectorView: View {
    @ObservedObject var store: WorkspaceStore

    @State private var previewImage: NSImage? = nil
    @State private var previewText: String? = nil
    @State private var checksums: FileChecksums? = nil
    @State private var isComputingChecksum = false
    @State private var inspectedURL: URL? = nil
    @State private var previewTask: Task<Void, Never>? = nil
    @State private var checksumTask: Task<Void, Never>? = nil
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var glassActive: Bool {
        store.isLiquidGlassEnabled && !reduceTransparency
    }

    private static let detailDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateStyle = .medium
        df.timeStyle = .short
        return df
    }()

    public init(store: WorkspaceStore) {
        self.store = store
    }

    public var body: some View {
        Group {
            if let item = store.primarySelectedItem {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        previewCard(for: item)
                        titleAndActions(for: item)
                        Divider()
                        tagsSection(for: item)
                        Divider()
                        metadataSection(for: item)
                        if !item.isBrowsableFolder {
                            Divider()
                            checksumSection(for: item)
                        }
                    }
                    .padding(14)
                }
                .onAppear { loadPreview(for: item) }
                .onChange(of: item.url) { _, _ in loadPreview(for: item) }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "sidebar.right")
                        .font(.system(size: 28, weight: .light))
                        .foregroundStyle(.tertiary)
                    Text(store.t("未选中项目", "No Selection"))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text(store.t("选中任意文件或文件夹以查看预览和详细信息。", "Select a file or folder to inspect details and preview contents."))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                }
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .liquidGlassScrollEdge(enabled: store.isLiquidGlassEnabled)
        .background {
            if glassActive {
                NativeTranslucentSurface(enabled: true, material: .sidebar)
            } else {
                Color(nsColor: .windowBackgroundColor)
            }
        }
    }

    @ViewBuilder
    private func previewCard(for item: FileItem) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .textBackgroundColor))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Color.primary.opacity(0.08), lineWidth: 0.8)
                )

            if let image = previewImage {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxHeight: 190)
                    .padding(8)
            } else if let text = previewText {
                ScrollView {
                    Text(text)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(10)
                }
                .frame(height: 180)
            } else {
                VStack(spacing: 8) {
                    Image(nsImage: IconCache.shared.icon(for: item, size: 72))
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 72, height: 72)
                    Text(SystemIntegrationService.localizedKindDescription(for: item, language: store.lang))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 24)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func titleAndActions(for item: FileItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(item.name)
                .font(.system(size: 14, weight: .semibold))
                .textSelection(.enabled)
                .lineLimit(3)

            HStack(spacing: 6) {
                compactActionButton(store.t("打开", "Open"), icon: "arrow.up.forward.app") { store.openItem(item) }
                compactActionButton(store.t("预览", "Quick Look"), icon: "eye") { store.toggleQuickLook() }
                compactActionButton(store.t("隔空投送", "AirDrop"), icon: "dot.radiowaves.left.and.right") {
                    store.shareSelectedViaAirDrop()
                }
            }
        }
    }

    private func compactActionButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(
                    Capsule()
                        .fill(Color.primary.opacity(0.06))
                )
        }
        .buttonStyle(.plain)
    }

    private func tagsSection(for item: FileItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(store.t("访达标签", "Finder Tags"))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)

            HStack(spacing: 8) {
                ForEach(FinderTag.standardTags) { tag in
                    let active = item.tags.contains(where: { $0.name.caseInsensitiveCompare(tag.name) == .orderedSame })
                    Button {
                        store.toggleFinderTag(tag.name, on: [item])
                    } label: {
                        Circle()
                            .fill(finderTagSwiftUIColor(tag.colorIndex))
                            .frame(width: 14, height: 14)
                            .overlay(
                                Circle()
                                    .stroke(Color.primary, lineWidth: active ? 2 : 0)
                                    .padding(-2)
                            )
                    }
                    .buttonStyle(.plain)
                    .help(L10n.tagDisplayName(tag.name, lang: store.lang))
                }
            }
        }
    }

    private func metadataSection(for item: FileItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(store.t("基本信息", "Information"))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)

            metaRow(store.t("种类", "Kind"), value: SystemIntegrationService.localizedKindDescription(for: item, language: store.lang))

            if item.isBrowsableFolder {
                if let sizeResult = store.activeTab.folderSizes[item.url] {
                    metaRow(
                        store.t("大小", "Size"),
                        value: store.t(
                            "\(ByteFormatters.format(sizeResult.totalBytes))（\(sizeResult.itemCount) 项）",
                            "\(ByteFormatters.format(sizeResult.totalBytes)) (\(sizeResult.itemCount) items)"
                        )
                    )
                } else {
                    HStack {
                        Text(store.t("大小", "Size"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(store.t("计算大小", "Calculate")) {
                            store.activeTab.calculateSingleFolderSize(for: item)
                        }
                        .buttonStyle(.link)
                        .font(.system(size: 11.5))
                    }
                }
            } else if let size = item.fileSize {
                metaRow(store.t("大小", "Size"), value: "\(ByteFormatters.format(size)) (\(size) B)")
            }

            if !item.posixPermissions.isEmpty {
                metaRow(store.t("权限", "Perms"), value: item.posixPermissions)
            }
            if let mod = item.modificationDate {
                metaRow(store.t("修改时间", "Modified"), value: Self.detailDateFormatter.string(from: mod))
            }
            if let created = item.creationDate {
                metaRow(store.t("创建时间", "Created"), value: Self.detailDateFormatter.string(from: created))
            }
            if let target = item.symlinkTarget {
                metaRow(store.t("指向目标", "Target"), value: target)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(store.t("完整路径", "Full Path"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(store.t("复制", "Copy")) { store.copyPath(item.url) }
                        .buttonStyle(.link)
                        .font(.system(size: 11))
                }
                Text(item.url.path)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(Color(nsColor: .textBackgroundColor).opacity(0.75))
                    )
            }
        }
    }

    private func metaRow(_ label: String, value: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .frame(width: 64, alignment: .leading)
            Text(value)
                .font(.system(size: 11.5))
                .foregroundStyle(.primary)
                .monospacedDigit()
                .frame(maxWidth: .infinity, alignment: .trailing)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }

    private func checksumSection(for item: FileItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(store.t("文件校验和", "Checksums"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                Spacer()
                if isComputingChecksum {
                    ProgressView().controlSize(.small)
                } else {
                    Button(checksums == nil
                           ? store.t("计算 MD5 与 SHA-256", "Compute MD5 & SHA-256")
                           : store.t("重新计算", "Recompute")) {
                        computeChecksums(for: item)
                    }
                    .buttonStyle(.link)
                    .font(.system(size: 11))
                }
            }

            if let checksums {
                hashBox(title: "MD5", value: checksums.md5)
                hashBox(title: "SHA-256", value: checksums.sha256)
            }
        }
    }

    private func hashBox(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(store.t("复制", "Copy")) {
                    AppActions.copyTextToPasteboard(value)
                    store.showToast(store.t("已复制 \(title)", "Copied \(title)"))
                }
                .buttonStyle(.link)
                .font(.system(size: 10.5))
            }
            Text(value)
                .font(.system(size: 10, design: .monospaced))
                .textSelection(.enabled)
                .lineLimit(2)
        }
        .padding(6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(Color(nsColor: .textBackgroundColor).opacity(0.75))
        )
    }

    private func loadPreview(for item: FileItem) {
        guard inspectedURL != item.url else { return }
        inspectedURL = item.url
        previewTask?.cancel()
        checksumTask?.cancel()
        previewImage = nil
        previewText = nil
        checksums = nil
        isComputingChecksum = false

        guard !item.isBrowsableFolder else { return }

        let targetURL = item.url
        let ext = item.fileExtension
        let service = store.service

        previewTask = Task {
            let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "tiff", "bmp", "svg", "icns"]
            let textExtensions: Set<String> = [
                "txt", "md", "markdown", "json", "yaml", "yml", "toml", "xml", "csv", "tsv",
                "swift", "py", "r", "rmd", "qmd", "sh", "zsh", "bash", "js", "ts", "tsx", "jsx",
                "html", "css", "sql", "c", "cpp", "h", "hpp", "go", "rs", "java", "kt", "log",
                "ini", "conf", "env", "gitignore", "dockerfile", "makefile", "fasta", "fa", "gff", "gtf", "bed", "vcf"
            ]

            if imageExtensions.contains(ext) {
                let img = await Task.detached(priority: .userInitiated) {
                    NSImage(contentsOf: targetURL)
                }.value
                if !Task.isCancelled { previewImage = img }
                return
            }

            if ext == "pdf" {
                let pdfThumb = await Task.detached(priority: .userInitiated) { () -> NSImage? in
                    guard let doc = PDFDocument(url: targetURL), let page = doc.page(at: 0) else { return nil }
                    return page.thumbnail(of: NSSize(width: 420, height: 560), for: .cropBox)
                }.value
                if !Task.isCancelled { previewImage = pdfThumb }
                return
            }

            if textExtensions.contains(ext) || (item.fileSize ?? Int64.max) < 64_000 {
                let snippet = await Task.detached(priority: .userInitiated) {
                    service.readTextPreview(at: targetURL, maxBytes: 16_384)
                }.value
                if !Task.isCancelled { previewText = snippet }
            }
        }
    }

    private func computeChecksums(for item: FileItem) {
        checksumTask?.cancel()
        isComputingChecksum = true
        let targetURL = item.url
        let service = store.service

        checksumTask = Task {
            do {
                let result = try await service.computeChecksums(for: targetURL)
                if !Task.isCancelled {
                    checksums = result
                    isComputingChecksum = false
                }
            } catch {
                if !Task.isCancelled {
                    isComputingChecksum = false
                    store.showToast(error.localizedDescription, isError: true)
                }
            }
        }
    }
}
