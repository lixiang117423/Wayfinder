// 异步可取消的文件夹大小计算器，带修改时间缓存防止重复遍历

import Foundation

public actor FolderSizeCalculator {
    private struct CacheEntry {
        let modificationDate: Date?
        let cachedAt: Date
        let result: FolderSizeResult
    }

    private var cache: [URL: CacheEntry] = [:]
    private let cacheTTL: TimeInterval

    public init(cacheTTL: TimeInterval = 60) {
        self.cacheTTL = cacheTTL
    }

    /// 查询缓存中的目录大小（命中、mtime 未变且未超出 TTL 时返回；TTL 防止嵌套文件变更导致长期过期）
    public func cachedSize(for url: URL, modificationDate: Date?) -> FolderSizeResult? {
        let key = url.standardizedFileURL
        guard let entry = cache[key],
              entry.modificationDate == modificationDate,
              Date().timeIntervalSince(entry.cachedAt) <= cacheTTL else {
            return nil
        }
        return entry.result
    }

    /// 清空指定目录及祖先路径缓存（文件变更时调用）
    public func invalidate(url: URL) {
        let targetPath = url.standardizedFileURL.path
        cache = cache.filter { key, _ in
            let p = key.path
            return p != targetPath && !targetPath.hasPrefix(p.hasSuffix("/") ? p : p + "/")
        }
    }

    /// 清空全部目录大小缓存
    public func invalidateAll() {
        cache.removeAll()
    }

    /// 异步计算文件夹总大小与包含条目数（使用 withTaskCancellationHandler 真正向 Task.detached 传播取消信号）
    public func calculateSize(for url: URL, modificationDate: Date?) async -> FolderSizeResult {
        let standardized = url.standardizedFileURL
        if let hit = cachedSize(for: standardized, modificationDate: modificationDate) {
            return hit
        }

        let cancelFlag = AtomicCancelFlag()
        let result = await withTaskCancellationHandler {
            await Task.detached(priority: .utility) { () -> FolderSizeResult in
                var totalBytes: Int64 = 0
                var itemCount = 0

                let keys: [URLResourceKey] = [
                    .isRegularFileKey,
                    .totalFileAllocatedSizeKey,
                    .fileAllocatedSizeKey,
                    .fileSizeKey
                ]

                guard let enumerator = FileManager.default.enumerator(
                    at: standardized,
                    includingPropertiesForKeys: keys,
                    options: [],
                    errorHandler: { _, _ in true }
                ) else {
                    return FolderSizeResult(totalBytes: 0, itemCount: 0)
                }

                while let next = enumerator.nextObject() as? URL {
                    if cancelFlag.isCancelled || Task.isCancelled {
                        return FolderSizeResult(totalBytes: totalBytes, itemCount: itemCount)
                    }
                    itemCount += 1
                    if let values = try? next.resourceValues(forKeys: Set(keys)),
                       values.isRegularFile == true {
                        let bytes = values.totalFileAllocatedSize
                            ?? values.fileAllocatedSize
                            ?? values.fileSize
                            ?? 0
                        totalBytes += Int64(bytes)
                    }
                }

                return FolderSizeResult(totalBytes: totalBytes, itemCount: itemCount)
            }.value
        } onCancel: {
            cancelFlag.cancel()
        }

        if !cancelFlag.isCancelled && !Task.isCancelled {
            cache[standardized] = CacheEntry(modificationDate: modificationDate, cachedAt: Date(), result: result)
        }
        return result
    }
}
