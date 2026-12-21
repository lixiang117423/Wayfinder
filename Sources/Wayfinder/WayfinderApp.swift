// Wayfinder 应用入口、顶部工具栏（含隔空投送 AirDrop 按钮）与中英文界面装配

import AppKit
import SwiftUI
import WayfinderCore

/// 应用委托：确保从终端或 .app 启动时正常激活，并接管来自系统/其他应用的打开目录请求
final class WayfinderAppDelegate: NSObject, NSApplicationDelegate {
    weak var store: WorkspaceStore?
    private var pendingOpenURLs: [URL] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        let recoveredFinder = SystemIntegrationService.recoverFileViewerIfPreviousLaunchFailed()
        let recoveredRenames = BatchRenameEngine.recoverPendingJournals()
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        flushPendingURLs()
        if recoveredFinder || recoveredRenames > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                guard let store = self.store else { return }
                Task { @MainActor in
                    if recoveredFinder {
                        store.showToast(
                            store.t(
                                "检测到上次异常退出，已自动将默认文件查看器安全恢复为系统访达",
                                "Recovered default file viewer back to macOS Finder after previous unclean exit"
                            ),
                            isError: true
                        )
                    } else if recoveredRenames > 0 {
                        store.refreshAllPanes()
                        store.showToast(
                            store.t(
                                "已从上次中断的批量重命名事务中自动恢复 \(recoveredRenames) 个文件",
                                "Recovered \(recoveredRenames) file(s) from an interrupted batch rename"
                            )
                        )
                    }
                }
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        SystemIntegrationService.markSessionCleanExit()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if let store {
            Task { @MainActor in
                store.handleExternalOpen(urls: urls)
            }
        } else {
            pendingOpenURLs.append(contentsOf: urls)
        }
    }

    func attach(store: WorkspaceStore) {
        self.store = store
        flushPendingURLs()
    }

    private func flushPendingURLs() {
        guard let store, !pendingOpenURLs.isEmpty else { return }
        let urls = pendingOpenURLs
        pendingOpenURLs.removeAll()
        Task { @MainActor in
            store.handleExternalOpen(urls: urls)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

@main
struct WayfinderApp: App {
    @NSApplicationDelegateAdaptor(WayfinderAppDelegate.self) var appDelegate
    @StateObject private var store = WorkspaceStore()

    var body: some Scene {
        WindowGroup("Wayfinder") {
            MainWorkspaceView(store: store)
                .frame(minWidth: 960, minHeight: 600)
                .onAppear {
                    appDelegate.attach(store: store)
                }
        }
        .defaultSize(width: 1360, height: 840)
        .windowToolbarStyle(.unifiedCompact(showsTitle: false))
        .commands {
            WayfinderMenuCommands(store: store)
        }

        Settings {
            SettingsView(store: store)
        }
    }
}

/// 主窗口工作区
struct MainWorkspaceView: View {
    @ObservedObject var store: WorkspaceStore
    @State private var keyboardMonitor = KeyboardEventMonitor()
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var glassActive: Bool {
        store.isLiquidGlassEnabled && !reduceTransparency
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            WindowChromeConfigurator(isGlassStyle: glassActive)
                .frame(width: 1, height: 1)
                .allowsHitTesting(false)

            // 挂载于主窗口响应链的 Quick Look 原生控制宿主
            QuickLookResponderHost()
                .frame(width: 1, height: 1)
                .allowsHitTesting(false)

            HSplitView {
                if store.showSidebar {
                    SidebarView(store: store)
                        .frame(minWidth: 196, idealWidth: 228, maxWidth: 320)
                }

                if store.isDualPane {
                    HSplitView {
                        PaneView(pane: store.leftPane, store: store)
                            .frame(minWidth: 340, maxWidth: .infinity)
                        PaneView(pane: store.rightPane, store: store)
                            .frame(minWidth: 340, maxWidth: .infinity)
                    }
                    .frame(minWidth: 680, maxWidth: .infinity)
                } else {
                    PaneView(pane: store.leftPane, store: store)
                        .frame(minWidth: 460, maxWidth: .infinity)
                }

                if store.showInspector {
                    InspectorView(store: store)
                        .frame(minWidth: 252, idealWidth: 290, maxWidth: 380)
                }
            }
            .background(Color(nsColor: .textBackgroundColor))

            if let toast = store.toast {
                toastOverlay(toast)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .padding(.bottom, 34)
            }
        }
        .animation(.easeInOut(duration: 0.16), value: store.toast?.id)
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button {
                    store.showSidebar.toggle()
                    store.saveSession()
                } label: {
                    Image(systemName: "sidebar.left")
                        .font(.system(size: 13.5, weight: .regular))
                }
                .help(store.t("显示 / 隐藏侧边栏 (Cmd+Opt+S)", "Toggle Sidebar (Cmd+Opt+S)"))

                Button {
                    store.toggleDualPane()
                } label: {
                    Image(systemName: store.isDualPane ? "rectangle.split.2x1.fill" : "rectangle.split.2x1")
                        .font(.system(size: 13.5, weight: .regular))
                        .foregroundStyle(store.isDualPane ? Color.accentColor : Color.primary)
                }
                .help(store.t("切换单栏 / 双栏模式 (Cmd+\\)", "Toggle Dual Pane (Cmd+\\)"))
            }

            ToolbarItemGroup(placement: .principal) {
                // 组 1：视图（列表 / 图标 / 分组）
                Picker(store.t("视图模式", "View Mode"), selection: Binding(
                    get: { store.activeTab.viewMode },
                    set: { store.activeTab.setViewMode($0) }
                )) {
                    ForEach(FileViewMode.allCases, id: \.self) { mode in
                        Image(systemName: mode.systemImage)
                            .tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 72)
                .help(store.t("切换列表 / 图标视图", "Switch Details List / Icon Grid View"))

                Menu {
                    ForEach(GroupKey.allCases, id: \.self) { key in
                        Button {
                            store.activeTab.setGroupKey(key)
                        } label: {
                            HStack {
                                Text(L10n.groupTitle(key, lang: store.lang))
                                if store.activeTab.groupKey == key { Image(systemName: "checkmark") }
                            }
                        }
                    }
                } label: {
                    toolbarToggleIcon(
                        systemName: "square.stack.3d.up",
                        isActive: store.activeTab.groupKey != .none
                    )
                }
                .help(store.t("分组方式：\(L10n.groupTitle(store.activeTab.groupKey, lang: store.lang))", "Group By: \(L10n.groupTitle(store.activeTab.groupKey, lang: store.lang))"))

                toolbarGroupSeparator

                // 组 2：显示（隐藏文件明确开关态 + 低频显示选项收进 ⋯ 菜单）
                Button {
                    store.activeTab.toggleHiddenFiles()
                } label: {
                    toolbarToggleIcon(
                        systemName: store.activeTab.showHiddenFiles ? "eye" : "eye.slash",
                        isActive: store.activeTab.showHiddenFiles
                    )
                }
                .help(
                    store.activeTab.showHiddenFiles
                        ? store.t("显示隐藏文件：已开启 (Cmd+Shift+.)", "Show Hidden Files: ON (Cmd+Shift+.)")
                        : store.t("显示隐藏文件：已关闭 (Cmd+Shift+.)", "Show Hidden Files: OFF (Cmd+Shift+.)")
                )

                Menu {
                    Button {
                        store.activeTab.toggleFoldersFirst()
                    } label: {
                        HStack {
                            Text(store.t("文件夹置顶", "Keep Folders on Top"))
                            if store.activeTab.sortConfig.foldersFirst { Image(systemName: "checkmark") }
                        }
                    }

                    Button {
                        store.activeTab.toggleCalculateFolderSizes()
                    } label: {
                        HStack {
                            Text(store.t("自动计算文件夹大小", "Auto Calculate Folder Sizes"))
                            if store.activeTab.calculateFolderSizes { Image(systemName: "checkmark") }
                        }
                    }

                    Button {
                        store.toggleExpandAllTreeInActiveTab()
                    } label: {
                        let isExpanded = store.activeTab.isExpandingTree || !store.activeTab.expandedFolderURLs.isEmpty
                        Text(isExpanded ? store.t("一键收起子目录", "Collapse All Folders") : store.t("一键展开子目录", "Expand All Folders"))
                    }

                    Divider()

                    Menu(store.t("列表行高", "Row Height")) {
                        ForEach(ListRowDensity.allCases, id: \.self) { density in
                            Button {
                                store.preferences.listRowDensity = density
                                store.savePreferences()
                            } label: {
                                HStack {
                                    Text(L10n.listRowDensityTitle(density, lang: store.lang))
                                    if store.preferences.listRowDensity == density { Image(systemName: "checkmark") }
                                }
                            }
                        }
                    }

                    Button {
                        store.preferences.alwaysShowTabBar.toggle()
                        store.savePreferences()
                    } label: {
                        HStack {
                            Text(store.t("始终显示标签栏与路径", "Always Show Tab Bar & Path"))
                            if store.preferences.alwaysShowTabBar { Image(systemName: "checkmark") }
                        }
                    }

                    Divider()

                    Button(store.t("自定义右键菜单顺序...", "Customize Context Menu...")) {
                        store.isShowingContextMenuCustomizer = true
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 13.5, weight: .regular))
                }
                .help(store.t("更多视图与显示选项", "More View & Display Options"))
            }

            ToolbarItemGroup(placement: .primaryAction) {
                // 组 3：文件操作（新建 / 复制到对侧 / 移动到对侧）
                let hasSelection = !store.activeTab.selectedIDs.isEmpty

                Button {
                    store.isShowingNewFolderSheet = true
                } label: {
                    Image(systemName: "folder.badge.plus")
                        .font(.system(size: 13.5, weight: .regular))
                }
                .help(store.t("新建文件夹 (Cmd+Shift+N)", "New Folder (Cmd+Shift+N)"))

                if store.isDualPane {
                    Button {
                        store.copySelectedToOtherPane()
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 13.5, weight: .regular))
                            .opacity(hasSelection ? 1.0 : 0.4)
                    }
                    .disabled(!hasSelection)
                    .help(store.t("复制到对侧窗格 (F5)", "Copy Selected to Opposite Pane (F5)"))

                    Button {
                        store.moveSelectedToOtherPane()
                    } label: {
                        Image(systemName: "arrow.right.doc.on.clipboard")
                            .font(.system(size: 13.5, weight: .regular))
                            .opacity(hasSelection ? 1.0 : 0.4)
                    }
                    .disabled(!hasSelection)
                    .help(store.t("移动到对侧窗格 (F6)", "Move Selected to Opposite Pane (F6)"))
                }

                toolbarGroupSeparator

                // 组 4：工具（快速预览 / 隔空投送 AirDrop / 检视器）
                Button {
                    store.toggleQuickLook()
                } label: {
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.system(size: 13.5, weight: .regular))
                        .opacity(hasSelection ? 1.0 : 0.4)
                }
                .disabled(!hasSelection)
                .help(store.t("快速预览 (空格)", "Quick Look (Space)"))

                Button {
                    store.shareSelectedViaAirDrop()
                } label: {
                    Image(systemName: "dot.radiowaves.left.and.right")
                        .font(.system(size: 13.5, weight: .regular))
                }
                .help(hasSelection
                      ? store.t("通过隔空投送 (AirDrop) 发送选中项", "Send selected items via AirDrop")
                      : store.t("隔空投送 (AirDrop)：打开隔空投送窗口（选中文件后点击可直接发送）", "AirDrop: Open AirDrop (select files first to send directly)"))

                Button {
                    store.showInspector.toggle()
                    store.saveSession()
                } label: {
                    toolbarToggleIcon(
                        systemName: "sidebar.right",
                        isActive: store.showInspector
                    )
                }
                .help(store.t("显示 / 隐藏右侧检视面板 (Cmd+I)", "Toggle Preview Inspector (Cmd+I)"))
            }
        }
        .sheet(item: $store.renameTarget) { item in
            RenameSheetView(
                item: item,
                lang: store.lang,
                onCommit: { newName in store.commitRename(item: item, newName: newName) },
                onCancel: { store.renameTarget = nil }
            )
        }
        .sheet(item: $store.renameFavoriteTarget) { fav in
            RenameFavoriteSheetView(
                favorite: fav,
                groups: store.favoriteGroups,
                lang: store.lang,
                onCommit: { newName, color, groupID in
                    store.renameFavorite(fav, to: newName, color: color, groupID: .some(groupID))
                },
                onCancel: { store.renameFavoriteTarget = nil }
            )
        }
        .sheet(item: $store.favoriteGroupEditor) { ctx in
            FavoriteGroupSheetView(
                editingGroup: ctx.editingGroup,
                lang: store.lang,
                onCommit: { name, color in
                    store.saveFavoriteGroup(
                        editingID: ctx.editingGroup?.id,
                        name: name,
                        color: color,
                        initialMemberFavoriteID: ctx.initialMemberFavoriteID
                    )
                },
                onCancel: { store.favoriteGroupEditor = nil }
            )
        }
        .sheet(isPresented: Binding(
            get: { store.batchRenameItems != nil },
            set: { if !$0 { store.batchRenameItems = nil } }
        )) {
            if let items = store.batchRenameItems {
                BatchRenameSheetView(
                    items: items,
                    lang: store.lang,
                    onCommit: { preview in store.commitBatchRename(previewItems: preview) },
                    onCancel: { store.batchRenameItems = nil }
                )
            }
        }
        .sheet(item: $store.pendingConflict) { conflictContext in
            ConflictDialogView(context: conflictContext, lang: store.lang)
        }
        .sheet(isPresented: $store.isShowingNewFolderSheet) {
            NewFolderSheetView(
                parentURL: store.activeTab.currentURL,
                lang: store.lang,
                onCommit: { name in store.createNewFolder(named: name) },
                onCancel: { store.isShowingNewFolderSheet = false }
            )
        }
        .sheet(isPresented: $store.isShowingContextMenuCustomizer) {
            ContextMenuOrderEditorView(store: store, showCloseButton: true)
                .frame(width: 540, height: 560)
        }
        .onAppear {
            QuickLookCoordinator.shared.attach(store: store)
            keyboardMonitor.start(store: store)
        }
        .onDisappear {
            keyboardMonitor.stop()
        }
    }

    private var toolbarGroupSeparator: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.14))
            .frame(width: 1, height: 15)
            .padding(.horizontal, 2)
    }

    private func toolbarToggleIcon(systemName: String, isActive: Bool) -> some View {
        Image(systemName: systemName)
            .font(.system(size: 13.5, weight: .regular))
            .foregroundStyle(isActive ? Color.accentColor : Color.primary)
            .frame(width: 26, height: 22)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(isActive ? Color.accentColor.opacity(0.15) : Color.clear)
            )
    }

    private func toastOverlay(_ toast: ToastMessage) -> some View {
        HStack(spacing: 8) {
            Image(systemName: toast.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(toast.isError ? Color.orange : Color.accentColor)
            Text(toast.text)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(2)
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 8.5)
        .floatingGlassCapsule(
            enabled: store.isLiquidGlassEnabled,
            fallbackFill: Color(nsColor: .windowBackgroundColor).opacity(0.95),
            fallbackStroke: Color.primary.opacity(0.14),
            fallbackStrokeWidth: 0.8
        )
        .shadow(color: Color.black.opacity(0.14), radius: 12, y: 4)
    }
}
