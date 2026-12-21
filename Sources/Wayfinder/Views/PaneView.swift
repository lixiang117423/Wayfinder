// 窗格主视图：修复左右双栏自由拖放（支持多选跨栏移动/复制）、右键首项「复制路径」、全界面中英文双语、三模式搜索与分组列表

import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WayfinderCore

/// 轻量非响应式条目几何注册表：记录可见行/网格图标在滚动坐标系中的位置，用于 120fps 框选命中检测且不触发 SwiftUI 重绘
@MainActor
private final class ItemFrameRegistry {
    var frames: [FileID: CGRect] = [:]

    func update(id: FileID, frame: CGRect) {
        if frames[id] != frame {
            frames[id] = frame
        }
    }

    func remove(id: FileID) {
        frames.removeValue(forKey: id)
    }

    func clear() {
        frames.removeAll(keepingCapacity: true)
    }
}

/// 零重绘记录单行/图标在滚动内容坐标系中的 frame
private struct TrackItemFrameModifier: ViewModifier {
    let id: FileID
    let coordinateSpace: String
    let registry: ItemFrameRegistry

    func body(content: Content) -> some View {
        content
            .background(
                GeometryReader { geo in
                    Color.clear
                        .onAppear {
                            registry.update(id: id, frame: geo.frame(in: .named(coordinateSpace)))
                        }
                        .onChange(of: geo.frame(in: .named(coordinateSpace))) { _, newFrame in
                            registry.update(id: id, frame: newFrame)
                        }
                }
            )
            .onDisappear {
                registry.remove(id: id)
            }
    }
}

/// 按条件挂载 .draggable：未选中行仅图标与文件名触发文件拖拽，右侧空白/日期/大小列留给鼠标框选多选；已选中行整行均可拖拽
private struct ConditionalDraggableModifier: ViewModifier {
    let enabled: Bool
    let payload: () -> URL

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content.draggable(payload())
        } else {
            content
        }
    }
}

/// 仅对文件夹挂载拖放目标（普通文件行不拦截拖放，使跨窗格拖放可落在对侧窗格任意位置）
private struct ConditionalFolderDropModifier: ViewModifier {
    let isFolder: Bool
    @Binding var isDropTarget: Bool
    let onDropURLs: ([URL]) -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        if isFolder {
            content.dropDestination(for: URL.self) { urls, _ in
                guard !urls.isEmpty else { return false }
                onDropURLs(urls)
                return true
            } isTargeted: { targeted in
                isDropTarget = targeted
            }
        } else {
            content
        }
    }
}

/// 单个文件浏览窗格
public struct PaneView: View {
    @ObservedObject var pane: PaneState
    @ObservedObject var store: WorkspaceStore
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(pane: PaneState, store: WorkspaceStore) {
        self.pane = pane
        self.store = store
    }

    private var isActive: Bool {
        store.activePaneSide == pane.side
    }

    private var glassActive: Bool {
        store.isLiquidGlassEnabled && !reduceTransparency
    }

    private var shouldShowTabBar: Bool {
        store.preferences.alwaysShowTabBar || pane.tabs.count > 1
    }

    public var body: some View {
        VStack(spacing: 0) {
            if shouldShowTabBar {
                tabBar
            }
            TabContentView(
                pane: pane,
                tab: pane.activeTab,
                store: store,
                isActive: isActive,
                isTabBarVisible: shouldShowTabBar
            )
        }
        .background(Color(nsColor: .textBackgroundColor))
        .overlay(
            Rectangle()
                .stroke(
                    isActive && store.isDualPane ? Color.accentColor.opacity(0.38) : Color.clear,
                    lineWidth: 1
                )
                .allowsHitTesting(false)
        )
        .onHover { hovering in
            if hovering {
                store.activatePaneOnHover(pane.side)
            }
        }
        .simultaneousGesture(
            TapGesture().onEnded {
                store.activatePane(pane.side)
            }
        )
    }

    // MARK: - Chrome 风格连体标签条（默认仅多标签显示；开启「始终显示标签栏与路径」时展示绝对路径）

    private var tabBar: some View {
        let stripFill = glassActive
            ? Color.primary.opacity(isActive ? 0.045 : 0.03)
            : (isActive ? Color(nsColor: .windowBackgroundColor) : Color(nsColor: .windowBackgroundColor).opacity(0.65))

        return HStack(alignment: .bottom, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                tabItemsRow
                ScrollView(.horizontal, showsIndicators: false) {
                    tabItemsRow
                }
            }
            .layoutPriority(1)

            if store.preferences.alwaysShowTabBar {
                TabBarPathDisplayView(
                    fullPath: pane.activeTab.currentURL.standardizedFileURL.path,
                    copyTooltipPrefix: store.t("单击复制绝对路径", "Click to copy absolute path"),
                    onCopyPath: {
                        store.activatePane(pane.side)
                        store.copyPath(pane.activeTab.currentURL)
                    }
                )
                .layoutPriority(0)
            } else {
                Spacer(minLength: 4)
            }

            if pane.side == .right {
                Button {
                    store.toggleRightPaneDownloadsLock()
                } label: {
                    if store.isRightPaneLockedToDownloads {
                        HStack(spacing: 4) {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text(store.t("已锁定下载", "Downloads Locked"))
                                .font(.system(size: 10.5, weight: .medium))
                                .lineLimit(1)
                        }
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.accentColor.opacity(0.12)))
                        .fixedSize(horizontal: true, vertical: false)
                    } else {
                        Image(systemName: "lock.open")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                            .chromeHoverCircle(size: 24)
                    }
                }
                .buttonStyle(.plain)
                .help(
                    store.isRightPaneLockedToDownloads
                        ? store.t("右侧窗格已锁定为「下载」目录（点击解锁自由切换）", "Right pane locked to Downloads (click to unlock)")
                        : store.t("锁定右侧窗格固定展示「下载」目录", "Lock right pane to Downloads folder")
                )
                .padding(.trailing, store.isRightPaneLockedToDownloads ? 8 : 2)
                .padding(.bottom, 4)
                .layoutPriority(2)
            }

            if !(pane.side == .right && store.isRightPaneLockedToDownloads) {
                Button {
                    store.activatePane(pane.side)
                    pane.addTab()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .chromeHoverCircle(size: 24)
                }
                .buttonStyle(.plain)
                .help(store.t("新建标签页 (Cmd+T)", "New Tab (Cmd+T)"))
                .padding(.trailing, 6)
                .padding(.bottom, 4)
                .layoutPriority(2)
            }
        }
        .background(stripFill)
        .overlay(alignment: .bottom) {
            // 仅在非标签区保留极淡底线，激活标签用自身纯白底覆盖实现无缝融合
            Rectangle()
                .fill(Color.primary.opacity(0.06))
                .frame(height: 0.5)
                .allowsHitTesting(false)
        }
    }

    private var tabItemsRow: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(Array(pane.tabs.enumerated()), id: \.element.id) { index, tab in
                let selected = (tab.id == pane.activeTabID)
                let nextSelected = index + 1 < pane.tabs.count && pane.tabs[index + 1].id == pane.activeTabID

                HStack(spacing: 0) {
                    HStack(spacing: 6) {
                        Image(systemName: "folder.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                        Text(tab.title)
                            .font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? .primary : .secondary)
                            .lineLimit(1)
                            .frame(maxWidth: 150, alignment: .leading)
                        if pane.tabs.count > 1 {
                            Button {
                                store.activatePane(pane.side)
                                pane.closeTab(tab.id)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 8.5, weight: .bold))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 15, height: 15)
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, selected ? 7 : 6)
                    .padding(.bottom, selected ? 7 : 6)
                    .background {
                        if selected {
                            // Chrome 风格顶部圆角连体标签，底部与下方白色地址栏无缝衔接
                            UnevenRoundedRectangle(
                                topLeadingRadius: 9,
                                bottomLeadingRadius: 0,
                                bottomTrailingRadius: 0,
                                topTrailingRadius: 9,
                                style: .continuous
                            )
                            .fill(Color(nsColor: .textBackgroundColor))
                            .shadow(color: Color.black.opacity(0.05), radius: 2, y: -0.5)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        store.activatePane(pane.side)
                        pane.selectTab(tab.id)
                    }
                    .contextMenu {
                        Button(store.t("复制标签页", "Duplicate Tab")) { pane.addTab(at: tab.currentURL) }
                        if pane.tabs.count > 1 {
                            Button(store.t("关闭标签页", "Close Tab")) { pane.closeTab(tab.id) }
                            Button(store.t("关闭其他标签页", "Close Other Tabs")) { pane.closeOtherTabs(keeping: tab.id) }
                        }
                        if store.canReopenClosedTab {
                            Divider()
                            Button(store.t("恢复已关闭标签 (Cmd+Shift+T)", "Reopen Closed Tab (Cmd+Shift+T)")) {
                                store.reopenClosedTab()
                            }
                        }
                    }

                    if !selected && !nextSelected && index < pane.tabs.count - 1 {
                        Rectangle()
                            .fill(Color.primary.opacity(0.14))
                            .frame(width: 1, height: 14)
                            .padding(.bottom, 7)
                    }
                }
            }
        }
        .padding(.leading, 8)
        .padding(.top, 5)
    }
}

