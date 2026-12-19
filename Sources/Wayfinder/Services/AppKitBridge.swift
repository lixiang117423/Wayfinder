// AppKit 原生能力桥接：系统图标缓存、Quick Look 面板、全局键盘事件（Space 预览 + Return 重命名 + 键入定位）与系统集成

import AppKit
import Darwin
import Foundation
import Quartz
import SwiftUI
import UniformTypeIdentifiers
import WayfinderCore

/// 线程安全的文件系统图标缓存（通用文件夹与扩展名采用 UTType 标准系统图标，自定义/系统特殊文件夹按独立路径缓存，彻底杜绝图标串污染）
@MainActor
public final class IconCache {
    public static let shared = IconCache()
    private let cache = NSCache<NSString, NSImage>()
    private static let specialFolderNames: Set<String> = [
        "Applications", "Desktop", "Documents", "Downloads",
        "Library", "Movies", "Music", "Pictures", "Public", "Sites", "Developer"
    ]

    private init() {
        cache.countLimit = 1200
    }

    public func icon(for item: FileItem, size: CGFloat = 18) -> NSImage {
        let intSize = Int(size)
        if item.isBrowsableFolder {
            if Self.hasCustomOrSystemFolderIcon(at: item.url) {
                let key = "folder-path::\(item.url.path)::\(intSize)" as NSString
                if let hit = cache.object(forKey: key) { return hit }
                let raw = NSWorkspace.shared.icon(forFile: item.url.path)
                return store(raw, size: size, forKey: key)
            } else {
                let key = "generic-folder::\(intSize)" as NSString
                if let hit = cache.object(forKey: key) { return hit }
                let raw = NSWorkspace.shared.icon(for: .folder)
                return store(raw, size: size, forKey: key)
            }
        }

        if !item.isPackage && !item.fileExtension.isEmpty {
            let ext = item.fileExtension.lowercased()
            let key = "ext::\(ext)::\(intSize)" as NSString
            if let hit = cache.object(forKey: key) { return hit }
            let raw = UTType(filenameExtension: ext).map { NSWorkspace.shared.icon(for: $0) }
                ?? NSWorkspace.shared.icon(forFile: item.url.path)
            return store(raw, size: size, forKey: key)
        }

        let key = "path::\(item.url.path)::\(intSize)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let raw = NSWorkspace.shared.icon(forFile: item.url.path)
        return store(raw, size: size, forKey: key)
    }

    private func store(_ raw: NSImage, size: CGFloat, forKey key: NSString) -> NSImage {
        let copy = (raw.copy() as? NSImage) ?? raw
        copy.size = NSSize(width: size, height: size)
        cache.setObject(copy, forKey: key)
        return copy
    }

    /// 判断目录是否带有自定义图标（Icon\r、FinderInfo custom-icon 标志、macOS 26 图标 xattr）或属于系统特殊目录
    private static func hasCustomOrSystemFolderIcon(at url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        if specialFolderNames.contains(url.lastPathComponent) {
            return true
        }
        if FileManager.default.fileExists(atPath: path + "/Icon\r") {
            return true
        }
        if getxattr(path, "com.apple.icon#S", nil, 0, 0, XATTR_NOFOLLOW) >= 0 {
            return true
        }
        var finderInfo = [UInt8](repeating: 0, count: 32)
        let len = getxattr(path, "com.apple.FinderInfo", &finderInfo, finderInfo.count, 0, XATTR_NOFOLLOW)
        if len >= 10 {
            // FinderInfo bytes 8..9 为大端 finderFlags，kHasCustomIcon = 0x0400
            let flags = (UInt16(finderInfo[8]) << 8) | UInt16(finderInfo[9])
            if (flags & 0x0400) != 0 {
                return true
            }
        }
        return false
    }
}

