// 基于稳定 FileID 的增量目录 Diff 与多维度分组算法

import Foundation

/// 目录增量变更集合
public struct DirectoryChangeSet: Equatable, Sendable {
    public let inserted: [FileID]
    public let removed: [FileID]
    public let updated: [FileID]

    public var isEmpty: Bool {
        inserted.isEmpty && removed.isEmpty && updated.isEmpty
    }

    public init(inserted: [FileID], removed: [FileID], updated: [FileID]) {
        self.inserted = inserted
        self.removed = removed
        self.updated = updated
    }
}

/// 纯函数目录 Diff 与分组引擎
public enum DirectoryOrganizer {
    /// 计算两个目录快照间的增量差异（按稳定 FileID 匹配）
    public static func diff(old oldItems: [FileItem], new newItems: [FileItem]) -> DirectoryChangeSet {
        let oldMap = Dictionary(uniqueKeysWithValues: oldItems.map { ($0.id, $0) })
        let newMap = Dictionary(uniqueKeysWithValues: newItems.map { ($0.id, $0) })

        var inserted: [FileID] = []
        var removed: [FileID] = []
        var updated: [FileID] = []

        for item in newItems {
            if let previous = oldMap[item.id] {
                if previous != item {
                    updated.append(item.id)
                }
            } else {
                inserted.append(item.id)
            }
        }

        for item in oldItems where newMap[item.id] == nil {
            removed.append(item.id)
        }

        return DirectoryChangeSet(inserted: inserted, removed: removed, updated: updated)
    }

    /// 按类型/修改时间/大小/首字母分组展示
    public static func group(
        _ items: [FileItem],
        by key: GroupKey,
        folderSizes: [URL: FolderSizeResult] = [:],
        now: Date = Date()
    ) -> [FileGroupSection] {
        guard key != .none else {
            return [FileGroupSection(id: "all", title: "All", items: items)]
        }

        var buckets: [String: (order: Int, title: String, items: [FileItem])] = [:]
        let calendar = Calendar.current

        for item in items {
            let (bucketID, order, title) = groupBucket(
                for: item,
                key: key,
                folderSizes: folderSizes,
                calendar: calendar,
                now: now
            )
            if var existing = buckets[bucketID] {
                existing.items.append(item)
                buckets[bucketID] = existing
            } else {
                buckets[bucketID] = (order: order, title: title, items: [item])
            }
        }

        return buckets
            .sorted { lhs, rhs in
                if lhs.value.order != rhs.value.order {
                    return lhs.value.order < rhs.value.order
                }
                return lhs.value.title.localizedStandardCompare(rhs.value.title) == .orderedAscending
            }
            .map { FileGroupSection(id: $0.key, title: $0.value.title, items: $0.value.items) }
    }

    private static func groupBucket(
        for item: FileItem,
        key: GroupKey,
        folderSizes: [URL: FolderSizeResult],
        calendar: Calendar,
        now: Date
    ) -> (id: String, order: Int, title: String) {
        switch key {
        case .none:
            return ("all", 0, "All")

        case .kind:
            if item.isBrowsableFolder {
                return ("folder", 0, "Folders")
            }
            return ("kind:\(item.typeDescription)", 1, item.typeDescription)

        case .dateModified:
            guard let date = item.modificationDate else {
                return ("date:unknown", 6, "Unknown Date")
            }
            if calendar.isDateInToday(date) {
                return ("date:today", 0, "Today")
            }
            if calendar.isDateInYesterday(date) {
                return ("date:yesterday", 1, "Yesterday")
            }
            if let sevenDaysAgo = calendar.date(byAdding: .day, value: -7, to: now), date >= sevenDaysAgo {
                return ("date:week", 2, "Past 7 Days")
            }
            if let thirtyDaysAgo = calendar.date(byAdding: .day, value: -30, to: now), date >= thirtyDaysAgo {
                return ("date:month", 3, "Past 30 Days")
            }
            if calendar.component(.year, from: date) == calendar.component(.year, from: now) {
                return ("date:year", 4, "Earlier This Year")
            }
            return ("date:older", 5, "Older")

        case .size:
            if item.isBrowsableFolder && folderSizes[item.url] == nil {
                return ("size:folder", 0, "Folders")
            }
            let bytes = item.isBrowsableFolder
                ? (folderSizes[item.url]?.totalBytes ?? 0)
                : (item.fileSize ?? 0)
            if bytes == 0 {
                return ("size:empty", 1, "Empty (0 B)")
            } else if bytes < 1_000_000 {
                return ("size:small", 2, "Small (< 1 MB)")
            } else if bytes < 100_000_000 {
                return ("size:medium", 3, "Medium (1–100 MB)")
            } else {
                return ("size:large", 4, "Large (> 100 MB)")
            }

        case .firstLetter:
            guard let first = item.name.uppercased().first else {
                return ("init:#", 1, "#")
            }
            if first.isLetter {
                let s = String(first)
                return ("init:\(s)", 0, s)
            }
            return ("init:#", 1, "0–9 / Symbols")
        }
    }

    /// 快捷分类筛选
    public static func matchesQuickFilter(_ item: FileItem, filter: QuickFilterKind) -> Bool {
        switch filter {
        case .all:
            return true
        case .folders:
            return item.isBrowsableFolder
        case .images:
            let exts: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "tiff", "tif", "bmp", "svg", "icns", "psd"]
            return !item.isBrowsableFolder && exts.contains(item.fileExtension)
        case .documents:
            let exts: Set<String> = ["pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key", "txt", "md", "rtf", "csv", "tsv", "epub"]
            return !item.isBrowsableFolder && exts.contains(item.fileExtension)
        case .code:
            let exts: Set<String> = ["swift", "py", "r", "rmd", "qmd", "sh", "zsh", "bash", "js", "ts", "tsx", "jsx", "html", "css", "json", "yaml", "yml", "toml", "xml", "sql", "c", "cpp", "h", "go", "rs", "java", "kt"]
            return !item.isBrowsableFolder && exts.contains(item.fileExtension)
        case .archives:
            let exts: Set<String> = ["zip", "gz", "tgz", "tar", "bz2", "xz", "7z", "rar", "dmg", "pkg"]
            return !item.isBrowsableFolder && exts.contains(item.fileExtension)
        }
    }
}
