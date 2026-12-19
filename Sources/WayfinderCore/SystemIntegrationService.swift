// 系统深度集成服务：APFS clone 复制、安全跨卷移动、压缩解压、Spotlight 搜索、Finder 标签读写与路径自动补全

import CryptoKit
import Darwin
import Foundation

/// 系统级高级文件与 macOS 集成能力
public enum SystemIntegrationService {
    /// 使用 copyfile(3) + COPYFILE_CLONE 在 APFS 同卷实现秒级写时复制（跨卷自动回退全量拷贝）
    public static func cloneOrCopyItem(from source: URL, to destination: URL) throws {
        let srcPath = source.standardizedFileURL.path
        let dstPath = destination.standardizedFileURL.path
        let flags = copyfile_flags_t(COPYFILE_ALL | COPYFILE_RECURSIVE | COPYFILE_CLONE)
        let rc = copyfile(srcPath, dstPath, nil, flags)
        if rc != 0 {
            // 若底层 copyfile 因特殊文件系统失败，回退至标准 FileManager.copyItem
            try FileManager.default.copyItem(at: source, to: destination)
        }
    }

    /// 跨卷安全移动：同卷原子 rename；跨卷先复制并执行严格完整性校验（大小 + mtime + 递归目录项数/字节数，可选 SHA-256），
    /// 任何校验失败均立即中止且绝不删除源文件
    public static func safeMoveItem(
        from source: URL,
        to destination: URL,
        verificationMode: CrossVolumeVerificationMode = .standard
    ) throws {
        let src = source.standardizedFileURL
        let dst = destination.standardizedFileURL

        let srcDev = deviceID(of: src)
        let dstParentDev = deviceID(of: dst.deletingLastPathComponent())

        if let s = srcDev, let d = dstParentDev, s == d {
            try FileManager.default.moveItem(at: src, to: dst)
            return
        }

        // 跨卷路径：先复制，再做完整内容校验，校验全部通过后才移除源文件
        try cloneOrCopyItem(from: src, to: dst)
        try verifyCopyIntegrity(source: src, destination: dst, mode: verificationMode)
        try FileManager.default.removeItem(at: src)
    }

    /// 校验复制结果完整性：普通文件核对存在性、字节数、修改时间容差（2 秒适配 SMB/FAT 精度）及可选流式 SHA-256；
    /// 目录核对递归条目数、总字节数及可选逐文件 SHA-256
    public static func verifyCopyIntegrity(
        source: URL,
        destination: URL,
        mode: CrossVolumeVerificationMode = .standard
    ) throws {
        let fm = FileManager.default
        let src = source.standardizedFileURL
        let dst = destination.standardizedFileURL

        guard fm.fileExists(atPath: dst.path) else {
            throw WayfinderError.operationFailed("Cross-volume verification failed: target missing; source kept intact.")
        }

        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        let srcVals = try src.resourceValues(forKeys: keys)
        let dstVals = try dst.resourceValues(forKeys: keys)

        if srcVals.isSymbolicLink == true {
            guard dstVals.isSymbolicLink == true else {
                throw WayfinderError.operationFailed("Cross-volume verification failed: symlink type mismatch; source kept intact.")
            }
            return
        }

        if srcVals.isRegularFile == true {
            guard dstVals.isRegularFile == true else {
                throw WayfinderError.operationFailed("Cross-volume verification failed: expected file at destination; source kept intact.")
            }
            if let sSize = srcVals.fileSize, let dSize = dstVals.fileSize, sSize != dSize {
                throw WayfinderError.operationFailed("Cross-volume size mismatch (\(sSize) vs \(dSize)); source kept intact.")
            }
            if let sDate = srcVals.contentModificationDate,
               let dDate = dstVals.contentModificationDate,
               abs(sDate.timeIntervalSince(dDate)) > 2.0 {
                throw WayfinderError.operationFailed("Cross-volume modification time mismatch; source kept intact.")
            }
            if mode == .strictSHA256 {
                let sHash = try streamingSHA256(of: src)
                let dHash = try streamingSHA256(of: dst)
                guard sHash == dHash else {
                    throw WayfinderError.operationFailed("Cross-volume SHA-256 mismatch; source kept intact.")
                }
            }
            return
        }

        if srcVals.isDirectory == true {
            guard dstVals.isDirectory == true else {
                throw WayfinderError.operationFailed("Cross-volume verification failed: expected directory at destination; source kept intact.")
            }
            let srcSummary = try recursiveDirectoryDigestSummary(at: src, computeHashes: mode == .strictSHA256)
            let dstSummary = try recursiveDirectoryDigestSummary(at: dst, computeHashes: mode == .strictSHA256)
            guard srcSummary.fileCount == dstSummary.fileCount,
                  srcSummary.totalBytes == dstSummary.totalBytes else {
                throw WayfinderError.operationFailed(
                    "Cross-volume directory verification failed (\(srcSummary.fileCount) files / \(srcSummary.totalBytes) B vs \(dstSummary.fileCount) files / \(dstSummary.totalBytes) B); source kept intact."
                )
            }
            if mode == .strictSHA256 && srcSummary.fileHashes != dstSummary.fileHashes {
                throw WayfinderError.operationFailed("Cross-volume directory SHA-256 mismatch; source kept intact.")
            }
        }
    }

