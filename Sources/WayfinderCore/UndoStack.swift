// 可撤销文件操作栈（支持重命名、批量重命名、移动、复制、移入废纸篓、新建目录/文件的安全撤销与重做）

import Foundation

/// 线程安全的文件操作撤销/重做栈（所有反向操作均不执行永久 rm）
public final class UndoStack: @unchecked Sendable {
    private var undoEntries: [ReversibleAction] = []
    private var redoEntries: [ReversibleAction] = []
    private let maxDepth: Int

    public init(maxDepth: Int = 50) {
        self.maxDepth = maxDepth
    }

    public var canUndo: Bool { !undoEntries.isEmpty }
    public var canRedo: Bool { !redoEntries.isEmpty }
    public var nextUndoTitle: String? { undoEntries.last?.displayTitle }
    public var nextRedoTitle: String? { redoEntries.last?.displayTitle }

    public func record(_ action: ReversibleAction) {
        undoEntries.append(action)
        if undoEntries.count > maxDepth {
            undoEntries.removeFirst(undoEntries.count - maxDepth)
        }
        redoEntries.removeAll()
    }

    /// 执行一次撤销并推入重做栈
    public func undo(using service: FileSystemService) throws -> String {
        guard let action = undoEntries.popLast() else {
            throw WayfinderError.nothingToUndo
        }
        let fm = FileManager.default
        let redoAction: ReversibleAction

        switch action {
        case .rename(let oldURL, let newURL):
            guard fm.fileExists(atPath: newURL.path) else {
                throw WayfinderError.operationFailed("Cannot undo rename: \"\(newURL.lastPathComponent)\" was moved or modified externally.")
            }
            let isCaseOnly = oldURL.standardizedFileURL.path.lowercased() == newURL.standardizedFileURL.path.lowercased()
            if !isCaseOnly && fm.fileExists(atPath: oldURL.path) {
                throw WayfinderError.destinationConflict(oldURL.lastPathComponent)
            }
            try fm.moveItem(at: newURL, to: oldURL)
            redoAction = .rename(oldURL: oldURL, newURL: newURL)

        case .batchRename(let pairs):
            let newPathSet = Set(pairs.map { $0.newURL.standardizedFileURL.path })
            for pair in pairs {
                guard fm.fileExists(atPath: pair.newURL.path) else {
                    throw WayfinderError.operationFailed("Cannot undo batch rename: \"\(pair.newURL.lastPathComponent)\" is missing.")
                }
                let oldStd = pair.oldURL.standardizedFileURL.path
                if !newPathSet.contains(oldStd) && fm.fileExists(atPath: oldStd) {
                    throw WayfinderError.destinationConflict(pair.oldURL.lastPathComponent)
                }
            }
            // 逆序还原，防止链式重名冲突
            for pair in pairs.reversed() {
                try fm.moveItem(at: pair.newURL, to: pair.oldURL)
            }
            redoAction = .batchRename(pairs: pairs)

        case .move(let pairs):
            var restored: [(fromURL: URL, toURL: URL)] = []
            for pair in pairs.reversed() {
                guard fm.fileExists(atPath: pair.toURL.path) else {
                    throw WayfinderError.operationFailed("Cannot undo move: \"\(pair.toURL.lastPathComponent)\" was moved or deleted externally.")
                }
                let target = fm.fileExists(atPath: pair.fromURL.path)
                    ? service.uniqueDestinationURL(for: pair.fromURL.lastPathComponent, in: pair.fromURL.deletingLastPathComponent())
                    : pair.fromURL
                try fm.moveItem(at: pair.toURL, to: target)
                restored.append((fromURL: target, toURL: pair.toURL))
            }
            redoAction = .move(pairs: restored.reversed())

        case .copy(let createdURLs):
            // 撤销复制：安全移入废纸篓而非 rm
            var trashedPairs: [(originalURL: URL, trashedURL: URL)] = []
            for url in createdURLs where fm.fileExists(atPath: url.path) {
                var resulting: NSURL?
                try fm.trashItem(at: url, resultingItemURL: &resulting)
                if let finalURL = resulting as URL? {
                    trashedPairs.append((originalURL: url, trashedURL: finalURL))
                }
            }
            redoAction = .trash(pairs: trashedPairs)

        case .trash(let pairs):
            // 从废纸篓原路还原
            var restoredURLs: [URL] = []
            for pair in pairs.reversed() where fm.fileExists(atPath: pair.trashedURL.path) {
                let parent = pair.originalURL.deletingLastPathComponent()
                let target = fm.fileExists(atPath: pair.originalURL.path)
                    ? service.uniqueDestinationURL(for: pair.originalURL.lastPathComponent, in: parent)
                    : pair.originalURL
                try fm.moveItem(at: pair.trashedURL, to: target)
                restoredURLs.append(target)
            }
            redoAction = .copy(createdURLs: restoredURLs)

        case .create(let createdURL):
            var resulting: NSURL?
            if fm.fileExists(atPath: createdURL.path) {
                try fm.trashItem(at: createdURL, resultingItemURL: &resulting)
            }
            if let trashed = resulting as URL? {
                redoAction = .trash(pairs: [(originalURL: createdURL, trashedURL: trashed)])
            } else {
                redoAction = .create(createdURL: createdURL)
            }
        }

        redoEntries.append(redoAction)
        return action.displayTitle
    }

