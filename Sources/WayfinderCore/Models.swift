// Wayfinder 核心数据模型：基于 dev+inode 的稳定 FileID、标签、分组、冲突策略、撤销动作与偏好配置

import CoreGraphics
import Foundation
import UniformTypeIdentifiers

/// 基于 POSIX 设备号 + inode 的稳定文件标识（重命名与增量刷新时选中不丢失）
public struct FileID: Hashable, Codable, Sendable {
    public let device: UInt64
    public let inode: UInt64
    /// 当无法获取 stat 时退回标准化路径哈希
    public let fallbackPath: String?

    public init(device: UInt64, inode: UInt64) {
        self.device = device
        self.inode = inode
        self.fallbackPath = nil
    }

    public init(fallbackPath: String) {
        self.device = 0
        self.inode = 0
        self.fallbackPath = fallbackPath
    }
}

/// 文件种类分类
public enum FileKind: String, Codable, Sendable {
    case file
    case directory
    case symlink
    case alias
    case package
}

/// Finder 标签及其标准颜色索引
public struct FinderTag: Hashable, Codable, Sendable, Identifiable {
    public var id: String { name }
    public let name: String
    public let colorIndex: Int // 0=无色, 1=灰, 2=绿, 3=紫, 4=蓝, 5=黄, 6=红, 7=橙

    public init(name: String, colorIndex: Int = 0) {
        self.name = name
        self.colorIndex = colorIndex
    }

    /// 常见内置颜色标签名映射
    public static func inferredColorIndex(for tagName: String) -> Int {
        switch tagName.lowercased() {
        case "gray", "grey", "灰色": return 1
        case "green", "绿色": return 2
        case "purple", "紫色": return 3
        case "blue", "蓝色": return 4
        case "yellow", "黄色": return 5
        case "red", "红色": return 6
        case "orange", "橙色": return 7
        default: return 4
        }
    }

    public static let standardTags: [FinderTag] = [
        FinderTag(name: "Red", colorIndex: 6),
        FinderTag(name: "Orange", colorIndex: 7),
        FinderTag(name: "Yellow", colorIndex: 5),
        FinderTag(name: "Green", colorIndex: 2),
        FinderTag(name: "Blue", colorIndex: 4),
        FinderTag(name: "Purple", colorIndex: 3),
        FinderTag(name: "Gray", colorIndex: 1)
    ]
}

/// 单个文件或目录条目元数据
public struct FileItem: Identifiable, Hashable, Sendable {
    public let id: FileID
    public let url: URL
    public let name: String
    public let kind: FileKind
    public let isDirectory: Bool
    public let isPackage: Bool
    public let isHidden: Bool
    public let isSymbolicLink: Bool
    public let isReadable: Bool
    public let isCloudPlaceholder: Bool
    public let symlinkTarget: String?
    public let fileSize: Int64?
    public let creationDate: Date?
    public let modificationDate: Date?
    public let accessDate: Date?
    public let typeDescription: String
    public let contentTypeIdentifier: String?
    public let fileExtension: String
    public let posixPermissions: String
    public let tags: [FinderTag]
    public let relativeSubpath: String?

    /// 视为可进入目录（排除 .app/.bundle 等 macOS 包目录）
    public var isBrowsableFolder: Bool {
        isDirectory && !isPackage
    }

    public init(
        id: FileID? = nil,
        url: URL,
        name: String,
        kind: FileKind? = nil,
        isDirectory: Bool,
        isPackage: Bool = false,
        isHidden: Bool = false,
        isSymbolicLink: Bool = false,
        isReadable: Bool = true,
        isCloudPlaceholder: Bool = false,
        symlinkTarget: String? = nil,
        fileSize: Int64? = nil,
        creationDate: Date? = nil,
        modificationDate: Date? = nil,
        accessDate: Date? = nil,
        typeDescription: String = "Document",
        contentTypeIdentifier: String? = nil,
        fileExtension: String = "",
        posixPermissions: String = "",
        tags: [FinderTag] = [],
        relativeSubpath: String? = nil
    ) {
        self.id = id ?? FileID(fallbackPath: url.standardizedFileURL.path)
        self.url = url
        self.name = name
        if let kind {
            self.kind = kind
        } else if isSymbolicLink {
            self.kind = .symlink
        } else if isPackage {
            self.kind = .package
        } else if isDirectory {
            self.kind = .directory
        } else {
            self.kind = .file
        }
        self.isDirectory = isDirectory
        self.isPackage = isPackage
        self.isHidden = isHidden
        self.isSymbolicLink = isSymbolicLink
        self.isReadable = isReadable
        self.isCloudPlaceholder = isCloudPlaceholder
        self.symlinkTarget = symlinkTarget
        self.fileSize = fileSize
        self.creationDate = creationDate
        self.modificationDate = modificationDate
        self.accessDate = accessDate
        self.typeDescription = typeDescription
        self.contentTypeIdentifier = contentTypeIdentifier
        self.fileExtension = fileExtension
        self.posixPermissions = posixPermissions
        self.tags = tags
        self.relativeSubpath = relativeSubpath
    }