/// 标签栏空白区域绝对路径展示（优先展示完整绝对路径，放不下时按目录层级从后往前截取；单击复制路径）
private struct TabBarPathDisplayView: View {
    let fullPath: String
    let copyTooltipPrefix: String
    let onCopyPath: () -> Void

    @State private var isHovering = false
    private static let measureFont = NSFont.systemFont(ofSize: 11, weight: .regular)

    var body: some View {
        GeometryReader { geo in
            let available = max(0, geo.size.width - 14)
            if available >= 52 {
                let displayText = SystemIntegrationService.abbreviatePathFromEnd(
                    fullPath,
                    maxWidth: Double(available),
                    measure: { candidate in
                        Double(ceil((candidate as NSString).size(withAttributes: [.font: Self.measureFont]).width))
                    }
                )
                Button(action: onCopyPath) {
                    Text(displayText)
                        .font(.system(size: 11))
                        .foregroundStyle(isHovering ? Color.primary : Color.secondary.opacity(0.85))
                        .lineLimit(1)
                        .truncationMode(.head)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(isHovering ? Color.primary.opacity(0.06) : Color.clear)
                        )
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .onHover { isHovering = $0 }
                .help("\(copyTooltipPrefix): \(fullPath)")
                .frame(maxHeight: .infinity, alignment: .center)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: 26)
        .padding(.bottom, 3)
    }
}

/// 单个标签页的内容区域
private struct TabContentView: View {
    @ObservedObject var pane: PaneState
    @ObservedObject var tab: TabState
    @ObservedObject var store: WorkspaceStore
    let isActive: Bool
    let isTabBarVisible: Bool

    @FocusState private var isSearchFocused: Bool
    @State private var isDropTargeted = false
    @State private var frameRegistry = ItemFrameRegistry()
    @State private var marqueeOrigin: CGPoint? = nil
    @State private var marqueeCurrent: CGPoint? = nil
    @State private var marqueeBaseSelection: Set<FileID> = []
    @State private var lastTapItemID: FileID? = nil
    @State private var lastTapTime: CFTimeInterval = 0
    @State private var lastEmptyTapTime: CFTimeInterval = 0
    @State private var lastMarqueeEndTime: CFTimeInterval = 0
    @State private var dateColumnWidth: CGFloat = 112
    @State private var sizeColumnWidth: CGFloat = 70
    @State private var kindColumnWidth: CGFloat = 92
    @State private var isHeaderHovered = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var glassActive: Bool {
        store.isLiquidGlassEnabled && !reduceTransparency
    }

    private var marqueeSpaceName: String {
        "wayfinder-marquee-\(pane.side.rawValue)-\(tab.id.uuidString)"
    }

    private var activeMarqueeRect: CGRect? {
        guard let origin = marqueeOrigin, let current = marqueeCurrent else { return nil }
        return MarqueeSelectionMath.normalizedRect(from: origin, to: current)
    }