    /// 执行一次重做并推回撤销栈
    public func redo(using service: FileSystemService) throws -> String {
        guard let action = redoEntries.popLast() else {
            throw WayfinderError.nothingToRedo
        }
        let fm = FileManager.default
        let undoAction: ReversibleAction

        switch action {
        case .rename(let oldURL, let newURL):
            guard fm.fileExists(atPath: oldURL.path) else {
                throw WayfinderError.operationFailed("Cannot redo rename: \"\(oldURL.lastPathComponent)\" is missing.")
            }
            let isCaseOnly = oldURL.standardizedFileURL.path.lowercased() == newURL.standardizedFileURL.path.lowercased()
            if !isCaseOnly && fm.fileExists(atPath: newURL.path) {
                throw WayfinderError.destinationConflict(newURL.lastPathComponent)
            }
            try fm.moveItem(at: oldURL, to: newURL)
            undoAction = .rename(oldURL: oldURL, newURL: newURL)

        case .batchRename(let pairs):
            for pair in pairs {
                try fm.moveItem(at: pair.oldURL, to: pair.newURL)
            }
            undoAction = .batchRename(pairs: pairs)

        case .move(let pairs):
            var movedPairs: [(fromURL: URL, toURL: URL)] = []
            for pair in pairs {
                let destParent = pair.toURL.deletingLastPathComponent()
                let target = fm.fileExists(atPath: pair.toURL.path)
                    ? service.uniqueDestinationURL(for: pair.toURL.lastPathComponent, in: destParent)
                    : pair.toURL
                try fm.moveItem(at: pair.fromURL, to: target)
                movedPairs.append((fromURL: pair.fromURL, toURL: target))
            }
            undoAction = .move(pairs: movedPairs)

        case .trash(let pairs):
            // 重做“从废纸篓恢复回原位”
            var restored: [URL] = []
            for pair in pairs where fm.fileExists(atPath: pair.trashedURL.path) {
                let target = fm.fileExists(atPath: pair.originalURL.path)
                    ? service.uniqueDestinationURL(for: pair.originalURL.lastPathComponent, in: pair.originalURL.deletingLastPathComponent())
                    : pair.originalURL
                try fm.moveItem(at: pair.trashedURL, to: target)
                restored.append(target)
            }
            undoAction = .copy(createdURLs: restored)

        case .copy(let urls):
            // 重做“移入废纸篓”
            var trashedPairs: [(originalURL: URL, trashedURL: URL)] = []
            for url in urls where fm.fileExists(atPath: url.path) {
                var resulting: NSURL?
                try fm.trashItem(at: url, resultingItemURL: &resulting)
                if let finalURL = resulting as URL? {
                    trashedPairs.append((originalURL: url, trashedURL: finalURL))
                }
            }
            undoAction = .trash(pairs: trashedPairs)

        case .create(let url):
            try fm.createDirectory(at: url, withIntermediateDirectories: false)
            undoAction = .create(createdURL: url)
        }

        undoEntries.append(undoAction)
        return action.displayTitle
    }
}