/// 系统级文件动作封装
public enum AppActions {
    public static func openWithDefaultApp(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    public static func revealInFinder(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    public static func openInApp(_ appName: String, target: URL) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["-a", appName, target.path]
        try? process.run()
    }

    public static func ejectVolume(at url: URL) throws {
        try NSWorkspace.shared.unmountAndEjectDevice(at: url)
    }

    public static func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    /// 调用 macOS 原生隔空投送（AirDrop）发送选中文件
    @MainActor
    @discardableResult
    public static func shareViaAirDrop(_ urls: [URL]) -> Bool {
        guard !urls.isEmpty,
              let service = NSSharingService(named: .sendViaAirDrop),
              service.canPerform(withItems: urls) else {
            return false
        }
        service.perform(withItems: urls)
        return true
    }

    /// 打开系统原生隔空投送窗口（无选中文件时兜底）
    public static func openAirDropWindow() {
        let airDropApp = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app/Contents/Applications/AirDrop.app")
        if FileManager.default.fileExists(atPath: airDropApp.path) {
            NSWorkspace.shared.open(airDropApp)
        }
    }

    /// 通过官方 Deeplink 拉起 Raycast 文件搜索窗口并预填关键词
    @discardableResult
    public static func searchInRaycast(query: String) -> Bool {
        guard let url = SearchEngine.raycastFileSearchURL(query: query) else { return false }
        return NSWorkspace.shared.open(url)
    }

    public static func copyTextToPasteboard(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    public static func writeFileURLsToPasteboard(_ urls: [URL]) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(urls as [NSURL])
    }

    public static func currentPasteboardChangeCount() -> Int {
        NSPasteboard.general.changeCount
    }

    public static func readFileURLsFromPasteboard() -> [URL] {
        let pb = NSPasteboard.general
        let classes: [AnyClass] = [NSURL.self]
        let options: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true
        ]
        guard let objects = pb.readObjects(forClasses: classes, options: options) as? [URL] else {
            return []
        }
        return objects.map(\.standardizedFileURL)
    }
}

/// 挂载于主窗口响应链中的原生 AppKit Quick Look 控制视图
/// macOS 的 QLPreviewPanel 要求主窗口 responder chain 中存在实现 acceptsPreviewPanelControl 的 NSResponder
public final class QuickLookResponderView: NSView {
    public override var acceptsFirstResponder: Bool { true }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        Task { @MainActor in
            QuickLookCoordinator.shared.register(responderView: self)
            // 启动时主动接管焦点，避免工具栏/搜索框 TextField 抢占第一响应者导致空格和回车失效
            if window.firstResponder is NSTextView || window.firstResponder is NSTextField || window.firstResponder === window {
                window.makeFirstResponder(self)
            }
        }
    }

    public override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool {
        true
    }

    public override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated {
            QuickLookCoordinator.shared.beginControl(panel)
        }
    }

    public override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated {
            QuickLookCoordinator.shared.endControl(panel)
        }
    }
}

/// 将 QuickLookResponderView 嵌入 SwiftUI 主窗口背景的桥接视图
public struct QuickLookResponderHost: NSViewRepresentable {
    public init() {}

    public func makeNSView(context: Context) -> QuickLookResponderView {
        let view = QuickLookResponderView(frame: .zero)
        view.setAccessibilityElement(false)
        return view
    }

    public func updateNSView(_ nsView: QuickLookResponderView, context: Context) {
        QuickLookCoordinator.shared.register(responderView: nsView)
    }
}

/// 显式实现 QLPreviewItem 协议，避免 Swift URL -> NSURL 桥接在不同 macOS 版本下的边缘兼容问题
private final class QuickLookPreviewItem: NSObject, QLPreviewItem {
    let url: URL

    init(url: URL) {
        self.url = url.standardizedFileURL
        super.init()
    }

    var previewItemURL: URL? { url }
    var previewItemTitle: String? { url.lastPathComponent }
}