    /// 返回替换为新 FileID 的副本（用于同目录硬链接或合成 inode 冲突消歧）
    public func withID(_ newID: FileID) -> FileItem {
        FileItem(
            id: newID,
            url: url,
            name: name,
            kind: kind,
            isDirectory: isDirectory,
            isPackage: isPackage,
            isHidden: isHidden,
            isSymbolicLink: isSymbolicLink,
            isReadable: isReadable,
            isCloudPlaceholder: isCloudPlaceholder,
            symlinkTarget: symlinkTarget,
            fileSize: fileSize,
            creationDate: creationDate,
            modificationDate: modificationDate,
            accessDate: accessDate,
            typeDescription: typeDescription,
            contentTypeIdentifier: contentTypeIdentifier,
            fileExtension: fileExtension,
            posixPermissions: posixPermissions,
            tags: tags,
            relativeSubpath: relativeSubpath
        )
    }
}

/// 列表排序字段
public enum SortField: String, CaseIterable, Codable, Sendable {
    case name
    case dateModified
    case size
    case kind
    case fileExtension

    public var displayTitle: String {
        switch self {
        case .name: return "Name"
        case .dateModified: return "Date Modified"
        case .size: return "Size"
        case .kind: return "Kind"
        case .fileExtension: return "Extension"
        }
    }
}

/// 列表分组方式
public enum GroupKey: String, CaseIterable, Codable, Sendable {
    case none
    case kind
    case dateModified
    case size
    case firstLetter

    public var displayTitle: String {
        switch self {
        case .none: return "None"
        case .kind: return "Kind"
        case .dateModified: return "Date Modified"
        case .size: return "Size"
        case .firstLetter: return "Name Initial"
        }
    }
}

/// 分组结果
public struct FileGroupSection: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let items: [FileItem]

    public init(id: String, title: String, items: [FileItem]) {
        self.id = id
        self.title = title
        self.items = items
    }
}

/// 文件列表展示模式
public enum FileViewMode: String, CaseIterable, Codable, Sendable {
    case list
    case grid

    public var displayTitle: String {
        switch self {
        case .list: return "Details"
        case .grid: return "Icons"
        }
    }

    public var systemImage: String {
        switch self {
        case .list: return "list.bullet"
        case .grid: return "square.grid.2x2"
        }
    }
}

/// 搜索范围模式（支持当前模糊筛选、fd 子目录极速、目录聚焦与全盘类 Raycast 聚焦）
public enum SearchScope: String, CaseIterable, Codable, Sendable {
    case currentFolder
    case subfolders
    case spotlightLocal
    case spotlightGlobal

    public var displayTitle: String {
        switch self {
        case .currentFolder: return "Filter"
        case .subfolders: return "Subfolders (fd)"
        case .spotlightLocal: return "Spotlight Here"
        case .spotlightGlobal: return "Whole Mac"
        }
    }

    public var placeholder: String {
        switch self {
        case .currentFolder: return "Fuzzy filter folder..."
        case .subfolders: return "Fast subfolder search..."
        case .spotlightLocal: return "Spotlight in folder..."
        case .spotlightGlobal: return "Search entire Mac..."
        }
    }
}

/// 快速搜索过滤器
public enum QuickFilterKind: String, CaseIterable, Codable, Sendable {
    case all
    case folders
    case images
    case documents
    case code
    case archives

    public var displayTitle: String {
        switch self {
        case .all: return "All"
        case .folders: return "Folders"
        case .images: return "Images"
        case .documents: return "Docs"
        case .code: return "Code"
        case .archives: return "Archives"
        }
    }
}

/// 左右窗格标识
public enum PaneSide: String, Codable, Sendable {
    case left
    case right