    private var marqueeDragGesture: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(marqueeSpaceName))
            .onChanged { value in
                if marqueeOrigin == nil {
                    QuickLookCoordinator.shared.claimFocus()
                    store.activatePane(pane.side)
                    marqueeOrigin = value.startLocation
                    marqueeBaseSelection = tab.selectedIDs
                }
                marqueeCurrent = value.location
                guard let origin = marqueeOrigin else { return }
                let rect = MarqueeSelectionMath.normalizedRect(from: origin, to: value.location)
                var hitIDs = Set<FileID>()
                for (id, frame) in frameRegistry.frames where frame.intersects(rect) {
                    hitIDs.insert(id)
                }
                let mods = NSEvent.modifierFlags
                let nextSelection = MarqueeSelectionMath.computeSelection(
                    hitIDs: hitIDs,
                    baseSelection: marqueeBaseSelection,
                    isCommand: mods.contains(.command),
                    isShift: mods.contains(.shift)
                )
                if nextSelection != tab.selectedIDs {
                    tab.selectedIDs = nextSelection
                    tab.lastSelectedID = hitIDs.first ?? nextSelection.first
                }
            }
            .onEnded { _ in
                marqueeOrigin = nil
                marqueeCurrent = nil
                marqueeBaseSelection.removeAll()
                lastMarqueeEndTime = CACurrentMediaTime()
                QuickLookCoordinator.shared.refreshIfVisible()
            }
    }

    @ViewBuilder
    private var marqueeOverlay: some View {
        if let rect = activeMarqueeRect, rect.width > 1 || rect.height > 1 {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(Color.accentColor.opacity(0.14))
                .overlay(
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .stroke(Color.accentColor.opacity(0.78), lineWidth: 1)
                )
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)
                .allowsHitTesting(false)
        }
    }

    private var showFilterChipBar: Bool {
        isSearchFocused || !tab.filterQuery.isEmpty || tab.quickFilter != .all || tab.activeTagFilter != nil
    }

    var body: some View {
        VStack(spacing: 0) {
            navigationAndSearchBar
            if showFilterChipBar {
                quickFilterBar
            }
            if isActive && store.isDualPane {
                Rectangle()
                    .fill(Color.accentColor)
                    .frame(height: 2)
            } else {
                Divider()
            }

            ZStack(alignment: .top) {
                if let error = tab.errorMessage {
                    errorBanner(error)
                } else {
                    contentBody
                }

                if isDropTargeted {
                    let isCopy = NSEvent.modifierFlags.contains(.option)
                    HStack(spacing: 6) {
                        Image(systemName: isCopy ? "plus.circle.fill" : "arrow.down.circle.fill")
                            .foregroundStyle(Color.accentColor)
                        Text(
                            isCopy
                                ? store.t("松手复制到「\(tab.title)」", "Drop to copy into \"\(tab.title)\"")
                                : store.t("松手移动到「\(tab.title)」（按住 Option 复制）", "Drop to move into \"\(tab.title)\" (Hold Option to copy)")
                        )
                        .font(.system(size: 11.5, weight: .semibold))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .floatingGlassCapsule(
                        enabled: store.isLiquidGlassEnabled,
                        tint: Color.accentColor.opacity(0.18),
                        fallbackFill: Color(nsColor: .windowBackgroundColor).opacity(0.95),
                        fallbackStroke: Color.accentColor.opacity(0.6),
                        fallbackStrokeWidth: 1
                    )
                    .shadow(color: Color.black.opacity(0.12), radius: 8, y: 2)
                    .padding(.top, 8)
                    .allowsHitTesting(false)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(
                RoundedRectangle(cornerRadius: 4)
                    .stroke(isDropTargeted ? Color.accentColor : Color.clear, lineWidth: 2)
                    .allowsHitTesting(false)
            )
            // 使用原生 SwiftUI dropDestination(for: URL.self)，跨窗格与外部拖放 100% 可达
            .dropDestination(for: URL.self) { urls, _ in
                guard !urls.isEmpty else { return false }
                let isOption = NSEvent.modifierFlags.contains(.option)
                store.handleDroppedURLs(urls, into: tab.currentURL, copy: isOption)
                return true
            } isTargeted: { targeted in
                isDropTargeted = targeted
            }

            Divider()
            statusBar
        }
        .onChange(of: store.focusSearchBarTrigger) { _, _ in
            if isActive {
                DispatchQueue.main.async {
                    isSearchFocused = true
                }
            }
        }
        .onChange(of: tab.filterQuery) { _, _ in
            if tab.searchScope != .currentFolder {
                tab.triggerSearchIfNeeded()
            }
        }
        .onChange(of: tab.searchScope) { _, _ in
            tab.triggerSearchIfNeeded()
        }
        .onChange(of: tab.currentURL) { _, _ in
            frameRegistry.clear()
            marqueeOrigin = nil
            marqueeCurrent = nil
        }
        .onChange(of: tab.viewMode) { _, _ in
            frameRegistry.clear()
            marqueeOrigin = nil
            marqueeCurrent = nil
        }
    }

    // MARK: - Chrome 风格导航、Omnibox 地址栏与搜索胶囊

    private var navigationAndSearchBar: some View {
        HStack(spacing: 6) {
            HStack(spacing: 1) {
                navIconButton("chevron.left", enabled: tab.canGoBack, help: store.t("后退 (Cmd+[)", "Back (Cmd+[)")) {
                    store.activatePane(pane.side)
                    tab.goBack()
                }
                .contextMenu {
                    if tab.historyIndex > 0 {
                        ForEach((0..<tab.historyIndex).reversed(), id: \.self) { idx in
                            Button(tab.history[idx].lastPathComponent) {
                                tab.jumpHistory(to: idx)
                            }
                        }
                    }
                }

                navIconButton("chevron.right", enabled: tab.canGoForward, help: store.t("前进 (Cmd+])", "Forward (Cmd+])")) {
                    store.activatePane(pane.side)
                    tab.goForward()
                }
                .contextMenu {
                    if tab.historyIndex < tab.history.count - 1 {
                        ForEach((tab.historyIndex + 1)..<tab.history.count, id: \.self) { idx in
                            Button(tab.history[idx].lastPathComponent) {
                                tab.jumpHistory(to: idx)
                            }
                        }
                    }
                }

                navIconButton("chevron.up", enabled: tab.canGoUp, help: store.t("返回上一层 (Cmd+Up 或双击空白处)", "Enclosing Folder (Cmd+Up or Double-click empty)")) {
                    store.activatePane(pane.side)
                    tab.goUp()
                }
            }

            PathBarView(tab: tab, store: store, isActivePane: isActive)
                .frame(maxWidth: .infinity)

            if !isTabBarVisible && pane.side == .right {
                Button {
                    store.toggleRightPaneDownloadsLock()
                } label: {
                    Image(systemName: store.isRightPaneLockedToDownloads ? "lock.fill" : "lock.open")
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(store.isRightPaneLockedToDownloads ? Color.accentColor : Color.secondary)
                        .frame(width: 24, height: 24)
                        .background(
                            Circle()
                                .fill(store.isRightPaneLockedToDownloads ? Color.accentColor.opacity(0.14) : Color.clear)
                        )
                }
                .buttonStyle(.plain)
                .help(
                    store.isRightPaneLockedToDownloads
                        ? store.t("右侧窗格已锁定为「下载」目录（点击解锁自由切换）", "Right pane locked to Downloads (click to unlock)")
                        : store.t("锁定右侧窗格固定展示「下载」目录", "Lock right pane to Downloads folder")
                )
            }

            HStack(spacing: 1) {
                Button {
                    store.activatePane(pane.side)
                    store.isShowingNewFolderSheet = true
                } label: {
                    Image(systemName: "folder.badge.plus")
                        .font(.system(size: 11.5, weight: .regular))
                        .foregroundStyle(.secondary)
                        .chromeHoverCircle(size: 24)
                }
                .buttonStyle(.plain)
                .help(store.t("新建文件夹 (Cmd+Shift+N)", "New Folder (Cmd+Shift+N)"))

                Menu {
                    ForEach(NewFileTemplate.allCases, id: \.self) { template in
                        Button(L10n.templateTitle(template, lang: store.lang)) {
                            store.activatePane(pane.side)
                            store.createNewFile(template: template)
                        }
                    }
                } label: {
                    Image(systemName: "doc.badge.plus")
                        .font(.system(size: 11.5, weight: .regular))
                        .foregroundStyle(.secondary)
                        .chromeHoverCircle(size: 24)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 24, height: 24)
                .help(store.t("新建文件", "New File"))

                Button {
                    store.activatePane(pane.side)
                    tab.reload()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11.5, weight: .regular))
                        .foregroundStyle(.secondary)
                        .chromeHoverCircle(size: 24)
                }
                .buttonStyle(.plain)
                .help(store.t("刷新当前目录 (Cmd+R)", "Refresh Folder (Cmd+R)"))
            }

            HStack(spacing: 4) {
                Image(systemName: tab.isSearching ? "hourglass" : "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                TextField(L10n.searchPlaceholder(tab.searchScope, lang: store.lang), text: $tab.filterQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .focused($isSearchFocused)
                    .frame(width: (isSearchFocused || !tab.filterQuery.isEmpty) ? 124 : 76)
                    .onExitCommand {
                        tab.filterQuery = ""
                        tab.quickFilter = .all
                        isSearchFocused = false
                        QuickLookCoordinator.shared.claimFocus()
                    }
                if !tab.filterQuery.isEmpty {
                    Button {
                        tab.filterQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                Menu {
                    ForEach(SearchScope.allCases, id: \.self) { scope in
                        Button {
                            tab.searchScope = scope
                        } label: {
                            HStack {
                                Text(L10n.searchScopeTitle(scope, lang: store.lang))
                                if tab.searchScope == scope {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                    if store.isRaycastInstalled {
                        Divider()
                        Button {
                            store.searchInRaycast(query: tab.filterQuery)
                        } label: {
                            Label(
                                store.t("转交 Raycast 文件搜索 (Cmd+Shift+F)", "Search in Raycast (Cmd+Shift+F)"),
                                systemImage: "arrow.up.right.square"
                            )
                        }
                    }
                } label: {
                    if tab.searchScope == .currentFolder {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 16, height: 18)
                    } else {
                        Text(L10n.searchScopeBadge(tab.searchScope, lang: store.lang))
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(
                                Capsule()
                                    .fill(Color.accentColor.opacity(0.15))
                            )
                    }
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(store.t("切换搜索范围（当前目录 / 子目录 fd / 聚焦 / 全盘 / Raycast）", "Search Scope (Current / Subfolders fd / Spotlight / Whole Mac / Raycast)"))
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(
                Capsule()
                    .fill(isSearchFocused ? Color(nsColor: .textBackgroundColor) : Color.primary.opacity(0.055))
            )
            .overlay(
                Capsule()
                    .stroke(isSearchFocused ? Color.accentColor : Color.clear, lineWidth: 1.4)
                    .allowsHitTesting(false)
            )
            .animation(.easeInOut(duration: 0.15), value: isSearchFocused)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color(nsColor: .textBackgroundColor))
    }

    private var quickFilterBar: some View {
        HStack(spacing: 6) {
            ForEach(QuickFilterKind.allCases, id: \.self) { kind in
                let active = (tab.quickFilter == kind)
                Button {
                    tab.quickFilter = kind
                } label: {
                    Text(L10n.quickFilterTitle(kind, lang: store.lang))
                        .font(.system(size: 10.5, weight: active ? .semibold : .regular))
                        .foregroundStyle(active ? Color.white : Color.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(
                            Capsule().fill(active ? Color.accentColor : Color.primary.opacity(0.06))
                        )
                }
                .buttonStyle(.plain)
            }

            if let tag = tab.activeTagFilter {
                HStack(spacing: 4) {
                    Circle()
                        .fill(finderTagSwiftUIColor(FinderTag.inferredColorIndex(for: tag)))
                        .frame(width: 7, height: 7)
                    Text("\(store.t("标签", "Tag")): \(L10n.tagDisplayName(tag, lang: store.lang))")
                        .font(.system(size: 10.5, weight: .medium))
                    Button {
                        tab.activeTagFilter = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 8.5, weight: .bold))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Capsule().fill(Color.accentColor.opacity(0.16)))
            }

            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 5)
        .background(Color(nsColor: .textBackgroundColor))
    }

    private func navIconButton(_ icon: String, enabled: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(enabled ? Color.primary : Color.secondary.opacity(0.32))
                .chromeHoverCircle(size: 26)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(help)
    }

    // MARK: - 主列表或网格视图

    @ViewBuilder
    private var contentBody: some View {
        let items = tab.displayedItems
        if items.isEmpty {
            emptyStateView
        } else if tab.viewMode == .list {
            listView(items: items)
        } else {
            gridView(items: items)
        }
    }

    private var emptyStateView: some View {
        VStack(spacing: 8) {
            Image(systemName: tab.filterQuery.isEmpty ? "folder" : "magnifyingglass")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(.tertiary)
            Text(tab.filterQuery.isEmpty
                 ? store.t("此文件夹为空", "This folder is empty")
                 : store.t("没有匹配的项目", "No matching items"))
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
            if tab.canGoUp && store.preferences.doubleClickEmptyGoesUp {
                Text(store.t("双击空白处返回上一层", "Double-click empty area to go up"))
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
            if !tab.filterQuery.isEmpty && tab.searchScope == .currentFolder {
                HStack(spacing: 12) {
                    Button(store.t("搜子目录 (fd)", "Search Subfolders (fd)")) {
                        tab.searchScope = .subfolders
                    }
                    .buttonStyle(.link)
                    Button(store.t("全盘聚焦搜索", "Search Whole Mac")) {
                        tab.searchScope = .spotlightGlobal
                    }
                    .buttonStyle(.link)
                    if store.isRaycastInstalled {
                        Button(store.t("在 Raycast 中搜索", "Search in Raycast")) {
                            store.searchInRaycast(query: tab.filterQuery)
                        }
                        .buttonStyle(.link)
                    }
                }
                .font(.system(size: 12))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { handleEmptyAreaTap() }
        .contextMenu { backgroundContextMenu }
    }

    private var emptySpaceClickLayer: some View {
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture { handleEmptyAreaTap() }
    }

    private func handleEmptyAreaTap() {
        let now = CACurrentMediaTime()
        // 刚结束拖动框选后 250ms 内屏蔽空白处点击/双击，防止触控板框选误触「双击返上一层」
        if (now - lastMarqueeEndTime) < 0.25 {
            return
        }
        let isDouble = (now - lastEmptyTapTime) <= NSEvent.doubleClickInterval
        QuickLookCoordinator.shared.claimFocus()
        store.activatePane(pane.side)
        if isDouble {
            lastEmptyTapTime = 0
            if store.preferences.doubleClickEmptyGoesUp && tab.canGoUp {
                tab.goUp()
            }
        } else {
            lastEmptyTapTime = now
            if !tab.selectedIDs.isEmpty {
                tab.selectedIDs.removeAll()
                tab.lastSelectedID = nil
            }
        }
    }

    private func handleItemTap(item: FileItem, items: [FileItem]) {
        let now = CACurrentMediaTime()
        let modifiers = NSEvent.modifierFlags
        let isPlainClick = !modifiers.contains(.command) && !modifiers.contains(.shift)
        let isDoubleClick = isPlainClick
            && lastTapItemID == item.id
            && (now - lastTapTime) <= NSEvent.doubleClickInterval

        if isDoubleClick {
            lastTapItemID = nil
            lastTapTime = 0
            store.openItem(item, in: pane)
        } else {
            lastTapItemID = isPlainClick ? item.id : nil
            lastTapTime = isPlainClick ? now : 0
            handleSelection(item: item, items: items, modifiers: modifiers)
        }
    }

    private func listView(items: [FileItem]) -> some View {
        let sections = tab.groupedSections
        let isGrouped = (tab.groupKey != .none)
        let treeRows = tab.flattenedTreeRows
        let isTreeMode = !isGrouped && tab.filterQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let selectionOrderItems = isTreeMode ? tab.visibleItems : items
        let coordSpace = marqueeSpaceName

        return VStack(spacing: 0) {
            listHeader
            Divider()
            GeometryReader { geo in
                ScrollViewReader { proxy in
                    ScrollView {
                        ZStack(alignment: .topLeading) {
                            emptySpaceClickLayer
                                .frame(minWidth: geo.size.width, minHeight: geo.size.height)

                            LazyVStack(spacing: 0) {
                                if isTreeMode {
                                    ForEach(Array(treeRows.enumerated()), id: \.element.id) { index, row in
                                        let item = row.item
                                        FileRowView(
                                            item: item,
                                            displayName: displayName(for: item),
                                            kindText: SystemIntegrationService.localizedKindDescription(for: item, language: store.lang),
                                            depth: row.depth,
                                            isExpanded: row.isExpanded,
                                            showDisclosureColumn: true,
                                            index: index,
                                            isSelected: tab.selectedIDs.contains(item.id),
                                            isCut: store.isItemCut(item.url),
                                            isActivePane: isActive,
                                            isCalculatingSize: item.isBrowsableFolder && tab.calculatingFolderURLs.contains(item.url),
                                            density: store.preferences.listRowDensity,
                                            dateColumnWidth: dateColumnWidth,
                                            sizeColumnWidth: sizeColumnWidth,
                                            kindColumnWidth: kindColumnWidth,
                                            formattedDate: tab.formattedDateByID[item.id] ?? "--",
                                            formattedSize: tab.formattedSizeByID[item.id] ?? "--",
                                            onTap: {
                                                handleItemTap(item: item, items: selectionOrderItems)
                                            },
                                            onToggleExpand: { recursive in
                                                QuickLookCoordinator.shared.claimFocus()
                                                store.activatePane(pane.side)
                                                tab.toggleFolderExpansion(item, recursive: recursive)
                                            },
                                            onBeginDrag: {
                                                _ = store.beginInternalDrag(for: item, in: tab)
                                                return item.url
                                            },
                                            onDropURLsIntoFolder: { urls in
                                                let isOption = NSEvent.modifierFlags.contains(.option)
                                                store.handleDroppedURLs(urls, into: item.url, copy: isOption)
                                            }
                                        )
                                        .modifier(TrackItemFrameModifier(id: item.id, coordinateSpace: coordSpace, registry: frameRegistry))
                                        .id(item.id)
                                        .contextMenu {
                                            itemContextMenu(for: item)
                                        }
                                    }
                                } else {
                                    ForEach(sections) { section in
                                        if isGrouped {
                                            groupHeaderView(section)
                                        }

                                        if !isGrouped || !tab.collapsedGroupIDs.contains(section.id) {
                                            ForEach(Array(section.items.enumerated()), id: \.element.id) { index, item in
                                                FileRowView(
                                                    item: item,
                                                    displayName: displayName(for: item),
                                                    kindText: SystemIntegrationService.localizedKindDescription(for: item, language: store.lang),
                                                    depth: 0,
                                                    isExpanded: false,
                                                    showDisclosureColumn: false,
                                                    index: index,
                                                    isSelected: tab.selectedIDs.contains(item.id),
                                                    isCut: store.isItemCut(item.url),
                                                    isActivePane: isActive,
                                                    isCalculatingSize: item.isBrowsableFolder && tab.calculatingFolderURLs.contains(item.url),
                                                    density: store.preferences.listRowDensity,
                                                    dateColumnWidth: dateColumnWidth,
                                                    sizeColumnWidth: sizeColumnWidth,
                                                    kindColumnWidth: kindColumnWidth,
                                                    formattedDate: tab.formattedDateByID[item.id] ?? "--",
                                                    formattedSize: tab.formattedSizeByID[item.id] ?? "--",
                                                    onTap: {
                                                        handleItemTap(item: item, items: selectionOrderItems)
                                                    },
                                                    onToggleExpand: { _ in },
                                                    onBeginDrag: {
                                                        _ = store.beginInternalDrag(for: item, in: tab)
                                                        return item.url
                                                    },
                                                    onDropURLsIntoFolder: { urls in
                                                        let isOption = NSEvent.modifierFlags.contains(.option)
                                                        store.handleDroppedURLs(urls, into: item.url, copy: isOption)
                                                    }
                                                )
                                                .modifier(TrackItemFrameModifier(id: item.id, coordinateSpace: coordSpace, registry: frameRegistry))
                                                .id(item.id)
                                                .contextMenu {
                                                    itemContextMenu(for: item)
                                                }
                                            }
                                        }
                                    }
                                }

                                emptySpaceClickLayer
                                    .frame(maxWidth: .infinity, minHeight: 64)
                            }
                            .padding(.vertical, 2)

                            marqueeOverlay
                        }
                        .coordinateSpace(name: coordSpace)
                        .gesture(marqueeDragGesture)
                    }
                    .liquidGlassScrollEdge(enabled: store.isLiquidGlassEnabled)
                    .onChange(of: tab.lastSelectedID) { _, newValue in
                        if marqueeOrigin == nil, let newValue {
                            proxy.scrollTo(newValue, anchor: nil)
                        }
                    }
                    .contextMenu {
                        backgroundContextMenu
                    }
                }
            }
        }
    }

    private func groupHeaderView(_ section: FileGroupSection) -> some View {
        let collapsed = tab.collapsedGroupIDs.contains(section.id)
        return Button {
            tab.toggleGroupCollapsed(section.id)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: collapsed ? "chevron.right" : "chevron.down")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 12)
                Text(L10n.groupSectionTitle(section.title, lang: store.lang))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.primary)
                Text("(\(section.items.count))")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Rectangle()
                    .fill(Color.primary.opacity(0.08))
                    .frame(height: 1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var listHeader: some View {
        let isTreeMode = (tab.groupKey == .none) && tab.filterQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasExpanded = !tab.expandedFolderURLs.isEmpty

        return HStack(spacing: 0) {
            HStack(spacing: 4) {
                if isTreeMode {
                    if tab.isExpandingTree {
                        Button {
                            QuickLookCoordinator.shared.claimFocus()
                            store.activatePane(pane.side)
                            tab.collapseAllFolders()
                        } label: {
                            ProgressView()
                                .controlSize(.mini)
                                .scaleEffect(0.62)
                                .frame(width: 18, height: 18)
                        }
                        .buttonStyle(.plain)
                        .help(store.t("正在展开子目录，点击取消并收起", "Expanding subfolders — click to cancel and collapse"))
                    } else if hasExpanded {
                        Button {
                            QuickLookCoordinator.shared.claimFocus()
                            store.activatePane(pane.side)
                            tab.collapseAllFolders()
                        } label: {
                            Image(systemName: "chevron.up.2")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                                .frame(width: 18, height: 18)
                                .background(
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .fill(Color.accentColor.opacity(0.14))
                                )
                        }
                        .buttonStyle(.plain)
                        .help(store.t("一键收起全部子目录 (Cmd+Opt+E)", "Collapse All Folders (Cmd+Opt+E)"))
                    } else if tab.hasExpandableFolders {
                        Button {
                            QuickLookCoordinator.shared.claimFocus()
                            store.activatePane(pane.side)
                            store.expandAllTree(in: tab)
                        } label: {
                            Image(systemName: "chevron.down.2")
                                .font(.system(size: 9.5, weight: .regular))
                                .foregroundStyle(.secondary)
                                .frame(width: 18, height: 18)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(store.t("一键展开全部子目录 (Cmd+Opt+E)", "Expand All Folders (Cmd+Opt+E)"))
                    } else {
                        Color.clear.frame(width: 18, height: 18)
                    }
                }

                sortHeaderButton(
                    title: L10n.sortTitle(.name, lang: store.lang),
                    field: .name,
                    alignment: .leading,
                    expandSpacer: false
                )

                if hasExpanded && tab.isTreeTruncated {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.orange)
                        .help(store.t("目录树超过安全上限（8 层 / 400 文件夹 / 5000 项）已自动截断，未展开分支仍可点击 ▸ 手动展开。", "Tree expansion reached safety cap (8 levels / 400 folders / 5,000 items). Click ▸ on any collapsed folder to expand manually."))
                }

                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            ColumnResizeHandle(
                visible: isHeaderHovered,
                onDrag: { delta in
                    dateColumnWidth = max(84, min(180, dateColumnWidth - delta))
                },
                onDoubleClick: {
                    autoFitDateColumn()
                }
            )

            sortHeaderButton(title: L10n.sortTitle(.dateModified, lang: store.lang), field: .dateModified, alignment: .leading)
                .frame(width: dateColumnWidth, alignment: .leading)

            ColumnResizeHandle(
                visible: isHeaderHovered,
                onDrag: { delta in
                    let newSize = max(52, min(130, sizeColumnWidth - delta))
                    let applied = sizeColumnWidth - newSize
                    sizeColumnWidth = newSize
                    dateColumnWidth = max(84, min(180, dateColumnWidth + applied))
                },
                onDoubleClick: {
                    autoFitSizeColumn()
                }
            )

            sortHeaderButton(title: L10n.sortTitle(.size, lang: store.lang), field: .size, alignment: .trailing)
                .frame(width: sizeColumnWidth, alignment: .trailing)

            ColumnResizeHandle(
                visible: isHeaderHovered,
                onDrag: { delta in
                    let newKind = max(64, min(190, kindColumnWidth - delta))
                    let applied = kindColumnWidth - newKind
                    kindColumnWidth = newKind
                    sizeColumnWidth = max(52, min(130, sizeColumnWidth + applied))
                },
                onDoubleClick: {
                    autoFitKindColumn()
                }
            )

            sortHeaderButton(title: L10n.sortTitle(.kind, lang: store.lang), field: .kind, alignment: .leading)
                .frame(width: kindColumnWidth, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4.5)
        .background(Color(nsColor: .textBackgroundColor))
        .onHover { hovering in
            isHeaderHovered = hovering
        }
    }

    private func autoFitDateColumn() {
        let font = NSFont.monospacedDigitSystemFont(ofSize: CGFloat(store.preferences.listRowDensity.secondaryFontSize), weight: .regular)
        let headerW = ceil((L10n.sortTitle(.dateModified, lang: store.lang) as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11, weight: .semibold)]).width) + 18
        var best = headerW
        for item in tab.visibleItems.prefix(200) {
            let text = tab.formattedDateByID[item.id] ?? "--"
            let w = ceil((text as NSString).size(withAttributes: [.font: font]).width) + 8
            if w > best { best = w }
        }
        dateColumnWidth = max(84, min(180, best))
    }

    private func autoFitSizeColumn() {
        let font = NSFont.monospacedDigitSystemFont(ofSize: CGFloat(store.preferences.listRowDensity.secondaryFontSize), weight: .regular)
        let headerW = ceil((L10n.sortTitle(.size, lang: store.lang) as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11, weight: .semibold)]).width) + 18
        var best = headerW
        for item in tab.visibleItems.prefix(200) {
            let text = tab.formattedSizeByID[item.id] ?? "--"
            let w = ceil((text as NSString).size(withAttributes: [.font: font]).width) + 8
            if w > best { best = w }
        }
        sizeColumnWidth = max(52, min(130, best))
    }

    private func autoFitKindColumn() {
        let font = NSFont.systemFont(ofSize: CGFloat(store.preferences.listRowDensity.secondaryFontSize), weight: .regular)
        let headerW = ceil((L10n.sortTitle(.kind, lang: store.lang) as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11, weight: .semibold)]).width) + 18
        var best = headerW
        for item in tab.visibleItems.prefix(200) {
            let text = SystemIntegrationService.localizedKindDescription(for: item, language: store.lang)
            let w = ceil((text as NSString).size(withAttributes: [.font: font]).width) + 8
            if w > best { best = w }
        }
        kindColumnWidth = max(64, min(190, best))
    }

    private func sortHeaderButton(title: String, field: SortField, alignment: Alignment, expandSpacer: Bool = true) -> some View {
        let isSorted = (tab.sortConfig.field == field)
        return Button {
            store.activatePane(pane.side)
            tab.setSort(field: field)
        } label: {
            HStack(spacing: 3) {
                if expandSpacer && alignment == .trailing { Spacer(minLength: 0) }
                Text(title)
                    .font(.system(size: 11, weight: isSorted ? .bold : .semibold))
                    .foregroundStyle(isSorted ? Color.primary : Color(nsColor: .secondaryLabelColor))
                    .lineLimit(1)
                if isSorted {
                    Image(systemName: tab.sortConfig.ascending ? "chevron.up" : "chevron.down")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(Color.accentColor)
                }
                if expandSpacer && alignment == .leading { Spacer(minLength: 0) }
            }
            .fixedSize(horizontal: !expandSpacer, vertical: false)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func gridView(items: [FileItem]) -> some View {
        let columns = [GridItem(.adaptive(minimum: 104, maximum: 128), spacing: 10)]
        let coordSpace = marqueeSpaceName
        return GeometryReader { geo in
            ScrollView {
                ZStack(alignment: .topLeading) {
                    emptySpaceClickLayer
                        .frame(minWidth: geo.size.width, minHeight: geo.size.height)

                    VStack(spacing: 0) {
                        LazyVGrid(columns: columns, spacing: 12) {
                            ForEach(items) { item in
                                GridTileView(
                                    item: item,
                                    displayName: displayName(for: item),
                                    isSelected: tab.selectedIDs.contains(item.id),
                                    isCut: store.isItemCut(item.url),
                                    isActivePane: isActive,
                                    onTap: {
                                        handleItemTap(item: item, items: items)
                                    },
                                    onBeginDrag: {
                                        _ = store.beginInternalDrag(for: item, in: tab)
                                        return item.url
                                    },
                                    onDropURLsIntoFolder: { urls in
                                        let isOption = NSEvent.modifierFlags.contains(.option)
                                        store.handleDroppedURLs(urls, into: item.url, copy: isOption)
                                    }
                                )
                                .modifier(TrackItemFrameModifier(id: item.id, coordinateSpace: coordSpace, registry: frameRegistry))
                                .contextMenu {
                                    itemContextMenu(for: item)
                                }
                            }
                        }
                        .padding(12)

                        emptySpaceClickLayer
                            .frame(maxWidth: .infinity, minHeight: 64)
                    }

                    marqueeOverlay
                }
                .coordinateSpace(name: coordSpace)
                .gesture(marqueeDragGesture)
            }
            .liquidGlassScrollEdge(enabled: store.isLiquidGlassEnabled)
            .contextMenu {
                backgroundContextMenu
            }
        }
    }

    private func displayName(for item: FileItem) -> String {
        if store.preferences.showFileExtensions || item.isBrowsableFolder || item.fileExtension.isEmpty {
            return item.name
        }
        return (item.name as NSString).deletingPathExtension
    }

    // MARK: - 右键菜单（首项「复制路径」、次项「移到废纸篓」，高频操作一触即达）

    private func isArchive(_ item: FileItem) -> Bool {
        SystemIntegrationService.isSupportedArchive(item.url)
    }

    @ViewBuilder
    private func itemContextMenu(for item: FileItem) -> some View {
        let hiddenSet = Set(store.preferences.hiddenContextMenuActions)
        let actions = FileContextMenuAction.visibleActions(
            for: item,
            isDualPane: store.isDualPane,
            hasClipboard: store.clipboard != nil,
            selectedCount: tab.selectedItems.count,
            isArchive: isArchive(item),
            order: store.preferences.contextMenuOrder,
            hidden: hiddenSet
        )
        let useDefaultDividers = (store.preferences.contextMenuOrder == FileContextMenuAction.defaultOrder)
        let dividerAfter: Set<FileContextMenuAction> = [.moveToTrash, .airDrop, .moveToOppositePane, .pinToQuickAccess]

        ForEach(Array(actions.enumerated()), id: \.element) { idx, action in
            contextMenuItemView(for: action, item: item)
            if useDefaultDividers && dividerAfter.contains(action) && idx < actions.count - 1 {
                Divider()
            }
        }
    }

    private func contextMenuItemView(for action: FileContextMenuAction, item: FileItem) -> AnyView {
        switch action {
        case .copyPath:
            return AnyView(Button(store.t("复制路径", "Copy Path")) {
                ensureSelectedForContextAction(item)
                store.copySelectedPaths(style: .posix)
            })

        case .moveToTrash:
            return AnyView(Button(store.t("移到废纸篓", "Move to Trash"), role: .destructive) {
                ensureSelectedForContextAction(item)
                store.moveSelectedToTrash()
            })

        case .open:
            return AnyView(Button(store.t("打开", "Open")) {
                store.openItem(item, in: pane)
            })

        case .jumpToContainingFolder:
            return AnyView(Button(store.t("定位所在文件夹", "Jump to Containing Folder")) {
                store.jumpToContainingFolder(of: item, in: pane)
            })

        case .toggleExpandFolder:
            let expanded = tab.expandedFolderURLs.contains(item.url.standardizedFileURL)
            return AnyView(Button(expanded ? store.t("收起子目录", "Collapse Folder") : store.t("展开子目录", "Expand Folder")) {
                withAnimation(.easeInOut(duration: 0.14)) {
                    tab.toggleFolderExpansion(item)
                }
            })

        case .openInNewTab:
            return AnyView(Button(store.t("在新标签页中打开", "Open in New Tab")) {
                store.openInNewTab(item.url, side: pane.side)
            })

        case .openInOppositePane:
            return AnyView(Button(store.t("在对侧窗格中打开", "Open in Opposite Pane")) {
                store.openInNewTab(item.url, side: pane.side.opposite)
            })

        case .openInEditor:
            return AnyView(Button(store.t("用 \(store.preferences.preferredEditorApp) 打开", "Open in \(store.preferences.preferredEditorApp)")) {
                store.openInEditor(item.url)
            })

        case .quickLook:
            return AnyView(Button(store.t("快速预览", "Quick Look")) {
                ensureSelectedForContextAction(item)
                store.toggleQuickLook()
            })

        case .airDrop:
            return AnyView(Button(store.t("隔空投送", "AirDrop")) {
                ensureSelectedForContextAction(item)
                store.shareSelectedViaAirDrop()
            })

        case .cut:
            return AnyView(Button(store.t("剪切", "Cut")) {
                ensureSelectedForContextAction(item)
                store.cutSelected()
            })

        case .copy:
            return AnyView(Button(store.t("复制", "Copy")) {
                ensureSelectedForContextAction(item)
                store.copySelected()
            })

        case .paste:
            return AnyView(Button(store.t("粘贴", "Paste")) {
                store.activatePane(pane.side)
                store.pasteIntoActiveTab()
            })

        case .copyToOppositePane:
            return AnyView(Button(store.t("复制到对侧窗格", "Copy to Opposite Pane")) {
                ensureSelectedForContextAction(item)
                store.copySelectedToOtherPane()
            })

        case .moveToOppositePane:
            return AnyView(Button(store.t("移动到对侧窗格", "Move to Opposite Pane")) {
                ensureSelectedForContextAction(item)
                store.moveSelectedToOtherPane()
            })

        case .rename:
            return AnyView(Button(store.t("重命名", "Rename")) {
                ensureSelectedForContextAction(item)
                store.beginRenameSelected()
            })

        case .batchRename:
            return AnyView(Button(store.t("批量重命名", "Batch Rename")) {
                store.beginBatchRename()
            })

        case .duplicate:
            return AnyView(Button(store.t("创建副本", "Duplicate")) {
                ensureSelectedForContextAction(item)
                store.duplicateSelected()
            })

        case .createSymlink:
            return AnyView(Button(store.t("创建符号链接", "Create Symlink")) {
                ensureSelectedForContextAction(item)
                store.createSymlinkForSelected()
            })

        case .compress:
            return AnyView(Button(store.t("压缩", "Compress")) {
                ensureSelectedForContextAction(item)
                store.compressSelected()
            })

        case .extractArchive:
            return AnyView(Button(store.t("解压", "Extract")) {
                store.extractArchive(item)
            })

        case .tags:
            return AnyView(Menu(store.t("标签", "Tags")) {
                ForEach(FinderTag.standardTags) { tag in
                    let hasTag = item.tags.contains(where: { $0.name.caseInsensitiveCompare(tag.name) == .orderedSame })
                    Button {
                        ensureSelectedForContextAction(item)
                        store.toggleFinderTag(tag.name, on: tab.selectedItems)
                    } label: {
                        HStack {
                            Text(L10n.tagDisplayName(tag.name, lang: store.lang))
                            if hasTag { Image(systemName: "checkmark") }
                        }
                    }
                }
            })

        case .calculateFolderSize:
            return AnyView(Button(store.t("计算文件夹大小", "Calculate Folder Size")) {
                tab.calculateSingleFolderSize(for: item)
            })

        case .pinToQuickAccess:
            return AnyView(Button(store.t("固定到快速访问", "Pin to Quick Access")) {
                store.pinToFavorites(item.url)
            })

        case .morePathFormats:
            return AnyView(Menu(store.t("更多路径格式", "More Path Formats")) {
                Button(store.t("Shell 引号路径", "Shell-Quoted Path")) {
                    ensureSelectedForContextAction(item)
                    store.copySelectedPaths(style: .shellQuoted)
                }
                Button("file:// URL") {
                    ensureSelectedForContextAction(item)
                    store.copySelectedPaths(style: .fileURL)
                }
            })

        case .openInTerminal:
            return AnyView(Button(store.t("在 \(store.preferences.preferredTerminalApp) 中打开", "Open in \(store.preferences.preferredTerminalApp)")) {
                store.openInTerminal(item.isBrowsableFolder ? item.url : item.url.deletingLastPathComponent())
            })

        case .revealInFinder:
            return AnyView(Button(store.t("在访达中显示", "Reveal in Finder")) {
                store.revealInFinder([item.url])
            })
        }
    }

    @ViewBuilder
    private var backgroundContextMenu: some View {
        Button(store.t("复制当前目录路径", "Copy Current Folder Path")) {
            store.copyPath(tab.currentURL)
        }
        Divider()
        Button(store.t("新建文件夹", "New Folder")) {
            store.activatePane(pane.side)
            store.isShowingNewFolderSheet = true
        }
        Menu(store.t("新建文件", "New File")) {
            ForEach(NewFileTemplate.allCases, id: \.self) { template in
                Button(L10n.templateTitle(template, lang: store.lang)) {
                    store.activatePane(pane.side)
                    store.createNewFile(template: template)
                }
            }
        }
        if store.clipboard != nil {
            Button(store.t("粘贴", "Paste")) {
                store.activatePane(pane.side)
                store.pasteIntoActiveTab()
            }
        }
        if store.undoStack.canUndo {
            Button(store.t("撤销", "Undo")) {
                store.performUndo()
            }
        }
        Divider()
        if !tab.expandedFolderURLs.isEmpty || tab.isExpandingTree {
            Button(store.t("收起全部子目录", "Collapse All Folders")) {
                store.activatePane(pane.side)
                tab.collapseAllFolders()
            }
        } else {
            Button(store.t("展开全部子目录", "Expand All Folders")) {
                store.activatePane(pane.side)
                store.expandAllTree(in: tab)
            }
        }
        Menu(store.t("分组方式", "Group By")) {
            ForEach(GroupKey.allCases, id: \.self) { key in
                Button {
                    tab.setGroupKey(key)
                } label: {
                    HStack {
                        Text(L10n.groupTitle(key, lang: store.lang))
                        if tab.groupKey == key { Image(systemName: "checkmark") }
                    }
                }
            }
        }
        Button(store.t("刷新", "Refresh")) { tab.reload() }
        Button(tab.showHiddenFiles ? store.t("隐藏隐藏文件", "Hide Hidden Files") : store.t("显示隐藏文件", "Show Hidden Files")) {
            tab.toggleHiddenFiles()
        }
        Button(tab.sortConfig.foldersFirst ? store.t("取消文件夹置顶", "Disable Folders First") : store.t("保持文件夹置顶", "Keep Folders on Top")) {
            tab.toggleFoldersFirst()
        }
        Divider()
        Button(store.t("在 \(store.preferences.preferredTerminalApp) 中打开", "Open in \(store.preferences.preferredTerminalApp)")) {
            store.openInTerminal(tab.currentURL)
        }
        Button(store.t("在 \(store.preferences.preferredEditorApp) 中打开", "Open in \(store.preferences.preferredEditorApp)")) {
            store.openInEditor(tab.currentURL)
        }
        Button(store.t("在访达中显示", "Reveal in Finder")) { store.revealInFinder([tab.currentURL]) }
    }

    // MARK: - 底部状态栏

    private var statusBar: some View {
        HStack(spacing: 12) {
            let totalCount = tab.displayedItems.count
            let selected = tab.selectedItems
            Text(store.t("\(totalCount) 项", "\(totalCount) item\(totalCount == 1 ? "" : "s")"))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .monospacedDigit()

            if !selected.isEmpty {
                let knownBytes = selected.reduce(Int64(0)) { acc, item in
                    acc + (item.fileSize ?? tab.folderSizes[item.url]?.totalBytes ?? 0)
                }
                let sizeLabel = knownBytes > 0 ? " (\(ByteFormatters.format(knownBytes)))" : ""
                Text(store.t("已选 \(selected.count) 项\(sizeLabel)", "\(selected.count) selected\(sizeLabel)"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.primary)
                    .monospacedDigit()
            }

            if let clip = store.clipboard, clip.operation == .cut {
                Label(store.t("已剪切: \(clip.urls.count)", "Cut: \(clip.urls.count)"), systemImage: "scissors")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.orange)
            }

            Spacer()

            if !store.tasks.isEmpty && isActive {
                let activeTasks = store.tasks.filter { !$0.isCompleted }
                Button {
                    store.isShowingTaskPopover.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: activeTasks.isEmpty ? "checkmark.circle" : "arrow.triangle.2.circlepath")
                            .font(.system(size: 10.5))
                        Text(activeTasks.isEmpty
                             ? store.t("任务 (\(store.tasks.count))", "Tasks (\(store.tasks.count))")
                             : store.t("进行中 (\(activeTasks.count))", "Running (\(activeTasks.count))"))
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundStyle(activeTasks.isEmpty ? Color.secondary : Color.accentColor)
                }
                .buttonStyle(.plain)
                .popover(isPresented: $store.isShowingTaskPopover, arrowEdge: .top) {
                    TaskPanelPopoverView(store: store)
                }
            }

            let showAvailableSpace = !store.isDualPane || pane.side == .right || !store.arePanesOnSameVolume
            if showAvailableSpace, let avail = tab.availableSpace {
                Text(store.t("可用 \(ByteFormatters.format(avail))", "\(ByteFormatters.format(avail)) available"))
                    .font(.system(size: 11))
                    .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(Color(nsColor: .textBackgroundColor))
    }

    private func errorBanner(_ message: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "lock.shield")
                .font(.system(size: 28))
                .foregroundStyle(.orange)
            Text(store.t("无法访问此文件夹", "Cannot Access Folder"))
                .font(.system(size: 14, weight: .semibold))
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
            HStack(spacing: 10) {
                Button(store.t("打开完全磁盘访问设置", "Open Full Disk Access Settings")) {
                    AppActions.openFullDiskAccessSettings()
                }
                Button(store.t("重试", "Retry")) { tab.reload() }
                Button(store.t("回到主目录", "Go Home")) { tab.navigate(to: FileManager.default.homeDirectoryForCurrentUser) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 选择逻辑

    private func ensureSelectedForContextAction(_ item: FileItem) {
        store.activatePane(pane.side)
        if !tab.selectedIDs.contains(item.id) {
            tab.selectedIDs = [item.id]
            tab.lastSelectedID = item.id
        }
    }

    private func handleSelection(item: FileItem, items: [FileItem], modifiers: NSEvent.ModifierFlags) {
        QuickLookCoordinator.shared.claimFocus()
        store.activatePane(pane.side)
        if modifiers.contains(.command) {
            if tab.selectedIDs.contains(item.id) {
                tab.selectedIDs.remove(item.id)
            } else {
                tab.selectedIDs.insert(item.id)
                tab.lastSelectedID = item.id
            }
        } else if modifiers.contains(.shift),
                  let anchor = tab.lastSelectedID,
                  let startIdx = items.firstIndex(where: { $0.id == anchor }),
                  let endIdx = items.firstIndex(where: { $0.id == item.id }) {
            let low = min(startIdx, endIdx)
            let high = max(startIdx, endIdx)
            tab.selectedIDs = Set(items[low...high].map(\.id))
        } else {
            tab.selectedIDs = [item.id]
            tab.lastSelectedID = item.id
        }
        QuickLookCoordinator.shared.refreshIfVisible()
    }
}

/// 高密度树形单行文件条目视图（零延迟点击 + 预格式化元数据 + 未选中行右侧空白/属性列支持拖动框选 + 图标/文件名及已选中行支持跨窗格拖放）
private struct FileRowView: View {
    let item: FileItem
    let displayName: String
    let kindText: String
    let depth: Int
    let isExpanded: Bool
    let showDisclosureColumn: Bool
    let index: Int
    let isSelected: Bool
    let isCut: Bool
    let isActivePane: Bool
    let isCalculatingSize: Bool
    let density: ListRowDensity
    let dateColumnWidth: CGFloat
    let sizeColumnWidth: CGFloat
    let kindColumnWidth: CGFloat
    let formattedDate: String
    let formattedSize: String
    let onTap: () -> Void
    let onToggleExpand: (Bool) -> Void
    let onBeginDrag: () -> URL
    let onDropURLsIntoFolder: ([URL]) -> Void

    @State private var isDropTarget = false
    @State private var isHovered = false

    private var rowBackground: Color {
        if isDropTarget { return Color.accentColor.opacity(0.28) }
        if isSelected { return isActivePane ? Color.accentColor : Color.secondary.opacity(0.24) }
        if isHovered { return Color.primary.opacity(0.05) }
        return index.isMultiple(of: 2) ? Color.clear : Color.primary.opacity(0.025)
    }

    private var primaryTextColor: Color { (isSelected && isActivePane) ? Color.white : Color.primary }
    private var secondaryTextColor: Color {
        (isSelected && isActivePane) ? Color.white.opacity(0.88) : Color.primary.opacity(0.68)
    }

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 5) {
                if depth > 0 {
                    HStack(spacing: 0) {
                        ForEach(0..<depth, id: \.self) { _ in
                            HStack(spacing: 0) {
                                Rectangle()
                                    .fill((isSelected && isActivePane) ? Color.white.opacity(0.28) : Color.primary.opacity(0.1))
                                    .frame(width: 1)
                                    .padding(.leading, 7)
                                Spacer(minLength: 0)
                            }
                            .frame(width: 18)
                        }
                    }
                }

                if showDisclosureColumn {
                    if item.isBrowsableFolder {
                        Button {
                            let isOption = NSEvent.modifierFlags.contains(.option)
                            onToggleExpand(isOption)
                        } label: {
                            Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(secondaryTextColor)
                                .frame(width: 16, height: 18)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    } else {
                        Color.clear.frame(width: 16, height: 18)
                    }
                }

                // 图标 + 文件名区：未选中时仅此区域触发文件拖拽，右侧空白与属性列留给 Finder 风格鼠标拖动框选
                HStack(spacing: 5) {
                    let iconPt = CGFloat(density.iconSize)
                    Image(nsImage: IconCache.shared.icon(for: item, size: iconPt))
                        .resizable()
                        .frame(width: iconPt, height: iconPt)

                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 4) {
                            Text(displayName)
                                .font(.system(size: CGFloat(density.fontSize), weight: item.isBrowsableFolder ? .medium : .regular))
                                .foregroundStyle(primaryTextColor)
                                .lineLimit(1)
                                .truncationMode(.middle)

                            if !item.tags.isEmpty {
                                HStack(spacing: 2) {
                                    ForEach(item.tags.prefix(3)) { tag in
                                        Circle()
                                            .fill(finderTagSwiftUIColor(tag.colorIndex))
                                            .frame(width: 7, height: 7)
                                    }
                                }
                            }
                            if isCut {
                                Image(systemName: "scissors")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(isSelected && isActivePane ? Color.white : Color.orange)
                            }
                            if item.isSymbolicLink {
                                Image(systemName: "arrow.uturn.forward")
                                    .font(.system(size: 9))
                                    .foregroundStyle(secondaryTextColor)
                            }
                            if !item.isReadable {
                                Image(systemName: "lock.fill")
                                    .font(.system(size: 9))
                                    .foregroundStyle(secondaryTextColor)
                            }
                            if item.isCloudPlaceholder {
                                Image(systemName: "icloud.and.arrow.down")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(isSelected && isActivePane ? Color.white : Color.secondary)
                            }
                        }
                        if let rel = item.relativeSubpath {
                            Text(rel)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(secondaryTextColor)
                                .lineLimit(1)
                                .truncationMode(.head)
                        }
                    }
                }
                .contentShape(Rectangle())
                .modifier(ConditionalDraggableModifier(enabled: !isSelected, payload: onBeginDrag))

                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Color.clear.frame(width: 8)

            Text(formattedDate)
                .font(.system(size: CGFloat(density.secondaryFontSize)))
                .foregroundStyle(secondaryTextColor)
                .monospacedDigit()
                .lineLimit(1)
                .frame(width: dateColumnWidth, alignment: .leading)

            Color.clear.frame(width: 8)

            Group {
                if isCalculatingSize && formattedSize == "--" {
                    HStack {
                        Spacer(minLength: 0)
                        ProgressView()
                            .controlSize(.mini)
                            .scaleEffect(0.6)
                    }
                } else {
                    Text(formattedSize)
                        .font(.system(size: CGFloat(density.secondaryFontSize)))
                        .foregroundStyle(secondaryTextColor)
                        .monospacedDigit()
                        .lineLimit(1)
                }
            }
            .frame(width: sizeColumnWidth, alignment: .trailing)

            Color.clear.frame(width: 8)

            Text(kindText)
                .font(.system(size: CGFloat(density.secondaryFontSize)))
                .foregroundStyle(secondaryTextColor)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(width: kindColumnWidth, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, CGFloat(density.verticalPadding))
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(rowBackground)
                .padding(.horizontal, 4)
        )
        .opacity(isCut ? 0.45 : (item.isHidden ? 0.65 : 1.0))
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovered = hovering
        }
        .onTapGesture { onTap() }
        .modifier(ConditionalDraggableModifier(enabled: isSelected, payload: onBeginDrag))
        .modifier(ConditionalFolderDropModifier(
            isFolder: item.isBrowsableFolder,
            isDropTarget: $isDropTarget,
            onDropURLs: onDropURLsIntoFolder
        ))
    }
}

/// 表头悬停列分隔线：拖拽调整列宽，双击自适应内容宽度
private struct ColumnResizeHandle: View {
    let visible: Bool
    let onDrag: (CGFloat) -> Void
    let onDoubleClick: () -> Void

    @State private var isDragging = false
    @State private var isHovering = false
    @State private var lastTranslation: CGFloat = 0

    var body: some View {
        ZStack {
            Color.clear
            Rectangle()
                .fill(
                    isDragging
                        ? Color.accentColor.opacity(0.85)
                        : ((visible || isHovering) ? Color.primary.opacity(0.22) : Color.clear)
                )
                .frame(width: isDragging ? 1.5 : 1, height: 13)
        }
        .frame(width: 8, height: 18)
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovering = hovering
            if hovering {
                NSCursor.resizeLeftRight.push()
            } else {
                NSCursor.pop()
            }
        }
        .highPriorityGesture(
            TapGesture(count: 2).onEnded {
                onDoubleClick()
            }
        )
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { value in
                    isDragging = true
                    let step = value.translation.width - lastTranslation
                    lastTranslation = value.translation.width
                    if step != 0 {
                        onDrag(step)
                    }
                }
                .onEnded { _ in
                    isDragging = false
                    lastTranslation = 0
                }
        )
    }
}

/// 图标网格单项视图（零延迟点击 + 跨窗格拖放 + 空白处拖动框选多选）
private struct GridTileView: View {
    let item: FileItem
    let displayName: String
    let isSelected: Bool
    let isCut: Bool
    let isActivePane: Bool
    let onTap: () -> Void
    let onBeginDrag: () -> URL
    let onDropURLsIntoFolder: ([URL]) -> Void

    @State private var isDropTarget = false
    @State private var isHovered = false

    var body: some View {
        VStack(spacing: 6) {
            Image(nsImage: IconCache.shared.icon(for: item, size: 48))
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 48, height: 48)
            Text(displayName)
                .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .truncationMode(.middle)
                .foregroundStyle(isSelected && isActivePane ? Color.white : Color.primary)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(
                    RoundedRectangle(cornerRadius: 4)
                        .fill(isSelected ? (isActivePane ? Color.accentColor : Color.secondary.opacity(0.3)) : Color.clear)
                )
        }
        .padding(6)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(
                    isDropTarget
                        ? Color.accentColor.opacity(0.25)
                        : (isSelected
                            ? (isActivePane ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.12))
                            : (isHovered ? Color.primary.opacity(0.05) : Color.clear))
                )
        )
        .opacity(isCut ? 0.45 : (item.isHidden ? 0.65 : 1.0))
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovered = hovering
        }
        .onTapGesture { onTap() }
        .draggable(onBeginDrag())
        .modifier(ConditionalFolderDropModifier(
            isFolder: item.isBrowsableFolder,
            isDropTarget: $isDropTarget,
            onDropURLs: onDropURLsIntoFolder
        ))
    }
}
