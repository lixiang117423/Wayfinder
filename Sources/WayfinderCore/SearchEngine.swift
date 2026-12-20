// 类 Raycast 搜索引擎：多词模糊匹配打分、最近修改加权、fd 极速递归搜索、全盘/目录 Spotlight 聚焦搜索与 Raycast 检测

import Foundation

/// Raycast 风格的多词模糊匹配与相关性评分器
public enum FuzzySearchScorer {
    /// 计算单个文件名/路径对查询串的相关性得分；不匹配时返回 nil
    public static func score(
        itemName: String,
        relativePath: String? = nil,
        modificationDate: Date? = nil,
        query: String,
        now: Date = Date()
    ) -> Double? {
        let tokens = query
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: \.isWhitespace)
            .map { String($0).lowercased() }
        guard !tokens.isEmpty else { return 0 }

        let lowerName = itemName.lowercased()
        let stem = (itemName as NSString).deletingPathExtension.lowercased()
        let lowerPath = (relativePath ?? "").lowercased()

        var totalScore: Double = 0

        for token in tokens {
            if let nameScore = matchSingleToken(token, in: lowerName, stem: stem) {
                totalScore += nameScore
            } else if !lowerPath.isEmpty, let pathScore = matchSingleToken(token, in: lowerPath, stem: lowerPath) {
                // 命中路径而非文件名时给予较低权重
                totalScore += pathScore * 0.45
            } else {
                return nil
            }
        }

        // 多词整体前缀或完整匹配加分
        let joined = tokens.joined(separator: " ")
        if lowerName == joined || stem == joined {
            totalScore += 500
        } else if lowerName.hasPrefix(joined) {
            totalScore += 220
        }

        // 最近修改时间加权（贴合 Raycast 常用/最近文件靠前体验）
        if let mtime = modificationDate {
            let age = max(0, now.timeIntervalSince(mtime))
            if age < 86_400 {
                totalScore += 120
            } else if age < 86_400 * 7 {
                totalScore += 75
            } else if age < 86_400 * 30 {
                totalScore += 35
            } else if age < 86_400 * 365 {
                totalScore += 10
            }
        }

        // 更短的文件名微弱优先（避免冗长路径压过主文件）
        totalScore -= Double(min(lowerName.count, 80)) * 0.25
        return totalScore
    }

    /// 对结果列表按类 Raycast 相关性从高到低排序
    public static func rank(items: [FileItem], query: String, now: Date = Date()) -> [FileItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return items }

        let scored: [(item: FileItem, score: Double)] = items.compactMap { item in
            guard let s = score(
                itemName: item.name,
                relativePath: item.relativeSubpath,
                modificationDate: item.modificationDate,
                query: trimmed,
                now: now
            ) else { return nil }
            return (item: item, score: s)
        }

        return scored
            .sorted { lhs, rhs in
                if lhs.score != rhs.score {
                    return lhs.score > rhs.score
                }
                return lhs.item.name.localizedStandardCompare(rhs.item.name) == .orderedAscending
            }
            .map(\.item)
    }

    private static func matchSingleToken(_ token: String, in target: String, stem: String) -> Double? {
        if target == token || stem == token {
            return 1000
        }
        if target.hasPrefix(token) {
            return 650
        }
        if let range = target.range(of: token) {
            let offset = target.distance(from: target.startIndex, to: range.lowerBound)
            let isBoundary: Bool
            if offset == 0 {
                isBoundary = true
            } else {
                let prevIdx = target.index(before: range.lowerBound)
                let prevChar = target[prevIdx]
                isBoundary = prevChar == "_" || prevChar == "-" || prevChar == " " || prevChar == "." || prevChar == "/"
            }
            return (isBoundary ? 460 : 320) - Double(min(offset, 40)) * 2.0
        }

        // 模糊有序子序列匹配（如 "wf" 命中 "Wayfinder"，"srna" 命中 "soybean_rna"）
        var searchIdx = target.startIndex
        var firstMatchOffset: Int?
        var lastMatchOffset = 0
        var boundaryHits = 0
        var currentOffset = 0

        for ch in token {
            var found = false
            while searchIdx < target.endIndex {
                let candidate = target[searchIdx]
                if candidate == ch {
                    if firstMatchOffset == nil { firstMatchOffset = currentOffset }
                    if currentOffset == 0 {
                        boundaryHits += 1
                    } else {
                        let prev = target[target.index(before: searchIdx)]
                        if prev == "_" || prev == "-" || prev == " " || prev == "." || prev == "/" {
                            boundaryHits += 1
                        }
                    }
                    lastMatchOffset = currentOffset
                    searchIdx = target.index(after: searchIdx)
                    currentOffset += 1
                    found = true
                    break
                }
                searchIdx = target.index(after: searchIdx)
                currentOffset += 1
            }
            if !found { return nil }
        }

        let span = max(1, lastMatchOffset - (firstMatchOffset ?? 0) + 1)
        let compactnessBonus = Double(token.count) / Double(span) * 80.0
        return 140.0 + compactnessBonus + Double(boundaryHits) * 28.0
    }
}

