// 系统深度集成服务：APFS clone 复制、安全跨卷移动、压缩解压、Spotlight 搜索、Finder 标签读写与路径自动补全

import CryptoKit
import Darwin
import Foundation
import UniformTypeIdentifiers

/// 系统级高级文件与 macOS 集成能力
public enum SystemIntegrationService {
    /// 不跟随符号链接的存在性判断（悬空符号链接也返回 true，避免被误判为空位而覆盖）
    public static func pathExistsNoFollow(_ url: URL) -> Bool {
        var st = stat()
        return lstat(url.standardizedFileURL.path, &st) == 0
    }

    /// 供 copyfile C 回调桥接取消标志的轻量上下文盒子
    private final class CopyfileCancelBox {
        let cancelFlag: AtomicCancelFlag?
        init(_ cancelFlag: AtomicCancelFlag?) {
            self.cancelFlag = cancelFlag
        }
    }

    /// 使用 copyfile(3) + COPYFILE_CLONE | COPYFILE_EXCL | COPYFILE_NOFOLLOW_SRC 在 APFS 同卷实现写时复制；
    /// 符号链接与 Finder 一致仅复制链接本身（绝不深拷贝指向目录），失败时清理本次产生的半成品并保留原始错误
    public static func cloneOrCopyItem(
        from source: URL,
        to destination: URL,
        cancelFlag: AtomicCancelFlag? = nil
    ) throws {
        if cancelFlag?.isCancelled == true || Task.isCancelled {
            throw CancellationError()
        }

        let src = source.standardizedFileURL
        let dst = destination.standardizedFileURL
        let srcPath = src.path
        let dstPath = dst.path

        var srcStat = stat()
        guard lstat(srcPath, &srcStat) == 0 else {
            let err = errno
            throw WayfinderError.operationFailed("Source unavailable (\(String(cString: strerror(err)))): \(src.lastPathComponent)")
        }

        let srcType = srcStat.st_mode & S_IFMT
        switch srcType {
        case S_IFREG, S_IFDIR, S_IFLNK:
            break
        default:
            throw WayfinderError.operationFailed("Unsupported special file type: \(src.lastPathComponent)")
        }

        if pathExistsNoFollow(dst) {
            throw WayfinderError.destinationConflict(dst.lastPathComponent)
        }

        // 符号链接（包括指向目录的链接）直接复制链接本身，与 Finder 一致，绝不跟随深拷贝
        if srcType == S_IFLNK {
            let linkTarget = try FileManager.default.destinationOfSymbolicLink(atPath: srcPath)
            if symlink(linkTarget, dstPath) != 0 {
                let err = errno
                if err == EEXIST {
                    throw WayfinderError.destinationConflict(dst.lastPathComponent)
                }
                throw WayfinderError.operationFailed("Failed to copy symlink (\(String(cString: strerror(err)))): \(src.lastPathComponent)")
            }
            return
        }

        let state = copyfile_state_alloc()
        defer {
            if let state {
                copyfile_state_free(state)
            }
        }

        var boxRef: Unmanaged<CopyfileCancelBox>?
        if let state, cancelFlag != nil {
            let box = CopyfileCancelBox(cancelFlag)
            let unmanaged = Unmanaged.passRetained(box)
            boxRef = unmanaged
            let cb: copyfile_callback_t = { _, _, state, _, _, ctx in
                guard let ctx else { return COPYFILE_CONTINUE }
                let holder = Unmanaged<CopyfileCancelBox>.fromOpaque(ctx).takeUnretainedValue()
                if holder.cancelFlag?.isCancelled == true {
                    return COPYFILE_QUIT
                }
                _ = state
                return COPYFILE_CONTINUE
            }
            copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CB), unsafeBitCast(cb, to: UnsafeRawPointer.self))
            copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CTX), unmanaged.toOpaque())
        }
        defer {
            boxRef?.release()
        }

        let flags = copyfile_flags_t(COPYFILE_ALL | COPYFILE_RECURSIVE | COPYFILE_CLONE | COPYFILE_EXCL | COPYFILE_NOFOLLOW_SRC)
        let rc = copyfile(srcPath, dstPath, state, flags)
        if rc == 0 {
            return
        }

        let err = errno
        if cancelFlag?.isCancelled == true || err == ECANCELED {
            try? FileManager.default.removeItem(atPath: dstPath)
            throw CancellationError()
        }
        if err == EEXIST {
            throw WayfinderError.destinationConflict(dst.lastPathComponent)
        }

        // 仅清理本次调用刚刚在空目标位置产生的半成品（前面已确认 dstPath 原先不存在）
        if pathExistsNoFollow(dst) {
            try? FileManager.default.removeItem(atPath: dstPath)
        }

        // 仅在文件系统不支持 clone/copyfile 特性时回退 FileManager.copyItem；磁盘满/权限不足等真实错误直接抛出
        if err == ENOTSUP || err == EOPNOTSUPP || err == EXDEV {
            do {
                try FileManager.default.copyItem(at: src, to: dst)
                return
            } catch {
                if pathExistsNoFollow(dst) {
                    try? FileManager.default.removeItem(atPath: dstPath)
                }
                throw error
            }
        }

        throw WayfinderError.operationFailed("Copy failed (\(String(cString: strerror(err)))): \(src.lastPathComponent)")
    }

    /// 安全移动：先尝试 POSIX 原子 rename(2)；仅在遇到 EXDEV（真正跨卷）时走「复制 → 完整清单校验 → 删除源」路径。
    /// 说明：跨卷移动为释放源卷空间，在完整校验通过后会移除源文件（与同卷移动不同，跨卷删源本身不可直接撤销）。
    public static func safeMoveItem(
        from source: URL,
        to destination: URL,
        verificationMode: CrossVolumeVerificationMode = .standard,
        cancelFlag: AtomicCancelFlag? = nil
    ) throws {
        if cancelFlag?.isCancelled == true || Task.isCancelled {
            throw CancellationError()
        }

        let src = source.standardizedFileURL
        let dst = destination.standardizedFileURL

        if pathExistsNoFollow(dst) {
            throw WayfinderError.destinationConflict(dst.lastPathComponent)
        }

        // 优先直接尝试同卷原子 rename(2)，规避父目录为符号链接时 lstat(parent).st_dev 误判问题
        if rename(src.path, dst.path) == 0 {
            return
        }

        let err = errno
        guard err == EXDEV else {
            throw WayfinderError.operationFailed("Move failed (\(String(cString: strerror(err)))): \(src.lastPathComponent)")
        }

        // 跨卷路径：先复制，再做完整清单与内容校验，校验失败时清理目标半成品且绝不触碰源文件
        try cloneOrCopyItem(from: src, to: dst, cancelFlag: cancelFlag)
        do {
            try verifyCopyIntegrity(source: src, destination: dst, mode: verificationMode)
        } catch {
            if pathExistsNoFollow(dst) {
                try? FileManager.default.removeItem(at: dst)
            }
            throw error
        }
        try FileManager.default.removeItem(at: src)
    }

    /// 校验复制结果完整性（使用 lstat 不跟随符号链接，拒绝特殊文件）：
    /// - 符号链接：校验目标也是符号链接且指向目标完全一致
    /// - 普通文件：校验大小精确相等、修改时间容差（2 秒适配 SMB/FAT）及可选流式 SHA-256
    /// - 目录：逐项比对完整相对路径清单（含文件名、空目录、符号链接目标、文件大小及可选逐文件 SHA-256）
    public static func verifyCopyIntegrity(
        source: URL,
        destination: URL,
        mode: CrossVolumeVerificationMode = .standard
    ) throws {
        let src = source.standardizedFileURL
        let dst = destination.standardizedFileURL

        var srcStat = stat()
        guard lstat(src.path, &srcStat) == 0 else {
            throw WayfinderError.operationFailed("Cross-volume verification failed: source cannot be stat'd.")
        }
        var dstStat = stat()
        guard lstat(dst.path, &dstStat) == 0 else {
            throw WayfinderError.operationFailed("Cross-volume verification failed: target missing; source kept intact.")
        }

        let srcType = srcStat.st_mode & S_IFMT
        let dstType = dstStat.st_mode & S_IFMT
        guard srcType == dstType else {
            throw WayfinderError.operationFailed("Cross-volume verification failed: file type mismatch; source kept intact.")
        }

        switch srcType {
        case S_IFLNK:
            let srcTarget = try FileManager.default.destinationOfSymbolicLink(atPath: src.path)
            let dstTarget = try FileManager.default.destinationOfSymbolicLink(atPath: dst.path)
            guard srcTarget == dstTarget else {
                throw WayfinderError.operationFailed("Cross-volume verification failed: symlink target mismatch; source kept intact.")
            }

        case S_IFREG:
            guard srcStat.st_size == dstStat.st_size else {
                throw WayfinderError.operationFailed("Cross-volume size mismatch (\(srcStat.st_size) vs \(dstStat.st_size)); source kept intact.")
            }
            let srcMtime = Double(srcStat.st_mtimespec.tv_sec) + Double(srcStat.st_mtimespec.tv_nsec) / 1e9
            let dstMtime = Double(dstStat.st_mtimespec.tv_sec) + Double(dstStat.st_mtimespec.tv_nsec) / 1e9
            if abs(srcMtime - dstMtime) > 2.0 {
                throw WayfinderError.operationFailed("Cross-volume modification time mismatch; source kept intact.")
            }
            if mode == .strictSHA256 {
                let sHash = try streamingSHA256(of: src)
                let dHash = try streamingSHA256(of: dst)
                guard sHash == dHash else {
                    throw WayfinderError.operationFailed("Cross-volume SHA-256 mismatch; source kept intact.")
                }
            }

        case S_IFDIR:
            let srcManifest = try recursiveDirectoryManifest(at: src, computeHashes: mode == .strictSHA256)
            let dstManifest = try recursiveDirectoryManifest(at: dst, computeHashes: mode == .strictSHA256)
            guard srcManifest == dstManifest else {
                throw WayfinderError.operationFailed(
                    "Cross-volume directory manifest verification failed (\(srcManifest.count) entries vs \(dstManifest.count) entries); source kept intact."
                )
            }

        default:
            throw WayfinderError.operationFailed("Cross-volume verification refused unsupported special file; source kept intact.")
        }
    }

    private enum ManifestEntry: Equatable {
        case directory
        case symlink(target: String)
        case file(size: Int64, sha256: String?)
    }

    private static func recursiveDirectoryManifest(at root: URL, computeHashes: Bool) throws -> [String: ManifestEntry] {
        let fm = FileManager.default
        let stdRoot = root.standardizedFileURL
        var enumerationError: Error?
        guard let enumerator = fm.enumerator(
            at: stdRoot,
            includingPropertiesForKeys: nil,
            options: [],
            errorHandler: { _, err in
                enumerationError = err
                return false
            }
        ) else {
            throw WayfinderError.operationFailed("Unable to enumerate directory for verification: \(stdRoot.path)")
        }

        let rootPrefix = stdRoot.path.hasSuffix("/") ? stdRoot.path : stdRoot.path + "/"
        var manifest: [String: ManifestEntry] = [:]

        for case let itemURL as URL in enumerator {
            if let err = enumerationError {
                throw err
            }
            let stdPath = itemURL.standardizedFileURL.path
            let rel = stdPath.hasPrefix(rootPrefix) ? String(stdPath.dropFirst(rootPrefix.count)) : itemURL.lastPathComponent

            var st = stat()
            guard lstat(stdPath, &st) == 0 else {
                let err = errno
                throw WayfinderError.operationFailed("Verification stat failed (\(String(cString: strerror(err)))) on: \(rel)")
            }

            switch st.st_mode & S_IFMT {
            case S_IFDIR:
                manifest[rel] = .directory
            case S_IFLNK:
                let target = try fm.destinationOfSymbolicLink(atPath: stdPath)
                manifest[rel] = .symlink(target: target)
            case S_IFREG:
                let hash = computeHashes ? try streamingSHA256(of: itemURL) : nil
                manifest[rel] = .file(size: Int64(st.st_size), sha256: hash)
            default:
                throw WayfinderError.operationFailed("Verification refused special file inside directory: \(rel)")
            }
        }
        if let err = enumerationError {
            throw err
        }
        return manifest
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

    /// 会话级崩溃保护：若上次以 NSFileViewer 接管状态发生启动失败或运行中崩溃，自动恢复系统原生访达
    @discardableResult
    public static func recoverFileViewerIfPreviousLaunchFailed(bundleIdentifier: String = "com.lixiang.wayfinder") -> Bool {
        let key = "wayfinder.sessionActive"
        let legacyKey = "wayfinder.launchInProgress"
        let defaults = UserDefaults.standard
        let previousUnclean = defaults.bool(forKey: key) || defaults.bool(forKey: legacyKey)
        defaults.set(true, forKey: key)
        defaults.removeObject(forKey: legacyKey)

        if previousUnclean && currentDefaultFileViewer() == bundleIdentifier {
            try? setDefaultFileViewer(bundleIdentifier: nil)
            return true
        }
        return false
    }

    /// 兼容旧调用：会话结束时请调用 `markSessionCleanExit()`
    public static func markLaunchCompleted() {
        // 会话级哨兵保持到正常退出时清除，覆盖运行中崩溃场景
    }

    /// 正常退出应用时清除崩溃保护哨兵
    public static func markSessionCleanExit() {
        let defaults = UserDefaults.standard
        defaults.set(false, forKey: "wayfinder.sessionActive")
        defaults.set(false, forKey: "wayfinder.launchInProgress")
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

    /// 并发排空 stdout/stderr 管道执行外部进程（避免 >64KB 管道死锁），并完整传播 Task 取消信号
    private static func runSubprocess(
        executable: String,
        arguments: [String],
        currentDirectoryURL: URL? = nil
    ) async throws -> (status: Int32, stdout: Data, stderr: Data) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let currentDirectoryURL {
            process.currentDirectoryURL = currentDirectoryURL
        }
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        let cancelFlag = AtomicCancelFlag()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    if cancelFlag.isCancelled {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    do {
                        try process.run()
                    } catch {
                        continuation.resume(throwing: error)
                        return
                    }

                    let group = DispatchGroup()
                    var outData = Data()
                    var errData = Data()

                    group.enter()
                    DispatchQueue.global(qos: .utility).async {
                        outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                        group.leave()
                    }

                    group.enter()
                    DispatchQueue.global(qos: .utility).async {
                        errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                        group.leave()
                    }

                    process.waitUntilExit()
                    group.wait()

                    if cancelFlag.isCancelled {
                        continuation.resume(throwing: CancellationError())
                    } else {
                        continuation.resume(returning: (process.terminationStatus, outData, errData))
                    }
                }
            }
        } onCancel: {
            cancelFlag.cancel()
            if process.isRunning {
                process.terminate()
            }
        }
    }

    /// Spotlight 极速搜索（封装系统 mdfind，支持目录作用域与真正的取消传播）
    public static func spotlightSearch(
        in directoryURL: URL,
        query: String,
        maxResults: Int = 300,
        service: FileSystemService = .shared
    ) async -> [FileItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let rootPath = directoryURL.standardizedFileURL.path

        guard let outcome = try? await runSubprocess(
            executable: "/usr/bin/mdfind",
            arguments: ["-onlyin", rootPath, "-name", trimmed]
        ), outcome.status == 0, !Task.isCancelled,
              let text = String(data: outcome.stdout, encoding: .utf8) else {
            return []
        }

        let rootPrefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        var results: [FileItem] = []
        for line in text.split(separator: "\n") {
            if Task.isCancelled || results.count >= maxResults { break }
            let path = String(line)
            let url = URL(fileURLWithPath: path).standardizedFileURL
            guard pathExistsNoFollow(url) else { continue }
            let rel = path.hasPrefix(rootPrefix)
                ? String(path.dropFirst(rootPrefix.count))
                : url.lastPathComponent
            let parentRel = (rel as NSString).deletingLastPathComponent
            results.append(service.makeFileItem(at: url, relativeSubpath: parentRel.isEmpty ? "." : parentRel))
        }
        return results
    }

    /// 压缩选中的文件/目录为标准 ZIP：
    /// - 统一使用 zip -r -y（保留符号链接不深拷贝）并加 `-- ./<name>` 防 `-` 开头文件名选项注入
    /// - 支持来自搜索/展开树的跨目录多选（按父目录分组写入同一归档）
    /// - 并发排空管道防死锁，支持取消并在失败/取消时清理半成品
    public static func compressToZip(
        urls: [URL],
        in destinationDirectory: URL,
        service: FileSystemService = .shared
    ) async throws -> URL {
        guard !urls.isEmpty else {
            throw WayfinderError.operationFailed("No items selected to compress.")
        }
        let stdURLs = urls.map(\.standardizedFileURL)
        let baseName: String
        if stdURLs.count == 1 {
            let name = stdURLs[0].lastPathComponent
            let stem = (name as NSString).deletingPathExtension
            baseName = (stem.isEmpty ? name : stem) + ".zip"
        } else {
            baseName = "Archive.zip"
        }
        let archiveURL = service.uniqueDestinationURL(for: baseName, in: destinationDirectory).standardizedFileURL

        // 按父目录分组，保持输入顺序
        var groupedByParent: [(parent: URL, items: [URL])] = []
        var parentIndex: [String: Int] = [:]
        for item in stdURLs {
            let parent = item.deletingLastPathComponent().standardizedFileURL
            if let idx = parentIndex[parent.path] {
                groupedByParent[idx].items.append(item)
            } else {
                parentIndex[parent.path] = groupedByParent.count
                groupedByParent.append((parent: parent, items: [item]))
            }
        }

        do {
            for group in groupedByParent {
                if Task.isCancelled { throw CancellationError() }
                let relArgs = group.items.map { "./" + $0.lastPathComponent }
                let outcome = try await runSubprocess(
                    executable: "/usr/bin/zip",
                    arguments: ["-r", "-y", "-q", archiveURL.path, "--"] + relArgs,
                    currentDirectoryURL: group.parent
                )
                guard outcome.status == 0 else {
                    let errText = String(data: outcome.stderr, encoding: .utf8) ?? "Archive failed"
                    throw WayfinderError.operationFailed(errText.trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
            return archiveURL
        } catch {
            if pathExistsNoFollow(archiveURL) {
                try? FileManager.default.removeItem(at: archiveURL)
            }
            throw error
        }
    }

    /// 预校验归档条目路径安全（拦截 zip-slip `..` 路径穿越、绝对路径与超量条目炸弹）
    public static func validateArchiveSafety(at archiveURL: URL, maxEntries: Int = 100_000) async throws {
        let outcome = try await runSubprocess(
            executable: "/usr/bin/tar",
            arguments: ["-tf", archiveURL.standardizedFileURL.path]
        )
        guard outcome.status == 0, let listing = String(data: outcome.stdout, encoding: .utf8) else {
            let errText = String(data: outcome.stderr, encoding: .utf8) ?? "Unable to inspect archive entries"
            throw WayfinderError.operationFailed(errText.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        let lines = listing.split(whereSeparator: \.isNewline)
        if lines.count > maxEntries {
            throw WayfinderError.operationFailed("Archive rejected: too many entries (\(lines.count) > \(maxEntries)).")
        }

        for rawLine in lines {
            let entry = String(rawLine)
            if entry.hasPrefix("/") {
                throw WayfinderError.operationFailed("Unsafe archive entry (absolute path): \(entry)")
            }
            let components = entry.split(separator: "/")
            if components.contains("..") {
                throw WayfinderError.operationFailed("Unsafe archive entry (path traversal): \(entry)")
            }
        }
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

    /// 安全解压 .zip / .tar.gz / .tgz 到独立非覆盖目标文件夹（先做 zip-slip 预检；不跳过隐藏文件以免拆分单目录+隐藏文件归档；失败自动清理空壳目录）
    public static func extractArchive(
        at archiveURL: URL,
        service: FileSystemService = .shared
    ) async throws -> URL {
        let stdArchive = archiveURL.standardizedFileURL
        try await validateArchiveSafety(at: stdArchive)

        let parent = stdArchive.deletingLastPathComponent()
        var stem = stdArchive.lastPathComponent
        for suffix in [".tar.gz", ".tgz", ".zip", ".tar.bz2", ".tar.xz", ".tar"] {
            if stem.lowercased().hasSuffix(suffix) {
                stem = String(stem.dropLast(suffix.count))
                break
            }
        }
        let targetDir = service.uniqueDestinationURL(for: stem.isEmpty ? "Extracted" : stem, in: parent).standardizedFileURL
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)

        do {
            let ext = stdArchive.pathExtension.lowercased()
            let lowerName = stdArchive.lastPathComponent.lowercased()
            let outcome: (status: Int32, stdout: Data, stderr: Data)

            if ext == "zip" {
                outcome = try await runSubprocess(
                    executable: "/usr/bin/ditto",
                    arguments: ["-x", "-k", stdArchive.path, targetDir.path]
                )
            } else if lowerName.hasSuffix(".tar.gz") || lowerName.hasSuffix(".tgz") || lowerName.hasSuffix(".tar.bz2") || lowerName.hasSuffix(".tar.xz") || ext == "tar" {
                outcome = try await runSubprocess(
                    executable: "/usr/bin/tar",
                    arguments: ["-xf", stdArchive.path, "-C", targetDir.path]
                )
            } else {
                throw WayfinderError.operationFailed("Unsupported archive format: .\(ext)")
            }

            guard outcome.status == 0 else {
                let errText = String(data: outcome.stderr, encoding: .utf8) ?? "Extract failed"
                throw WayfinderError.operationFailed(errText.trimmingCharacters(in: .whitespacesAndNewlines))
            }

            // 检查所有顶层项（不跳过隐藏文件！仅忽略 __MACOSX 与 .DS_Store），避免把“单目录 + 隐藏文件”拆散
            if let topEntries = try? FileManager.default.contentsOfDirectory(
                at: targetDir,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: []
            ) {
                let meaningful = topEntries.filter {
                    let name = $0.lastPathComponent
                    return name != "__MACOSX" && name != ".DS_Store"
                }
                if meaningful.count == 1,
                   let onlyEntry = meaningful.first,
                   let vals = try? onlyEntry.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                   vals.isDirectory == true && vals.isSymbolicLink != true {
                    let finalURL = service.uniqueDestinationURL(for: onlyEntry.lastPathComponent, in: parent).standardizedFileURL
                    try FileManager.default.moveItem(at: onlyEntry, to: finalURL)
                    let leftovers = (try? FileManager.default.contentsOfDirectory(at: targetDir, includingPropertiesForKeys: nil)) ?? []
                    if leftovers.allSatisfy({ $0.lastPathComponent == "__MACOSX" || $0.lastPathComponent == ".DS_Store" }) {
                        try? FileManager.default.removeItem(at: targetDir)
                    }
                    return finalURL
                }
            }

            return targetDir
        } catch {
            if pathExistsNoFollow(targetDir) {
                try? FileManager.default.removeItem(at: targetDir)
            }
            throw error
        }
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

    /// 从面包屑尾部向前累加宽度：全部能放下时原样展示；放不下时将最左侧前缀折叠进「…」菜单，且始终保留最后一段（当前目录）不被裁切
    public static func visibleBreadcrumbSegments<T>(
        _ segments: [T],
        maxWidth: Double,
        ellipsisWidth: Double = 26,
        separatorWidth: Double = 14,
        measure: (T) -> Double
    ) -> (hidden: [T], shown: [T]) {
        guard !segments.isEmpty else { return ([], []) }
        guard maxWidth > 0 else {
            return (Array(segments.dropLast()), [segments[segments.count - 1]])
        }

        let widths = segments.map(measure)
        let totalWidth = widths.reduce(0, +) + Double(max(0, segments.count - 1)) * separatorWidth
        if totalWidth <= maxWidth {
            return ([], segments)
        }

        var used = ellipsisWidth + separatorWidth
        var shownCount = 0
        for width in widths.reversed() {
            let needed = width + (shownCount > 0 ? separatorWidth : 0)
            if used + needed > maxWidth && shownCount > 0 {
                break
            }
            used += needed
            shownCount += 1
        }

        let splitIndex = max(0, segments.count - shownCount)
        return (Array(segments[0..<splitIndex]), Array(segments[splitIndex..<segments.count]))
    }

    /// 统一本地化「种类」描述：中英文与系统 UTType 结合，并内置常用办公与科研生信扩展名映射表
    public static func localizedKindDescription(for item: FileItem, language: AppLanguage) -> String {
        localizedKindDescription(
            fileExtension: item.fileExtension,
            isDirectory: item.isDirectory,
            isPackage: item.isPackage,
            isSymbolicLink: item.isSymbolicLink,
            fallback: item.typeDescription,
            language: language
        )
    }

    public static func localizedKindDescription(
        fileExtension: String,
        isDirectory: Bool,
        isPackage: Bool,
        isSymbolicLink: Bool,
        fallback: String = "",
        language: AppLanguage
    ) -> String {
        let isZh = (language == .zhHans)
        if isSymbolicLink {
            return isZh ? "替身" : "Alias"
        }
        let ext = fileExtension.lowercased()
        if isPackage {
            if ext == "app" { return isZh ? "应用程序" : "Application" }
            if ext == "bundle" || ext == "framework" { return isZh ? "系统包" : "Bundle" }
            if ext == "key" { return isZh ? "Keynote 讲演" : "Keynote Presentation" }
            if ext == "pages" { return isZh ? "Pages 文稿" : "Pages Document" }
            if ext == "numbers" { return isZh ? "Numbers 表格" : "Numbers Spreadsheet" }
            return isZh ? "软件包" : "Package"
        }
        if isDirectory {
            return isZh ? "文件夹" : "Folder"
        }

        if let mapped = curatedKindMap[ext] {
            return isZh ? mapped.zh : mapped.en
        }

        if !ext.isEmpty, let uti = UTType(filenameExtension: ext)?.localizedDescription, !uti.isEmpty {
            let lower = uti.lowercased()
            if lower.contains("office open xml") {
                if lower.contains("word") { return isZh ? "Word 文档" : "Word Document" }
                if lower.contains("spreadsheet") { return isZh ? "Excel 表格" : "Excel Spreadsheet" }
                if lower.contains("presentation") { return isZh ? "PowerPoint 演示文稿" : "PowerPoint Presentation" }
            }
            if isZh && lower == "document" {
                return "文档"
            }
            return uti
        }

        let trimmedFallback = fallback.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedFallback.isEmpty {
            let lower = trimmedFallback.lowercased()
            if isZh {
                if lower == "folder" { return "文件夹" }
                if lower == "document" { return "文档" }
                if lower == "zip archive" { return "ZIP 压缩包" }
            }
            return trimmedFallback
        }
        return isZh ? "文档" : "Document"
    }

    private static let curatedKindMap: [String: (zh: String, en: String)] = [
        // 办公文档
        "doc": ("Word 文档", "Word Document"),
        "docx": ("Word 文档", "Word Document"),
        "xls": ("Excel 表格", "Excel Spreadsheet"),
        "xlsx": ("Excel 表格", "Excel Spreadsheet"),
        "xlsm": ("Excel 表格", "Excel Spreadsheet"),
        "ppt": ("PowerPoint 演示文稿", "PowerPoint Presentation"),
        "pptx": ("PowerPoint 演示文稿", "PowerPoint Presentation"),
        "pdf": ("PDF 文档", "PDF Document"),
        "pages": ("Pages 文稿", "Pages Document"),
        "numbers": ("Numbers 表格", "Numbers Spreadsheet"),
        "key": ("Keynote 讲演", "Keynote Presentation"),
        // 文本与标记
        "md": ("Markdown 文档", "Markdown Document"),
        "markdown": ("Markdown 文档", "Markdown Document"),
        "qmd": ("Quarto 文档", "Quarto Document"),
        "rmd": ("R Markdown 文档", "R Markdown Document"),
        "txt": ("纯文本文档", "Plain Text"),
        "rtf": ("富文本文档", "Rich Text"),
        "html": ("HTML 网页", "HTML Document"),
        "htm": ("HTML 网页", "HTML Document"),
        "tex": ("LaTeX 文档", "LaTeX Document"),
        "bib": ("BibTeX 文献", "BibTeX Bibliography"),
        "csv": ("CSV 表格", "CSV Table"),
        "tsv": ("TSV 表格", "TSV Table"),
        "tab": ("制表符表格", "Tab-Delimited Table"),
        "json": ("JSON 数据", "JSON File"),
        "yaml": ("YAML 配置", "YAML File"),
        "yml": ("YAML 配置", "YAML File"),
        "toml": ("TOML 配置", "TOML File"),
        "xml": ("XML 文档", "XML File"),
        "log": ("日志文件", "Log File"),
        // 科研与生信格式
        "fa": ("FASTA 序列", "FASTA Sequence"),
        "fasta": ("FASTA 序列", "FASTA Sequence"),
        "fna": ("FASTA 核酸序列", "FASTA Nucleotide"),
        "faa": ("FASTA 蛋白序列", "FASTA Protein"),
        "fas": ("FASTA 序列", "FASTA Sequence"),
        "fq": ("FASTQ 测序数据", "FASTQ Reads"),
        "fastq": ("FASTQ 测序数据", "FASTQ Reads"),
        "gff": ("GFF 注释文件", "GFF Annotation"),
        "gff3": ("GFF3 注释文件", "GFF3 Annotation"),
        "gtf": ("GTF 注释文件", "GTF Annotation"),
        "vcf": ("VCF 变异文件", "VCF Variants"),
        "bcf": ("BCF 变异文件", "BCF Variants"),
        "bam": ("BAM 比对文件", "BAM Alignment"),
        "sam": ("SAM 比对文件", "SAM Alignment"),
        "cram": ("CRAM 比对文件", "CRAM Alignment"),
        "bed": ("BED 区间文件", "BED Intervals"),
        "bedgraph": ("BedGraph 信号轨", "BedGraph Track"),
        "bw": ("BigWig 信号轨", "BigWig Track"),
        "bigwig": ("BigWig 信号轨", "BigWig Track"),
        "fai": ("FASTA 索引", "FASTA Index"),
        "bai": ("BAM 索引", "BAM Index"),
        "csi": ("基因组索引", "CSI Index"),
        "tbi": ("Tabix 索引", "Tabix Index"),
        "nwk": ("系统发育树", "Phylogenetic Tree"),
        "newick": ("系统发育树", "Phylogenetic Tree"),
        "tre": ("系统发育树", "Phylogenetic Tree"),
        "tree": ("系统发育树", "Phylogenetic Tree"),
        "rds": ("R 数据对象", "R Data Object"),
        "rdata": ("R 工作空间", "R Workspace"),
        "rda": ("R 数据文件", "R Data File"),
        "h5": ("HDF5 数据", "HDF5 Dataset"),
        "hdf5": ("HDF5 数据", "HDF5 Dataset"),
        "h5ad": ("单细胞数据", "AnnData (h5ad)"),
        "ipynb": ("Jupyter 笔记本", "Jupyter Notebook"),
        "pdb": ("蛋白结构文件", "PDB Structure"),
        "cif": ("晶体结构文件", "CIF Structure"),
        "hmm": ("HMM 模型", "HMM Profile"),
        // 代码与脚本
        "r": ("R 脚本", "R Script"),
        "py": ("Python 脚本", "Python Script"),
        "sh": ("Shell 脚本", "Shell Script"),
        "bash": ("Bash 脚本", "Bash Script"),
        "zsh": ("Zsh 脚本", "Zsh Script"),
        "swift": ("Swift 源码", "Swift Source"),
        "js": ("JavaScript 脚本", "JavaScript"),
        "mjs": ("JavaScript 模块", "JavaScript Module"),
        "ts": ("TypeScript 源码", "TypeScript"),
        "tsx": ("TypeScript 视图", "TSX Source"),
        "pl": ("Perl 脚本", "Perl Script"),
        "sql": ("SQL 脚本", "SQL Script"),
        "c": ("C 源码", "C Source"),
        "cpp": ("C++ 源码", "C++ Source"),
        "h": ("头文件", "Header File"),
        "css": ("CSS 样式表", "CSS Stylesheet"),
        // 压缩与镜像
        "zip": ("ZIP 压缩包", "ZIP Archive"),
        "gz": ("GZIP 压缩包", "GZIP Archive"),
        "tgz": ("TAR.GZ 压缩包", "TAR.GZ Archive"),
        "tar": ("TAR 归档", "TAR Archive"),
        "bz2": ("BZIP2 压缩包", "BZIP2 Archive"),
        "xz": ("XZ 压缩包", "XZ Archive"),
        "7z": ("7z 压缩包", "7z Archive"),
        "rar": ("RAR 压缩包", "RAR Archive"),
        "dmg": ("磁盘映像", "Disk Image"),
        "pkg": ("安装包", "Installer Package"),
        // 图像与音视频
        "png": ("PNG 图像", "PNG Image"),
        "jpg": ("JPEG 图像", "JPEG Image"),
        "jpeg": ("JPEG 图像", "JPEG Image"),
        "gif": ("GIF 动图", "GIF Image"),
        "webp": ("WebP 图像", "WebP Image"),
        "heic": ("HEIC 图像", "HEIC Image"),
        "tif": ("TIFF 图像", "TIFF Image"),
        "tiff": ("TIFF 图像", "TIFF Image"),
        "svg": ("SVG 矢量图", "SVG Vector"),
        "eps": ("EPS 矢量图", "EPS Vector"),
        "ai": ("Illustrator 矢量图", "Illustrator Artwork"),
        "psd": ("Photoshop 图像", "Photoshop Image"),
        "mp4": ("MP4 视频", "MP4 Video"),
        "mov": ("QuickTime 视频", "QuickTime Movie"),
        "mkv": ("MKV 视频", "MKV Video"),
        "webm": ("WebM 视频", "WebM Video"),
        "mp3": ("MP3 音频", "MP3 Audio"),
        "wav": ("WAV 音频", "WAV Audio"),
        "m4a": ("M4A 音频", "M4A Audio"),
        "flac": ("FLAC 无损音频", "FLAC Audio")
    ]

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