    public var opposite: PaneSide {
        self == .left ? .right : .left
    }
}

/// 剪贴板操作类型（支持真实剪切与复制）
public enum ClipboardOperation: String, Codable, Sendable {
    case copy
    case cut
}

/// 内部文件剪贴板状态（绑定系统剪贴板 changeCount，避免其他应用覆盖剪贴板后误执行旧剪切）
public struct FileClipboard: Equatable, Sendable {
    public let urls: [URL]
    public let operation: ClipboardOperation
    public let pasteboardChangeCount: Int?

    public init(urls: [URL], operation: ClipboardOperation, pasteboardChangeCount: Int? = nil) {
        self.urls = urls
        self.operation = operation
        self.pasteboardChangeCount = pasteboardChangeCount
    }

    public var urlSet: Set<URL> {
        Set(urls.map { $0.standardizedFileURL })
    }

    /// 解析最终粘贴源与操作模式：若系统剪贴板已被外部应用改写（changeCount 变化），剪切安全退化为复制或采用外部文件列表
    public static func resolvePaste(
        internalClipboard: FileClipboard?,
        pasteboardURLs: [URL],
        currentChangeCount: Int?
    ) -> (urls: [URL], isMove: Bool)? {
        let stdPasteboard = pasteboardURLs.map(\.standardizedFileURL)
        if let internalClip = internalClipboard, !internalClip.urls.isEmpty {
            let changeCountMatches: Bool = {
                guard let recorded = internalClip.pasteboardChangeCount,
                      let current = currentChangeCount else {
                    return true
                }
                return recorded == current
            }()

            if changeCountMatches && (stdPasteboard.isEmpty || Set(stdPasteboard) == internalClip.urlSet) {
                return (urls: internalClip.urls, isMove: internalClip.operation == .cut)
            }

            // 剪贴板已被其他应用改动：若有外部文件 URL 则按安全复制处理；若为纯文本等非文件则绝不误执行旧 Cut
            if !stdPasteboard.isEmpty {
                return (urls: stdPasteboard, isMove: false)
            }
            if internalClip.operation == .copy {
                return (urls: internalClip.urls, isMove: false)
            }
            return nil
        }

        if !stdPasteboard.isEmpty {
            return (urls: stdPasteboard, isMove: false)
        }
        return nil
    }
}

/// 同名文件冲突处理动作
public enum ConflictResolution: String, Codable, Sendable {
    case keepBoth
    case replace
    case skip
}

/// 冲突详情（供 UI 弹窗展示源与目标对比）
public struct FileConflict: Identifiable, Sendable {
    public let id = UUID()
    public let sourceURL: URL
    public let destinationURL: URL
    public let sourceSize: Int64?
    public let destinationSize: Int64?
    public let sourceModified: Date?
    public let destinationModified: Date?
    public let isMove: Bool

    public init(
        sourceURL: URL,
        destinationURL: URL,
        sourceSize: Int64?,
        destinationSize: Int64?,
        sourceModified: Date?,
        destinationModified: Date?,
        isMove: Bool
    ) {
        self.sourceURL = sourceURL
        self.destinationURL = destinationURL
        self.sourceSize = sourceSize
        self.destinationSize = destinationSize
        self.sourceModified = sourceModified
        self.destinationModified = destinationModified
        self.isMove = isMove
    }
}

/// 可撤销操作记录
public enum ReversibleAction: Sendable {
    case rename(oldURL: URL, newURL: URL)
    case batchRename(pairs: [(oldURL: URL, newURL: URL)])
    case move(pairs: [(fromURL: URL, toURL: URL)], replaced: [(originalURL: URL, trashedURL: URL)] = [])
    case copy(createdURLs: [URL], replaced: [(originalURL: URL, trashedURL: URL)] = [])
    case trash(pairs: [(originalURL: URL, trashedURL: URL)])
    case restoreFromTrash(pairs: [(originalURL: URL, trashedURL: URL)])
    case create(createdURL: URL)

    public var displayTitle: String {
        switch self {
        case .rename(_, let newURL):
            return "Rename \"\(newURL.lastPathComponent)\""
        case .batchRename(let pairs):
            return "Batch Rename \(pairs.count) Items"
        case .move(let pairs, _):
            return "Move \(pairs.count) Item\(pairs.count == 1 ? "" : "s")"
        case .copy(let urls, _):
            return "Copy \(urls.count) Item\(urls.count == 1 ? "" : "s")"
        case .trash(let pairs):
            return "Move \(pairs.count) Item\(pairs.count == 1 ? "" : "s") to Trash"
        case .restoreFromTrash(let pairs):
            return "Restore \(pairs.count) Item\(pairs.count == 1 ? "" : "s") from Trash"
        case .create(let url):
            return "Create \"\(url.lastPathComponent)\""
        }
    }
}

