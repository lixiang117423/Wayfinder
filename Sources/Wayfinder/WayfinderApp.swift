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
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        flushPendingURLs()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            SystemIntegrationService.markLaunchCompleted()
            if recoveredFinder, let store = self.store {
                Task { @MainActor in
                    store.showToast(
                        store.t(
                            "检测到上次启动异常，已自动将默认文件查看器安全恢复为系统访达",
                            "Recovered default file viewer back to macOS Finder after previous launch failure"
                        ),
                        isError: true
                    )
                }
            }
        }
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
                }
                .help(store.t("显示 / 隐藏侧边栏 (Cmd+Opt+S)", "Toggle Sidebar (Cmd+Opt+S)"))

                Button {
                    store.toggleDualPane()
                } label: {
                    Image(systemName: store.isDualPane ? "rectangle.split.2x1.fill" : "rectangle.split.2x1")
                }
                .help(store.t("切换单栏 / 双栏模式 (Cmd+\\)", "Toggle Dual Pane (Cmd+\\)"))
            }

            ToolbarItemGroup(placement: .principal) {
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
                .frame(width: 74)
                .help(store.t("切换列表 / 图标视图", "Switch Details List / Icon Grid View"))

                // 一键展开 / 收起全部子目录（树形 Tree 视图单向互斥切换）
                Button {
                    store.toggleExpandAllTreeInActiveTab()
                } label: {
                    let isExpanded = store.activeTab.isExpandingTree || !store.activeTab.expandedFolderURLs.isEmpty
                    Image(systemName: isExpanded ? "arrow.down.right.and.arrow.up.left" : "list.bullet.indent")
                        .foregroundStyle(isExpanded ? Color.accentColor : Color.secondary)
                }
                .help(
                    store.activeTab.expandedFolderURLs.isEmpty
                        ? store.t("一键展开全部文件（树形视图，Cmd+Opt+E）", "Expand All Folders as Tree (Cmd+Opt+E)")
                        : store.t("一键收起全部子目录 (Cmd+Opt+E)", "Collapse All Folders (Cmd+Opt+E)")
                )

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
                    Image(systemName: "square.stack.3d.up")
                        .foregroundStyle(store.activeTab.groupKey == .none ? Color.secondary : Color.accentColor)
                }
                .help(store.t("分组方式：\(L10n.groupTitle(store.activeTab.groupKey, lang: store.lang))", "Group By: \(L10n.groupTitle(store.activeTab.groupKey, lang: store.lang))"))

                Button {
                    store.activeTab.toggleFoldersFirst()
                } label: {
                    Image(systemName: "folder.badge.gearshape")
                        .foregroundStyle(store.activeTab.sortConfig.foldersFirst ? Color.accentColor : Color.secondary)
                }
                .help(store.activeTab.sortConfig.foldersFirst
                      ? store.t("文件夹置顶：已开启", "Folders on top: ON")
                      : store.t("文件夹置顶：已关闭", "Folders on top: OFF"))

                Button {
                    store.activeTab.toggleHiddenFiles()
                } label: {
                    Image(systemName: store.activeTab.showHiddenFiles ? "eye" : "eye.slash")
                        .foregroundStyle(store.activeTab.showHiddenFiles ? Color.accentColor : Color.secondary)
                }
                .help(store.t("显示 / 隐藏隐藏文件 (Cmd+Shift+.)", "Toggle Hidden Files (Cmd+Shift+.)"))

                Button {
                    store.activeTab.toggleCalculateFolderSizes()
                } label: {
                    Image(systemName: "internaldrive")
                        .foregroundStyle(store.activeTab.calculateFolderSizes ? Color.accentColor : Color.secondary)
                }
                .help(store.activeTab.calculateFolderSizes
                      ? store.t("自动计算文件夹大小：已开启", "Auto Folder Sizes: ON")
                      : store.t("计算文件夹大小", "Calculate Folder Sizes"))
            }

            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    store.isShowingNewFolderSheet = true
                } label: {
                    Image(systemName: "folder.badge.plus")
                }
                .help(store.t("新建文件夹 (Cmd+Shift+N)", "New Folder (Cmd+Shift+N)"))

                if store.isDualPane {
                    Button {
                        store.copySelectedToOtherPane()
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .disabled(store.activeTab.selectedIDs.isEmpty)
                    .help(store.t("复制到对侧窗格 (F5)", "Copy Selected to Opposite Pane (F5)"))

                    Button {
                        store.moveSelectedToOtherPane()
                    } label: {
                        Image(systemName: "arrow.right.doc.on.clipboard")
                    }
                    .disabled(store.activeTab.selectedIDs.isEmpty)
                    .help(store.t("移动到对侧窗格 (F6)", "Move Selected to Opposite Pane (F6)"))
                }

                // 顶部工具栏隔空投送 (AirDrop) 按钮
                Button {
                    store.shareSelectedViaAirDrop()
                } label: {
                    Image(systemName: "dot.radiowaves.left.and.right")
                }
                .help(store.activeTab.selectedIDs.isEmpty
                      ? store.t("隔空投送 (AirDrop)：打开隔空投送窗口（选中文件后点击可直接发送）", "AirDrop: Open AirDrop (select files first to send directly)")
                      : store.t("通过隔空投送 (AirDrop) 发送选中项", "Send selected items via AirDrop"))

                Button {
                    store.toggleQuickLook()
                } label: {
                    Image(systemName: "text.magnifyingglass")
                }
                .disabled(store.activeTab.selectedIDs.isEmpty)
                .help(store.t("快速预览 (空格)", "Quick Look (Space)"))

                Button {
                    store.showInspector.toggle()
                    store.saveSession()
                } label: {
                    Image(systemName: store.showInspector ? "sidebar.right" : "info.circle")
                        .foregroundStyle(store.showInspector ? Color.accentColor : Color.secondary)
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
                lang: store.lang,
                onCommit: { newName, color in store.renameFavorite(fav, to: newName, color: color) },
                onCancel: { store.renameFavoriteTarget = nil }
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
        .onAppear {
            QuickLookCoordinator.shared.attach(store: store)
            keyboardMonitor.start(store: store)
        }
        .onDisappear {
            keyboardMonitor.stop()
        }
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