/// 统一多后端搜索引擎（fd 极速递归 + Spotlight 目录/全盘多词模糊聚焦 + Raycast 协同）
public enum SearchEngine {
    /// 查找本机已安装的 fd 可执行文件（优先显式 Homebrew/系统路径，同时兼容 PATH 中的自定义安装）
    public static func fdExecutablePath() -> String? {
        var candidates = [
            "/opt/homebrew/bin/fd",
            "/usr/local/bin/fd",
            "/opt/local/bin/fd",
            "/usr/bin/fd"
        ]
        if let pathEnv = ProcessInfo.processInfo.environment["PATH"] {
            for dir in pathEnv.split(separator: ":") {
                let candidate = String(dir) + "/fd"
                if !candidates.contains(candidate) {
                    candidates.append(candidate)
                }
            }
        }
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// 检测是否安装 Raycast
    public static func isRaycastInstalled() -> Bool {
        let paths = [
            "/Applications/Raycast.app",
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/Raycast.app").path
        ]
        return paths.contains { FileManager.default.fileExists(atPath: $0) }
    }

    /// 构造官方 Raycast 文件搜索 Deeplink URL
    public static func raycastFileSearchURL(query: String) -> URL? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var components = URLComponents()
        components.scheme = "raycast"
        components.host = "extensions"
        components.path = "/raycast/file-search/search-files"
        if !trimmed.isEmpty {
            components.queryItems = [URLQueryItem(name: "fallbackText", value: trimmed)]
        }
        return components.url
    }

    /// 当前子目录搜索后端说明（用于设置页透明度展示）
    public static func activeSubfolderBackendDescription() -> String {
        if let fdPath = fdExecutablePath() {
            return "fd (\(fdPath))"
        }
        return "Native Swift Fallback"
    }

    /// 极速子目录搜索：优先使用 fd（支持模糊正则与大目录极速遍历），缺失时自动回退原生 enumerator
    public static func fastSubfolderSearch(
        in rootURL: URL,
        query: String,
        showHidden: Bool,
        maxResults: Int = 400,
        preferFD: Bool = true,
        service: FileSystemService = .shared
    ) async -> [FileItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        if preferFD, let fdPath = fdExecutablePath() {
            let fdHits = await runFDSearch(
                fdPath: fdPath,
                in: rootURL,
                query: trimmed,
                showHidden: showHidden,
                maxResults: maxResults,
                service: service
            )
            return FuzzySearchScorer.rank(items: fdHits, query: trimmed)
        }

        // 无 fd 时回退原生递归搜索 + 模糊打分
        let fallbackHits = await fallbackFuzzyRecursiveSearch(
            in: rootURL,
            query: trimmed,
            showHidden: showHidden,
            maxResults: maxResults,
            service: service
        )
        return FuzzySearchScorer.rank(items: fallbackHits, query: trimmed)
    }