/// 批量操作部分结果：即使部分项失败，仍保留全部已成功项供撤销栈与 UI 反馈使用
public struct BatchOperationResult<T: Sendable>: Sendable {
    public let succeeded: [T]
    public let failed: [FailedTransferItem]

    public init(succeeded: [T], failed: [FailedTransferItem]) {
        self.succeeded = succeeded
        self.failed = failed
    }
}

/// 单项复制/移动详细结果（附带替换时被移入废纸篓的旧项映射，便于撤销完整还原）
public struct SingleTransferResult: Sendable {
    public let destinationURL: URL?
    public let replacedTrashedPair: (originalURL: URL, trashedURL: URL)?

    public init(destinationURL: URL?, replacedTrashedPair: (originalURL: URL, trashedURL: URL)? = nil) {
        self.destinationURL = destinationURL
        self.replacedTrashedPair = replacedTrashedPair
    }
}

/// 线程安全的取消标记（用于向 Task.detached 与 C 回调传播取消信号）
public final class AtomicCancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    public init() {}

    public func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    public var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }
}

/// 单条传输失败记录（用于任务面板展示失败清单与一键重试）
public struct FailedTransferItem: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let sourceURL: URL
    public let reason: String

    public init(id: UUID = UUID(), sourceURL: URL, reason: String) {
        self.id = id
        self.sourceURL = sourceURL
        self.reason = reason
    }
}

/// 跨卷移动校验强度（标准：大小 + 修改时间 + 递归目录项与字节数；严格：附加流式 SHA-256 哈希比对）
public enum CrossVolumeVerificationMode: String, CaseIterable, Codable, Sendable {
    case standard
    case strictSHA256
}

/// 后台文件任务状态（支持速率显示、取消、失败项清单与一键重试）
public struct FileTaskRecord: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let title: String
    public var detail: String
    public var progress: Double // 0.0 ... 1.0
    public var speedText: String?
    public var isCompleted: Bool
    public var isCancelled: Bool
    public var isCancellable: Bool
    public var errorMessage: String?
    public var failedItems: [FailedTransferItem]
    public var destinationURL: URL?
    public var isMove: Bool

    public init(
        id: UUID = UUID(),
        title: String,
        detail: String = "",
        progress: Double = 0,
        speedText: String? = nil,
        isCompleted: Bool = false,
        isCancelled: Bool = false,
        isCancellable: Bool = false,
        errorMessage: String? = nil,
        failedItems: [FailedTransferItem] = [],
        destinationURL: URL? = nil,
        isMove: Bool = false
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.progress = progress
        self.speedText = speedText
        self.isCompleted = isCompleted
        self.isCancelled = isCancelled
        self.isCancellable = isCancellable
        self.errorMessage = errorMessage
        self.failedItems = failedItems
        self.destinationURL = destinationURL
        self.isMove = isMove
    }
}

/// 目录大小异步计算结果
public struct FolderSizeResult: Equatable, Sendable {
    public let totalBytes: Int64
    public let itemCount: Int

    public init(totalBytes: Int64, itemCount: Int) {
        self.totalBytes = totalBytes
        self.itemCount = itemCount
    }
}

/// 磁盘卷信息
public struct VolumeInfo: Identifiable, Hashable, Sendable {
    public var id: URL { url }
    public let url: URL
    public let name: String
    public let totalCapacity: Int64?
    public let availableCapacity: Int64?
    public let isInternal: Bool
    public let isRemovable: Bool
    public let isEjectable: Bool

    public init(
        url: URL,
        name: String,
        totalCapacity: Int64?,
        availableCapacity: Int64?,
        isInternal: Bool,
        isRemovable: Bool,
        isEjectable: Bool = false
    ) {
        self.url = url
        self.name = name
        self.totalCapacity = totalCapacity
        self.availableCapacity = availableCapacity
        self.isInternal = isInternal
        self.isRemovable = isRemovable
        self.isEjectable = isEjectable
    }
}

/// 文件校验和结果
public struct FileChecksums: Equatable, Sendable {
    public let md5: String
    public let sha256: String

