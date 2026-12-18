// 异步可取消的文件夹大小计算器，带修改时间缓存防止重复遍历

import Foundation

public actor FolderSizeCalculator {
    private struct CacheEntry {
        let modificationDate: Date?
        let result: FolderSizeResult
    }

    private var cache: [URL: CacheEntry] = [:]

    public init() {}

    /// 查询缓存中的目录大小（命中且修改时间未变时直接返回）
    public func cachedSize(for url: URL, modificationDate: Date?) -> FolderSizeResult? {
        let key = url.standardizedFileURL
        guard let entry = cache[key], entry.modificationDate == modificationDate else {
            return nil
        }
        return entry.result
    }

    /// 清空指定目录缓存（文件变更时调用）
    public func invalidate(url: URL) {
        cache.removeValue(forKey: url.standardizedFileURL)
    }

    /// 异步计算文件夹总大小与包含条目数（可响应 Task 取消）
    public func calculateSize(for url: URL, modificationDate: Date?) async -> FolderSizeResult {
        let standardized = url.standardizedFileURL
        if let hit = cachedSize(for: standardized, modificationDate: modificationDate) {
            return hit
        }

        let result = await Task.detached(priority: .utility) { () -> FolderSizeResult in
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
                if Task.isCancelled {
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

        if !Task.isCancelled {
            cache[standardized] = CacheEntry(modificationDate: modificationDate, result: result)
        }
        return result
    }
}