/// 原生 macOS Quick Look 面板协调器（实现完整 responder chain 协议，支持空格开关与方向键实时切换）
@MainActor
public final class QuickLookCoordinator: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    public static let shared = QuickLookCoordinator()

    private weak var store: WorkspaceStore?
    private weak var responderView: QuickLookResponderView?
    private var previewItems: [QuickLookPreviewItem] = []

    private override init() {
        super.init()
    }

    public func attach(store: WorkspaceStore) {
        self.store = store
    }

    public func register(responderView: QuickLookResponderView) {
        self.responderView = responderView
    }

    /// 让文件列表响应视图重新成为主窗口第一响应者（退出搜索框/地址栏编辑态，确保空格和回车生效）
    public func claimFocus() {
        guard let view = responderView, let window = view.window else { return }
        if window.firstResponder !== view {
            window.makeFirstResponder(view)
        }
    }

    public func beginControl(_ panel: QLPreviewPanel) {
        if let store {
            let urls = store.activeTab.selectedItems.map(\.url)
            if !urls.isEmpty {
                previewItems = urls.map(QuickLookPreviewItem.init)
            }
        }
        panel.dataSource = self
        panel.delegate = self
        panel.reloadData()
    }

    public func endControl(_ panel: QLPreviewPanel) {
        if panel.dataSource === self {
            panel.dataSource = nil
        }
        if panel.delegate === self {
            panel.delegate = nil
        }
    }

    public func toggle(with store: WorkspaceStore) {
        self.store = store
        guard let panel = QLPreviewPanel.shared() else { return }

        if panel.isVisible {
            panel.orderOut(nil)
            claimFocus()
            return
        }

        let urls = store.activeTab.selectedItems.map(\.url)
        guard !urls.isEmpty else { return }
        previewItems = urls.map(QuickLookPreviewItem.init)

        // 确保主窗口 responder chain 顶层就是 QuickLookResponderView，防止 QLPreviewPanel 清空 dataSource
        claimFocus()
        panel.makeKeyAndOrderFront(nil)
        panel.updateController()
        panel.dataSource = self
        panel.delegate = self
        panel.currentPreviewItemIndex = 0
        panel.reloadData()
    }

    public func refreshIfVisible() {
        guard QLPreviewPanel.sharedPreviewPanelExists(),
              let panel = QLPreviewPanel.shared(),
              panel.isVisible,
              let store else { return }
        let urls = store.activeTab.selectedItems.map(\.url)
        guard !urls.isEmpty else { return }
        previewItems = urls.map(QuickLookPreviewItem.init)
        panel.dataSource = self
        panel.delegate = self
        panel.currentPreviewItemIndex = 0
        panel.reloadData()
    }

    nonisolated public func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated { previewItems.count }
    }

    nonisolated public func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        MainActor.assumeIsolated {
            guard index >= 0 && index < previewItems.count else {
                return QuickLookPreviewItem(url: URL(fileURLWithPath: "/"))
            }
            return previewItems[index]
        }
    }

    /// 预览面板聚焦时同样支持空格关闭和上下方向键切换预览文件
    nonisolated public func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        MainActor.assumeIsolated {
            guard event.type == .keyDown else { return false }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard flags.isEmpty else { return false }

            switch event.keyCode {
            case 49, 53: // Space / Esc 关闭预览
                panel.orderOut(nil)
                claimFocus()
                return true
            case 126: // 上箭头切换上一个文件
                store?.moveSelection(delta: -1, extending: false)
                refreshIfVisible()
                return true
            case 125: // 下箭头切换下一个文件
                store?.moveSelection(delta: 1, extending: false)
                refreshIfVisible()
                return true
            default:
                return false
            }
        }
    }
}

/// 本地键盘快捷键监听器
/// - Space: 原生 Quick Look 预览（必须保留）
/// - Return / Enter: 默认直接重命名（保留 macOS 访达习惯，可在偏好设置切换）
/// - F2: 重命名；Cmd+O / Cmd+Down: 打开；Cmd+X/C/V: 真剪切复制粘贴；Cmd+Z / Cmd+Shift+Z: 撤销重做
/// - 普通字母键: 键入快速定位文件名
@MainActor
public final class KeyboardEventMonitor {
    private var monitor: Any?
    private weak var store: WorkspaceStore?

    public init() {}

