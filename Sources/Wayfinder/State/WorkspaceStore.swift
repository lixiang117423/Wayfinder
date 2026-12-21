// Wayfinder 全局工作区状态：稳定 FileID 选择、撤销重做、冲突处理、任务队列、会话恢复、分组与偏好配置

import AppKit
import Combine
import Foundation
import SwiftUI
import WayfinderCore

/// 快速访问图标自定义颜色（Google Calendar 官方 11 色 + 默认）
public enum FavoriteColor: String, CaseIterable, Codable, Sendable, Identifiable {
    case `default`
    case tomato      // #D50000 番茄红
    case flamingo    // #E67C73 火烈鸟
    case tangerine   // #F4511E 橘红色
    case banana      // #F6BF26 香蕉黄
    case sage        // #33B679 鼠尾草绿
    case basil       // #0B8043 罗勒绿
    case peacock     // #039BE5 孔雀蓝
    case blueberry   // #3F51B5 蓝莓蓝
    case lavender    // #7986CB 薰衣草紫
    case grape       // #8E24AA 葡萄紫
    case graphite    // #616161 石墨灰

    public var id: String { rawValue }

    /// 兼容旧版颜色编码，避免升级后已设颜色丢失
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        if let exact = FavoriteColor(rawValue: raw) {
            self = exact
            return
        }
        switch raw {
        case "red": self = .tomato
        case "pink": self = .flamingo
        case "orange": self = .tangerine
        case "yellow": self = .banana
        case "teal": self = .sage
        case "green": self = .basil
        case "blue": self = .peacock
        case "indigo": self = .blueberry
        case "purple": self = .grape
        case "brown": self = .graphite
        default: self = .default
        }
    }

    public func displayTitle(lang: AppLanguage) -> String {
        switch self {
        case .default: return L10n.text("默认", "Default", lang: lang)
        case .tomato: return L10n.text("番茄红", "Tomato", lang: lang)
        case .flamingo: return L10n.text("火烈鸟", "Flamingo", lang: lang)
        case .tangerine: return L10n.text("橘红色", "Tangerine", lang: lang)
        case .banana: return L10n.text("香蕉黄", "Banana", lang: lang)
        case .sage: return L10n.text("鼠尾草绿", "Sage", lang: lang)
        case .basil: return L10n.text("罗勒绿", "Basil", lang: lang)
        case .peacock: return L10n.text("孔雀蓝", "Peacock", lang: lang)
        case .blueberry: return L10n.text("蓝莓蓝", "Blueberry", lang: lang)
        case .lavender: return L10n.text("薰衣草紫", "Lavender", lang: lang)
        case .grape: return L10n.text("葡萄紫", "Grape", lang: lang)
        case .graphite: return L10n.text("石墨灰", "Graphite", lang: lang)
        }
    }

    public var rgbHex: UInt32? {
        switch self {
        case .default: return nil
        case .tomato: return 0xD50000
        case .flamingo: return 0xE67C73
        case .tangerine: return 0xF4511E
        case .banana: return 0xF6BF26
        case .sage: return 0x33B679
        case .basil: return 0x0B8043
        case .peacock: return 0x039BE5
        case .blueberry: return 0x3F51B5
        case .lavender: return 0x7986CB
        case .grape: return 0x8E24AA
        case .graphite: return 0x616161
        }
    }

    public var nsColor: NSColor? {
        guard let hex = rgbHex else { return nil }
        let r = CGFloat((hex >> 16) & 0xFF) / 255.0
        let g = CGFloat((hex >> 8) & 0xFF) / 255.0
        let b = CGFloat(hex & 0xFF) / 255.0
        return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
    }

    public var swiftUIColor: Color? {
        nsColor.map { Color(nsColor: $0) }
    }

    /// 生成非模板色点图标，确保 macOS 右键菜单中直接显示真实彩色圆点
    public var menuSwatchImage: NSImage {
        let size = NSSize(width: 12, height: 12)
        let image = NSImage(size: size)
        image.lockFocus()
        let rect = NSRect(x: 1, y: 1, width: 10, height: 10)
        let path = NSBezierPath(ovalIn: rect)
        if let color = nsColor {
            color.setFill()
            path.fill()
        } else {
            NSColor.secondaryLabelColor.withAlphaComponent(0.2).setFill()
            path.fill()
            NSColor.secondaryLabelColor.withAlphaComponent(0.75).setStroke()
            path.lineWidth = 1.2
            path.stroke()
        }
        image.unlockFocus()
        image.isTemplate = false
        return image
    }
}

/// 侧边栏快速访问分组（支持自定义名称、颜色、折叠状态与拖拽排序）
public struct FavoriteGroup: Identifiable, Hashable, Codable {
    public let id: String
    public var name: String
    public var color: FavoriteColor
    public var isCollapsed: Bool

    public init(
        id: String = UUID().uuidString,
        name: String,
        color: FavoriteColor = .default,
        isCollapsed: Bool = false
    ) {
        self.id = id
        self.name = name
        self.color = color
        self.isCollapsed = isCollapsed
    }

    enum CodingKeys: String, CodingKey {
        case id, name, color, isCollapsed
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        self.name = try container.decode(String.self, forKey: .name)
        self.color = try container.decodeIfPresent(FavoriteColor.self, forKey: .color) ?? .default
        self.isCollapsed = try container.decodeIfPresent(Bool.self, forKey: .isCollapsed) ?? false
    }
}

/// 新建或编辑快速访问分组的弹窗上下文
public struct FavoriteGroupEditorContext: Identifiable {
    public let id = UUID()
    public let editingGroup: FavoriteGroup?
    public let initialMemberFavoriteID: String?

    public init(editingGroup: FavoriteGroup? = nil, initialMemberFavoriteID: String? = nil) {
        self.editingGroup = editingGroup
        self.initialMemberFavoriteID = initialMemberFavoriteID
    }
}

/// 侧边栏收藏项（支持自由排序、自定义显示别名、图标颜色与所属分组，不改变磁盘实际目录名）
public struct FavoriteLocation: Identifiable, Hashable, Codable {
    public var id: String { url.standardizedFileURL.path }
    public var name: String
    public let url: URL
    public let systemImage: String
    public let isCustom: Bool
    public var hasCustomName: Bool
    public var iconColor: FavoriteColor
    public var groupID: String?

    public init(
        name: String,
        url: URL,
        systemImage: String,
        isCustom: Bool = false,
        hasCustomName: Bool = false,
        iconColor: FavoriteColor = .default,
        groupID: String? = nil
    ) {
        self.name = name
        self.url = url.standardizedFileURL
        self.systemImage = systemImage
        self.isCustom = isCustom
        self.hasCustomName = hasCustomName
        self.iconColor = iconColor
        self.groupID = groupID
    }

    enum CodingKeys: String, CodingKey {
        case name, url, systemImage, isCustom, hasCustomName, iconColor, groupID
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.name = try container.decode(String.self, forKey: .name)
        self.url = try container.decode(URL.self, forKey: .url).standardizedFileURL
        self.systemImage = try container.decode(String.self, forKey: .systemImage)
        self.isCustom = try container.decodeIfPresent(Bool.self, forKey: .isCustom) ?? false
        self.hasCustomName = try container.decodeIfPresent(Bool.self, forKey: .hasCustomName) ?? false
        self.iconColor = try container.decodeIfPresent(FavoriteColor.self, forKey: .iconColor) ?? .default
        self.groupID = try container.decodeIfPresent(String.self, forKey: .groupID)
    }
}

/// 轻提示消息
public struct ToastMessage: Equatable, Identifiable {
    public let id = UUID()
    public let text: String
    public let isError: Bool

    public init(text: String, isError: Bool = false) {
        self.text = text
        self.isError = isError
    }
}

/// 待用户确认的冲突批次上下文
public struct PendingConflictContext: Identifiable {
    public let id = UUID()
    public let conflict: FileConflict
    public let remainingCount: Int
    public let onResolve: (ConflictResolution, Bool) -> Void
}

/// 会话持久化快照
private struct SavedSession: Codable {
    let leftTabPaths: [String]
    let rightTabPaths: [String]
    let leftActiveIndex: Int
    let rightActiveIndex: Int
    let isDualPane: Bool
    let showSidebar: Bool
    let showInspector: Bool
}

/// 列表树形展平后的单行模型
public struct FlattenedTreeRow: Identifiable, Hashable {
    public var id: FileID { item.id }
    public let item: FileItem
    public let depth: Int
    public let isExpanded: Bool

    public init(item: FileItem, depth: Int, isExpanded: Bool) {
        self.item = item
        self.depth = depth
        self.isExpanded = isExpanded
    }
}

/// 单个标签页的目录浏览、历史、排序、分组、树形展开与稳定 FileID 选择状态
@MainActor
public final class TabState: ObservableObject, Identifiable {
    public let id = UUID()

    @Published public var currentURL: URL
    @Published public private(set) var history: [URL]
    @Published public private(set) var historyIndex: Int
    @Published public var items: [FileItem] = []
    @Published public var searchResults: [FileItem]? = nil {
        didSet { rebuildDerivedStateIfNeeded() }
    }
    @Published public var selectedIDs: Set<FileID> = []
    @Published public var lastSelectedID: FileID? = nil
    @Published public var sortConfig: SortDescriptorConfig = SortDescriptorConfig()
    @Published public var groupKey: GroupKey = .none
    @Published public var collapsedGroupIDs: Set<String> = []
    @Published public var viewMode: FileViewMode = .list
    @Published public var showHiddenFiles: Bool = false
    @Published public var calculateFolderSizes: Bool = false
    @Published public var filterQuery: String = "" {
        didSet {
            if filterQuery != oldValue {
                rebuildDerivedStateIfNeeded()
            }
        }
    }
    @Published public var searchScope: SearchScope = .currentFolder {
        didSet {
            if searchScope != oldValue {
                rebuildDerivedStateIfNeeded()
            }
        }
    }
    @Published public var quickFilter: QuickFilterKind = .all {
        didSet {
            if quickFilter != oldValue {
                rebuildDerivedStateIfNeeded()
            }
        }
    }
    @Published public var activeTagFilter: String? = nil {
        didSet {
            if activeTagFilter != oldValue {
                rebuildDerivedStateIfNeeded()
            }
        }
    }
    @Published public var isSearching: Bool = false
    @Published public var folderSizes: [URL: FolderSizeResult] = [:] {
        didSet { rebuildDerivedStateIfNeeded() }
    }
    @Published public var calculatingFolderURLs: Set<URL> = []
    @Published public var expandedFolderURLs: Set<URL> = []
    @Published public var expandedChildrenCache: [URL: [FileItem]] = [:]
    @Published public var isExpandingTree: Bool = false
    @Published public var isTreeTruncated: Bool = false
    @Published public var lockedDirectoryURL: URL? = nil
    @Published public var errorMessage: String? = nil
    @Published public var availableSpace: Int64? = nil

    // 缓存的衍生列表与预格式化元数据：避免每次点击/渲染重复排序与创建 Formatter
    public private(set) var displayedItems: [FileItem] = []
    public private(set) var groupedSections: [FileGroupSection] = []
    public private(set) var flattenedTreeRows: [FlattenedTreeRow] = []
    public private(set) var visibleItems: [FileItem] = []
    public private(set) var visibleItemByID: [FileID: FileItem] = [:]
    public private(set) var hasExpandableFolders: Bool = false
    public private(set) var formattedDateByID: [FileID: String] = [:]
    public private(set) var formattedSizeByID: [FileID: String] = [:]

    private let service: FileSystemService
    private let sizeCalculator: FolderSizeCalculator
    private let watcher = DirectoryWatcher()
    private var sizeCalculationTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private var expandAllTask: Task<Void, Never>?
    private var reloadTask: Task<Void, Never>?
    private var reloadGeneration: Int = 0
    private var suppressDerivedRebuild = false