    public init(md5: String, sha256: String) {
        self.md5 = md5
        self.sha256 = sha256
    }
}

/// 排序配置快照
public struct SortDescriptorConfig: Equatable, Codable, Sendable {
    public var field: SortField
    public var ascending: Bool
    public var foldersFirst: Bool

    public init(field: SortField = .name, ascending: Bool = true, foldersFirst: Bool = true) {
        self.field = field
        self.ascending = ascending
        self.foldersFirst = foldersFirst
    }
}

/// 回车键行为模式（默认保留 macOS 访达回车重命名习惯，同时允许切换）
public enum ReturnKeyBehavior: String, CaseIterable, Codable, Sendable {
    case rename
    case open

    public var displayTitle: String {
        switch self {
        case .rename: return "Rename (macOS Finder style)"
        case .open: return "Open (Windows Explorer style)"
        }
    }
}

/// 路径复制格式
public enum PathCopyStyle: String, CaseIterable, Sendable {
    case posix
    case shellQuoted
    case fileURL

    public var displayTitle: String {
        switch self {
        case .posix: return "POSIX Path"
        case .shellQuoted: return "Shell-Quoted Path"
        case .fileURL: return "file:// URL"
        }
    }
}

/// 新建文件模板
public enum NewFileTemplate: String, CaseIterable, Sendable {
    case plainText = "Untitled.txt"
    case markdown = "Untitled.md"
    case shellScript = "script.sh"
    case pythonScript = "script.py"
    case rScript = "analysis.R"

    public var displayTitle: String {
        switch self {
        case .plainText: return "Text File (.txt)"
        case .markdown: return "Markdown (.md)"
        case .shellScript: return "Shell Script (.sh)"
        case .pythonScript: return "Python Script (.py)"
        case .rScript: return "R Script (.R)"
        }
    }

    public var defaultContent: String {
        switch self {
        case .plainText: return ""
        case .markdown: return "# Title\n\n"
        case .shellScript: return "#!/bin/bash\nset -euo pipefail\n\n"
        case .pythonScript: return "#!/usr/bin/env python3\n\"\"\"Module docstring.\"\"\"\n\n"
        case .rScript: return "# Analysis script\n\n"
        }
    }
}

/// 界面语言设置（默认简体中文）
public enum AppLanguage: String, CaseIterable, Codable, Sendable {
    case zhHans = "zh-Hans"
    case en = "en"

    public var displayTitle: String {
        switch self {
        case .zhHans: return "简体中文"
        case .en: return "English"
        }
    }
}

/// 窗口视觉材质风格（默认 macOS 原生液态玻璃 Liquid Glass）
public enum AppAppearanceStyle: String, CaseIterable, Codable, Sendable {
    case liquidGlass = "liquidGlass"
    case classic = "classic"
}

/// 递归展开目录树快照结果（含安全截断标志，防止超大目录卡死）
public struct TreeExpansionSnapshot: Sendable {
    public let expandedFolderURLs: Set<URL>
    public let childrenByFolder: [URL: [FileItem]]
    public let totalItemCount: Int
    public let reachedLimit: Bool

    public init(
        expandedFolderURLs: Set<URL>,
        childrenByFolder: [URL: [FileItem]],
        totalItemCount: Int,
        reachedLimit: Bool
    ) {
        self.expandedFolderURLs = expandedFolderURLs
        self.childrenByFolder = childrenByFolder
        self.totalItemCount = totalItemCount
        self.reachedLimit = reachedLimit
    }
}

/// 用户偏好配置
/// 列表行高密度档位
public enum ListRowDensity: String, Codable, CaseIterable, Sendable {
    case compact
    case standard
    case comfortable

    public var verticalPadding: Double {
        switch self {
        case .compact: return 2.5
        case .standard: return 4.5
        case .comfortable: return 6.5
        }
    }

    public var fontSize: Double {
        switch self {
        case .compact: return 12.0
        case .standard: return 12.5
        case .comfortable: return 13.0
        }
    }

    public var secondaryFontSize: Double {
        switch self {
        case .compact: return 11.0
        case .standard: return 11.5
        case .comfortable: return 12.0
        }
    }

    public var iconSize: Double {
        switch self {
        case .compact: return 15.0
        case .standard: return 17.0
        case .comfortable: return 18.0
        }
    }
}