    public func start(store: WorkspaceStore) {
        stop()
        self.store = store
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handle(event: event)
        }
    }

    public func stop() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }

    private func isEditingText() -> Bool {
        guard let responder = NSApp.keyWindow?.firstResponder else { return false }
        if responder is NSTextView || responder is NSTextField {
            return true
        }
        return false
    }

    private func handle(event: NSEvent) -> NSEvent? {
        guard let store else { return event }
        // 弹窗打开或处于设置窗口时不拦截
        if store.renameTarget != nil
            || store.renameFavoriteTarget != nil
            || store.batchRenameItems != nil
            || store.pendingConflict != nil
            || store.isShowingNewFolderSheet {
            return event
        }
        if let keyWindow = NSApp.keyWindow, keyWindow.title.contains("Settings") {
            return event
        }
        if isEditingText() {
            return event
        }

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let keyCode = event.keyCode

        // Space (49): 原生 Quick Look 预览（强制保留）
        if keyCode == 49 && flags.isEmpty {
            if QLPreviewPanel.sharedPreviewPanelExists(),
               let panel = QLPreviewPanel.shared(),
               panel.isVisible {
                panel.orderOut(nil)
                QuickLookCoordinator.shared.claimFocus()
                return nil
            }
            if !store.activeTab.selectedIDs.isEmpty {
                store.toggleQuickLook()
                return nil
            }
            return event
        }

        // Return (36) / Enter (76): 默认直接重命名（遵循用户要求与 macOS 访达习惯）
        if (keyCode == 36 || keyCode == 76) && flags.isEmpty {
            if !store.activeTab.selectedIDs.isEmpty {
                switch store.preferences.returnKeyBehavior {
                case .rename:
                    if store.activeTab.selectedItems.count > 1 {
                        store.beginBatchRename()
                    } else {
                        store.beginRenameSelected()
                    }
                case .open:
                    store.openSelected()
                }
                return nil
            }
            return event
        }

        // F2 (120): 重命名（单选重命名，多选批量重命名）
        if keyCode == 120 && flags.isEmpty {
            if store.activeTab.selectedItems.count > 1 {
                store.beginBatchRename()
                return nil
            } else if store.primarySelectedItem != nil {
                store.beginRenameSelected()
                return nil
            }
            return event
        }

        // F5 (96) / F6 (97): 双栏复制/移动到对侧窗格
        if keyCode == 96 && flags.isEmpty {
            store.copySelectedToOtherPane()
            return nil
        }
        if keyCode == 97 && flags.isEmpty {
            store.moveSelectedToOtherPane()
            return nil
        }

        // Tab (48): 双栏焦点切换
        if keyCode == 48 && flags.isEmpty {
            if store.isDualPane {
                store.switchActivePane()
                return nil
            }
            return event
        }

        // Option + 左/右/上方向键：Explorer 风格后退 / 前进 / 上一级别名
        if keyCode == 123 && flags == .option {
            store.activeTab.goBack()
            return nil
        }
        if keyCode == 124 && flags == .option {
            store.activeTab.goForward()
            return nil
        }
        if keyCode == 126 && flags == .option {
            store.activeTab.goUp()
            return nil
        }

        // 左/右方向键：在主窗口树形列表中收起/展开文件夹
        if keyCode == 124 && flags.isEmpty {
            store.activeTab.handleRightArrowTreeNavigation()
            QuickLookCoordinator.shared.refreshIfVisible()
            return nil
        }
        if keyCode == 123 && flags.isEmpty {
            store.activeTab.handleLeftArrowTreeNavigation()
            QuickLookCoordinator.shared.refreshIfVisible()
            return nil
        }

        // 上/下方向键导航 & Cmd+Up 上一级 / Cmd+Down 打开
        if keyCode == 126 {
            if flags == .command {
                store.activeTab.goUp()
                return nil
            }
            if flags.isEmpty || flags == .shift {
                store.moveSelection(delta: -1, extending: flags == .shift)
                return nil
            }
        }
        if keyCode == 125 {
            if flags == .command {
                store.openSelected()
                return nil
            }
            if flags.isEmpty || flags == .shift {
                store.moveSelection(delta: 1, extending: flags == .shift)
                return nil
            }
        }

        // Cmd + Backspace (51) 或前向 Delete (117)：安全移入废纸篓（永不直接 rm）
        if (keyCode == 51 && flags == .command) || (keyCode == 117 && flags.isEmpty) {
            if !store.activeTab.selectedIDs.isEmpty {
                store.moveSelectedToTrash()
                return nil
            }
            return event
        }

        // Cmd 组合快捷键
        if let chars = event.charactersIgnoringModifiers?.lowercased() {
            if flags == .command {
                switch chars {
                case "o":
                    if !store.activeTab.selectedIDs.isEmpty {
                        store.openSelected()
                        return nil
                    }
                case "x":
                    if !store.activeTab.selectedIDs.isEmpty {
                        store.cutSelected()
                        return nil
                    }
                case "c":
                    if !store.activeTab.selectedIDs.isEmpty {
                        store.copySelected()
                        return nil
                    }
                case "v":
                    store.pasteIntoActiveTab()
                    return nil
                case "a":
                    store.selectAllInActiveTab()
                    return nil
                case "z":
                    store.performUndo()
                    return nil
                default:
                    break
                }
            } else if flags == [.command, .shift] && chars == "z" {
                store.performRedo()
                return nil
            } else if flags == [.command, .option] && chars == "a" {
                store.invertSelectionInActiveTab()
                return nil
            }
        }

        // 无修饰键（或仅 Shift）的可打印字符：键入快速定位文件名
        if (flags.isEmpty || flags == .shift),
           let chars = event.characters,
           chars.count == 1,
           let scalar = chars.unicodeScalars.first,
           CharacterSet.alphanumerics.contains(scalar) || chars == "_" || chars == "-" || chars == "." {
            store.handleTypeAhead(chars)
            return nil
        }

        return event
    }
}