    private static let cachedDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm"
        return df
    }()

    /// 导航完成回调（供 WorkspaceStore 记录最近访问与读取目录视图记忆）
    public var onNavigate: ((URL) -> Void)?
    /// 视图设置变更回调（供持久化每目录独立视图记忆）
    public var onViewSettingChanged: ((URL, FolderViewSetting) -> Void)?
    /// 当窗格处于目录锁定态但收到切换目录请求时回调（供 WorkspaceStore 自动路由到左侧窗格）
    public var onLockedNavigationBlocked: ((URL) -> Void)?

    public var isDirectoryLocked: Bool { lockedDirectoryURL != nil }

    public var title: String {
        let name = currentURL.lastPathComponent
        return name.isEmpty || name == "/" ? "Macintosh HD" : name
    }

    public var canGoBack: Bool { !isDirectoryLocked && historyIndex > 0 }
    public var canGoForward: Bool { !isDirectoryLocked && historyIndex < history.count - 1 }
    public var canGoUp: Bool { !isDirectoryLocked && currentURL.path != "/" }

    /// 按当前展示顺序返回已选条目（O(1) 单选直查，避免每次点击重排目录）
    public var selectedItems: [FileItem] {
        if selectedIDs.isEmpty { return [] }
        if selectedIDs.count == 1, let onlyID = selectedIDs.first {
            return visibleItemByID[onlyID].map { [$0] } ?? []
        }
        return visibleItems.filter { selectedIDs.contains($0.id) }
    }

    private func rebuildDerivedStateIfNeeded() {
        guard !suppressDerivedRebuild else { return }
        rebuildDerivedState()
    }

    /// 一次性重建排序列表、分组、树形展平行与日期/大小格式化缓存
    private func rebuildDerivedState() {
        let query = filterQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        var base: [FileItem]
        let isSearchRankingMode: Bool

        if searchScope != .currentFolder && !query.isEmpty {
            base = searchResults ?? []
            isSearchRankingMode = true
        } else if !query.isEmpty {
            base = FuzzySearchScorer.rank(items: items, query: query)
            isSearchRankingMode = true
        } else {
            base = items
            isSearchRankingMode = false
        }

        if quickFilter != .all {
            base = base.filter { DirectoryOrganizer.matchesQuickFilter($0, filter: quickFilter) }
        }

        if let tag = activeTagFilter {
            base = base.filter { item in
                item.tags.contains(where: { $0.name.caseInsensitiveCompare(tag) == .orderedSame })
            }
        }

        let sortedTop: [FileItem] = isSearchRankingMode
            ? base
            : service.sortItems(base, by: sortConfig, folderSizes: folderSizes)
        displayedItems = sortedTop
        hasExpandableFolders = items.contains(where: \.isBrowsableFolder)

        if groupKey != .none {
            groupedSections = DirectoryOrganizer.group(sortedTop, by: groupKey, folderSizes: folderSizes)
        } else {
            groupedSections = sortedTop.isEmpty
                ? []
                : [FileGroupSection(id: "all", title: "All Items", items: sortedTop)]
        }

        let rows: [FlattenedTreeRow]
        if viewMode == .list && groupKey == .none && query.isEmpty {
            var built: [FlattenedTreeRow] = []
            built.reserveCapacity(sortedTop.count + expandedFolderURLs.count * 4)
            var visited: Set<URL> = [currentURL.standardizedFileURL]

            func appendRows(_ list: [FileItem], depth: Int) {
                for item in list {
                    let stdURL = item.url.standardizedFileURL
                    let expanded = item.isBrowsableFolder && expandedFolderURLs.contains(stdURL)
                    built.append(FlattenedTreeRow(item: item, depth: depth, isExpanded: expanded))
                    if expanded && !visited.contains(stdURL) {
                        visited.insert(stdURL)
                        var rawChildren = expandedChildrenCache[stdURL] ?? []
                        if quickFilter != .all {
                            rawChildren = rawChildren.filter { DirectoryOrganizer.matchesQuickFilter($0, filter: quickFilter) }
                        }
                        if let tag = activeTagFilter {
                            rawChildren = rawChildren.filter { child in
                                child.tags.contains(where: { $0.name.caseInsensitiveCompare(tag) == .orderedSame })
                            }
                        }
                        let sortedChildren = service.sortItems(rawChildren, by: sortConfig, folderSizes: folderSizes)
                        appendRows(sortedChildren, depth: depth + 1)
                    }
                }
            }

            appendRows(sortedTop, depth: 0)
            rows = built
        } else {
            rows = sortedTop.map { FlattenedTreeRow(item: $0, depth: 0, isExpanded: false) }
        }

        flattenedTreeRows = rows
        let visible = rows.map(\.item)
        visibleItems = visible

        var byID: [FileID: FileItem] = Dictionary(minimumCapacity: visible.count)
        var dates: [FileID: String] = Dictionary(minimumCapacity: visible.count)
        var sizes: [FileID: String] = Dictionary(minimumCapacity: visible.count)
        for item in visible {
            byID[item.id] = item
            dates[item.id] = item.modificationDate.map { Self.cachedDateFormatter.string(from: $0) } ?? "--"
            if item.isBrowsableFolder {
                if let folderSize = folderSizes[item.url] {
                    sizes[item.id] = ByteFormatters.format(folderSize.totalBytes)
                } else {
                    sizes[item.id] = "--"
                }
            } else if let bytes = item.fileSize {
                sizes[item.id] = ByteFormatters.format(bytes)
            } else {
                sizes[item.id] = "--"
            }
        }
        visibleItemByID = byID
        formattedDateByID = dates
        formattedSizeByID = sizes
    }

    public init(
        initialURL: URL,
        service: FileSystemService = .shared,
        sizeCalculator: FolderSizeCalculator
    ) {
        let standardized = initialURL.standardizedFileURL
        self.currentURL = standardized
        self.history = [standardized]
        self.historyIndex = 0
        self.service = service
        self.sizeCalculator = sizeCalculator
        reload()
        startWatching()
    }

    deinit {
        sizeCalculationTask?.cancel()
        searchTask?.cancel()
        expandAllTask?.cancel()
        reloadTask?.cancel()
        watcher.stop()
    }

    /// 导航到指定目录（支持后台异步加载目录内容，避免大目录阻塞主线程）
    public func navigate(to url: URL, recordHistory: Bool = true, selectingItemURL: URL? = nil) {
        let standardized = url.standardizedFileURL
        if let locked = lockedDirectoryURL, standardized != locked {
            onLockedNavigationBlocked?(standardized)
            return
        }
        do {
            let validURL = try service.validateDirectory(standardized)
            if validURL == currentURL && errorMessage == nil {
                reloadAsync(preservingSelection: true, selectingItemURL: selectingItemURL)
                return
            }
            if recordHistory {
                if historyIndex < history.count - 1 {
                    history.removeSubrange((historyIndex + 1)..<history.count)
                }
                history.append(validURL)
                historyIndex = history.count - 1
            }
            suppressDerivedRebuild = true
            currentURL = validURL
            selectedIDs.removeAll()
            lastSelectedID = nil
            filterQuery = ""
            quickFilter = .all
            activeTagFilter = nil
            searchResults = nil
            isSearching = false
            collapsedGroupIDs.removeAll()
            expandedFolderURLs.removeAll()
            expandedChildrenCache.removeAll()
            isExpandingTree = false
            isTreeTruncated = false
            expandAllTask?.cancel()
            searchTask?.cancel()
            onNavigate?(validURL)
            suppressDerivedRebuild = false
            reloadAsync(preservingSelection: false, selectingItemURL: selectingItemURL)
            startWatching()
        } catch {
            suppressDerivedRebuild = false
            errorMessage = error.localizedDescription
        }
    }

    public func goBack() {
        guard canGoBack else { return }
        historyIndex -= 1
        navigate(to: history[historyIndex], recordHistory: false)
    }

    public func goForward() {
        guard canGoForward else { return }
        historyIndex += 1
        navigate(to: history[historyIndex], recordHistory: false)
    }

    public func jumpHistory(to index: Int) {
        guard index >= 0 && index < history.count else { return }
        historyIndex = index
        navigate(to: history[index], recordHistory: false)
    }

    public func goUp() {
        guard canGoUp else { return }
        let previous = currentURL
        let parent = currentURL.deletingLastPathComponent().standardizedFileURL
        navigate(to: parent, recordHistory: true, selectingItemURL: previous)
    }

    /// 将当前标签页锁定到指定目录（如右侧窗格固定展示下载目录）
    public func lockToDirectory(_ url: URL) {
        let target = url.standardizedFileURL
        lockedDirectoryURL = target
        history = [target]
        historyIndex = 0
        if currentURL != target {
            navigate(to: target, recordHistory: false)
        } else {
            reloadAsync(preservingSelection: true)
        }
    }

    /// 解除目录锁定，恢复自由导航
    public func unlockDirectory() {
        lockedDirectoryURL = nil
    }

    /// 按 URL 列表更新选中状态（用于操作完成后自动定位新文件，支持展开子树内条目）
    public func select(urls: [URL]) {
        let targetSet = Set(urls.map(\.standardizedFileURL))
        let matching = visibleItems.filter { targetSet.contains($0.url) }
        selectedIDs = Set(matching.map(\.id))
        lastSelectedID = matching.first?.id
    }

    /// 后台异步刷新目录与已展开子树（主线程零阻塞）
    public func reloadAsync(preservingSelection: Bool = true, selectingItemURL: URL? = nil) {
        reloadTask?.cancel()
        reloadGeneration += 1
        let gen = reloadGeneration
        let targetURL = currentURL.standardizedFileURL
        let showHidden = showHiddenFiles
        let sort = sortConfig
        let sizes = folderSizes
        let expandedSnapshot = expandedFolderURLs
        let svc = service

        reloadTask = Task.detached(priority: .userInitiated) {
            do {
                let loaded = try svc.listDirectory(
                    at: targetURL,
                    showHidden: showHidden,
                    sort: sort,
                    folderSizes: sizes
                )
                let avail = svc.availableDiskSpace(for: targetURL)
                var refreshedCache: [URL: [FileItem]] = [:]
                var stillExpanded: Set<URL> = []
                for folderURL in expandedSnapshot {
                    if Task.isCancelled { return }
                    if let children = try? svc.listDirectory(
                        at: folderURL,
                        showHidden: showHidden,
                        sort: sort,
                        folderSizes: sizes
                    ) {
                        refreshedCache[folderURL] = children
                        stillExpanded.insert(folderURL)
                    }
                }
                if Task.isCancelled { return }
                let finalCache = refreshedCache
                let finalExpanded = stillExpanded
                await MainActor.run { [weak self] in
                    guard let self, self.reloadGeneration == gen, self.currentURL.standardizedFileURL == targetURL else { return }
                    self.applyLoadedDirectory(
                        loaded: loaded,
                        availableSpace: avail,
                        refreshedCache: finalCache,
                        stillExpanded: finalExpanded,
                        preservingSelection: preservingSelection,
                        selectingItemURL: selectingItemURL
                    )
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self, self.reloadGeneration == gen, self.currentURL.standardizedFileURL == targetURL else { return }
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    /// 同步刷新当前目录内容及所有已展开子树（用于立即生效的文件操作后）
    public func reload(preservingSelection: Bool = true) {
        reloadTask?.cancel()
        reloadGeneration += 1
        do {
            let loaded = try service.listDirectory(
                at: currentURL,
                showHidden: showHiddenFiles,
                sort: sortConfig,
                folderSizes: folderSizes
            )
            let avail = service.availableDiskSpace(for: currentURL)
            var refreshedCache: [URL: [FileItem]] = [:]
            var stillExpanded: Set<URL> = []
            for folderURL in expandedFolderURLs {
                if let children = try? service.listDirectory(
                    at: folderURL,
                    showHidden: showHiddenFiles,
                    sort: sortConfig,
                    folderSizes: folderSizes
                ) {
                    refreshedCache[folderURL] = children
                    stillExpanded.insert(folderURL)
                }
            }
            applyLoadedDirectory(
                loaded: loaded,
                availableSpace: avail,
                refreshedCache: refreshedCache,
                stillExpanded: stillExpanded,
                preservingSelection: preservingSelection,
                selectingItemURL: nil
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func applyLoadedDirectory(
        loaded: [FileItem],
        availableSpace avail: Int64?,
        refreshedCache: [URL: [FileItem]],
        stillExpanded: Set<URL>,
        preservingSelection: Bool,
        selectingItemURL: URL?
    ) {
        suppressDerivedRebuild = true
        items = loaded
        errorMessage = nil
        availableSpace = avail
        expandedFolderURLs = stillExpanded
        expandedChildrenCache = refreshedCache
        suppressDerivedRebuild = false
        rebuildDerivedState()

        if let selectingItemURL,
           let match = items.first(where: { $0.url == selectingItemURL.standardizedFileURL }) {
            selectedIDs = [match.id]
            lastSelectedID = match.id
        } else if preservingSelection {
            selectedIDs = selectedIDs.filter { visibleItemByID[$0] != nil }
            if let last = lastSelectedID, visibleItemByID[last] == nil {
                lastSelectedID = selectedIDs.first
            }
        } else {
            selectedIDs.removeAll()
            lastSelectedID = nil
        }

        if calculateFolderSizes {
            scheduleFolderSizeCalculation()
        }
    }

    // MARK: - 主窗口树形展开与收起

    public func toggleFolderExpansion(_ item: FileItem, recursive: Bool = false) {
        guard item.isBrowsableFolder else { return }
        let stdURL = item.url.standardizedFileURL
        if expandedFolderURLs.contains(stdURL) {
            collapseFolder(at: stdURL)
        } else {
            expandFolder(at: stdURL, recursive: recursive)
        }
    }

    public func expandFolder(at url: URL, recursive: Bool = false) {
        let stdURL = url.standardizedFileURL
        guard let children = try? service.listDirectory(
            at: stdURL,
            showHidden: showHiddenFiles,
            sort: sortConfig,
            folderSizes: folderSizes
        ) else { return }
        expandedChildrenCache[stdURL] = children
        expandedFolderURLs.insert(stdURL)

        if recursive {
            for child in children where child.isBrowsableFolder {
                let childURL = child.url.standardizedFileURL
                if let grandChildren = try? service.listDirectory(
                    at: childURL,
                    showHidden: showHiddenFiles,
                    sort: sortConfig,
                    folderSizes: folderSizes
                ) {
                    expandedChildrenCache[childURL] = grandChildren
                    expandedFolderURLs.insert(childURL)
                }
            }
        }
        rebuildDerivedState()
    }

    public func collapseFolder(at url: URL) {
        let stdURL = url.standardizedFileURL
        let prefix = stdURL.path.hasSuffix("/") ? stdURL.path : stdURL.path + "/"
        expandedFolderURLs = expandedFolderURLs.filter { existing in
            existing != stdURL && !existing.path.hasPrefix(prefix)
        }
        expandedChildrenCache = expandedChildrenCache.filter { key, _ in
            key != stdURL && !key.path.hasPrefix(prefix)
        }
        rebuildDerivedState()
        selectedIDs = selectedIDs.filter { visibleItemByID[$0] != nil }
    }

    /// 异步一键展开当前目录全部子文件夹（自动切换为树形列表模式并带安全上限）
    public func expandAllFolders(onComplete: ((TreeExpansionSnapshot) -> Void)? = nil) {
        expandAllTask?.cancel()
        if viewMode != .list {
            setViewMode(.list)
        }
        if groupKey != .none {
            setGroupKey(.none)
        }
        if !filterQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            filterQuery = ""
        }

        let targetURL = currentURL.standardizedFileURL
        let showHidden = showHiddenFiles
        let sort = sortConfig
        let sizes = folderSizes
        let svc = service
        isExpandingTree = true

        expandAllTask = Task.detached(priority: .userInitiated) {
            let snapshot = svc.collectTreeExpansion(
                at: targetURL,
                showHidden: showHidden,
                sort: sort,
                folderSizes: sizes
            )
            await MainActor.run { [weak self] in
                guard let self else { return }
                guard !Task.isCancelled, self.currentURL.standardizedFileURL == targetURL else {
                    self.isExpandingTree = false
                    return
                }
                self.expandedChildrenCache = snapshot.childrenByFolder
                self.expandedFolderURLs = snapshot.expandedFolderURLs
                self.isTreeTruncated = snapshot.reachedLimit
                self.isExpandingTree = false
                self.rebuildDerivedState()
                onComplete?(snapshot)
            }
        }
    }

    public func collapseAllFolders() {
        expandAllTask?.cancel()
        isExpandingTree = false
        isTreeTruncated = false
        expandedFolderURLs.removeAll()
        expandedChildrenCache.removeAll()
        rebuildDerivedState()
        selectedIDs = selectedIDs.filter { visibleItemByID[$0] != nil }
    }

    /// 右方向键：展开折叠文件夹，或已展开时跳入第一个子项
    public func handleRightArrowTreeNavigation() {
        let rows = flattenedTreeRows
        guard let currentID = lastSelectedID ?? selectedIDs.first,
              let idx = rows.firstIndex(where: { $0.id == currentID }) else { return }
        let row = rows[idx]
        guard row.item.isBrowsableFolder else { return }

        if !row.isExpanded {
            expandFolder(at: row.item.url)
        } else if idx + 1 < rows.count && rows[idx + 1].depth > row.depth {
            let childID = rows[idx + 1].id
            selectedIDs = [childID]
            lastSelectedID = childID
        }
    }

    /// 左方向键：已展开文件夹则收起；否则跳回父级文件夹
    public func handleLeftArrowTreeNavigation() {
        let rows = flattenedTreeRows
        guard let currentID = lastSelectedID ?? selectedIDs.first,
              let idx = rows.firstIndex(where: { $0.id == currentID }) else { return }
        let row = rows[idx]

        if row.item.isBrowsableFolder && row.isExpanded {
            collapseFolder(at: row.item.url)
        } else if row.depth > 0 {
            for backIdx in stride(from: idx - 1, through: 0, by: -1) {
                if rows[backIdx].depth == row.depth - 1 {
                    let parentID = rows[backIdx].id
                    selectedIDs = [parentID]
                    lastSelectedID = parentID
                    break
                }
            }
        }
    }

    public func toggleHiddenFiles() {
        showHiddenFiles.toggle()
        reloadAsync(preservingSelection: true)
        if searchScope != .currentFolder && !filterQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            triggerSearchIfNeeded()
        }
    }

    public func toggleFoldersFirst() {
        sortConfig.foldersFirst.toggle()
        items = service.sortItems(items, by: sortConfig, folderSizes: folderSizes)
        rebuildDerivedState()
        emitViewSetting()
    }

    public func setSort(field: SortField) {
        if sortConfig.field == field {
            sortConfig.ascending.toggle()
        } else {
            sortConfig.field = field
            sortConfig.ascending = (field == .name || field == .kind || field == .fileExtension)
        }
        items = service.sortItems(items, by: sortConfig, folderSizes: folderSizes)
        rebuildDerivedState()
        emitViewSetting()
    }

    public func setGroupKey(_ key: GroupKey) {
        groupKey = key
        collapsedGroupIDs.removeAll()
        rebuildDerivedState()
        emitViewSetting()
    }

    public func setViewMode(_ mode: FileViewMode) {
        viewMode = mode
        rebuildDerivedState()
        emitViewSetting()
    }

    public func applySavedSetting(_ setting: FolderViewSetting) {
        sortConfig = setting.sortConfig
        groupKey = setting.groupKey
        viewMode = setting.viewMode
        rebuildDerivedState()
    }

    private func emitViewSetting() {
        let setting = FolderViewSetting(sortConfig: sortConfig, groupKey: groupKey, viewMode: viewMode)
        onViewSettingChanged?(currentURL, setting)
    }

    public func toggleGroupCollapsed(_ groupID: String) {
        if collapsedGroupIDs.contains(groupID) {
            collapsedGroupIDs.remove(groupID)
        } else {
            collapsedGroupIDs.insert(groupID)
        }
    }

    public func toggleCalculateFolderSizes() {
        calculateFolderSizes.toggle()
        if calculateFolderSizes {
            scheduleFolderSizeCalculation()
        } else {
            sizeCalculationTask?.cancel()
            calculatingFolderURLs.removeAll()
        }
    }

    public func calculateSingleFolderSize(for item: FileItem) {
        guard item.isBrowsableFolder else { return }
        calculatingFolderURLs.insert(item.url)
        Task {
            defer { calculatingFolderURLs.remove(item.url) }
            let result = await sizeCalculator.calculateSize(
                for: item.url,
                modificationDate: item.modificationDate
            )
            folderSizes[item.url] = result
        }
    }

    /// 触发当前目录模糊筛选 / fd 子目录极速搜索 / 目录或全盘类 Raycast 聚焦搜索
    public func triggerSearchIfNeeded() {
        searchTask?.cancel()
        let query = filterQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard searchScope != .currentFolder && !query.isEmpty else {
            searchResults = nil
            isSearching = false
            return
        }

        let targetURL = currentURL
        let hidden = showHiddenFiles
        let scope = searchScope
        isSearching = true

        searchTask = Task {
            try? await Task.sleep(nanoseconds: 140_000_000)
            guard !Task.isCancelled else { return }
            let hits: [FileItem]
            switch scope {
            case .currentFolder:
                hits = []
            case .subfolders:
                hits = await SearchEngine.fastSubfolderSearch(
                    in: targetURL,
                    query: query,
                    showHidden: hidden,
                    service: service
                )
            case .spotlightLocal:
                hits = await SearchEngine.spotlightSearch(
                    in: targetURL,
                    query: query,
                    service: service
                )
            case .spotlightGlobal:
                hits = await SearchEngine.spotlightSearch(
                    in: nil,
                    query: query,
                    service: service
                )
            }
            guard !Task.isCancelled else { return }
            searchResults = hits
            isSearching = false
        }
    }

    private func scheduleFolderSizeCalculation() {
        sizeCalculationTask?.cancel()
        calculatingFolderURLs.removeAll()
        let folders = items.filter(\.isBrowsableFolder)
        guard !folders.isEmpty else { return }

        sizeCalculationTask = Task {
            defer { calculatingFolderURLs.removeAll() }
            for folder in folders {
                if Task.isCancelled { break }
                if let cached = await sizeCalculator.cachedSize(
                    for: folder.url,
                    modificationDate: folder.modificationDate
                ) {
                    folderSizes[folder.url] = cached
                    continue
                }
                calculatingFolderURLs.insert(folder.url)
                let result = await sizeCalculator.calculateSize(
                    for: folder.url,
                    modificationDate: folder.modificationDate
                )
                calculatingFolderURLs.remove(folder.url)
                if Task.isCancelled { break }
                folderSizes[folder.url] = result
            }
        }
    }

    private func startWatching() {
        watcher.watch(url: currentURL) { [weak self] in
            Task { @MainActor [weak self] in
                self?.reloadAsync(preservingSelection: true)
            }
        }
    }
}

/// 单个窗格（包含多个标签页）
@MainActor
public final class PaneState: ObservableObject {
    public let side: PaneSide
    @Published public var tabs: [TabState]
    @Published public var activeTabID: UUID

    private let service: FileSystemService
    private let sizeCalculator: FolderSizeCalculator
    private var activeTabCancellable: AnyCancellable?

    public var onTabClosed: ((PaneSide, URL) -> Void)?
    public var onTabCreated: ((TabState) -> Void)?
    public var onTabsChanged: (() -> Void)?

    public var activeTab: TabState {
        tabs.first(where: { $0.id == activeTabID }) ?? tabs[0]
    }

    public init(
        side: PaneSide,
        initialURLs: [URL],
        activeIndex: Int = 0,
        service: FileSystemService = .shared,
        sizeCalculator: FolderSizeCalculator
    ) {
        self.side = side
        self.service = service
        self.sizeCalculator = sizeCalculator

        let validURLs = initialURLs.isEmpty
            ? [FileManager.default.homeDirectoryForCurrentUser]
            : initialURLs
        let created = validURLs.map {
            TabState(initialURL: $0, service: service, sizeCalculator: sizeCalculator)
        }
        self.tabs = created
        let clamped = max(0, min(created.count - 1, activeIndex))
        self.activeTabID = created[clamped].id
        bindActiveTab()
    }

    @discardableResult
    public func addTab(at url: URL? = nil) -> TabState {
        let target = url ?? activeTab.currentURL
        let tab = TabState(initialURL: target, service: service, sizeCalculator: sizeCalculator)
        tab.showHiddenFiles = activeTab.showHiddenFiles
        tab.sortConfig = activeTab.sortConfig
        tab.groupKey = activeTab.groupKey
        tab.viewMode = activeTab.viewMode
        onTabCreated?(tab)
        tab.reload()
        tabs.append(tab)
        activeTabID = tab.id
        bindActiveTab()
        onTabsChanged?()
        return tab
    }

    public func selectTab(_ id: UUID) {
        guard tabs.contains(where: { $0.id == id }) else { return }
        activeTabID = id
        bindActiveTab()
        onTabsChanged?()
    }

    public func closeTab(_ id: UUID) {
        guard tabs.count > 1, let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        let removed = tabs.remove(at: index)
        onTabClosed?(side, removed.currentURL)
        if activeTabID == id {
            let nextIndex = min(index, tabs.count - 1)
            activeTabID = tabs[nextIndex].id
            bindActiveTab()
        }
        onTabsChanged?()
    }

    public func closeOtherTabs(keeping id: UUID) {
        let toRemove = tabs.filter { $0.id != id }
        for tab in toRemove {
            onTabClosed?(side, tab.currentURL)
        }
        tabs.removeAll { $0.id != id }
        activeTabID = id
        bindActiveTab()
        onTabsChanged?()
    }

    private func bindActiveTab() {
        activeTabCancellable = activeTab.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }
}

/// 全局工作区状态（统筹左右窗格、撤销重做、冲突弹窗、任务面板、收藏/最近访问、标签与偏好设置）
@MainActor
public final class WorkspaceStore: ObservableObject {
    public let service: FileSystemService
    public let sizeCalculator: FolderSizeCalculator
    public let undoStack = UndoStack()

    @Published public var leftPane: PaneState
    @Published public var rightPane: PaneState
    @Published public var activePaneSide: PaneSide = .left
    @Published public var isDualPane: Bool = true
    @Published public var showSidebar: Bool = true
    @Published public var showInspector: Bool = false

    @Published public var clipboard: FileClipboard? = nil
    @Published public var favorites: [FavoriteLocation] = []
    @Published public var favoriteGroups: [FavoriteGroup] = []
    @Published public var recentFolders: [URL] = []
    @Published public var pathHistory: [String] = []
    @Published public var volumes: [VolumeInfo] = []
    @Published public var toast: ToastMessage? = nil
    @Published public var tasks: [FileTaskRecord] = []
    @Published public var preferences: AppPreferences

    @Published public var renameTarget: FileItem? = nil
    @Published public var renameFavoriteTarget: FavoriteLocation? = nil
    @Published public var favoriteGroupEditor: FavoriteGroupEditorContext? = nil
    @Published public var batchRenameItems: [FileItem]? = nil
    @Published public var pendingConflict: PendingConflictContext? = nil
    @Published public var isShowingNewFolderSheet: Bool = false
    @Published public var isShowingContextMenuCustomizer: Bool = false
    @Published public var isShowingTaskPopover: Bool = false
    @Published public var focusPathBarTrigger: UUID? = nil
    @Published public var focusSearchBarTrigger: UUID? = nil
    @Published public var treeRefreshToken: UUID = UUID()
    @Published public var hasFullDiskAccess: Bool = false
    public let isRaycastInstalled: Bool = SearchEngine.isRaycastInstalled()
    /// 内部跨窗格多选拖拽暂存列表
    public var activeDragURLs: [URL] = []

    public var lang: AppLanguage {
        preferences.language
    }

    public func t(_ zh: String, _ en: String) -> String {
        L10n.text(zh, en, lang: preferences.language)
    }

    private var paneCancellables: [AnyCancellable] = []
    private var toastDismissTask: Task<Void, Never>?
    private var closedTabsStack: [(side: PaneSide, url: URL)] = []
    private var folderViewSettings: [String: FolderViewSetting] = [:]

    // 键入定位缓冲
    private var typeAheadBuffer: String = ""
    private var typeAheadResetTask: Task<Void, Never>?
    private var activeTransferTasks: [UUID: Task<Void, Never>] = [:]
    private var activeTransferCancelFlags: [UUID: AtomicCancelFlag] = [:]
    private var cancelledTaskIDs: Set<UUID> = []

    /// 集中管理一次批量传输作业的运行状态，取代多参数递归回调
    private struct TransferBatchState {
        let taskID: UUID
        let sources: [URL]
        var index: Int = 0
        let destination: URL
        let isMove: Bool
        var applyAllPolicy: ConflictResolution? = nil
        var movedPairs: [(fromURL: URL, toURL: URL)] = []
        var copiedURLs: [URL] = []
        var replacedPairs: [(originalURL: URL, trashedURL: URL)] = []
        var failedItems: [FailedTransferItem] = []
        var transferredBytes: Int64 = 0
        let startedAt: Date = Date()
        let clearClipboardOnFinish: Bool
        let cancelFlag: AtomicCancelFlag
    }

    private let customFavoritesKey = "wayfinder.customFavorites.v1"
    private let orderedFavoritesKey = "wayfinder.favorites.v2"
    private let favoriteGroupsKey = "wayfinder.favoriteGroups.v1"
    private let preferencesKey = "wayfinder.preferences.v1"
    private let sessionKey = "wayfinder.session.v1"
    private let recentFoldersKey = "wayfinder.recentFolders.v1"
    private let folderSettingsKey = "wayfinder.folderSettings.v1"

    public var activePane: PaneState {
        activePaneSide == .left ? leftPane : rightPane
    }

    public var inactivePane: PaneState {
        activePaneSide == .left ? rightPane : leftPane
    }

    public var activeTab: TabState {
        activePane.activeTab
    }

    public var canReopenClosedTab: Bool {
        !closedTabsStack.isEmpty
    }

    public var primarySelectedItem: FileItem? {
        if let last = activeTab.lastSelectedID,
           let found = activeTab.visibleItems.first(where: { $0.id == last }),
           activeTab.selectedIDs.contains(last) {
            return found
        }
        return activeTab.selectedItems.first
    }

    public init(service: FileSystemService = .shared) {
        self.service = service
        self.sizeCalculator = FolderSizeCalculator()

        // 加载偏好配置
        let loadedPrefs: AppPreferences = {
            if let data = UserDefaults.standard.data(forKey: "wayfinder.preferences.v1"),
               let decoded = try? JSONDecoder().decode(AppPreferences.self, from: data) {
                return decoded
            }
            return AppPreferences()
        }()
        self.preferences = loadedPrefs

        // 加载每目录视图设置
        if let data = UserDefaults.standard.data(forKey: "wayfinder.folderSettings.v1"),
           let decoded = try? JSONDecoder().decode([String: FolderViewSetting].self, from: data) {
            self.folderViewSettings = decoded
        }

        // 加载最近访问目录
        if let paths = UserDefaults.standard.stringArray(forKey: "wayfinder.recentFolders.v1") {
            self.recentFolders = paths.compactMap { path in
                var isDir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { return nil }
                return URL(fileURLWithPath: path).standardizedFileURL
            }
        }

        // 恢复会话或初始化默认目录
        let home = FileManager.default.homeDirectoryForCurrentUser
        let desktop = home.appendingPathComponent("Desktop")
        let downloads = home.appendingPathComponent("Downloads")
        let defaultRight = FileManager.default.fileExists(atPath: downloads.path) ? downloads : desktop

        var leftURLs: [URL] = [home]
        var rightURLs: [URL] = [defaultRight]
        var leftIdx = 0
        var rightIdx = 0

        if loadedPrefs.rememberSessionOnRestart,
           let data = UserDefaults.standard.data(forKey: "wayfinder.session.v1"),
           let saved = try? JSONDecoder().decode(SavedSession.self, from: data) {
            let validLeft = saved.leftTabPaths.compactMap { p -> URL? in
                var isDir: ObjCBool = false
                return FileManager.default.fileExists(atPath: p, isDirectory: &isDir) && isDir.boolValue
                    ? URL(fileURLWithPath: p) : nil
            }
            let validRight = saved.rightTabPaths.compactMap { p -> URL? in
                var isDir: ObjCBool = false
                return FileManager.default.fileExists(atPath: p, isDirectory: &isDir) && isDir.boolValue
                    ? URL(fileURLWithPath: p) : nil
            }
            if !validLeft.isEmpty {
                leftURLs = validLeft
                leftIdx = saved.leftActiveIndex
            }
            if !validRight.isEmpty && !loadedPrefs.lockRightPaneToDownloads {
                rightURLs = validRight
                rightIdx = saved.rightActiveIndex
            }
            self.isDualPane = saved.isDualPane
            self.showSidebar = saved.showSidebar
            self.showInspector = saved.showInspector
        }

        if loadedPrefs.lockRightPaneToDownloads {
            let lockedTarget = FileManager.default.fileExists(atPath: downloads.path) ? downloads : home
            rightURLs = [lockedTarget]
            rightIdx = 0
        }

        self.leftPane = PaneState(
            side: .left,
            initialURLs: leftURLs,
            activeIndex: leftIdx,
            service: service,
            sizeCalculator: sizeCalculator
        )
        self.rightPane = PaneState(
            side: .right,
            initialURLs: rightURLs,
            activeIndex: rightIdx,
            service: service,
            sizeCalculator: sizeCalculator
        )

        wirePaneCallbacks(leftPane)
        wirePaneCallbacks(rightPane)
        applyRightPaneDownloadsLockState()

        paneCancellables.append(
            leftPane.objectWillChange.sink { [weak self] _ in
                self?.objectWillChange.send()
                QuickLookCoordinator.shared.refreshIfVisible()
            }
        )
        paneCancellables.append(
            rightPane.objectWillChange.sink { [weak self] _ in
                self?.objectWillChange.send()
                QuickLookCoordinator.shared.refreshIfVisible()
            }
        )

        loadFavorites()
        refreshVolumes()
        hasFullDiskAccess = SystemIntegrationService.hasFullDiskAccess()
        recordRecentFolder(leftPane.activeTab.currentURL)
    }

    private func wirePaneCallbacks(_ pane: PaneState) {
        pane.onTabClosed = { [weak self] side, url in
            self?.closedTabsStack.append((side: side, url: url))
            if (self?.closedTabsStack.count ?? 0) > 20 {
                self?.closedTabsStack.removeFirst()
            }
        }
        pane.onTabCreated = { [weak self] tab in
            self?.wireTabCallbacks(tab)
        }
        pane.onTabsChanged = { [weak self] in
            self?.saveSession()
        }
        for tab in pane.tabs {
            wireTabCallbacks(tab)
        }
    }

    private func wireTabCallbacks(_ tab: TabState) {
        tab.onNavigate = { [weak self, weak tab] url in
            guard let self else { return }
            self.recordRecentFolder(url)
            if let saved = self.folderViewSettings[url.standardizedFileURL.path] {
                tab?.applySavedSetting(saved)
            }
            self.saveSession()
        }
        tab.onViewSettingChanged = { [weak self] url, setting in
            self?.saveFolderViewSetting(setting, for: url)
        }
        tab.onLockedNavigationBlocked = { [weak self] targetURL in
            guard let self else { return }
            self.leftPane.activeTab.navigate(to: targetURL)
            self.activatePane(.left)
        }
    }

    /// 用户下载目录（不存在时回退主目录）
    public var downloadsDirectoryURL: URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let downloads = home.appendingPathComponent("Downloads")
        if FileManager.default.fileExists(atPath: downloads.path) {
            return downloads.standardizedFileURL
        }
        return home.standardizedFileURL
    }

    /// 右侧窗格是否已锁定为下载目录
    public var isRightPaneLockedToDownloads: Bool {
        preferences.lockRightPaneToDownloads
    }

    /// 按偏好同步右侧窗格的「下载目录锁定」状态
    public func applyRightPaneDownloadsLockState() {
        if preferences.lockRightPaneToDownloads {
            let target = downloadsDirectoryURL
            let active = rightPane.activeTab
            if rightPane.tabs.count > 1 {
                rightPane.tabs = [active]
                rightPane.activeTabID = active.id
            }
            active.lockToDirectory(target)
        } else {
            for tab in rightPane.tabs {
                tab.unlockDirectory()
            }
        }
    }

    /// 一键切换右侧窗格锁定/解锁「下载」目录
    public func toggleRightPaneDownloadsLock() {
        preferences.lockRightPaneToDownloads.toggle()
        savePreferences()
        if preferences.lockRightPaneToDownloads {
            showToast(t("已锁定右侧窗格为「下载」目录", "Locked right pane to Downloads"))
        } else {
            showToast(t("已解锁右侧窗格，可自由切换目录", "Unlocked right pane for free navigation"))
        }
        saveSession()
    }

    public func savePreferences() {
        if let data = try? JSONEncoder().encode(preferences) {
            UserDefaults.standard.set(data, forKey: preferencesKey)
        }
        applyRightPaneDownloadsLockState()
    }

    public func saveSession() {
        guard preferences.rememberSessionOnRestart else { return }
        let leftIdx = leftPane.tabs.firstIndex(where: { $0.id == leftPane.activeTabID }) ?? 0
        let rightIdx = rightPane.tabs.firstIndex(where: { $0.id == rightPane.activeTabID }) ?? 0
        let snapshot = SavedSession(
            leftTabPaths: leftPane.tabs.map { $0.currentURL.path },
            rightTabPaths: rightPane.tabs.map { $0.currentURL.path },
            leftActiveIndex: leftIdx,
            rightActiveIndex: rightIdx,
            isDualPane: isDualPane,
            showSidebar: showSidebar,
            showInspector: showInspector
        )
        if let data = try? JSONEncoder().encode(snapshot) {
            UserDefaults.standard.set(data, forKey: sessionKey)
        }
    }

    private func saveFolderViewSetting(_ setting: FolderViewSetting, for url: URL) {
        folderViewSettings[url.standardizedFileURL.path] = setting
        if let data = try? JSONEncoder().encode(folderViewSettings) {
            UserDefaults.standard.set(data, forKey: folderSettingsKey)
        }
    }

    private func recordRecentFolder(_ url: URL) {
        let std = url.standardizedFileURL
        recentFolders.removeAll { $0 == std }
        recentFolders.insert(std, at: 0)
        if recentFolders.count > 12 {
            recentFolders = Array(recentFolders.prefix(12))
        }
        UserDefaults.standard.set(recentFolders.map(\.path), forKey: recentFoldersKey)

        pathHistory.removeAll { $0 == std.path }
        pathHistory.insert(std.path, at: 0)
        if pathHistory.count > 20 {
            pathHistory = Array(pathHistory.prefix(20))
        }
    }

    // MARK: - 窗格与标签控制

    public func activatePane(_ side: PaneSide) {
        if activePaneSide != side {
            activePaneSide = side
            QuickLookCoordinator.shared.refreshIfVisible()
        }
    }

    /// 双栏模式鼠标跟随激活窗格（拖拽中、输入框编辑中、弹窗打开中或应用未激活时不抢焦点）
    public func activatePaneOnHover(_ side: PaneSide) {
        guard isDualPane,
              preferences.focusFollowsMouse,
              activePaneSide != side,
              NSApp.isActive,
              let keyWindow = NSApp.keyWindow,
              NSEvent.pressedMouseButtons == 0,
              !(keyWindow.firstResponder is NSTextView),
              renameTarget == nil,
              renameFavoriteTarget == nil,
              favoriteGroupEditor == nil,
              batchRenameItems == nil,
              pendingConflict == nil,
              !isShowingNewFolderSheet,
              !isShowingContextMenuCustomizer else {
            return
        }
        activatePane(side)
    }

    public func switchActivePane() {
        if !isDualPane {
            isDualPane = true
        }
        activatePane(activePaneSide.opposite)
        saveSession()
    }

    public func toggleDualPane() {
        isDualPane.toggle()
        if !isDualPane {
            activePaneSide = .left
        }
        saveSession()
    }

    public func reopenClosedTab() {
        guard let last = closedTabsStack.popLast() else {
            showToast("No recently closed tab")
            return
        }
        openInNewTab(last.url, side: last.side)
        showToast("Reopened tab \"\(last.url.lastPathComponent)\"")
    }

    public func refreshVolumes() {
        volumes = service.mountedVolumes()
        hasFullDiskAccess = SystemIntegrationService.hasFullDiskAccess()
    }

    public func refreshAllPanes() {
        Task {
            await sizeCalculator.invalidateAll()
        }
        leftPane.activeTab.reload(preservingSelection: true)
        rightPane.activeTab.reload(preservingSelection: true)
        refreshVolumes()
        treeRefreshToken = UUID()
    }

    /// 当前是否启用液态玻璃风格
    public var isLiquidGlassEnabled: Bool {
        preferences.appearanceStyle == .liquidGlass
    }

    /// 一键展开指定标签页的全部树形子目录并反馈统计
    public func expandAllTree(in tab: TabState) {
        tab.expandAllFolders { [weak self] snapshot in
            guard let self else { return }
            if snapshot.expandedFolderURLs.isEmpty {
                self.showToast(self.t("当前目录没有可展开的子文件夹", "No subfolders to expand"))
            } else if snapshot.reachedLimit {
                self.showToast(
                    self.t(
                        "已展开 \(snapshot.expandedFolderURLs.count) 个文件夹（共 \(snapshot.totalItemCount) 项，已达安全上限）",
                        "Expanded \(snapshot.expandedFolderURLs.count) folders (\(snapshot.totalItemCount) items, safety cap reached)"
                    )
                )
            } else {
                self.showToast(
                    self.t(
                        "已一键展开全部 \(snapshot.expandedFolderURLs.count) 个文件夹（共 \(snapshot.totalItemCount) 项）",
                        "Expanded all \(snapshot.expandedFolderURLs.count) folders (\(snapshot.totalItemCount) items)"
                    )
                )
            }
        }
    }

    /// 顶部工具栏与快捷键：一键展开/收起当前激活窗格的全部树形子目录
    public func toggleExpandAllTreeInActiveTab() {
        let tab = activeTab
        if tab.isExpandingTree || !tab.expandedFolderURLs.isEmpty {
            tab.collapseAllFolders()
            showToast(t("已收起全部子目录", "Collapsed all folders"))
        } else {
            expandAllTree(in: tab)
        }
    }

    // MARK: - 导航、打开与键入定位

    public func navigateActiveTab(to url: URL) {
        if activePaneSide == .right && isRightPaneLockedToDownloads {
            leftPane.activeTab.navigate(to: url)
            activatePane(.left)
            return
        }
        activeTab.navigate(to: url)
    }

    public func openInNewTab(_ url: URL, side: PaneSide? = nil) {
        var targetSide = side ?? activePaneSide
        if targetSide == .right && isRightPaneLockedToDownloads {
            targetSide = .left
        }
        if targetSide == .right && !isDualPane {
            isDualPane = true
        }
        let pane = targetSide == .left ? leftPane : rightPane
        pane.addTab(at: url)
        activatePane(targetSide)
    }

    public func openItem(_ item: FileItem, in pane: PaneState? = nil) {
        let targetPane = pane ?? activePane
        activatePane(targetPane.side)
        if item.isBrowsableFolder {
            if targetPane.side == .right && isRightPaneLockedToDownloads {
                leftPane.activeTab.navigate(to: item.url)
                activatePane(.left)
            } else {
                targetPane.activeTab.navigate(to: item.url)
            }
        } else if item.isSymbolicLink,
                  let resolved = try? URL(resolvingAliasFileAt: item.url),
                  (try? service.validateDirectory(resolved)) != nil {
            if targetPane.side == .right && isRightPaneLockedToDownloads {
                leftPane.activeTab.navigate(to: resolved)
                activatePane(.left)
            } else {
                targetPane.activeTab.navigate(to: resolved)
            }
        } else if preferences.extractArchivesOnDoubleClick && SystemIntegrationService.isSupportedArchive(item.url) {
            extractArchive(item)
        } else {
            AppActions.openWithDefaultApp(item.url)
        }
    }

    /// 响应系统或其他应用发来的打开目录/定位文件请求（支持作为默认 NSFileViewer 接管）
    public func handleExternalOpen(urls: [URL]) {
        guard !urls.isEmpty else { return }
        let targetSide: PaneSide = (activePaneSide == .right && isRightPaneLockedToDownloads) ? .left : activePaneSide
        for url in urls.map(\.standardizedFileURL) {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                let targetTab = (targetSide == .left ? leftPane : rightPane).activeTab
                if targetTab.currentURL != url {
                    openInNewTab(url, side: targetSide)
                }
            } else {
                let parent = url.deletingLastPathComponent()
                let targetTab = (targetSide == .left ? leftPane : rightPane).activeTab
                if targetTab.currentURL != parent {
                    openInNewTab(parent, side: targetSide)
                }
                (targetSide == .left ? leftPane : rightPane).activeTab.select(urls: [url])
            }
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    public func openSelected() {
        let items = activeTab.selectedItems
        guard !items.isEmpty else { return }
        if items.count == 1, let single = items.first {
            openItem(single)
        } else {
            for item in items where !item.isBrowsableFolder {
                AppActions.openWithDefaultApp(item.url)
            }
        }
    }

    /// 键入字母快速定位到匹配文件名
    public func handleTypeAhead(_ text: String) {
        typeAheadResetTask?.cancel()
        typeAheadBuffer += text.lowercased()
        let prefix = typeAheadBuffer

        let list = activeTab.visibleItems
        if let match = list.first(where: { $0.name.lowercased().hasPrefix(prefix) }) {
            activeTab.selectedIDs = [match.id]
            activeTab.lastSelectedID = match.id
            QuickLookCoordinator.shared.refreshIfVisible()
        } else if prefix.count > 1,
                  let singleMatch = list.first(where: { $0.name.lowercased().hasPrefix(text.lowercased()) }) {
            typeAheadBuffer = text.lowercased()
            activeTab.selectedIDs = [singleMatch.id]
            activeTab.lastSelectedID = singleMatch.id
            QuickLookCoordinator.shared.refreshIfVisible()
        }

        typeAheadResetTask = Task {
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard !Task.isCancelled else { return }
            typeAheadBuffer = ""
        }
    }

    // MARK: - 真实剪切 / 复制 / 粘贴与冲突交互

    public func copySelected() {
        let urls = activeTab.selectedItems.map(\.url)
        guard !urls.isEmpty else { return }
        AppActions.writeFileURLsToPasteboard(urls)
        clipboard = FileClipboard(
            urls: urls,
            operation: .copy,
            pasteboardChangeCount: AppActions.currentPasteboardChangeCount()
        )
        showToast(t("已复制 \(urls.count) 项", "Copied \(urls.count) item\(urls.count == 1 ? "" : "s")"))
    }

    public func cutSelected() {
        let urls = activeTab.selectedItems.map(\.url)
        guard !urls.isEmpty else { return }
        AppActions.writeFileURLsToPasteboard(urls)
        clipboard = FileClipboard(
            urls: urls,
            operation: .cut,
            pasteboardChangeCount: AppActions.currentPasteboardChangeCount()
        )
        showToast(t("已剪切 \(urls.count) 项 — 按 Cmd+V 移动", "Cut \(urls.count) item\(urls.count == 1 ? "" : "s") — press Cmd+V to move"))
    }

    public func pasteIntoActiveTab() {
        let destination = activeTab.currentURL
        let pasteboardURLs = AppActions.readFileURLsFromPasteboard()
        let currentCount = AppActions.currentPasteboardChangeCount()

        guard let resolved = FileClipboard.resolvePaste(
            internalClipboard: clipboard,
            pasteboardURLs: pasteboardURLs,
            currentChangeCount: currentCount
        ) else {
            if clipboard?.operation == .cut {
                clipboard = nil
            }
            showToast(t("剪贴板中没有可粘贴的文件", "Clipboard has no files to paste"), isError: true)
            return
        }

        if !resolved.isMove && clipboard?.operation == .cut {
            clipboard = nil
        }

        transferItems(resolved.urls, to: destination, isMove: resolved.isMove, clearClipboardOnFinish: resolved.isMove)
    }

    /// 双栏快捷操作：复制到对侧窗格 (F5)
    public func copySelectedToOtherPane() {
        guard isDualPane else {
            showToast("Enable Dual Pane (Cmd+\\) to copy across panes", isError: true)
            return
        }
        let urls = activeTab.selectedItems.map(\.url)
        guard !urls.isEmpty else { return }
        transferItems(urls, to: inactivePane.activeTab.currentURL, isMove: false, clearClipboardOnFinish: false)
    }

    /// 双栏快捷操作：移动到对侧窗格 (F6)
    public func moveSelectedToOtherPane() {
        guard isDualPane else {
            showToast("Enable Dual Pane (Cmd+\\) to move across panes", isError: true)
            return
        }
        let urls = activeTab.selectedItems.map(\.url)
        guard !urls.isEmpty else { return }
        transferItems(urls, to: inactivePane.activeTab.currentURL, isMove: true, clearClipboardOnFinish: false)
    }

    public func beginInternalDrag(for item: FileItem, in tab: TabState) -> [URL] {
        let urls: [URL]
        if tab.selectedIDs.contains(item.id) && tab.selectedItems.count > 1 {
            urls = tab.selectedItems.map(\.url)
        } else {
            urls = [item.url]
        }
        activeDragURLs = urls.map(\.standardizedFileURL)
        return activeDragURLs
    }

    public func resolveDroppedURLs(_ droppedURLs: [URL]) -> [URL] {
        let stdDropped = droppedURLs.map(\.standardizedFileURL)
        defer { activeDragURLs.removeAll() }
        if !activeDragURLs.isEmpty {
            let activeSet = Set(activeDragURLs)
            if stdDropped.contains(where: { activeSet.contains($0) }) {
                return activeDragURLs
            }
        }
        return stdDropped
    }

    public func handleDroppedURLs(_ urls: [URL], into destination: URL, copy: Bool = false) {
        let resolved = resolveDroppedURLs(urls)
        let destStd = destination.standardizedFileURL
        let destPath = destStd.resolvingSymlinksInPath().standardizedFileURL.path
        // 同目录非复制拖放视为无操作（按 .path 比较以避免 deletingLastPathComponent 尾部斜杠差异）
        let effective = copy
            ? resolved
            : resolved.filter { $0.standardizedFileURL.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path != destPath }
        guard !effective.isEmpty else { return }
        transferItems(effective, to: destStd, isMove: !copy, clearClipboardOnFinish: false)
    }

    /// 隔空投送选中项（无选中项时提示或打开隔空投送）
    public func shareSelectedViaAirDrop() {
        let urls = activeTab.selectedItems.map(\.url)
        if urls.isEmpty {
            AppActions.openAirDropWindow()
            showToast(t("未选中文件，已打开系统隔空投送窗口", "No items selected — opened AirDrop"))
            return
        }
        if !AppActions.shareViaAirDrop(urls) {
            showToast(t("当前无法对所选内容发起隔空投送", "AirDrop is unavailable for the selected items"), isError: true)
        }
    }

    /// 切换当前窗格为全盘类 Raycast 聚焦搜索并聚焦搜索框
    public func focusGlobalSpotlightSearch() {
        activeTab.searchScope = .spotlightGlobal
        focusSearchBarTrigger = UUID()
    }

    /// 一键将当前搜索词转交给 Raycast 文件搜索窗口
    public func searchInRaycast(query: String? = nil) {
        let effectiveQuery = query ?? activeTab.filterQuery
        if !AppActions.searchInRaycast(query: effectiveQuery) {
            showToast(t("未能拉起 Raycast，请确认已安装 Raycast", "Unable to launch Raycast"), isError: true)
        }
    }

    /// 从搜索结果直接定位到文件所在的父目录并自动选中该文件
    public func jumpToContainingFolder(of item: FileItem, in pane: PaneState? = nil) {
        let targetPane = pane ?? activePane
        activatePane(targetPane.side)
        let parent = item.url.deletingLastPathComponent().standardizedFileURL
        targetPane.activeTab.navigate(to: parent)
        targetPane.activeTab.select(urls: [item.url])
    }

    /// 带冲突交互弹窗、异步后台执行、实时速率、单文件字节级取消、替换完整撤销与一键重试的统一复制/移动管线
    private func transferItems(
        _ sourceURLs: [URL],
        to destination: URL,
        isMove: Bool,
        clearClipboardOnFinish: Bool
    ) {
        let taskID = UUID()
        let cancelFlag = AtomicCancelFlag()
        activeTransferCancelFlags[taskID] = cancelFlag

        let actionWord = isMove ? t("移动", "Move") : t("复制", "Copy")
        addTask(FileTaskRecord(
            id: taskID,
            title: "\(actionWord) \(sourceURLs.count) \(t("项", sourceURLs.count == 1 ? "item" : "items"))",
            detail: "\(t("目标", "To")): \(destination.lastPathComponent)",
            progress: 0,
            isCancellable: true,
            destinationURL: destination.standardizedFileURL,
            isMove: isMove
        ))

        let batch = TransferBatchState(
            taskID: taskID,
            sources: sourceURLs,
            destination: destination,
            isMove: isMove,
            clearClipboardOnFinish: clearClipboardOnFinish,
            cancelFlag: cancelFlag
        )
        processTransferBatch(batch)
    }

    private func processTransferBatch(_ batch: TransferBatchState) {
        if cancelledTaskIDs.contains(batch.taskID) || batch.cancelFlag.isCancelled {
            finishTransferBatch(batch, wasCancelled: true)
            return
        }

        guard batch.index < batch.sources.count else {
            finishTransferBatch(batch, wasCancelled: false)
            return
        }

        let src = batch.sources[batch.index]
        if batch.applyAllPolicy == nil,
           let conflict = service.detectConflict(source: src, destinationDirectory: batch.destination, isMove: batch.isMove) {
            let remaining = batch.sources.count - batch.index - 1
            pendingConflict = PendingConflictContext(
                conflict: conflict,
                remainingCount: remaining,
                onResolve: { [weak self] resolution, applyToAll in
                    guard let self else { return }
                    self.pendingConflict = nil
                    var nextBatch = batch
                    if applyToAll {
                        nextBatch.applyAllPolicy = resolution
                    }
                    self.runAsyncSingleTransfer(batch: nextBatch, resolution: resolution)
                }
            )
            return
        }

        let policy = batch.applyAllPolicy ?? .keepBoth
        runAsyncSingleTransfer(batch: batch, resolution: policy)
    }

    private func runAsyncSingleTransfer(
        batch: TransferBatchState,
        resolution: ConflictResolution
    ) {
        let src = batch.sources[batch.index]
        let svc = service
        let verifyMode = preferences.crossVolumeVerification
        let estimatedBytes = Int64((try? src.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        let cancelFlag = batch.cancelFlag
        let destination = batch.destination
        let isMove = batch.isMove

        updateTaskProgress(
            id: batch.taskID,
            progress: Double(batch.index) / Double(max(1, batch.sources.count)),
            detail: src.lastPathComponent,
            speedText: nil
        )

        let worker = Task.detached(priority: .userInitiated) { () -> Result<SingleTransferResult, Error> in
            do {
                if isMove {
                    let result = try svc.moveItemWithMetadata(
                        src,
                        to: destination,
                        resolution: resolution,
                        verificationMode: verifyMode,
                        cancelFlag: cancelFlag
                    )
                    return .success(result)
                } else {
                    let result = try svc.copyItemWithMetadata(
                        src,
                        to: destination,
                        resolution: resolution,
                        cancelFlag: cancelFlag
                    )
                    return .success(result)
                }
            } catch {
                return .failure(error)
            }
        }

        activeTransferTasks[batch.taskID] = Task { @MainActor [weak self] in
            let outcome = await worker.value
            guard let self else { return }
            self.activeTransferTasks.removeValue(forKey: batch.taskID)

            var nextBatch = batch
            switch outcome {
            case .success(let transferResult):
                nextBatch.transferredBytes += estimatedBytes
                if let replaced = transferResult.replacedTrashedPair {
                    nextBatch.replacedPairs.append(replaced)
                }
                if let url = transferResult.destinationURL {
                    if isMove {
                        if url.standardizedFileURL.path != src.standardizedFileURL.path {
                            nextBatch.movedPairs.append((fromURL: src.standardizedFileURL, toURL: url))
                        }
                    } else {
                        nextBatch.copiedURLs.append(url)
                    }
                }
            case .failure(let error):
                if error is CancellationError || cancelFlag.isCancelled {
                    self.finishTransferBatch(nextBatch, wasCancelled: true)
                    return
                }
                nextBatch.failedItems.append(FailedTransferItem(sourceURL: src, reason: error.localizedDescription))
            }

            let elapsed = max(0.05, Date().timeIntervalSince(nextBatch.startedAt))
            let speedStr: String? = nextBatch.transferredBytes > 0
                ? "\(ByteFormatters.format(Int64(Double(nextBatch.transferredBytes) / elapsed)))/s"
                : nil
            self.updateTaskProgress(
                id: nextBatch.taskID,
                progress: Double(nextBatch.index + 1) / Double(max(1, nextBatch.sources.count)),
                detail: src.lastPathComponent,
                speedText: speedStr
            )

            nextBatch.index += 1
            self.processTransferBatch(nextBatch)
        }
    }

    private func finishTransferBatch(_ batch: TransferBatchState, wasCancelled: Bool) {
        cancelledTaskIDs.remove(batch.taskID)
        activeTransferTasks.removeValue(forKey: batch.taskID)
        activeTransferCancelFlags.removeValue(forKey: batch.taskID)

        if batch.clearClipboardOnFinish && batch.failedItems.isEmpty && !wasCancelled {
            clipboard = nil
        }

        if batch.isMove && !batch.movedPairs.isEmpty {
            undoStack.record(.move(pairs: batch.movedPairs, replaced: batch.replacedPairs))
        } else if !batch.isMove && !batch.copiedURLs.isEmpty {
            undoStack.record(.copy(createdURLs: batch.copiedURLs, replaced: batch.replacedPairs))
        }

        if let idx = tasks.firstIndex(where: { $0.id == batch.taskID }) {
            tasks[idx].isCompleted = true
            tasks[idx].isCancelled = wasCancelled
            tasks[idx].isCancellable = false
            tasks[idx].failedItems = batch.failedItems
            tasks[idx].speedText = nil
            if wasCancelled {
                tasks[idx].detail = t("已取消", "Cancelled")
            } else if !batch.failedItems.isEmpty {
                tasks[idx].progress = 1.0
                tasks[idx].errorMessage = t("\(batch.failedItems.count) 项失败", "\(batch.failedItems.count) failed")
                tasks[idx].detail = t("部分失败，可点击重试", "Completed with failures")
            } else {
                tasks[idx].progress = 1.0
                tasks[idx].detail = t("已完成", "Completed")
            }
        }

        if wasCancelled {
            showToast(t("已取消传输任务", "Transfer cancelled"), isError: true)
        } else if !batch.failedItems.isEmpty {
            showToast(t("传输完成，但有 \(batch.failedItems.count) 项失败（可在底部任务面板重试）", "Finished with \(batch.failedItems.count) failed item(s)"), isError: true)
        } else if batch.isMove && !batch.movedPairs.isEmpty {
            showToast(t("已移动 \(batch.movedPairs.count) 项", "Moved \(batch.movedPairs.count) item\(batch.movedPairs.count == 1 ? "" : "s")"))
        } else if !batch.isMove && !batch.copiedURLs.isEmpty {
            showToast(t("已复制 \(batch.copiedURLs.count) 项", "Copied \(batch.copiedURLs.count) item\(batch.copiedURLs.count == 1 ? "" : "s")"))
        }

        refreshAllPanes()

        let resultURLs = batch.isMove ? batch.movedPairs.map(\.toURL) : batch.copiedURLs
        if !resultURLs.isEmpty {
            if activeTab.currentURL == batch.destination.standardizedFileURL {
                activeTab.select(urls: resultURLs)
            } else if inactivePane.activeTab.currentURL == batch.destination.standardizedFileURL {
                inactivePane.activeTab.select(urls: resultURLs)
            }
        }
    }

    /// 取消正在执行的传输任务（通过 copyfile 回调实现单个大文件也能中途安全取消并清理半成品）
    public func cancelTask(id: UUID) {
        cancelledTaskIDs.insert(id)
        activeTransferCancelFlags[id]?.cancel()
        if let idx = tasks.firstIndex(where: { $0.id == id }) {
            tasks[idx].detail = t("正在取消...", "Cancelling...")
            tasks[idx].isCancellable = false
        }
    }

    /// 仅针对失败项发起一键重试
    public func retryFailedTask(id: UUID) {
        guard let task = tasks.first(where: { $0.id == id }),
              let dest = task.destinationURL,
              !task.failedItems.isEmpty else { return }
        let failedURLs = task.failedItems.map(\.sourceURL)
        transferItems(failedURLs, to: dest, isMove: task.isMove, clearClipboardOnFinish: false)
    }

    // MARK: - 撤销与重做

    public func performUndo() {
        do {
            let label = try undoStack.undo(using: service)
            refreshAllPanes()
            showToast("Undid: \(label)")
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    public func performRedo() {
        do {
            let label = try undoStack.redo(using: service)
            refreshAllPanes()
            showToast("Redid: \(label)")
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    // MARK: - 新建、重命名、批量重命名、副本、链接与废纸篓

    public func beginRenameSelected() {
        guard let item = primarySelectedItem else { return }
        renameTarget = item
    }

    public func commitRename(item: FileItem, newName: String) {
        do {
            let newURL = try service.renameItem(at: item.url, to: newName)
            if newURL != item.url {
                undoStack.record(.rename(oldURL: item.url, newURL: newURL))
            }
            renameTarget = nil
            refreshAllPanes()
            activeTab.select(urls: [newURL])
            showToast("Renamed to \"\(newURL.lastPathComponent)\"")
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    public func beginBatchRename() {
        let items = activeTab.selectedItems
        guard items.count >= 2 else {
            if items.count == 1 {
                beginRenameSelected()
            } else {
                showToast("Select 2 or more items for Batch Rename", isError: true)
            }
            return
        }
        batchRenameItems = items
    }

    public func commitBatchRename(previewItems: [BatchRenamePreviewItem]) {
        do {
            let pairs = try BatchRenameEngine.execute(previewItems: previewItems)
            batchRenameItems = nil
            if !pairs.isEmpty {
                undoStack.record(.batchRename(pairs: pairs))
                refreshAllPanes()
                activeTab.select(urls: pairs.map(\.newURL))
                showToast(t("已重命名 \(pairs.count) 项", "Renamed \(pairs.count) items"))
            }
        } catch let partial as BatchRenamePartialError {
            batchRenameItems = nil
            if !partial.completedPairs.isEmpty {
                undoStack.record(.batchRename(pairs: partial.completedPairs))
                refreshAllPanes()
            }
            showToast(partial.localizedDescription, isError: true)
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    public func createNewFolder(named name: String) {
        do {
            let created = try service.createFolder(named: name, in: activeTab.currentURL)
            undoStack.record(.create(createdURL: created))
            isShowingNewFolderSheet = false
            refreshAllPanes()
            activeTab.select(urls: [created])
            showToast("Created folder \"\(created.lastPathComponent)\"")
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    public func createNewFile(template: NewFileTemplate) {
        do {
            let created = try service.createFile(template: template, in: activeTab.currentURL)
            undoStack.record(.create(createdURL: created))
            refreshAllPanes()
            activeTab.select(urls: [created])
            showToast("Created \"\(created.lastPathComponent)\"")
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    public func duplicateSelected() {
        let urls = activeTab.selectedItems.map(\.url)
        guard !urls.isEmpty else { return }
        let result = service.duplicateItemsBatch(urls)
        if !result.succeeded.isEmpty {
            undoStack.record(.copy(createdURLs: result.succeeded))
            refreshAllPanes()
            activeTab.select(urls: result.succeeded)
        }
        if !result.failed.isEmpty {
            showToast(
                t("已创建 \(result.succeeded.count) 项副本，\(result.failed.count) 项失败", "Duplicated \(result.succeeded.count), \(result.failed.count) failed"),
                isError: true
            )
        } else if !result.succeeded.isEmpty {
            showToast(t("已创建 \(result.succeeded.count) 项副本", "Duplicated \(result.succeeded.count) item\(result.succeeded.count == 1 ? "" : "s")"))
        }
    }

    public func createSymlinkForSelected() {
        guard let item = primarySelectedItem else { return }
        do {
            let link = try service.createSymlink(for: item.url)
            undoStack.record(.create(createdURL: link))
            refreshAllPanes()
            activeTab.select(urls: [link])
            showToast("Created symlink \"\(link.lastPathComponent)\"")
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    public func moveSelectedToTrash() {
        let items = activeTab.selectedItems
        guard !items.isEmpty else { return }
        let urls = items.map(\.url)
        let result = service.moveToTrashBatch(urls)
        if !result.succeeded.isEmpty {
            undoStack.record(.trash(pairs: result.succeeded))
            refreshAllPanes()
        }
        if !result.failed.isEmpty {
            showToast(
                t("已移入废纸篓 \(result.succeeded.count) 项（可 Cmd+Z 撤销），\(result.failed.count) 项失败", "Moved \(result.succeeded.count) to Trash (Cmd+Z to undo), \(result.failed.count) failed"),
                isError: true
            )
        } else if !result.succeeded.isEmpty {
            showToast(t("已移入废纸篓 \(result.succeeded.count) 项（可 Cmd+Z 撤销）", "Moved \(result.succeeded.count) item\(result.succeeded.count == 1 ? "" : "s") to Trash (Cmd+Z to undo)"))
        }
    }

    // MARK: - 压缩 / 解压 / Finder 标签 / 系统集成

    public func compressSelected() {
        let urls = activeTab.selectedItems.map(\.url)
        guard !urls.isEmpty else { return }
        let dest = activeTab.currentURL
        let taskID = UUID()
        addTask(FileTaskRecord(id: taskID, title: "Compress \(urls.count) item(s)", detail: "Creating ZIP...", progress: 0.3))

        Task {
            do {
                let zipURL = try await SystemIntegrationService.compressToZip(urls: urls, in: dest, service: service)
                completeTask(id: taskID, detail: zipURL.lastPathComponent)
                refreshAllPanes()
                activeTab.select(urls: [zipURL])
                showToast("Created \(zipURL.lastPathComponent)")
            } catch {
                failTask(id: taskID, error: error.localizedDescription)
                showToast(error.localizedDescription, isError: true)
            }
        }
    }

    public func extractArchive(_ item: FileItem) {
        let taskID = UUID()
        addTask(FileTaskRecord(id: taskID, title: "Extract \(item.name)", detail: "Extracting...", progress: 0.3))

        Task {
            do {
                let folder = try await SystemIntegrationService.extractArchive(at: item.url, service: service)
                completeTask(id: taskID, detail: folder.lastPathComponent)
                refreshAllPanes()
                activeTab.select(urls: [folder])
                showToast("Extracted to \"\(folder.lastPathComponent)\"")
            } catch {
                failTask(id: taskID, error: error.localizedDescription)
                showToast(error.localizedDescription, isError: true)
            }
        }
    }

    public func toggleFinderTag(_ tagName: String, on items: [FileItem]) {
        guard !items.isEmpty else { return }
        do {
            for item in items {
                _ = try SystemIntegrationService.toggleFinderTag(tagName, on: item.url)
            }
            refreshAllPanes()
            showToast("Updated tag \"\(tagName)\"")
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    public func copySelectedPaths(style: PathCopyStyle = .posix) {
        let urls = activeTab.selectedItems.isEmpty
            ? [activeTab.currentURL]
            : activeTab.selectedItems.map(\.url)
        let joined = urls
            .map { SystemIntegrationService.formatPath($0, style: style) }
            .joined(separator: "\n")
        AppActions.copyTextToPasteboard(joined)
        showToast(urls.count == 1 ? "Copied \(style.displayTitle)" : "Copied \(urls.count) paths")
    }

    public func copyPath(_ url: URL, style: PathCopyStyle = .posix) {
        AppActions.copyTextToPasteboard(SystemIntegrationService.formatPath(url, style: style))
        showToast("Copied path")
    }

    public func openInTerminal(_ url: URL? = nil) {
        let target: URL
        if let url {
            target = url
        } else if let selected = primarySelectedItem, selected.isBrowsableFolder {
            target = selected.url
        } else {
            target = activeTab.currentURL
        }
        AppActions.openInApp(preferences.preferredTerminalApp, target: target)
    }

    public func openInEditor(_ url: URL? = nil) {
        let target = url ?? primarySelectedItem?.url ?? activeTab.currentURL
        AppActions.openInApp(preferences.preferredEditorApp, target: target)
    }

    public func revealInFinder(_ urls: [URL]? = nil) {
        let targets = urls ?? (activeTab.selectedItems.isEmpty ? [activeTab.currentURL] : activeTab.selectedItems.map(\.url))
        AppActions.revealInFinder(targets)
    }

    public func ejectVolume(_ volume: VolumeInfo) {
        do {
            try AppActions.ejectVolume(at: volume.url)
            refreshVolumes()
            showToast("Ejected \"\(volume.name)\"")
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    public func toggleQuickLook() {
        let urls = activeTab.selectedItems.map(\.url)
        guard !urls.isEmpty else { return }
        QuickLookCoordinator.shared.toggle(with: self)
    }

    // MARK: - 选择与键盘导航

    public func selectAllInActiveTab() {
        let all = activeTab.visibleItems
        activeTab.selectedIDs = Set(all.map(\.id))
        activeTab.lastSelectedID = all.first?.id
    }

    public func invertSelectionInActiveTab() {
        let all = activeTab.visibleItems
        let allSet = Set(all.map(\.id))
        activeTab.selectedIDs = allSet.subtracting(activeTab.selectedIDs)
        activeTab.lastSelectedID = activeTab.selectedIDs.first
    }

    public func moveSelection(delta: Int, extending: Bool = false) {
        let list = activeTab.visibleItems
        guard !list.isEmpty else { return }

        let currentIndex: Int?
        if let last = activeTab.lastSelectedID {
            currentIndex = list.firstIndex(where: { $0.id == last })
        } else if let firstSelected = activeTab.selectedIDs.first {
            currentIndex = list.firstIndex(where: { $0.id == firstSelected })
        } else {
            currentIndex = nil
        }

        let targetIndex: Int
        if let idx = currentIndex {
            targetIndex = max(0, min(list.count - 1, idx + delta))
        } else {
            targetIndex = delta > 0 ? 0 : list.count - 1
        }

        let targetID = list[targetIndex].id
        if extending {
            activeTab.selectedIDs.insert(targetID)
        } else {
            activeTab.selectedIDs = [targetID]
        }
        activeTab.lastSelectedID = targetID
        QuickLookCoordinator.shared.refreshIfVisible()
    }

    public func isItemCut(_ url: URL) -> Bool {
        guard let clipboard, clipboard.operation == .cut else { return false }
        return clipboard.urlSet.contains(url.standardizedFileURL)
    }

    // MARK: - 任务面板辅助

    private func addTask(_ record: FileTaskRecord) {
        tasks.insert(record, at: 0)
        if tasks.count > 20 {
            tasks = Array(tasks.prefix(20))
        }
    }

    private func updateTaskProgress(id: UUID, progress: Double, detail: String, speedText: String? = nil) {
        if let idx = tasks.firstIndex(where: { $0.id == id }) {
            tasks[idx].progress = progress
            tasks[idx].detail = detail
            if let speedText {
                tasks[idx].speedText = speedText
            }
        }
    }

    private func completeTask(id: UUID, detail: String) {
        if let idx = tasks.firstIndex(where: { $0.id == id }) {
            tasks[idx].progress = 1.0
            tasks[idx].detail = detail
            tasks[idx].isCompleted = true
        }
    }

    private func failTask(id: UUID, error: String) {
        if let idx = tasks.firstIndex(where: { $0.id == id }) {
            tasks[idx].errorMessage = error
            tasks[idx].isCompleted = true
        }
    }

    public func clearCompletedTasks() {
        tasks.removeAll(where: \.isCompleted)
    }

    // MARK: - Quick Access 收藏夹管理（支持自由拖拽排序、拖入固定、任意移除与恢复默认）

    public func isPinnedFavorite(_ url: URL) -> Bool {
        let targetPath = url.standardizedFileURL.path
        return favorites.contains(where: { $0.url.standardizedFileURL.path == targetPath })
    }

    public func togglePinFavorite(_ url: URL) {
        let targetPath = url.standardizedFileURL.path
        if let existing = favorites.first(where: { $0.url.standardizedFileURL.path == targetPath }) {
            removeFavorite(existing)
        } else {
            pinToFavorites(url)
        }
    }

    /// 判断双栏当前目录是否位于同一磁盘卷（用于状态栏可用空间去重）
    public var arePanesOnSameVolume: Bool {
        guard isDualPane else { return false }
        let leftUUID = try? leftPane.activeTab.currentURL
            .resourceValues(forKeys: [.volumeUUIDStringKey])
            .volumeUUIDString
        let rightUUID = try? rightPane.activeTab.currentURL
            .resourceValues(forKeys: [.volumeUUIDStringKey])
            .volumeUUIDString
        if let l = leftUUID, let r = rightUUID {
            return l == r
        }
        return leftPane.activeTab.availableSpace == rightPane.activeTab.availableSpace
    }

    public var ungroupedFavorites: [FavoriteLocation] {
        favorites.filter { $0.groupID == nil }
    }

    public func favorites(inGroup groupID: String) -> [FavoriteLocation] {
        favorites.filter { $0.groupID == groupID }
    }

    private func favoriteGroupColor(for groupID: String?) -> FavoriteColor {
        guard let groupID,
              let group = favoriteGroups.first(where: { $0.id == groupID }) else {
            return .default
        }
        return group.color
    }

    public func pinToFavorites(_ url: URL, at insertIndex: Int? = nil, groupID: String? = nil) {
        let standardized = url.standardizedFileURL
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: standardized.path, isDirectory: &isDir), isDir.boolValue else {
            showToast(t("仅支持将文件夹固定到快速访问", "Only folders can be pinned to Quick Access"), isError: true)
            return
        }

        let validGroupID: String? = {
            guard let gid = groupID, favoriteGroups.contains(where: { $0.id == gid }) else { return nil }
            return gid
        }()
        let targetGroupColor = favoriteGroupColor(for: validGroupID)

        if let existingIdx = favorites.firstIndex(where: { $0.url.standardizedFileURL.path == standardized.path }) {
            let groupChanged = favorites[existingIdx].groupID != validGroupID && (groupID != nil || insertIndex != nil)
            if insertIndex != nil || groupChanged {
                var existing = favorites.remove(at: existingIdx)
                if groupID != nil || insertIndex != nil {
                    existing.groupID = validGroupID
                    if groupChanged && validGroupID != nil && targetGroupColor != .default {
                        existing.iconColor = targetGroupColor
                    }
                }
                if let insertIndex {
                    let bounded = max(0, min(favorites.count, insertIndex))
                    favorites.insert(existing, at: bounded)
                } else if let validGroupID, let lastInGroup = favorites.lastIndex(where: { $0.groupID == validGroupID }) {
                    favorites.insert(existing, at: lastInGroup + 1)
                } else {
                    favorites.append(existing)
                }
                if let validGroupID,
                   let gIdx = favoriteGroups.firstIndex(where: { $0.id == validGroupID }),
                   favoriteGroups[gIdx].isCollapsed {
                    favoriteGroups[gIdx].isCollapsed = false
                    saveFavoriteGroups()
                }
                saveFavorites()
                if groupChanged {
                    if let validGroupID, let groupName = favoriteGroups.first(where: { $0.id == validGroupID })?.name {
                        showToast(t("已将「\(existing.name)」移入分组「\(groupName)」", "Moved \"\(existing.name)\" to group \"\(groupName)\""))
                    } else {
                        showToast(t("已将「\(existing.name)」移至顶层（未分组）", "Moved \"\(existing.name)\" to top level"))
                    }
                }
            } else {
                showToast(t("「\(standardized.lastPathComponent)」已在快速访问中", "\"\(standardized.lastPathComponent)\" is already in Quick Access"))
            }
            return
        }

        let item = FavoriteLocation(
            name: standardized.lastPathComponent.isEmpty ? "/" : standardized.lastPathComponent,
            url: standardized,
            systemImage: "folder",
            isCustom: true,
            iconColor: targetGroupColor,
            groupID: validGroupID
        )
        if let insertIndex {
            let bounded = max(0, min(favorites.count, insertIndex))
            favorites.insert(item, at: bounded)
        } else if let validGroupID, let lastInGroup = favorites.lastIndex(where: { $0.groupID == validGroupID }) {
            favorites.insert(item, at: lastInGroup + 1)
        } else {
            favorites.append(item)
        }
        if let validGroupID,
           let gIdx = favoriteGroups.firstIndex(where: { $0.id == validGroupID }),
           favoriteGroups[gIdx].isCollapsed {
            favoriteGroups[gIdx].isCollapsed = false
            saveFavoriteGroups()
        }
        saveFavorites()
        if let validGroupID, let groupName = favoriteGroups.first(where: { $0.id == validGroupID })?.name {
            showToast(t("已固定「\(item.name)」到分组「\(groupName)」", "Pinned \"\(item.name)\" to group \"\(groupName)\""))
        } else {
            showToast(t("已固定「\(item.name)」到快速访问", "Pinned \"\(item.name)\" to Quick Access"))
        }
    }

    public func moveFavorite(fromID: String, toID: String) {
        guard fromID != toID,
              let fromIndex = favorites.firstIndex(where: { $0.id == fromID }),
              let toIndex = favorites.firstIndex(where: { $0.id == toID }) else { return }
        let previousGroupID = favorites[fromIndex].groupID
        let targetGroupID = favorites[toIndex].groupID
        var moved = favorites.remove(at: fromIndex)
        moved.groupID = targetGroupID
        if previousGroupID != targetGroupID, targetGroupID != nil {
            let targetColor = favoriteGroupColor(for: targetGroupID)
            if targetColor != .default {
                moved.iconColor = targetColor
            }
        }
        favorites.insert(moved, at: toIndex)
        saveFavorites()
    }

    public func moveFavoriteToEnd(fromID: String) {
        guard let fromIndex = favorites.firstIndex(where: { $0.id == fromID }) else { return }
        var moved = favorites.remove(at: fromIndex)
        moved.groupID = nil
        if let lastUngrouped = favorites.lastIndex(where: { $0.groupID == nil }) {
            favorites.insert(moved, at: lastUngrouped + 1)
        } else {
            favorites.insert(moved, at: 0)
        }
        saveFavorites()
    }

    public func moveFavorite(fromID: String, toGroupID: String?, silent: Bool = false) {
        guard let fromIndex = favorites.firstIndex(where: { $0.id == fromID }) else { return }
        if let toGroupID, !favoriteGroups.contains(where: { $0.id == toGroupID }) { return }
        let changedGroup = favorites[fromIndex].groupID != toGroupID
        var moved = favorites.remove(at: fromIndex)
        moved.groupID = toGroupID
        if changedGroup, let toGroupID {
            let targetColor = favoriteGroupColor(for: toGroupID)
            if targetColor != .default {
                moved.iconColor = targetColor
            }
        }
        if let toGroupID {
            if let lastInGroup = favorites.lastIndex(where: { $0.groupID == toGroupID }) {
                favorites.insert(moved, at: lastInGroup + 1)
            } else {
                favorites.append(moved)
            }
            if let gIdx = favoriteGroups.firstIndex(where: { $0.id == toGroupID }), favoriteGroups[gIdx].isCollapsed {
                favoriteGroups[gIdx].isCollapsed = false
                saveFavoriteGroups()
            }
        } else {
            if let lastUngrouped = favorites.lastIndex(where: { $0.groupID == nil }) {
                favorites.insert(moved, at: lastUngrouped + 1)
            } else {
                favorites.insert(moved, at: 0)
            }
        }
        saveFavorites()
        if !silent && changedGroup {
            if let toGroupID, let groupName = favoriteGroups.first(where: { $0.id == toGroupID })?.name {
                showToast(t("已移入分组「\(groupName)」", "Moved to group \"\(groupName)\""))
            } else {
                showToast(t("已移至顶层（未分组）", "Moved to top level (Ungrouped)"))
            }
        }
    }

    public func renameFavorite(
        _ favorite: FavoriteLocation,
        to rawName: String,
        color: FavoriteColor? = nil,
        groupID: String?? = nil
    ) {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            showToast(t("名称不能为空", "Name cannot be empty"), isError: true)
            return
        }
        guard let idx = favorites.firstIndex(where: { $0.id == favorite.id }) else { return }
        if trimmed != L10n.favoriteDisplayName(favorites[idx], lang: lang) {
            favorites[idx].name = trimmed
            favorites[idx].hasCustomName = true
        }
        let previousColor = favorites[idx].iconColor
        if let color {
            favorites[idx].iconColor = color
        }
        if case .some(let newGroupID) = groupID {
            let validGroupID = newGroupID.flatMap { gid in
                favoriteGroups.contains(where: { $0.id == gid }) ? gid : nil
            }
            if favorites[idx].groupID != validGroupID {
                favorites[idx].groupID = validGroupID
                if let validGroupID {
                    let targetColor = favoriteGroupColor(for: validGroupID)
                    let userPickedExplicitColor = (color != nil && (color != previousColor || previousColor != .default))
                    if !userPickedExplicitColor && targetColor != .default {
                        favorites[idx].iconColor = targetColor
                    }
                    if let gIdx = favoriteGroups.firstIndex(where: { $0.id == validGroupID }),
                       favoriteGroups[gIdx].isCollapsed {
                        favoriteGroups[gIdx].isCollapsed = false
                        saveFavoriteGroups()
                    }
                }
            }
        }
        renameFavoriteTarget = nil
        saveFavorites()
        showToast(t("已更新快捷项「\(trimmed)」", "Updated shortcut \"\(trimmed)\""))
    }

    // MARK: - 快速访问分组管理

    public func openNewFavoriteGroupSheet(initialMemberFavoriteID: String? = nil) {
        favoriteGroupEditor = FavoriteGroupEditorContext(
            editingGroup: nil,
            initialMemberFavoriteID: initialMemberFavoriteID
        )
    }

    public func openEditFavoriteGroupSheet(_ group: FavoriteGroup) {
        favoriteGroupEditor = FavoriteGroupEditorContext(
            editingGroup: group,
            initialMemberFavoriteID: nil
        )
    }

    public func saveFavoriteGroup(
        editingID: String?,
        name rawName: String,
        color: FavoriteColor,
        initialMemberFavoriteID: String? = nil
    ) {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            showToast(t("分组名称不能为空", "Group name cannot be empty"), isError: true)
            return
        }

        if let editingID, let idx = favoriteGroups.firstIndex(where: { $0.id == editingID }) {
            let oldColor = favoriteGroups[idx].color
            favoriteGroups[idx].name = trimmed
            favoriteGroups[idx].color = color
            favoriteGroupEditor = nil
            saveFavoriteGroups()
            syncGroupMemberColors(groupID: editingID, oldColor: oldColor, newColor: color)
            showToast(t("已更新分组「\(trimmed)」", "Updated group \"\(trimmed)\""))
            return
        }

        let newGroup = FavoriteGroup(name: trimmed, color: color, isCollapsed: false)
        favoriteGroups.append(newGroup)
        saveFavoriteGroups()
        favoriteGroupEditor = nil

        if let memberID = initialMemberFavoriteID {
            moveFavorite(fromID: memberID, toGroupID: newGroup.id, silent: true)
            showToast(t("已创建分组「\(trimmed)」并移入快捷项", "Created group \"\(trimmed)\" and moved shortcut"))
        } else {
            showToast(t("已创建分组「\(trimmed)」", "Created group \"\(trimmed)\""))
        }
    }

    public func setFavoriteGroupColor(_ group: FavoriteGroup, color: FavoriteColor) {
        guard let idx = favoriteGroups.firstIndex(where: { $0.id == group.id }) else { return }
        let oldColor = favoriteGroups[idx].color
        favoriteGroups[idx].color = color
        saveFavoriteGroups()
        syncGroupMemberColors(groupID: group.id, oldColor: oldColor, newColor: color)
    }

    /// 当分组颜色变更时，让组内未单独改色（仍为默认色或沿用旧分组色）的成员自动同步新分组颜色
    private func syncGroupMemberColors(groupID: String, oldColor: FavoriteColor, newColor: FavoriteColor) {
        var updated = false
        for i in favorites.indices where favorites[i].groupID == groupID {
            let shouldSyncDefault = (favorites[i].iconColor == .default && newColor != .default)
            let shouldSyncOldGroupColor = (oldColor != newColor && favorites[i].iconColor == oldColor)
            if shouldSyncDefault || shouldSyncOldGroupColor {
                favorites[i].iconColor = newColor
                updated = true
            }
        }
        if updated {
            saveFavorites()
        }
    }

    public func toggleFavoriteGroupCollapsed(_ group: FavoriteGroup) {
        guard let idx = favoriteGroups.firstIndex(where: { $0.id == group.id }) else { return }
        favoriteGroups[idx].isCollapsed.toggle()
        saveFavoriteGroups()
    }

    public func setAllFavoriteGroupsCollapsed(_ collapsed: Bool) {
        guard !favoriteGroups.isEmpty else { return }
        for idx in favoriteGroups.indices {
            favoriteGroups[idx].isCollapsed = collapsed
        }
        saveFavoriteGroups()
    }

    public func moveFavoriteGroup(fromID: String, toID: String) {
        guard fromID != toID,
              let fromIndex = favoriteGroups.firstIndex(where: { $0.id == fromID }),
              let toIndex = favoriteGroups.firstIndex(where: { $0.id == toID }) else { return }
        let moved = favoriteGroups.remove(at: fromIndex)
        favoriteGroups.insert(moved, at: toIndex)
        saveFavoriteGroups()
    }

    public func moveFavoriteGroupToEnd(fromID: String) {
        guard let fromIndex = favoriteGroups.firstIndex(where: { $0.id == fromID }),
              fromIndex != favoriteGroups.count - 1 else { return }
        let moved = favoriteGroups.remove(at: fromIndex)
        favoriteGroups.append(moved)
        saveFavoriteGroups()
    }

    public func deleteFavoriteGroup(_ group: FavoriteGroup) {
        for idx in favorites.indices where favorites[idx].groupID == group.id {
            favorites[idx].groupID = nil
        }
        favoriteGroups.removeAll(where: { $0.id == group.id })
        saveFavorites()
        saveFavoriteGroups()
        showToast(t("已删除分组「\(group.name)」（组内快捷项已保留在顶层）", "Deleted group \"\(group.name)\" (shortcuts kept at top level)"))
    }

    public func saveFavoriteGroups() {
        if let data = try? JSONEncoder().encode(favoriteGroups) {
            UserDefaults.standard.set(data, forKey: favoriteGroupsKey)
        }
    }

    public func setFavoriteColor(_ favorite: FavoriteLocation, color: FavoriteColor) {
        guard let idx = favorites.firstIndex(where: { $0.id == favorite.id }) else { return }
        favorites[idx].iconColor = color
        saveFavorites()
    }

    public func removeFavorite(_ favorite: FavoriteLocation) {
        favorites.removeAll(where: { $0.id == favorite.id })
        saveFavorites()
        showToast("Removed \"\(favorite.name)\" from Quick Access")
    }

    public func resetDefaultFavorites() {
        favorites = defaultFavoritesList()
        favoriteGroups = []
        saveFavorites()
        saveFavoriteGroups()
        showToast("Restored default Quick Access items")
    }

    public func saveFavorites() {
        if let data = try? JSONEncoder().encode(favorites) {
            UserDefaults.standard.set(data, forKey: orderedFavoritesKey)
        }
    }

    private func defaultFavoritesList() -> [FavoriteLocation] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let candidates: [(String, URL, String)] = [
            ("Home", home, "house"),
            ("Desktop", home.appendingPathComponent("Desktop"), "menubar.dock.rectangle"),
            ("Documents", home.appendingPathComponent("Documents"), "doc"),
            ("Downloads", home.appendingPathComponent("Downloads"), "arrow.down.circle"),
            ("Work", home.appendingPathComponent("Work"), "briefcase"),
            ("Applications", URL(fileURLWithPath: "/Applications"), "square.grid.2x2")
        ]

        return candidates.compactMap { name, url, icon -> FavoriteLocation? in
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { return nil }
            return FavoriteLocation(name: name, url: url, systemImage: icon, isCustom: false)
        }
    }

    private func loadFavorites() {
        let fm = FileManager.default
        if let groupData = UserDefaults.standard.data(forKey: favoriteGroupsKey),
           let savedGroups = try? JSONDecoder().decode([FavoriteGroup].self, from: groupData) {
            favoriteGroups = savedGroups
        } else {
            favoriteGroups = []
        }
        let groupColorByID = Dictionary(uniqueKeysWithValues: favoriteGroups.map { ($0.id, $0.color) })

        if let data = UserDefaults.standard.data(forKey: orderedFavoritesKey),
           let saved = try? JSONDecoder().decode([FavoriteLocation].self, from: data),
           !saved.isEmpty {
            var inheritedAnyColor = false
            favorites = saved.compactMap { fav in
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: fav.url.path, isDirectory: &isDir) && isDir.boolValue else {
                    return nil
                }
                var sanitized = fav
                if let gid = sanitized.groupID {
                    if let groupColor = groupColorByID[gid] {
                        if sanitized.iconColor == .default && groupColor != .default {
                            sanitized.iconColor = groupColor
                            inheritedAnyColor = true
                        }
                    } else {
                        sanitized.groupID = nil
                    }
                }
                return sanitized
            }
            if inheritedAnyColor {
                saveFavorites()
            }
            return
        }

        var list = defaultFavoritesList()
        if let data = UserDefaults.standard.data(forKey: customFavoritesKey),
           let saved = try? JSONDecoder().decode([FavoriteLocation].self, from: data) {
            for fav in saved where !list.contains(where: { $0.url == fav.url }) {
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: fav.url.path, isDirectory: &isDir), isDir.boolValue {
                    var sanitized = fav
                    if let gid = sanitized.groupID {
                        if let groupColor = groupColorByID[gid] {
                            if sanitized.iconColor == .default && groupColor != .default {
                                sanitized.iconColor = groupColor
                            }
                        } else {
                            sanitized.groupID = nil
                        }
                    }
                    list.append(sanitized)
                }
            }
        }
        favorites = list
    }

    // MARK: - Toast 提示

    public func showToast(_ text: String, isError: Bool = false) {
        toastDismissTask?.cancel()
        toast = ToastMessage(text: text, isError: isError)
        toastDismissTask = Task {
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            guard !Task.isCancelled else { return }
            toast = nil
        }
    }
}