/// 文件右键菜单可自定义顺序的操作项（压缩与解压均为一级直达项，无二级子菜单）
public enum FileContextMenuAction: String, Codable, CaseIterable, Identifiable, Sendable {
    case copyPath
    case moveToTrash
    case open
    case jumpToContainingFolder
    case toggleExpandFolder
    case openInNewTab
    case openInOppositePane
    case openInEditor
    case quickLook
    case airDrop
    case cut
    case copy
    case paste
    case copyToOppositePane
    case moveToOppositePane
    case rename
    case batchRename
    case duplicate
    case createSymlink
    case compress
    case extractArchive
    case tags
    case calculateFolderSize
    case pinToQuickAccess
    case morePathFormats
    case openInTerminal
    case revealInFinder

    public var id: String { rawValue }

    public static let defaultOrder: [FileContextMenuAction] = allCases

    /// 归一化顺序：去重并自动补全未来新增项，确保配置永不缺项
    public static func normalizedOrder(_ raw: [FileContextMenuAction]) -> [FileContextMenuAction] {
        var result: [FileContextMenuAction] = []
        var seen: Set<FileContextMenuAction> = []
        for action in raw where seen.insert(action).inserted {
            result.append(action)
        }
        for action in defaultOrder where seen.insert(action).inserted {
            result.append(action)
        }
        return result
    }

    /// 按自定义顺序与当前条目上下文过滤出实际展示的右键菜单项
    public static func visibleActions(
        for item: FileItem,
        isDualPane: Bool,
        hasClipboard: Bool,
        selectedCount: Int,
        isArchive: Bool,
        order: [FileContextMenuAction],
        hidden: Set<FileContextMenuAction> = []
    ) -> [FileContextMenuAction] {
        normalizedOrder(order).filter { action in
            if hidden.contains(action) { return false }
            switch action {
            case .jumpToContainingFolder:
                return item.relativeSubpath != nil
            case .toggleExpandFolder, .openInNewTab, .openInOppositePane, .calculateFolderSize, .pinToQuickAccess:
                return item.isBrowsableFolder
            case .paste:
                return hasClipboard
            case .copyToOppositePane, .moveToOppositePane:
                return isDualPane
            case .batchRename:
                return selectedCount >= 2
            case .extractArchive:
                return isArchive
            default:
                return true
            }
        }
    }
}

public struct AppPreferences: Codable, Equatable, Sendable {
    public var language: AppLanguage = .zhHans
    public var appearanceStyle: AppAppearanceStyle = .liquidGlass
    public var returnKeyBehavior: ReturnKeyBehavior = .rename
    public var doubleClickEmptyGoesUp: Bool = true
    public var focusFollowsMouse: Bool = true
    public var extractArchivesOnDoubleClick: Bool = true
    public var showFileExtensions: Bool = true
    public var rememberSessionOnRestart: Bool = true
    public var preferredTerminalApp: String = "Terminal"
    public var preferredEditorApp: String = "Visual Studio Code"
    public var defaultFoldersFirst: Bool = true
    public var lockRightPaneToDownloads: Bool = true
    public var alwaysShowTabBar: Bool = false
    public var listRowDensity: ListRowDensity = .standard
    public var contextMenuOrder: [FileContextMenuAction] = FileContextMenuAction.defaultOrder
    public var hiddenContextMenuActions: [FileContextMenuAction] = []
    public var crossVolumeVerification: CrossVolumeVerificationMode = .standard
    public var showSidebarRecentFolders: Bool = false
    public var showSidebarLocations: Bool = false
    public var showSidebarTags: Bool = false
    public var showSidebarFolderTree: Bool = false

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.language = try c.decodeIfPresent(AppLanguage.self, forKey: .language) ?? .zhHans
        self.appearanceStyle = try c.decodeIfPresent(AppAppearanceStyle.self, forKey: .appearanceStyle) ?? .liquidGlass
        self.returnKeyBehavior = try c.decodeIfPresent(ReturnKeyBehavior.self, forKey: .returnKeyBehavior) ?? .rename
        self.doubleClickEmptyGoesUp = try c.decodeIfPresent(Bool.self, forKey: .doubleClickEmptyGoesUp) ?? true
        self.focusFollowsMouse = try c.decodeIfPresent(Bool.self, forKey: .focusFollowsMouse) ?? true
        self.extractArchivesOnDoubleClick = try c.decodeIfPresent(Bool.self, forKey: .extractArchivesOnDoubleClick) ?? true
        self.showFileExtensions = try c.decodeIfPresent(Bool.self, forKey: .showFileExtensions) ?? true
        self.rememberSessionOnRestart = try c.decodeIfPresent(Bool.self, forKey: .rememberSessionOnRestart) ?? true
        self.preferredTerminalApp = try c.decodeIfPresent(String.self, forKey: .preferredTerminalApp) ?? "Terminal"
        self.preferredEditorApp = try c.decodeIfPresent(String.self, forKey: .preferredEditorApp) ?? "Visual Studio Code"
        self.defaultFoldersFirst = try c.decodeIfPresent(Bool.self, forKey: .defaultFoldersFirst) ?? true
        self.lockRightPaneToDownloads = try c.decodeIfPresent(Bool.self, forKey: .lockRightPaneToDownloads) ?? true
        self.alwaysShowTabBar = try c.decodeIfPresent(Bool.self, forKey: .alwaysShowTabBar) ?? false
        self.listRowDensity = try c.decodeIfPresent(ListRowDensity.self, forKey: .listRowDensity) ?? .standard
        let decodedOrder = try c.decodeIfPresent([FileContextMenuAction].self, forKey: .contextMenuOrder) ?? FileContextMenuAction.defaultOrder
        self.contextMenuOrder = FileContextMenuAction.normalizedOrder(decodedOrder)
        self.hiddenContextMenuActions = try c.decodeIfPresent([FileContextMenuAction].self, forKey: .hiddenContextMenuActions) ?? []
        self.crossVolumeVerification = try c.decodeIfPresent(CrossVolumeVerificationMode.self, forKey: .crossVolumeVerification) ?? .standard
        self.showSidebarRecentFolders = try c.decodeIfPresent(Bool.self, forKey: .showSidebarRecentFolders) ?? false
        self.showSidebarLocations = try c.decodeIfPresent(Bool.self, forKey: .showSidebarLocations) ?? false
        self.showSidebarTags = try c.decodeIfPresent(Bool.self, forKey: .showSidebarTags) ?? false
        self.showSidebarFolderTree = try c.decodeIfPresent(Bool.self, forKey: .showSidebarFolderTree) ?? false
    }
}

