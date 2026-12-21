// 可撤销文件操作栈（支持重命名、批量重命名、移动、复制、移入废纸篓、新建目录/文件的安全撤销与重做）

import Foundation

/// 线程安全的文件操作撤销/重做栈（NSLock 保护；操作成功后再出栈，绝不在失败时吞掉记录）
public final class UndoStack: @unchecked Sendable {
    private let lock = NSLock()
    private var undoEntries: [ReversibleAction] = []
    private var redoEntries: [ReversibleAction] = []
    private let maxDepth: Int

    public init(maxDepth: Int = 50) {
        self.maxDepth = maxDepth
    }

    public var canUndo: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !undoEntries.isEmpty
    }

    public var canRedo: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !redoEntries.isEmpty
    }

    public var nextUndoTitle: String? {
        lock.lock()
        defer { lock.unlock() }
        return undoEntries.last?.displayTitle
    }

    public var nextRedoTitle: String? {
        lock.lock()
        defer { lock.unlock() }
        return redoEntries.last?.displayTitle
    }

    public func record(_ action: ReversibleAction) {
        lock.lock()
        defer { lock.unlock() }
        undoEntries.append(action)
        if undoEntries.count > maxDepth {
            undoEntries.removeFirst(undoEntries.count - maxDepth)
        }
        redoEntries.removeAll()
    }

    /// 两阶段安全执行一组重命名（支持 A↔B 交换且中途失败自动完整回滚）
    private static func executeTwoPhaseRename(_ moves: [(from: URL, to: URL)]) throws {
        let fm = FileManager.default
        let sourceSet = Set(moves.map { $0.from.standardizedFileURL.path.precomposedStringWithCanonicalMapping.lowercased() })

        for move in moves {
            guard SystemIntegrationService.pathExistsNoFollow(move.from) else {
                throw WayfinderError.operationFailed("Cannot apply batch rename: \"\(move.from.lastPathComponent)\" is missing.")
            }
            let targetKey = move.to.standardizedFileURL.path.precomposedStringWithCanonicalMapping.lowercased()
            if !sourceSet.contains(targetKey) && SystemIntegrationService.pathExistsNoFollow(move.to) {
                throw WayfinderError.destinationConflict(move.to.lastPathComponent)
            }
        }

        let token = String(UUID().uuidString.prefix(8))
        var staged: [(from: URL, temp: URL, to: URL)] = []
        var completed: [(from: URL, temp: URL, to: URL)] = []

        do {
            for move in moves {
                let parent = move.from.deletingLastPathComponent().standardizedFileURL
                let temp = parent.appendingPathComponent(".__wf_undo_\(token)_\(UUID().uuidString.prefix(6))").standardizedFileURL
                try fm.moveItem(at: move.from, to: temp)
                staged.append((from: move.from, temp: temp, to: move.to))
            }
            for entry in staged {
                try fm.moveItem(at: entry.temp, to: entry.to)
                completed.append(entry)
            }
        } catch {
            for entry in completed.reversed() where SystemIntegrationService.pathExistsNoFollow(entry.to) {
                try? fm.moveItem(at: entry.to, to: entry.temp)
            }
            for entry in staged.reversed() where SystemIntegrationService.pathExistsNoFollow(entry.temp) {
                try? fm.moveItem(at: entry.temp, to: entry.from)
            }
            throw error
        }
    }

    /// 执行一次撤销并推入重做栈（仅在全部执行成功后出栈，失败时保留原记录不丢失）
    public func undo(using service: FileSystemService) throws -> String {
        lock.lock()
        defer { lock.unlock() }

        guard let action = undoEntries.last else {
            throw WayfinderError.nothingToUndo
        }
        let fm = FileManager.default
        let redoAction: ReversibleAction

        switch action {
        case .rename(let oldURL, let newURL):
            guard SystemIntegrationService.pathExistsNoFollow(newURL) else {
                throw WayfinderError.operationFailed("Cannot undo rename: \"\(newURL.lastPathComponent)\" was moved or modified externally.")
            }
            let isCaseOnly = oldURL.standardizedFileURL.path.precomposedStringWithCanonicalMapping.lowercased()
                == newURL.standardizedFileURL.path.precomposedStringWithCanonicalMapping.lowercased()
            if !isCaseOnly && SystemIntegrationService.pathExistsNoFollow(oldURL) {
                throw WayfinderError.destinationConflict(oldURL.lastPathComponent)
            }
            try fm.moveItem(at: newURL, to: oldURL)
            redoAction = .rename(oldURL: oldURL, newURL: newURL)

        case .batchRename(let pairs):
            let reverseMoves = pairs.map { (from: $0.newURL, to: $0.oldURL) }
            try Self.executeTwoPhaseRename(reverseMoves)
            redoAction = .batchRename(pairs: pairs)

        case .move(let pairs, let replaced):
            var restored: [(fromURL: URL, toURL: URL)] = []
            for pair in pairs.reversed() {
                if pair.fromURL.standardizedFileURL.path == pair.toURL.standardizedFileURL.path {
                    restored.append(pair)
                    continue
                }
                guard SystemIntegrationService.pathExistsNoFollow(pair.toURL) else {
                    throw WayfinderError.operationFailed("Cannot undo move: \"\(pair.toURL.lastPathComponent)\" was moved or deleted externally.")
                }
                let target = SystemIntegrationService.pathExistsNoFollow(pair.fromURL)
                    ? service.uniqueDestinationURL(for: pair.fromURL.lastPathComponent, in: pair.fromURL.deletingLastPathComponent())
                    : pair.fromURL
                try SystemIntegrationService.safeMoveItem(from: pair.toURL, to: target)
                restored.append((fromURL: target, toURL: pair.toURL))
            }
            // 若原移动覆盖替换了旧文件，撤销时把旧文件从废纸篓完整还原回原位
            var restoredReplaced: [(originalURL: URL, trashedURL: URL)] = []
            for rep in replaced.reversed() where SystemIntegrationService.pathExistsNoFollow(rep.trashedURL) {
                let target = SystemIntegrationService.pathExistsNoFollow(rep.originalURL)
                    ? service.uniqueDestinationURL(for: rep.originalURL.lastPathComponent, in: rep.originalURL.deletingLastPathComponent())
                    : rep.originalURL
                try fm.moveItem(at: rep.trashedURL, to: target)
                restoredReplaced.append((originalURL: target, trashedURL: rep.trashedURL))
            }
            redoAction = .move(pairs: restored.reversed(), replaced: restoredReplaced.reversed())

        case .copy(let createdURLs, let replaced):
            // 撤销复制：把新副本安全移入废纸篓，并还原被替换的旧文件
            var trashedPairs: [(originalURL: URL, trashedURL: URL)] = []
            for url in createdURLs where SystemIntegrationService.pathExistsNoFollow(url) {
                var resulting: NSURL?
                try fm.trashItem(at: url, resultingItemURL: &resulting)
                if let finalURL = resulting as URL? {
                    trashedPairs.append((originalURL: url, trashedURL: finalURL.standardizedFileURL))
                }
            }
            for rep in replaced.reversed() where SystemIntegrationService.pathExistsNoFollow(rep.trashedURL) {
                let target = SystemIntegrationService.pathExistsNoFollow(rep.originalURL)
                    ? service.uniqueDestinationURL(for: rep.originalURL.lastPathComponent, in: rep.originalURL.deletingLastPathComponent())
                    : rep.originalURL
                try fm.moveItem(at: rep.trashedURL, to: target)
            }
            redoAction = .restoreFromTrash(pairs: trashedPairs)

        case .trash(let pairs):
            var restoredPairs: [(originalURL: URL, trashedURL: URL)] = []
            for pair in pairs.reversed() where SystemIntegrationService.pathExistsNoFollow(pair.trashedURL) {
                let parent = pair.originalURL.deletingLastPathComponent()
                let target = SystemIntegrationService.pathExistsNoFollow(pair.originalURL)
                    ? service.uniqueDestinationURL(for: pair.originalURL.lastPathComponent, in: parent)
                    : pair.originalURL
                try fm.moveItem(at: pair.trashedURL, to: target)
                restoredPairs.append((originalURL: target, trashedURL: pair.trashedURL))
            }
            redoAction = .trash(pairs: restoredPairs.reversed())

        case .restoreFromTrash(let pairs):
            var trashedPairs: [(originalURL: URL, trashedURL: URL)] = []
            for pair in pairs where SystemIntegrationService.pathExistsNoFollow(pair.originalURL) {
                var resulting: NSURL?
                try fm.trashItem(at: pair.originalURL, resultingItemURL: &resulting)
                if let finalURL = resulting as URL? {
                    trashedPairs.append((originalURL: pair.originalURL, trashedURL: finalURL.standardizedFileURL))
                }
            }
            redoAction = .restoreFromTrash(pairs: trashedPairs)

        case .create(let createdURL):
            var resulting: NSURL?
            if SystemIntegrationService.pathExistsNoFollow(createdURL) {
                try fm.trashItem(at: createdURL, resultingItemURL: &resulting)
            }
            if let trashed = resulting as URL? {
                redoAction = .restoreFromTrash(pairs: [(originalURL: createdURL, trashedURL: trashed.standardizedFileURL)])
            } else {
                redoAction = .create(createdURL: createdURL)
            }
        }

        _ = undoEntries.popLast()
        redoEntries.append(redoAction)
        return action.displayTitle
    }

    /// 执行一次重做并推回撤销栈（仅在全部执行成功后出栈，失败时保留原记录不丢失）
    public func redo(using service: FileSystemService) throws -> String {
        lock.lock()
        defer { lock.unlock() }

        guard let action = redoEntries.last else {
            throw WayfinderError.nothingToRedo
        }
        let fm = FileManager.default
        let undoAction: ReversibleAction

        switch action {
        case .rename(let oldURL, let newURL):
            guard SystemIntegrationService.pathExistsNoFollow(oldURL) else {
                throw WayfinderError.operationFailed("Cannot redo rename: \"\(oldURL.lastPathComponent)\" is missing.")
            }
            let isCaseOnly = oldURL.standardizedFileURL.path.precomposedStringWithCanonicalMapping.lowercased()
                == newURL.standardizedFileURL.path.precomposedStringWithCanonicalMapping.lowercased()
            if !isCaseOnly && SystemIntegrationService.pathExistsNoFollow(newURL) {
                throw WayfinderError.destinationConflict(newURL.lastPathComponent)
            }
            try fm.moveItem(at: oldURL, to: newURL)
            undoAction = .rename(oldURL: oldURL, newURL: newURL)

        case .batchRename(let pairs):
            let forwardMoves = pairs.map { (from: $0.oldURL, to: $0.newURL) }
            try Self.executeTwoPhaseRename(forwardMoves)
            undoAction = .batchRename(pairs: pairs)

        case .move(let pairs, let replaced):
            var reTrashedReplaced: [(originalURL: URL, trashedURL: URL)] = []
            for rep in replaced where SystemIntegrationService.pathExistsNoFollow(rep.originalURL) {
                var resulting: NSURL?
                try fm.trashItem(at: rep.originalURL, resultingItemURL: &resulting)
                if let finalURL = resulting as URL? {
                    reTrashedReplaced.append((originalURL: rep.originalURL, trashedURL: finalURL.standardizedFileURL))
                }
            }
            var movedPairs: [(fromURL: URL, toURL: URL)] = []
            for pair in pairs {
                if pair.fromURL.standardizedFileURL.path == pair.toURL.standardizedFileURL.path {
                    movedPairs.append(pair)
                    continue
                }
                guard SystemIntegrationService.pathExistsNoFollow(pair.fromURL) else {
                    throw WayfinderError.operationFailed("Cannot redo move: \"\(pair.fromURL.lastPathComponent)\" is missing.")
                }
                let destParent = pair.toURL.deletingLastPathComponent()
                let target = SystemIntegrationService.pathExistsNoFollow(pair.toURL)
                    ? service.uniqueDestinationURL(for: pair.toURL.lastPathComponent, in: destParent)
                    : pair.toURL
                try SystemIntegrationService.safeMoveItem(from: pair.fromURL, to: target)
                movedPairs.append((fromURL: pair.fromURL, toURL: target))
            }
            undoAction = .move(pairs: movedPairs, replaced: reTrashedReplaced)

        case .trash(let pairs):
            // 重做「移入废纸篓」
            var trashedPairs: [(originalURL: URL, trashedURL: URL)] = []
            for pair in pairs where SystemIntegrationService.pathExistsNoFollow(pair.originalURL) {
                var resulting: NSURL?
                try fm.trashItem(at: pair.originalURL, resultingItemURL: &resulting)
                if let finalURL = resulting as URL? {
                    trashedPairs.append((originalURL: pair.originalURL, trashedURL: finalURL.standardizedFileURL))
                }
            }
            undoAction = .trash(pairs: trashedPairs)

        case .restoreFromTrash(let pairs):
            // 重做「从废纸篓恢复副本/新建项」
            var restoredURLs: [URL] = []
            for pair in pairs where SystemIntegrationService.pathExistsNoFollow(pair.trashedURL) {
                let target = SystemIntegrationService.pathExistsNoFollow(pair.originalURL)
                    ? service.uniqueDestinationURL(for: pair.originalURL.lastPathComponent, in: pair.originalURL.deletingLastPathComponent())
                    : pair.originalURL
                try fm.moveItem(at: pair.trashedURL, to: target)
                restoredURLs.append(target)
            }
            undoAction = .copy(createdURLs: restoredURLs)

        case .copy(let urls, let replaced):
            var trashedPairs: [(originalURL: URL, trashedURL: URL)] = []
            for url in urls where SystemIntegrationService.pathExistsNoFollow(url) {
                var resulting: NSURL?
                try fm.trashItem(at: url, resultingItemURL: &resulting)
                if let finalURL = resulting as URL? {
                    trashedPairs.append((originalURL: url, trashedURL: finalURL.standardizedFileURL))
                }
            }
            _ = replaced
            undoAction = .restoreFromTrash(pairs: trashedPairs)

        case .create(let url):
            try fm.createDirectory(at: url, withIntermediateDirectories: false)
            undoAction = .create(createdURL: url)
        }

        _ = redoEntries.popLast()
        undoEntries.append(undoAction)
        return action.displayTitle
    }
}
