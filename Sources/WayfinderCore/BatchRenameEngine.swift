// 批量重命名引擎：支持查找替换、正则表达式、前后缀、递增序号与大小写转换及冲突检测

import Foundation

/// 大小写转换规则
public enum RenameCaseTransform: String, CaseIterable, Sendable {
    case unchanged
    case lowercase
    case uppercase
    case capitalized

    public var displayTitle: String {
        switch self {
        case .unchanged: return "Unchanged"
        case .lowercase: return "lowercase"
        case .uppercase: return "UPPERCASE"
        case .capitalized: return "Title Case"
        }
    }
}

/// 批量重命名配置
public struct BatchRenameRule: Equatable, Sendable {
    public var findText: String = ""
    public var replaceText: String = ""
    public var useRegex: Bool = false
    public var caseSensitive: Bool = false
    public var prefix: String = ""
    public var suffix: String = ""
    public var addSequenceNumber: Bool = false
    public var sequenceStart: Int = 1
    public var sequenceDigits: Int = 3
    public var sequenceSeparator: String = "_"
    public var caseTransform: RenameCaseTransform = .unchanged
    public var preserveExtension: Bool = true

    public init() {}
}

/// 单条批量重命名预览项
public struct BatchRenamePreviewItem: Identifiable, Equatable, Sendable {
    public let id: FileID
    public let sourceURL: URL
    public let originalName: String
    public let proposedName: String
    public let hasConflict: Bool
    public let errorMessage: String?

    public var isChanged: Bool {
        originalName != proposedName
    }
}

/// 批量重命名中途失败但有部分已落地时的错误（携带已完成映射，确保上层仍可记录进撤销栈）
public struct BatchRenamePartialError: LocalizedError, Sendable {
    public let completedPairs: [(oldURL: URL, newURL: URL)]
    public let underlyingError: Error

    public var errorDescription: String? {
        if completedPairs.isEmpty {
            return underlyingError.localizedDescription
        }
        return "\(underlyingError.localizedDescription) (\(completedPairs.count) renamed item(s) kept and recorded for Undo)"
    }
}

/// 批量重命名崩溃恢复事务日志条目
private struct BatchRenameJournalEntry: Codable {
    let originalPath: String
    let tempPath: String
    let finalPath: String
}

private struct BatchRenameJournal: Codable {
    let token: String
    let createdAt: Date
    let entries: [BatchRenameJournalEntry]
}