    /// Spotlight 聚焦搜索（支持当前目录或全盘整个 Mac，多词与缩写模糊回退 + 类 Raycast 智能排序）
    public static func spotlightSearch(
        in directoryURL: URL?,
        query: String,
        maxResults: Int = 350,
        service: FileSystemService = .shared
    ) async -> [FileItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let tokens = trimmed
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
        guard !tokens.isEmpty else { return [] }

        // 第一轮：多词子串精准聚焦查询（kMDItemFSName == '*tok1*'cd && kMDItemFSName == '*tok2*'cd）
        let exactPredicate = tokens
            .map { "kMDItemFSName == '*\(escapeSpotlightValue($0))*'cd" }
            .joined(separator: " && ")

        var paths = await runMdfind(in: directoryURL, predicate: exactPredicate, limit: maxResults * 2)

        // 第二轮：如果结果较少且像缩写（如 "wf" 找 "Wayfinder"），补充字符通配模糊查询（*w*f*）
        if paths.count < 15 && !Task.isCancelled {
            let fuzzyPredicate = tokens
                .map { token -> String in
                    let chars = token.map { escapeSpotlightValue(String($0)) }.joined(separator: "*")
                    return "kMDItemFSName == '*\(chars)*'cd"
                }
                .joined(separator: " && ")
            if fuzzyPredicate != exactPredicate {
                let fuzzyPaths = await runMdfind(in: directoryURL, predicate: fuzzyPredicate, limit: maxResults)
                var seen = Set(paths)
                for p in fuzzyPaths where !seen.contains(p) {
                    seen.insert(p)
                    paths.append(p)
                }
            }
        }

        guard !Task.isCancelled else { return [] }

        let rootPath = directoryURL?.standardizedFileURL.path
        let rootPrefix = rootPath.map { $0.hasSuffix("/") ? $0 : $0 + "/" }
        let homePath = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path

        var items: [FileItem] = []
        items.reserveCapacity(min(paths.count, maxResults))

        for path in paths {
            if Task.isCancelled || items.count >= maxResults { break }
            // 全盘搜索跳过系统库噪音目录（如 ~/Library/Caches）
            if directoryURL == nil && (path.contains("/Library/Caches/") || path.contains("/.git/objects/")) {
                continue
            }
            guard FileManager.default.fileExists(atPath: path) else { continue }
            let url = URL(fileURLWithPath: path).standardizedFileURL
            let displaySubpath: String
            if let rootPrefix, path.hasPrefix(rootPrefix) {
                let rel = String(path.dropFirst(rootPrefix.count))
                let parentRel = (rel as NSString).deletingLastPathComponent
                displaySubpath = parentRel.isEmpty ? "." : parentRel
            } else {
                let parentPath = url.deletingLastPathComponent().path
                displaySubpath = parentPath.hasPrefix(homePath)
                    ? "~" + String(parentPath.dropFirst(homePath.count))
                    : parentPath
            }
            items.append(service.makeFileItem(at: url, relativeSubpath: displaySubpath))
        }

        return FuzzySearchScorer.rank(items: items, query: trimmed)
    }

    // MARK: - 底层进程执行器（支持 Swift Task 取消时自动终止子进程）