    private struct DirectorySummary {
        let fileCount: Int
        let totalBytes: Int64
        let fileHashes: [String: String]
    }

    private static func recursiveDirectoryDigestSummary(at root: URL, computeHashes: Bool) throws -> DirectorySummary {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey],
            options: []
        ) else {
            throw WayfinderError.operationFailed("Unable to enumerate directory for verification: \(root.path)")
        }
        let rootPrefix = root.standardizedFileURL.path.hasSuffix("/")
            ? root.standardizedFileURL.path
            : root.standardizedFileURL.path + "/"
        var fileCount = 0
        var totalBytes: Int64 = 0
        var hashes: [String: String] = [:]

        for case let itemURL as URL in enumerator {
            let vals = try? itemURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            if vals?.isRegularFile == true && vals?.isSymbolicLink != true {
                fileCount += 1
                totalBytes += Int64(vals?.fileSize ?? 0)
                if computeHashes {
                    let stdPath = itemURL.standardizedFileURL.path
                    let rel = stdPath.hasPrefix(rootPrefix) ? String(stdPath.dropFirst(rootPrefix.count)) : itemURL.lastPathComponent
                    hashes[rel] = try streamingSHA256(of: itemURL)
                }
            }
        }
        return DirectorySummary(fileCount: fileCount, totalBytes: totalBytes, fileHashes: hashes)
    }

    /// 流式计算单文件 SHA-256（固定 1 MB 分块，适合大文件与跨卷 NAS 校验）
    public static func streamingSHA256(of fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 1_048_576) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// 启动崩溃保护：若上次以 NSFileViewer 接管状态启动异常中止，自动恢复系统原生访达防止“在访达中显示”全局失效
    @discardableResult
    public static func recoverFileViewerIfPreviousLaunchFailed(bundleIdentifier: String = "com.lixiang.wayfinder") -> Bool {
        let key = "wayfinder.launchInProgress"
        let defaults = UserDefaults.standard
        let previousFailed = defaults.bool(forKey: key)
        defaults.set(true, forKey: key)
        defaults.synchronize()

        if previousFailed && currentDefaultFileViewer() == bundleIdentifier {
            try? setDefaultFileViewer(bundleIdentifier: nil)
            return true
        }
        return false
    }

    /// 标记应用已完成启动，清除崩溃保护哨兵
    public static func markLaunchCompleted() {
        UserDefaults.standard.set(false, forKey: "wayfinder.launchInProgress")
    }

    /// 读取设备号
    public static func deviceID(of url: URL) -> UInt64? {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return nil }
        return UInt64(bitPattern: Int64(st.st_dev))
    }

    /// 路径编辑框 Tab 自动补全（返回共同前缀与候选子目录列表）
    public static func autocompletePath(_ rawInput: String) -> (completed: String, suggestions: [String]) {
        let expanded: String
        let usedTilde = rawInput.hasPrefix("~")
        let homePath = FileManager.default.homeDirectoryForCurrentUser.path
        if rawInput == "~" {
            expanded = homePath + "/"
        } else if rawInput.hasPrefix("~/") {
            expanded = homePath + String(rawInput.dropFirst(1))
        } else {
            expanded = rawInput
        }

        guard expanded.hasPrefix("/") else {
            return (rawInput, [])
        }

        let ns = expanded as NSString
        let parentDir: String
        let prefix: String
        if expanded.hasSuffix("/") {
            parentDir = expanded
            prefix = ""
        } else {
            parentDir = ns.deletingLastPathComponent
            prefix = ns.lastPathComponent
        }

        let parentURL = URL(fileURLWithPath: parentDir)
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: parentURL,
            includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
            options: prefix.hasPrefix(".") ? [] : [.skipsHiddenFiles]
        ) else {
            return (rawInput, [])
        }

        let matches = contents.compactMap { url -> String? in
            let vals = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            guard vals?.isDirectory == true && vals?.isPackage != true else { return nil }
            let name = url.lastPathComponent
            if prefix.isEmpty || name.lowercased().hasPrefix(prefix.lowercased()) {
                return name
            }
            return nil
        }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }

        guard !matches.isEmpty else {
            return (rawInput, [])
        }

        let common = longestCommonPrefix(matches)
        let joinedBase = parentDir.hasSuffix("/") ? parentDir : parentDir + "/"
        let fullCompleted = joinedBase + common + (matches.count == 1 ? "/" : "")
        let displayCompleted: String
        if usedTilde && fullCompleted.hasPrefix(homePath) {
            displayCompleted = "~" + String(fullCompleted.dropFirst(homePath.count))
        } else {
            displayCompleted = fullCompleted
        }
        return (displayCompleted, matches)
    }

    private static func longestCommonPrefix(_ strings: [String]) -> String {
        guard var prefix = strings.first else { return "" }
        for s in strings.dropFirst() {
            while !s.lowercased().hasPrefix(prefix.lowercased()) {
                prefix.removeLast()
                if prefix.isEmpty { return "" }
            }
        }
        return prefix
    }

    /// Spotlight 极速搜索（封装系统 mdfind，支持目录作用域与取消）
    public static func spotlightSearch(
        in directoryURL: URL,
        query: String,
        maxResults: Int = 300,
        service: FileSystemService = .shared
    ) async -> [FileItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let rootPath = directoryURL.standardizedFileURL.path

        return await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
            process.arguments = ["-onlyin", rootPath, "-name", trimmed]

            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = Pipe()

            do {
                try process.run()
            } catch {
                return []
            }

            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard !Task.isCancelled,
                  let text = String(data: data, encoding: .utf8) else { return [] }

            let rootPrefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
            var results: [FileItem] = []
            for line in text.split(separator: "\n") {
                if Task.isCancelled || results.count >= maxResults { break }
                let path = String(line)
                guard FileManager.default.fileExists(atPath: path) else { continue }
                let url = URL(fileURLWithPath: path).standardizedFileURL
                let rel = path.hasPrefix(rootPrefix)
                    ? String(path.dropFirst(rootPrefix.count))
                    : url.lastPathComponent
                let parentRel = (rel as NSString).deletingLastPathComponent
                results.append(service.makeFileItem(at: url, relativeSubpath: parentRel.isEmpty ? "." : parentRel))
            }
            return results
        }.value
    }

    /// 压缩选中的文件/目录为标准 macOS ZIP（使用 /usr/bin/ditto，保留资源与权限）
    public static func compressToZip(
        urls: [URL],
        in destinationDirectory: URL,
        service: FileSystemService = .shared
    ) async throws -> URL {
        guard !urls.isEmpty else {
            throw WayfinderError.operationFailed("No items selected to compress.")
        }
        let baseName: String
        if urls.count == 1 {
            let name = urls[0].lastPathComponent
            let stem = (name as NSString).deletingPathExtension
            baseName = (stem.isEmpty ? name : stem) + ".zip"
        } else {
            baseName = "Archive.zip"
        }
        let archiveURL = service.uniqueDestinationURL(for: baseName, in: destinationDirectory)

        return try await Task.detached(priority: .userInitiated) {
            let process = Process()
            var isDir: ObjCBool = false
            let singleDirectory = urls.count == 1
                && FileManager.default.fileExists(atPath: urls[0].path, isDirectory: &isDir)
                && isDir.boolValue

            if singleDirectory {
                process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
                process.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", urls[0].path, archiveURL.path]
            } else {
                process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
                process.currentDirectoryURL = urls[0].deletingLastPathComponent()
                process.arguments = ["-r", "-q", archiveURL.path] + urls.map(\.lastPathComponent)
            }
            let errPipe = Pipe()
            process.standardError = errPipe
            try process.run()
            process.waitUntilExit()

            guard process.terminationStatus == 0 else {
                let errText = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "Archive failed"
                throw WayfinderError.operationFailed(errText.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            return archiveURL.standardizedFileURL
        }.value
    }

    /// 判断是否为内置支持直接解压的归档格式
    public static func isSupportedArchive(_ url: URL) -> Bool {
        let lower = url.lastPathComponent.lowercased()
        return lower.hasSuffix(".zip")
            || lower.hasSuffix(".tar.gz")
            || lower.hasSuffix(".tgz")
            || lower.hasSuffix(".tar")
            || lower.hasSuffix(".tar.bz2")
            || lower.hasSuffix(".tar.xz")
    }

    /// 安全解压 .zip / .tar.gz / .tgz 到独立非覆盖目标文件夹（若归档内仅单个顶层条目则自动去重套壳）
    public static func extractArchive(
        at archiveURL: URL,
        service: FileSystemService = .shared
    ) async throws -> URL {
        let parent = archiveURL.deletingLastPathComponent()
        var stem = archiveURL.lastPathComponent
        for suffix in [".tar.gz", ".tgz", ".zip", ".tar.bz2", ".tar.xz", ".tar"] {
            if stem.lowercased().hasSuffix(suffix) {
                stem = String(stem.dropLast(suffix.count))
                break
            }
        }
        let targetDir = service.uniqueDestinationURL(for: stem.isEmpty ? "Extracted" : stem, in: parent)
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)

        return try await Task.detached(priority: .userInitiated) {
            let ext = archiveURL.pathExtension.lowercased()
            let lowerName = archiveURL.lastPathComponent.lowercased()
            let process = Process()
            if ext == "zip" {
                process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
                process.arguments = ["-x", "-k", archiveURL.path, targetDir.path]
            } else if lowerName.hasSuffix(".tar.gz") || lowerName.hasSuffix(".tgz") || lowerName.hasSuffix(".tar.bz2") || lowerName.hasSuffix(".tar.xz") || ext == "tar" {
                process.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
                process.arguments = ["-xf", archiveURL.path, "-C", targetDir.path]
            } else {
                throw WayfinderError.operationFailed("Unsupported archive format: .\(ext)")
            }

            let errPipe = Pipe()
            process.standardError = errPipe
            try process.run()
            process.waitUntilExit()

            guard process.terminationStatus == 0 else {
                let errText = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "Extract failed"
                throw WayfinderError.operationFailed(errText.trimmingCharacters(in: .whitespacesAndNewlines))
            }

            // 如果解压后仅包含单个顶层目录（忽略 __MACOSX），将其平滑提升到当前目录避免双层嵌套
            if let topEntries = try? FileManager.default.contentsOfDirectory(
                at: targetDir,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) {
                let meaningful = topEntries.filter { $0.lastPathComponent != "__MACOSX" }
                if meaningful.count == 1,
                   let onlyEntry = meaningful.first,
                   (try? onlyEntry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                    let finalURL = service.uniqueDestinationURL(for: onlyEntry.lastPathComponent, in: parent)
                    try FileManager.default.moveItem(at: onlyEntry, to: finalURL)
                    // 清理已移空的临时壳目录（含可选 __MACOSX）
                    let leftovers = (try? FileManager.default.contentsOfDirectory(at: targetDir, includingPropertiesForKeys: nil)) ?? []
                    if leftovers.allSatisfy({ $0.lastPathComponent == "__MACOSX" || $0.lastPathComponent == ".DS_Store" }) {
                        try? FileManager.default.removeItem(at: targetDir)
                    }
                    return finalURL.standardizedFileURL
                }
            }

            return targetDir.standardizedFileURL
        }.value
    }

    /// 读取系统全局默认文件查看器 (NSFileViewer)
    public static func currentDefaultFileViewer() -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        process.arguments = ["read", "-g", "NSFileViewer"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        do {
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0,
                  let text = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty else {
                return "com.apple.finder"
            }
            return text
        } catch {
            return "com.apple.finder"
        }
    }

    /// 设置或恢复系统全局默认文件查看器 (NSFileViewer)，仅在用户显式点击按钮时调用
    public static func setDefaultFileViewer(bundleIdentifier: String?) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        if let bundleIdentifier, !bundleIdentifier.isEmpty {
            process.arguments = ["write", "-g", "NSFileViewer", "-string", bundleIdentifier]
        } else {
            process.arguments = ["delete", "-g", "NSFileViewer"]
        }
        try process.run()
        process.waitUntilExit()
        if bundleIdentifier != nil && process.terminationStatus != 0 {
            throw WayfinderError.operationFailed("Failed to update NSFileViewer.")
        }
    }

    /// 读写 macOS 原生 Finder 标签
    public static func toggleFinderTag(_ tagName: String, on url: URL) throws -> [String] {
        let nsURL = url as NSURL
        var current = (try? nsURL.resourceValues(forKeys: [.tagNamesKey])[.tagNamesKey] as? [String]) ?? []
        if let idx = current.firstIndex(of: tagName) {
            current.remove(at: idx)
        } else {
            current.append(tagName)
        }
        try nsURL.setResourceValue(current, forKey: .tagNamesKey)
        return current
    }

    /// 格式化路径复制字符串
    public static func formatPath(_ url: URL, style: PathCopyStyle) -> String {
        switch style {
        case .posix:
            return url.path
        case .shellQuoted:
            let escaped = url.path.replacingOccurrences(of: "'", with: "'\\''")
            return "'\(escaped)'"
        case .fileURL:
            return url.absoluteString
        }
    }

    /// 优先返回完整 POSIX 绝对路径；当宽度不足时按目录层级从后往前保留尽可能多的完整后缀层（`…/parent/current`）
    public static func abbreviatePathFromEnd(
        _ fullPath: String,
        maxWidth: Double,
        measure: (String) -> Double
    ) -> String {
        guard !fullPath.isEmpty else { return "" }
        if fullPath == "/" || maxWidth <= 0 || measure(fullPath) <= maxWidth {
            return fullPath
        }

        let parts = fullPath.split(separator: "/").map(String.init)
        guard !parts.isEmpty else { return fullPath }

        var bestCandidate: String? = nil
        var suffixParts: [String] = []
        for component in parts.reversed() {
            suffixParts.insert(component, at: 0)
            let isFull = (suffixParts.count == parts.count)
            let candidate = isFull ? ("/" + suffixParts.joined(separator: "/")) : ("…/" + suffixParts.joined(separator: "/"))
            if measure(candidate) <= maxWidth {
                bestCandidate = candidate
            } else {
                break
            }
        }

        return bestCandidate ?? ("…/" + parts[parts.count - 1])
    }

    /// 检测本机已安装的终端应用列表
    public static func installedTerminalApps() -> [String] {
        let candidates = ["Terminal", "iTerm", "Ghostty", "Warp", "WezTerm"]
        return candidates.filter { appExists($0) }
    }

    /// 检测本机已安装的代码编辑器列表
    public static func installedEditorApps() -> [String] {
        let candidates = ["Visual Studio Code", "Cursor", "Zed", "Positron", "Xcode", "Sublime Text"]
        return candidates.filter { appExists($0) }
    }

    private static func appExists(_ appName: String) -> Bool {
        let fm = FileManager.default
        let paths = [
            "/Applications/\(appName).app",
            "/System/Applications/Utilities/\(appName).app",
            "/System/Applications/\(appName).app",
            fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications/\(appName).app").path
        ]
        return paths.contains { fm.fileExists(atPath: $0) }
    }

    /// 检测当前进程是否具备完全磁盘访问权限（只读探针 ~/Library/Safari）
    public static func hasFullDiskAccess() -> Bool {
        let probe = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Safari")
        return FileManager.default.isReadableFile(atPath: probe.path)
    }
}