/// 纯函数批量重命名计算与事务安全执行器
public enum BatchRenameEngine {
    public static func defaultJournalDirectory() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return appSupport.appendingPathComponent("Wayfinder/Journals", isDirectory: true)
    }

    private static func normalizedKey(parentPath: String, name: String) -> String {
        let parentNorm = parentPath.precomposedStringWithCanonicalMapping.lowercased()
        let nameNorm = name.precomposedStringWithCanonicalMapping.lowercased()
        return parentNorm + "\u{0000}" + nameNorm
    }

    public static func preview(items: [FileItem], rule: BatchRenameRule) -> [BatchRenamePreviewItem] {
        var regex: NSRegularExpression?
        var regexError: String?

        if rule.useRegex && !rule.findText.isEmpty {
            let options: NSRegularExpression.Options = rule.caseSensitive ? [] : [.caseInsensitive]
            do {
                regex = try NSRegularExpression(pattern: rule.findText, options: options)
            } catch {
                regexError = "Invalid regex: \(error.localizedDescription)"
            }
        }

        // 先计算每条目标名称（从 item.name 提取原始大小写扩展名，避免静默把 .JPG 改成 .jpg）
        var proposedNames: [String] = []
        proposedNames.reserveCapacity(items.count)

        for (index, item) in items.enumerated() {
            let originalExt = (rule.preserveExtension && !item.isBrowsableFolder)
                ? (item.name as NSString).pathExtension
                : ""
            var stem: String
            if !originalExt.isEmpty {
                stem = (item.name as NSString).deletingPathExtension
            } else {
                stem = item.name
            }

            if !rule.findText.isEmpty {
                if let regex {
                    let range = NSRange(stem.startIndex..<stem.endIndex, in: stem)
                    stem = regex.stringByReplacingMatches(
                        in: stem,
                        options: [],
                        range: range,
                        withTemplate: rule.replaceText
                    )
                } else if !rule.useRegex {
                    let opts: String.CompareOptions = rule.caseSensitive ? [] : [.caseInsensitive]
                    stem = stem.replacingOccurrences(of: rule.findText, with: rule.replaceText, options: opts)
                }
            }

            switch rule.caseTransform {
            case .unchanged: break
            case .lowercase: stem = stem.lowercased()
            case .uppercase: stem = stem.uppercased()
            case .capitalized: stem = stem.localizedCapitalized
            }

            stem = rule.prefix + stem + rule.suffix

            if rule.addSequenceNumber {
                let seqNum = rule.sequenceStart + index
                let formatted = String(format: "%0*ld", max(1, rule.sequenceDigits), CLong(seqNum))
                stem += rule.sequenceSeparator + formatted
            }

            let finalName = originalExt.isEmpty ? stem : "\(stem).\(originalExt)"
            proposedNames.append(finalName)
        }

        // 按父目录分桶检测内部重名（解决搜索结果/展开树跨目录同名误报）并做 NFC 归一化
        var seenPerParent: [String: Int] = [:]
        var sourceKeysPerParent: Set<String> = []
        for (item, proposed) in zip(items, proposedNames) {
            let parentPath = item.url.deletingLastPathComponent().standardizedFileURL.path
            seenPerParent[normalizedKey(parentPath: parentPath, name: proposed), default: 0] += 1
            sourceKeysPerParent.insert(normalizedKey(parentPath: parentPath, name: item.name))
        }

        return zip(items, proposedNames).map { item, proposed in
            var error: String? = regexError
            let trimmed = proposed.trimmingCharacters(in: .whitespacesAndNewlines)
            let parentURL = item.url.deletingLastPathComponent().standardizedFileURL
            let proposedKey = normalizedKey(parentPath: parentURL.path, name: proposed)
            let originalKey = normalizedKey(parentPath: parentURL.path, name: item.name)

            if error == nil {
                if trimmed.isEmpty {
                    error = "Empty name"
                } else if trimmed == "." || trimmed == ".." {
                    error = "Reserved filename"
                } else if trimmed.contains("/") || trimmed.contains(":") || trimmed.contains("\0") {
                    error = "Contains invalid character"
                } else if trimmed.utf8.count > 255 {
                    error = "Filename exceeds 255 bytes"
                } else if (seenPerParent[proposedKey] ?? 0) > 1 {
                    error = "Duplicate target name"
                } else if proposedKey != originalKey {
                    let dest = parentURL.appendingPathComponent(proposed)
                    if !sourceKeysPerParent.contains(proposedKey) && SystemIntegrationService.pathExistsNoFollow(dest) {
                        error = "Already exists on disk"
                    }
                }
            }

            return BatchRenamePreviewItem(
                id: item.id,
                sourceURL: item.url,
                originalName: item.name,
                proposedName: proposed,
                hasConflict: error != nil,
                errorMessage: error
            )
        }
    }

    /// 两阶段事务安全批量重命名：
    /// 1. 写入持久化 JSON 事务日志（记录 original → temp → final），支持崩溃/断电重启后自动恢复
    /// 2. 第一阶段移到临时唯一名，第二阶段移到最终名；任一阶段失败均优先完整回滚（含已进入最终名的项）
    /// 3. 若极少数情况下回滚本身部分受阻，抛出 `BatchRenamePartialError` 保留已完成映射给撤销栈
    public static func execute(
        previewItems: [BatchRenamePreviewItem],
        journalDirectory: URL? = nil,
        moveOperation: ((URL, URL) throws -> Void)? = nil
    ) throws -> [(oldURL: URL, newURL: URL)] {
        if let bad = previewItems.first(where: \.hasConflict) {
            throw WayfinderError.operationFailed(bad.errorMessage ?? "Batch rename conflict on \(bad.originalName)")
        }

        let changed = previewItems.filter(\.isChanged)
        guard !changed.isEmpty else { return [] }

        let fm = FileManager.default
        let moveFn: (URL, URL) throws -> Void = moveOperation ?? { src, dst in
            try fm.moveItem(at: src, to: dst)
        }
        let token = String(UUID().uuidString.prefix(8))

        let plan: [(originalURL: URL, tempURL: URL, finalURL: URL)] = changed.map { item in
            let parent = item.sourceURL.deletingLastPathComponent().standardizedFileURL
            let tempURL = parent.appendingPathComponent(".__wf_rename_\(token)_\(UUID().uuidString.prefix(6))").standardizedFileURL
            let finalURL = parent.appendingPathComponent(item.proposedName).standardizedFileURL
            return (originalURL: item.sourceURL.standardizedFileURL, tempURL: tempURL, finalURL: finalURL)
        }

        // 写事务日志以便崩溃后恢复
        let journalDir = journalDirectory ?? defaultJournalDirectory()
        let journalFile = journalDir.appendingPathComponent("batch_rename_\(token).json")
        do {
            try fm.createDirectory(at: journalDir, withIntermediateDirectories: true)
            let journal = BatchRenameJournal(
                token: token,
                createdAt: Date(),
                entries: plan.map {
                    BatchRenameJournalEntry(
                        originalPath: $0.originalURL.path,
                        tempPath: $0.tempURL.path,
                        finalPath: $0.finalURL.path
                    )
                }
            )
            let data = try JSONEncoder().encode(journal)
            try data.write(to: journalFile, options: .atomic)
        } catch {
            // 日志目录不可写时仍允许继续执行，但尽量保证可写
        }

        var staged: [(originalURL: URL, tempURL: URL, finalURL: URL)] = []
        var completed: [(originalURL: URL, tempURL: URL, finalURL: URL)] = []

        do {
            // 第一阶段：全部移到同目录临时唯一名
            for entry in plan {
                try moveFn(entry.originalURL, entry.tempURL)
                staged.append(entry)
            }

            // 第二阶段：移至最终名称
            for entry in staged {
                try moveFn(entry.tempURL, entry.finalURL)
                completed.append(entry)
            }

            try? fm.removeItem(at: journalFile)
            return completed.map { (oldURL: $0.originalURL, newURL: $0.finalURL) }
        } catch {
            // 尝试完整回滚：先将已进入 finalURL 的项退回 tempURL，再将全部 tempURL 退回 originalURL
            var remainingCompleted: [(oldURL: URL, newURL: URL)] = []
            for entry in completed.reversed() {
                if SystemIntegrationService.pathExistsNoFollow(entry.finalURL) {
                    do {
                        try fm.moveItem(at: entry.finalURL, to: entry.tempURL)
                    } catch {
                        remainingCompleted.append((oldURL: entry.originalURL, newURL: entry.finalURL))
                    }
                }
            }

            var anyTempLeft = false
            for entry in staged.reversed() {
                if SystemIntegrationService.pathExistsNoFollow(entry.tempURL) {
                    do {
                        try fm.moveItem(at: entry.tempURL, to: entry.originalURL)
                    } catch {
                        anyTempLeft = true
                    }
                }
            }

            if !anyTempLeft {
                try? fm.removeItem(at: journalFile)
            }

            if !remainingCompleted.isEmpty {
                throw BatchRenamePartialError(
                    completedPairs: remainingCompleted.reversed(),
                    underlyingError: error
                )
            }
            throw error
        }
    }

    /// 启动时检测并恢复上次崩溃/断电遗留的批量重命名临时文件（`.__wf_rename_*`），返回恢复的文件数量
    @discardableResult
    public static func recoverPendingJournals(in journalDirectory: URL? = nil) -> Int {
        let fm = FileManager.default
        let dir = journalDirectory ?? defaultJournalDirectory()
        guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return 0
        }

        var restoredCount = 0
        for file in files where file.pathExtension == "json" && file.lastPathComponent.hasPrefix("batch_rename_") {
            guard let data = try? Data(contentsOf: file),
                  let journal = try? JSONDecoder().decode(BatchRenameJournal.self, from: data) else {
                continue
            }

            var allClean = true
            for entry in journal.entries.reversed() {
                let tempURL = URL(fileURLWithPath: entry.tempPath)
                let origURL = URL(fileURLWithPath: entry.originalPath)
                if SystemIntegrationService.pathExistsNoFollow(tempURL) {
                    if !SystemIntegrationService.pathExistsNoFollow(origURL) {
                        do {
                            try fm.moveItem(at: tempURL, to: origURL)
                            restoredCount += 1
                        } catch {
                            allClean = false
                        }
                    } else {
                        allClean = false
                    }
                }
            }

            if allClean {
                try? fm.removeItem(at: file)
            }
        }
        return restoredCount
    }
}