/// 每目录独立视图记忆
public struct FolderViewSetting: Codable, Equatable, Sendable {
    public var sortConfig: SortDescriptorConfig
    public var groupKey: GroupKey
    public var viewMode: FileViewMode

    public init(sortConfig: SortDescriptorConfig, groupKey: GroupKey, viewMode: FileViewMode) {
        self.sortConfig = sortConfig
        self.groupKey = groupKey
        self.viewMode = viewMode
    }
}

/// 文件系统操作错误
public enum WayfinderError: LocalizedError, Sendable {
    case directoryNotFound(String)
    case notADirectory(String)
    case emptyName
    case invalidName(String)
    case destinationConflict(String)
    case cannotMoveIntoSelf(String)
    case nothingToUndo
    case nothingToRedo
    case operationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .directoryNotFound(let path):
            return "Directory not found: \(path)"
        case .notADirectory(let path):
            return "Path is not a directory: \(path)"
        case .emptyName:
            return "Name cannot be empty."
        case .invalidName(let name):
            return "Invalid file name: \(name)"
        case .destinationConflict(let name):
            return "An item named \"\(name)\" already exists."
        case .cannotMoveIntoSelf(let name):
            return "Cannot move or copy \"\(name)\" into itself."
        case .nothingToUndo:
            return "Nothing to undo."
        case .nothingToRedo:
            return "Nothing to redo."
        case .operationFailed(let message):
            return message
        }
    }
}

/// 字节数格式化辅助工具
public enum ByteFormatters {
    public static func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

/// 鼠标拖动框选（Marquee）几何与选择集计算工具
public enum MarqueeSelectionMath {
    public static func normalizedRect(from start: CGPoint, to end: CGPoint) -> CGRect {
        CGRect(
            x: min(start.x, end.x),
            y: min(start.y, end.y),
            width: abs(end.x - start.x),
            height: abs(end.y - start.y)
        )
    }

    public static func computeSelection(
        hitIDs: Set<FileID>,
        baseSelection: Set<FileID>,
        isCommand: Bool,
        isShift: Bool
    ) -> Set<FileID> {
        if isCommand {
            return baseSelection.symmetricDifference(hitIDs)
        }
        if isShift {
            return baseSelection.union(hitIDs)
        }
        return hitIDs
    }
}
