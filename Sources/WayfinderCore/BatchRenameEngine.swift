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

/// 纯函数批量重命名计算与安全执行器
public enum BatchRenameEngine {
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

        // 先计算每条目标名称
        var proposedNames: [String] = []
        proposedNames.reserveCapacity(items.count)

        for (index, item) in items.enumerated() {
            let ext = (rule.preserveExtension && !item.isBrowsableFolder) ? item.fileExtension : ""
            var stem: String
            if !ext.isEmpty {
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
                let formatted = String(format: "%0*d", max(1, rule.sequenceDigits), seqNum)
                stem += rule.sequenceSeparator + formatted
            }

            let finalName = ext.isEmpty ? stem : "\(stem).\(ext)"
            proposedNames.append(finalName)
        }

        // 检查内部重名与非法字符冲突
        var seenLower: [String: Int] = [:]
        for name in proposedNames {
            seenLower[name.lowercased(), default: 0] += 1
        }

        let sourceLowerSet = Set(items.map { $0.name.lowercased() })
        let fm = FileManager.default

        return zip(items, proposedNames).map { item, proposed in
            var error: String? = regexError
            let trimmed = proposed.trimmingCharacters(in: .whitespacesAndNewlines)

            if error == nil {
                if trimmed.isEmpty {
                    error = "Empty name"
                } else if trimmed.contains("/") || trimmed.contains(":") {
                    error = "Contains invalid character"
                } else if (seenLower[proposed.lowercased()] ?? 0) > 1 {
                    error = "Duplicate target name"
                } else if proposed.lowercased() != item.name.lowercased() {
                    let dest = item.url.deletingLastPathComponent().appendingPathComponent(proposed)
                    if !sourceLowerSet.contains(proposed.lowercased()) && fm.fileExists(atPath: dest.path) {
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

    /// 两阶段安全批量重命名（借助临时唯一名避免 A->B、B->A 交换冲突），返回可撤销映射对
    public static func execute(previewItems: [BatchRenamePreviewItem]) throws -> [(oldURL: URL, newURL: URL)] {
        if let bad = previewItems.first(where: \.hasConflict) {
            throw WayfinderError.operationFailed(bad.errorMessage ?? "Batch rename conflict on \(bad.originalName)")
        }

        let changed = previewItems.filter(\.isChanged)
        guard !changed.isEmpty else { return [] }

        let fm = FileManager.default
        let token = UUID().uuidString.prefix(8)

        // 第一阶段：全部移到同目录临时唯一名
        var staged: [(originalURL: URL, tempURL: URL, finalURL: URL)] = []
        do {
            for item in changed {
                let parent = item.sourceURL.deletingLastPathComponent()
                let tempURL = parent.appendingPathComponent(".__wf_rename_\(token)_\(UUID().uuidString.prefix(6))")
                let finalURL = parent.appendingPathComponent(item.proposedName).standardizedFileURL
                try fm.moveItem(at: item.sourceURL, to: tempURL)
                staged.append((originalURL: item.sourceURL.standardizedFileURL, tempURL: tempURL, finalURL: finalURL))
            }

            // 第二阶段：移至最终名称
            var result: [(oldURL: URL, newURL: URL)] = []
            for entry in staged {
                try fm.moveItem(at: entry.tempURL, to: entry.finalURL)
                result.append((oldURL: entry.originalURL, newURL: entry.finalURL))
            }
            return result
        } catch {
            // 若中途失败，尽最大努力将已暂存项回滚到原路径
            for entry in staged where fm.fileExists(atPath: entry.tempURL.path) {
                try? fm.moveItem(at: entry.tempURL, to: entry.originalURL)
            }
            throw error
        }
    }
}
