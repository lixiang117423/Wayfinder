// 增强型左侧边栏：支持自由拖拽排序与拖入固定的快速访问、最近访问、磁盘位置、标签与完整文件夹树（中英文双语）

import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WayfinderCore

/// 将 Finder 标签颜色索引映射为系统语义色
public func finderTagSwiftUIColor(_ index: Int) -> Color {
    switch index {
    case 1: return .gray
    case 2: return .green
    case 3: return .purple
    case 4: return .blue
    case 5: return .yellow
    case 6: return .red
    case 7: return .orange
    default: return .secondary
    }
}

/// 侧边栏主视图
public struct SidebarView: View {
    @ObservedObject var store: WorkspaceStore
    @State private var isRecentExpanded = false
    @State private var isVolumesExpanded = false
    @State private var isTagsExpanded = false
    @State private var isTreeExpanded = false

    @State private var draggingFavoriteID: String? = nil
    @State private var highlightedDropID: String? = nil
    @State private var isQuickAccessDropTargeted = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var glassActive: Bool {
        store.isLiquidGlassEnabled && !reduceTransparency
    }

    public init(store: WorkspaceStore) {
        self.store = store
    }

    public var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    favoritesSection
                    if store.preferences.showSidebarRecentFolders && !store.recentFolders.isEmpty {
                        recentSection
                    }
                    if store.preferences.showSidebarLocations {
                        volumesSection
                    }
                    if store.preferences.showSidebarTags {
                        tagsSection
                    }
                    if store.preferences.showSidebarFolderTree {
                        folderTreeSection
                    }
                    Spacer(minLength: 40)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 10)
                .frame(minWidth: geo.size.width, minHeight: geo.size.height, alignment: .topLeading)
            }
        }
        .contentShape(Rectangle())
        .contextMenu {
            Button(store.t("固定当前目录", "Pin Current Folder")) {
                store.pinToFavorites(store.activeTab.currentURL)
            }
            Divider()
            Button(store.t("恢复默认快速访问", "Reset Default Quick Access")) {
                store.resetDefaultFavorites()
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            handleExternalURLsOnQuickAccess(urls: urls, insertAt: store.favorites.count, fallbackFolder: nil)
        } isTargeted: { targeted in
            isQuickAccessDropTargeted = targeted
        }
        .liquidGlassScrollEdge(enabled: store.isLiquidGlassEnabled)
        .background {
            if glassActive {
                NativeTranslucentSurface(enabled: true, material: .sidebar)
                    .ignoresSafeArea(.container, edges: .top)
            } else {
                Color(nsColor: .windowBackgroundColor)
                    .ignoresSafeArea(.container, edges: .top)
            }
        }
    }

    // MARK: - 快速访问 (Quick Access)

    private var favoritesSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(store.favorites.enumerated()), id: \.element.id) { index, fav in
                        QuickAccessRowView(
                            fav: fav,
                            displayTitle: L10n.favoriteDisplayName(fav, lang: store.lang),
                            isSelected: store.activeTab.currentURL.standardizedFileURL.path == fav.url.standardizedFileURL.path,
                            isBeingDragged: draggingFavoriteID == fav.id,
                            isDropHighlight: highlightedDropID == fav.id,
                            onTap: {
                                draggingFavoriteID = nil
                                highlightedDropID = nil
                                QuickLookCoordinator.shared.claimFocus()
                                store.navigateActiveTab(to: fav.url)
                            }
                        )
                        .onDrag {
                            draggingFavoriteID = fav.id
                            return NSItemProvider(object: "wayfinder-fav::\(fav.id)" as NSString)
                        }
                        .onDrop(
                            of: [.utf8PlainText, .plainText, .text, .fileURL, .url],
                            delegate: QuickAccessRowDropDelegate(
                                targetFavorite: fav,
                                targetIndex: index,
                                store: store,
                                draggingFavoriteID: $draggingFavoriteID,
                                highlightedDropID: $highlightedDropID,
                                onExternalDrop: { providers in
                                    loadURLsAndHandleQuickAccess(
                                        providers: providers,
                                        insertAt: index,
                                        fallbackFolder: fav.url
                                    )
                                }
                            )
                        )
                        .contextMenu {
                            Button(store.t("复制路径", "Copy Path")) { store.copyPath(fav.url) }
                            Button(store.t("重命名 / 外观...", "Rename & Color...")) {
                                store.renameFavoriteTarget = fav
                            }
                            Menu(store.t("设置文件夹颜色", "Set Folder Color")) {
                                ForEach(FavoriteColor.allCases) { colorOption in
                                    Button {
                                        store.setFavoriteColor(fav, color: colorOption)
                                    } label: {
                                        Label {
                                            Text(
                                                fav.iconColor == colorOption
                                                    ? "\(colorOption.displayTitle(lang: store.lang)) ✓"
                                                    : colorOption.displayTitle(lang: store.lang)
                                            )
                                        } icon: {
                                            Image(nsImage: colorOption.menuSwatchImage)
                                        }
                                    }
                                }
                            }
                            Divider()
                            Button(store.t("在新标签页中打开", "Open in New Tab")) { store.openInNewTab(fav.url) }
                            Button(store.t("在右侧窗格中打开", "Open in Right Pane")) { store.openInNewTab(fav.url, side: .right) }
                            Divider()
                            if index > 0 {
                                Button(store.t("上移一位", "Move Up")) {
                                    withAnimation(.easeInOut(duration: 0.15)) {
                                        store.moveFavorite(fromID: fav.id, toID: store.favorites[index - 1].id)
                                    }
                                }
                            }
                            if index < store.favorites.count - 1 {
                                Button(store.t("下移一位", "Move Down")) {
                                    withAnimation(.easeInOut(duration: 0.15)) {
                                        store.moveFavorite(fromID: fav.id, toID: store.favorites[index + 1].id)
                                    }
                                }
                            }
                            Divider()
                            Button(store.t("从快速访问移除", "Remove from Quick Access"), role: .destructive) {
                                store.removeFavorite(fav)
                            }
                            Button(store.t("恢复默认快速访问", "Reset Default Quick Access")) {
                                store.resetDefaultFavorites()
                            }
                        }
                    }

                    // 底部追加拖放区（方便拖到末尾排序或从窗格/访达直接拖入文件夹固定）
                    Group {
                        if isQuickAccessDropTargeted {
                            HStack(spacing: 6) {
                                Image(systemName: "pin.fill")
                                    .font(.system(size: 10.5, weight: .semibold))
                                Text(store.t("松手固定到快速访问", "Drop to Pin to Quick Access"))
                                    .font(.system(size: 11.5, weight: .medium))
                            }
                            .foregroundStyle(Color.accentColor)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Color.accentColor.opacity(0.12))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(Color.accentColor.opacity(0.65), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                            )
                        } else {
                            Color.clear
                                .frame(maxWidth: .infinity, minHeight: 24, maxHeight: 24)
                        }
                    }
                    .contentShape(Rectangle())
                    .onDrop(
                        of: [.utf8PlainText, .plainText, .text, .fileURL, .url],
                        delegate: QuickAccessEndDropDelegate(
                            store: store,
                            draggingFavoriteID: $draggingFavoriteID,
                            onExternalDrop: { providers in
                                loadURLsAndHandleQuickAccess(
                                    providers: providers,
                                    insertAt: store.favorites.count,
                                    fallbackFolder: nil
                                )
                            }
                        )
                    )
                    .dropDestination(for: URL.self) { urls, _ in
                        handleExternalURLsOnQuickAccess(urls: urls, insertAt: store.favorites.count, fallbackFolder: nil)
                    } isTargeted: { targeted in
                        isQuickAccessDropTargeted = targeted
                    }
        }
        .padding(.vertical, 2)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(isQuickAccessDropTargeted ? Color.accentColor.opacity(0.6) : Color.clear, lineWidth: 1.2)
        )
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            draggingFavoriteID = nil
            highlightedDropID = nil
        }
        .onChange(of: store.favorites) { _, _ in
            // 排序完成后若鼠标已松开则自动清理高亮状态
            if NSEvent.pressedMouseButtons == 0 {
                draggingFavoriteID = nil
                highlightedDropID = nil
            }
        }
    }

    private func handleExternalURLsOnQuickAccess(urls: [URL], insertAt index: Int, fallbackFolder: URL?) -> Bool {
        let resolved = store.resolveDroppedURLs(urls)
        guard !resolved.isEmpty else { return false }
        let isOption = NSEvent.modifierFlags.contains(.option)
        let folders = resolved.filter { url in
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
                return false
            }
            let isPackage = (try? url.resourceValues(forKeys: [.isPackageKey]).isPackage) ?? false
            return !isPackage
        }
        if !folders.isEmpty && folders.count == resolved.count {
            for (offset, folderURL) in folders.enumerated() {
                withAnimation(.easeInOut(duration: 0.15)) {
                    store.pinToFavorites(folderURL, at: index + offset)
                }
            }
            return true
        } else if let dest = fallbackFolder {
            store.handleDroppedURLs(resolved, into: dest, copy: isOption)
            return true
        } else {
            store.showToast(store.t("仅支持将文件夹拖入固定到快速访问", "Only folders can be pinned to Quick Access"), isError: true)
            return false
        }
    }

    private func loadURLsAndHandleQuickAccess(
        providers: [NSItemProvider],
        insertAt index: Int,
        fallbackFolder: URL?
    ) -> Bool {
        // 若为应用内窗格发起的拖拽，直接复用精确 URL 列表，彻底规避 NSItemProvider 解码兼容问题
        if !store.activeDragURLs.isEmpty {
            let internalURLs = store.activeDragURLs
            return handleExternalURLsOnQuickAccess(urls: internalURLs, insertAt: index, fallbackFolder: fallbackFolder)
        }

        let matching = providers.filter {
            $0.canLoadObject(ofClass: NSURL.self)
                || $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
                || $0.hasItemConformingToTypeIdentifier(UTType.url.identifier)
        }
        guard !matching.isEmpty else { return false }

        let group = DispatchGroup()
        let lock = NSLock()
        var urls: [URL] = []

        for provider in matching {
            group.enter()
            if provider.canLoadObject(ofClass: NSURL.self) {
                _ = provider.loadObject(ofClass: NSURL.self) { obj, _ in
                    defer { group.leave() }
                    if let nsURL = obj as? NSURL, let url = nsURL as URL? {
                        lock.lock(); urls.append(url.standardizedFileURL); lock.unlock()
                    }
                }
            } else {
                let typeID = provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
                    ? UTType.fileURL.identifier
                    : UTType.url.identifier
                provider.loadItem(forTypeIdentifier: typeID, options: nil) { item, _ in
                    defer { group.leave() }
                    if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                        lock.lock(); urls.append(url.standardizedFileURL); lock.unlock()
                    } else if let url = item as? URL {
                        lock.lock(); urls.append(url.standardizedFileURL); lock.unlock()
                    } else if let str = item as? String, let url = URL(string: str) {
                        lock.lock(); urls.append(url.standardizedFileURL); lock.unlock()
                    }
                }
            }
        }

        group.notify(queue: .main) {
            _ = handleExternalURLsOnQuickAccess(urls: urls, insertAt: index, fallbackFolder: fallbackFolder)
        }
        return true
    }

    // MARK: - 最近访问

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 3) {
            sectionHeader(title: store.t("最近访问", "Recent Folders"), isExpanded: $isRecentExpanded)
            if isRecentExpanded {
                ForEach(store.recentFolders.prefix(6), id: \.self) { url in
                    let isSelected = store.activeTab.currentURL.standardizedFileURL.path == url.standardizedFileURL.path
                    Button {
                        QuickLookCoordinator.shared.claimFocus()
                        store.navigateActiveTab(to: url)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "clock")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .frame(width: 18)
                            Text(url.lastPathComponent.isEmpty ? "/" : url.lastPathComponent)
                                .font(.system(size: 12.5))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 4)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.clear)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(url.path)
                    .draggable(url)
                    .contextMenu {
                        Button(store.t("复制路径", "Copy Path")) { store.copyPath(url) }
                        Divider()
                        Button(store.t("在新标签页中打开", "Open in New Tab")) { store.openInNewTab(url) }
                        Button(store.t("固定到快速访问", "Pin to Quick Access")) { store.pinToFavorites(url) }
                    }
                }
            }
        }
    }

    // MARK: - 磁盘卷

    private var volumesSection: some View {
        VStack(alignment: .leading, spacing: 3) {
            sectionHeader(title: store.t("磁盘位置", "Locations"), isExpanded: $isVolumesExpanded)
            if isVolumesExpanded {
                ForEach(store.volumes) { volume in
                    let isSelected = store.activeTab.currentURL.standardizedFileURL.path == volume.url.standardizedFileURL.path
                    HStack(spacing: 4) {
                        Button {
                            QuickLookCoordinator.shared.claimFocus()
                            store.navigateActiveTab(to: volume.url)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: volume.isRemovable ? "externaldrive" : "internaldrive")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                                    .frame(width: 18)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(volume.name)
                                        .font(.system(size: 13))
                                        .lineLimit(1)
                                    if let avail = volume.availableCapacity {
                                        Text(store.t("可用 \(ByteFormatters.format(avail))", "\(ByteFormatters.format(avail)) free"))
                                            .font(.system(size: 10))
                                            .foregroundStyle(.secondary)
                                            .monospacedDigit()
                                    }
                                }
                                Spacer(minLength: 2)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if volume.isEjectable || volume.isRemovable {
                            Button {
                                store.ejectVolume(volume)
                            } label: {
                                Image(systemName: "eject.fill")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 20, height: 20)
                            }
                            .buttonStyle(.plain)
                            .help(store.t("推出 \(volume.name)", "Eject \(volume.name)"))
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(isSelected ? Color.accentColor.opacity(0.16) : Color.clear)
                    )
                }
            }
        }
    }

    // MARK: - Finder 标签

    private var tagsSection: some View {
        VStack(alignment: .leading, spacing: 3) {
            sectionHeader(title: store.t("标签", "Tags"), isExpanded: $isTagsExpanded)
            if isTagsExpanded {
                ForEach(FinderTag.standardTags) { tag in
                    let isActive = store.activeTab.activeTagFilter == tag.name
                    Button {
                        QuickLookCoordinator.shared.claimFocus()
                        if isActive {
                            store.activeTab.activeTagFilter = nil
                        } else {
                            store.activeTab.activeTagFilter = tag.name
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(finderTagSwiftUIColor(tag.colorIndex))
                                .frame(width: 9, height: 9)
                                .frame(width: 18)
                            Text(L10n.tagDisplayName(tag.name, lang: store.lang))
                                .font(.system(size: 12.5))
                            Spacer()
                            if isActive {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(isActive ? Color.accentColor.opacity(0.14) : Color.clear)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - 完整可展开文件夹树

    private var folderTreeSection: some View {
        VStack(alignment: .leading, spacing: 3) {
            sectionHeader(title: store.t("文件夹树", "Folder Tree"), isExpanded: $isTreeExpanded)
            if isTreeExpanded {
                let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
                FolderTreeNodeView(
                    url: home,
                    displayName: home.lastPathComponent,
                    depth: 0,
                    initiallyExpanded: true,
                    store: store
                )
                .id("tree-home-\(store.treeRefreshToken.uuidString)")

                FolderTreeNodeView(
                    url: URL(fileURLWithPath: "/"),
                    displayName: "Macintosh HD (/)",
                    depth: 0,
                    initiallyExpanded: false,
                    store: store
                )
                .id("tree-root-\(store.treeRefreshToken.uuidString)")
            }
        }
    }

    private func sectionHeader(title: String, isExpanded: Binding<Bool>) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.14)) {
                isExpanded.wrappedValue.toggle()
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: isExpanded.wrappedValue ? "chevron.down" : "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .frame(width: 12)
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                Spacer()
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// 快速访问单行视图（不使用 Button 包裹，避免 macOS Button 吞掉拖拽手势）
private struct QuickAccessRowView: View {
    let fav: FavoriteLocation
    let displayTitle: String
    let isSelected: Bool
    let isBeingDragged: Bool
    let isDropHighlight: Bool
    let onTap: () -> Void

    @State private var isHovered = false

    private var resolvedIconName: String {
        if fav.systemImage == "folder" {
            return "folder.fill"
        }
        return fav.systemImage
    }

    private var resolvedIconColor: Color {
        if let custom = fav.iconColor.swiftUIColor {
            return custom
        }
        if isSelected {
            return Color.accentColor
        }
        return fav.systemImage == "folder" ? Color.secondary.opacity(0.85) : Color.secondary
    }

    private var selectedBackgroundTint: Color {
        if let custom = fav.iconColor.swiftUIColor {
            return custom.opacity(0.16)
        }
        return Color.accentColor.opacity(0.16)
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: resolvedIconName)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(resolvedIconColor)
                .frame(width: 18)
            Text(displayTitle)
                .font(.system(size: 13))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 4)
            if isHovered {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(
                    isDropHighlight
                        ? Color.accentColor.opacity(0.24)
                        : (isSelected ? selectedBackgroundTint : (isHovered ? Color.primary.opacity(0.05) : Color.clear))
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(
                    isDropHighlight || isBeingDragged ? Color.accentColor.opacity(0.85) : Color.clear,
                    lineWidth: 1.2
                )
        )
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovered = hovering
        }
        .onTapGesture {
            onTap()
        }
        .help(fav.url.path)
    }
}

/// 快速访问底部追加拖放委托
private struct QuickAccessEndDropDelegate: DropDelegate {
    let store: WorkspaceStore
    @Binding var draggingFavoriteID: String?
    let onExternalDrop: ([NSItemProvider]) -> Bool

    func dropEntered(info: DropInfo) {
        if let draggingID = draggingFavoriteID {
            withAnimation(.easeInOut(duration: 0.15)) {
                store.moveFavoriteToEnd(fromID: draggingID)
            }
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        if draggingFavoriteID != nil {
            return DropProposal(operation: .move)
        }
        if info.hasItemsConforming(to: [.fileURL, .url]) {
            return DropProposal(operation: .copy)
        }
        return DropProposal(operation: .forbidden)
    }

    func performDrop(info: DropInfo) -> Bool {
        if draggingFavoriteID != nil {
            draggingFavoriteID = nil
            store.saveFavorites()
            return true
        }
        return onExternalDrop(info.itemProviders(for: [.fileURL, .url]))
    }
}

/// Quick Access 拖拽重排与外部文件/文件夹拖入委托
private struct QuickAccessRowDropDelegate: DropDelegate {
    let targetFavorite: FavoriteLocation
    let targetIndex: Int
    let store: WorkspaceStore
    @Binding var draggingFavoriteID: String?
    @Binding var highlightedDropID: String?
    let onExternalDrop: ([NSItemProvider]) -> Bool

    func dropEntered(info: DropInfo) {
        if let draggingID = draggingFavoriteID {
            if draggingID != targetFavorite.id {
                withAnimation(.easeInOut(duration: 0.15)) {
                    store.moveFavorite(fromID: draggingID, toID: targetFavorite.id)
                }
            }
        } else if info.hasItemsConforming(to: [.fileURL, .url]) {
            highlightedDropID = targetFavorite.id
        }
    }

    func dropExited(info: DropInfo) {
        if highlightedDropID == targetFavorite.id {
            highlightedDropID = nil
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        if draggingFavoriteID != nil {
            return DropProposal(operation: .move)
        }
        if info.hasItemsConforming(to: [.fileURL, .url]) || !store.activeDragURLs.isEmpty {
            let draggingFoldersOnly = !store.activeDragURLs.isEmpty && store.activeDragURLs.allSatisfy { url in
                var isDir: ObjCBool = false
                return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
            }
            if draggingFoldersOnly {
                return DropProposal(operation: .copy)
            }
            let isOption = NSEvent.modifierFlags.contains(.option)
            return DropProposal(operation: isOption ? .copy : .move)
        }
        return DropProposal(operation: .forbidden)
    }

    func performDrop(info: DropInfo) -> Bool {
        highlightedDropID = nil
        if draggingFavoriteID != nil {
            draggingFavoriteID = nil
            store.saveFavorites()
            return true
        }
        let providers = info.itemProviders(for: [.fileURL, .url])
        return onExternalDrop(providers)
    }
}

/// 懒加载递归目录树节点（支持直接拖拽文件夹到快速访问）
private struct FolderTreeNodeView: View {
    let url: URL
    let displayName: String
    let depth: Int
    let initiallyExpanded: Bool
    @ObservedObject var store: WorkspaceStore

    @State private var isExpanded: Bool = false
    @State private var children: [FileItem]? = nil

    private var isSelected: Bool {
        store.activeTab.currentURL == url.standardizedFileURL
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Button {
                    toggleExpand()
                } label: {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 14, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    QuickLookCoordinator.shared.claimFocus()
                    store.navigateActiveTab(to: url)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: isExpanded ? "folder.fill" : "folder")
                            .font(.system(size: 12))
                            .foregroundStyle(isSelected ? Color.accentColor : Color(nsColor: .systemBlue).opacity(0.85))
                        Text(displayName)
                            .font(.system(size: 12.5))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 2)
                    }
                    .padding(.vertical, 3)
                    .padding(.trailing, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.leading, CGFloat(depth) * 14 + 4)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.16) : Color.clear)
            )
            .draggable(url)
            .contextMenu {
                Button(store.t("复制路径", "Copy Path")) { store.copyPath(url) }
                Divider()
                Button(store.t("在当前窗格打开", "Open in Active Pane")) { store.navigateActiveTab(to: url) }
                Button(store.t("在新标签页中打开", "Open in New Tab")) { store.openInNewTab(url) }
                Button(store.t("在右侧窗格中打开", "Open in Right Pane")) { store.openInNewTab(url, side: .right) }
                Divider()
                Button(store.t("固定到快速访问", "Pin to Quick Access")) { store.pinToFavorites(url) }
                Button(store.t("在终端中打开", "Open in Terminal")) { store.openInTerminal(url) }
            }

            if isExpanded, let children {
                ForEach(children) { child in
                    FolderTreeNodeView(
                        url: child.url,
                        displayName: child.name,
                        depth: depth + 1,
                        initiallyExpanded: false,
                        store: store
                    )
                }
            }
        }
        .onAppear {
            if initiallyExpanded && children == nil {
                isExpanded = true
                loadChildren()
            }
        }
        .onChange(of: store.activeTab.showHiddenFiles) { _, _ in
            if isExpanded { loadChildren() }
        }
    }

    private func toggleExpand() {
        isExpanded.toggle()
        if isExpanded && children == nil {
            loadChildren()
        }
    }

    private func loadChildren() {
        children = store.service.listSubdirectories(at: url, showHidden: store.activeTab.showHiddenFiles)
    }
}