    private static func runFDSearch(
        fdPath: String,
        in rootURL: URL,
        query: String,
        showHidden: Bool,
        maxResults: Int,
        service: FileSystemService
    ) async -> [FileItem] {
        let tokens = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let firstToken = tokens.first else { return [] }

        // 构造单字符模糊正则（支持缩写匹配）
        let fuzzyPattern = firstToken
            .map { NSRegularExpression.escapedPattern(for: String($0)) }
            .joined(separator: ".*")

        let rootPath = rootURL.standardizedFileURL.path
        let rootPrefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"

        let process = Process()
        process.executableURL = URL(fileURLWithPath: fdPath)
        var args: [String] = [
            "--ignore-case",
            "--no-ignore-vcs",
            "--max-results", String(maxResults * 2),
            "--color", "never"
        ]
        if showHidden {
            args.append("--hidden")
        }
        args.append(contentsOf: [fuzzyPattern, rootPath])
        process.arguments = args

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()

        return await withTaskCancellationHandler {
            await Task.detached(priority: .userInitiated) {
                do {
                    try process.run()
                } catch {
                    return []
                }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                guard !Task.isCancelled,
                      let text = String(data: data, encoding: .utf8) else { return [] }

                var results: [FileItem] = []
                for line in text.split(separator: "\n") {
                    if Task.isCancelled || results.count >= maxResults { break }
                    let path = String(line)
                    let url = URL(fileURLWithPath: path).standardizedFileURL
                    let rel = path.hasPrefix(rootPrefix)
                        ? String(path.dropFirst(rootPrefix.count))
                        : url.lastPathComponent
                    let parentRel = (rel as NSString).deletingLastPathComponent
                    let displayRel = parentRel.isEmpty ? "." : parentRel

                    // 多词进一步校验（全部词必须命中文件名或相对路径）
                    if FuzzySearchScorer.score(itemName: url.lastPathComponent, relativePath: displayRel, query: query) != nil {
                        results.append(service.makeFileItem(at: url, relativeSubpath: displayRel))
                    }
                }
                return results
            }.value
        } onCancel: {
            if process.isRunning {
                process.terminate()
            }
        }
    }

    private static func runMdfind(in directoryURL: URL?, predicate: String, limit: Int) async -> [String] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        var args: [String] = []
        if let dir = directoryURL?.standardizedFileURL {
            args.append(contentsOf: ["-onlyin", dir.path])
        }
        args.append(predicate)
        process.arguments = args

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()

        return await withTaskCancellationHandler {
            await Task.detached(priority: .userInitiated) {
                do {
                    try process.run()
                } catch {
                    return []
                }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                guard !Task.isCancelled,
                      let text = String(data: data, encoding: .utf8) else { return [] }

                var out: [String] = []
                out.reserveCapacity(min(limit, 512))
                for line in text.split(separator: "\n") {
                    if Task.isCancelled || out.count >= limit { break }
                    out.append(String(line))
                }
                return out
            }.value
        } onCancel: {
            if process.isRunning {
                process.terminate()
            }
        }
    }

    private static func fallbackFuzzyRecursiveSearch(
        in rootURL: URL,
        query: String,
        showHidden: Bool,
        maxResults: Int,
        service: FileSystemService
    ) async -> [FileItem] {
        let rootPath = rootURL.standardizedFileURL.path
        let rootPrefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"

        return await Task.detached(priority: .userInitiated) {
            var matches: [FileItem] = []
            let options: FileManager.DirectoryEnumerationOptions = showHidden
                ? [.skipsPackageDescendants]
                : [.skipsHiddenFiles, .skipsPackageDescendants]
            guard let enumerator = FileManager.default.enumerator(
                at: rootURL.standardizedFileURL,
                includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
                options: options
            ) else { return [] }

            while let next = enumerator.nextObject() as? URL {
                if Task.isCancelled || matches.count >= maxResults { break }
                let fullPath = next.standardizedFileURL.path
                let rel = fullPath.hasPrefix(rootPrefix) ? String(fullPath.dropFirst(rootPrefix.count)) : next.lastPathComponent
                let parentRel = (rel as NSString).deletingLastPathComponent
                let displayRel = parentRel.isEmpty ? "." : parentRel
                if FuzzySearchScorer.score(itemName: next.lastPathComponent, relativePath: displayRel, query: query) != nil {
                    matches.append(service.makeFileItem(at: next, relativeSubpath: displayRel))
                }
            }
            return matches
        }.value
    }

    private static func escapeSpotlightValue(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "*", with: "\\*")
    }
}
