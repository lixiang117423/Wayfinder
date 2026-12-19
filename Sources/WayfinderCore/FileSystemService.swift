// Wayfinder 文件系统核心服务：稳定 FileID 读取、自然排序、安全冲突检测、新建文件、递归搜索与双哈希校验

import CryptoKit
import Darwin
import Foundation
import UniformTypeIdentifiers

/// 线程安全的文件系统服务
public final class FileSystemService: @unchecked Sendable {
    public static let shared = FileSystemService()

    private let resourceKeys: Set<URLResourceKey> = [
        .nameKey,
        .localizedNameKey,
        .isDirectoryKey,
        .isPackageKey,
        .isHiddenKey,
        .isSymbolicLinkKey,
        .isAliasFileKey,
        .isReadableKey,
        .fileSizeKey,
        .totalFileSizeKey,
        .creationDateKey,
        .contentModificationDateKey,
        .contentAccessDateKey,
        .localizedTypeDescriptionKey,
        .contentTypeKey,
        .tagNamesKey
    ]

    public init() {}

    /// 解析用户输入的路径（支持 ~ 展开、$HOME 环境变量、相对路径及首尾空白清理）
    public func resolvePath(_ rawInput: String, relativeTo baseURL: URL? = nil) -> URL? {
        var trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        // 去掉外层成对引号（方便直接粘贴终端里的带引号路径）
        if (trimmed.hasPrefix("\"") && trimmed.hasSuffix("\"")) || (trimmed.hasPrefix("'") && trimmed.hasSuffix("'")) {
            trimmed = String(trimmed.dropFirst().dropLast())
        }
        guard !trimmed.isEmpty else { return nil }

        // 支持 file:// URL 粘贴直接跳转
        if trimmed.hasPrefix("file://"), let fileURL = URL(string: trimmed) {
            return fileURL.standardizedFileURL
        }

        // 支持常见环境变量展开（如 $HOME）
        if trimmed.contains("$HOME") {
            trimmed = trimmed.replacingOccurrences(
                of: "$HOME",
                with: FileManager.default.homeDirectoryForCurrentUser.path
            )
        }

        let expanded: String
        if trimmed == "~" {
            expanded = FileManager.default.homeDirectoryForCurrentUser.path
        } else if trimmed.hasPrefix("~/") {
            let suffix = String(trimmed.dropFirst(2))
            expanded = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(suffix).path
        } else if trimmed.hasPrefix("/") {
            expanded = trimmed
        } else if let baseURL {
            expanded = baseURL.appendingPathComponent(trimmed).path
        } else {
            expanded = (trimmed as NSString).expandingTildeInPath
        }

        return URL(fileURLWithPath: expanded).standardizedFileURL
    }

    /// 校验目标路径是否存在且为目录
    public func validateDirectory(_ url: URL) throws -> URL {
        let standardized = url.standardizedFileURL
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: standardized.path, isDirectory: &isDir) else {
            throw WayfinderError.directoryNotFound(standardized.path)
        }
        guard isDir.boolValue else {
            throw WayfinderError.notADirectory(standardized.path)
        }
        return standardized
    }

    /// 读取 POSIX dev+inode 作为稳定 FileID 及权限字符串
    private func readPOSIXMetadata(for url: URL) -> (id: FileID, permissions: String) {
        var st = stat()
        guard lstat(url.path, &st) == 0 else {
            return (FileID(fallbackPath: url.path), "")
        }
        let fid = FileID(
            device: UInt64(bitPattern: Int64(st.st_dev)),
            inode: UInt64(st.st_ino)
        )
        let mode = st.st_mode
        let bits: [(mode_t, Character)] = [
            (S_IRUSR, "r"), (S_IWUSR, "w"), (S_IXUSR, "x"),
            (S_IRGRP, "r"), (S_IWGRP, "w"), (S_IXGRP, "x"),
            (S_IROTH, "r"), (S_IWOTH, "w"), (S_IXOTH, "x")
        ]
        let perms = String(bits.map { (mode & $0.0) != 0 ? $0.1 : "-" })
        return (fid, perms)
    }

    /// 读取单个文件条目完整元数据
    public func makeFileItem(at url: URL, relativeSubpath: String? = nil) -> FileItem {
        let standardized = url.standardizedFileURL
        let values = try? standardized.resourceValues(forKeys: resourceKeys)
        let posix = readPOSIXMetadata(for: standardized)

        let isDirectory = values?.isDirectory ?? false
        let isPackage = values?.isPackage ?? false
        let isHidden = values?.isHidden ?? standardized.lastPathComponent.hasPrefix(".")
        let isSymbolicLink = values?.isSymbolicLink ?? false
        let isAlias = values?.isAliasFile ?? false
        let isReadable = values?.isReadable ?? FileManager.default.isReadableFile(atPath: standardized.path)

        let kind: FileKind
        if isSymbolicLink {
            kind = .symlink
        } else if isAlias {
            kind = .alias
        } else if isPackage {
            kind = .package
        } else if isDirectory {
            kind = .directory
        } else {
            kind = .file
        }

        let symlinkTarget: String? = isSymbolicLink
            ? (try? FileManager.default.destinationOfSymbolicLink(atPath: standardized.path))
            : nil

        let fileSize: Int64? = {
            if isDirectory && !isPackage { return nil }
            if let total = values?.totalFileSize { return Int64(total) }
            if let size = values?.fileSize { return Int64(size) }
            return nil
        }()

        let typeDescription = values?.localizedTypeDescription
            ?? (isDirectory ? "Folder" : "Document")
        let name = values?.name ?? standardized.lastPathComponent
        let isCloudPlaceholder: Bool = {
            if name.hasPrefix(".") && name.hasSuffix(".icloud") {
                return true
            }
            if let vals = try? standardized.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]),
               vals.isUbiquitousItem == true,
               let status = vals.ubiquitousItemDownloadingStatus,
               status == .notDownloaded {
                return true
            }
            return false
        }()

        let rawTagNames = (try? (standardized as NSURL).resourceValues(forKeys: [.tagNamesKey])[.tagNamesKey] as? [String]) ?? []
        let tags = rawTagNames.map { FinderTag(name: $0, colorIndex: FinderTag.inferredColorIndex(for: $0)) }

        return FileItem(
            id: posix.id,
            url: standardized,
            name: name,
            kind: kind,
            isDirectory: isDirectory,
            isPackage: isPackage,
            isHidden: isHidden,
            isSymbolicLink: isSymbolicLink,
            isReadable: isReadable,
            isCloudPlaceholder: isCloudPlaceholder,
            symlinkTarget: symlinkTarget,
            fileSize: fileSize,
            creationDate: values?.creationDate,
            modificationDate: values?.contentModificationDate,
            accessDate: values?.contentAccessDate,
            typeDescription: typeDescription,
            contentTypeIdentifier: values?.contentType?.identifier,
            fileExtension: standardized.pathExtension.lowercased(),
            posixPermissions: posix.permissions,
            tags: tags,
            relativeSubpath: relativeSubpath
        )
    }

    /// 读取目录内容并按配置排序
    public func listDirectory(
        at directoryURL: URL,
        showHidden: Bool,
        sort: SortDescriptorConfig,
        folderSizes: [URL: FolderSizeResult] = [:]
    ) throws -> [FileItem] {
        let validURL = try validateDirectory(directoryURL)
        let options: FileManager.DirectoryEnumerationOptions = showHidden ? [] : [.skipsHiddenFiles]
        let urls = try FileManager.default.contentsOfDirectory(
            at: validURL,
            includingPropertiesForKeys: Array(resourceKeys),
            options: options
        )
        let items = urls.map { makeFileItem(at: $0) }
        return sortItems(items, by: sort, folderSizes: folderSizes)
    }

    /// 仅列出子目录（供侧边栏目录树与面包屑子目录弹出菜单使用）
    public func listSubdirectories(at directoryURL: URL, showHidden: Bool) -> [FileItem] {
        let options: FileManager.DirectoryEnumerationOptions = showHidden
            ? [.skipsPackageDescendants]
            : [.skipsHiddenFiles, .skipsPackageDescendants]
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directoryURL.standardizedFileURL,
            includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey, .isHiddenKey, .nameKey],
            options: options
        ) else {
            return []
        }

        let folders = urls.compactMap { url -> FileItem? in
            let item = makeFileItem(at: url)
            return item.isBrowsableFolder ? item : nil
        }

        return folders.sorted { lhs, rhs in
            lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    /// 统一排序逻辑：支持文件夹置顶 + 自然数字顺序
    public func sortItems(
        _ items: [FileItem],
        by config: SortDescriptorConfig,
        folderSizes: [URL: FolderSizeResult] = [:]
    ) -> [FileItem] {
        items.sorted { lhs, rhs in
            if config.foldersFirst && lhs.isBrowsableFolder != rhs.isBrowsableFolder {
                return lhs.isBrowsableFolder && !rhs.isBrowsableFolder
            }

            let comparison: ComparisonResult
            switch config.field {
            case .name:
                comparison = lhs.name.localizedStandardCompare(rhs.name)
            case .dateModified:
                let lDate = lhs.modificationDate ?? .distantPast
                let rDate = rhs.modificationDate ?? .distantPast
                if lDate == rDate {
                    comparison = lhs.name.localizedStandardCompare(rhs.name)
                } else {
                    comparison = lDate < rDate ? .orderedAscending : .orderedDescending
                }
            case .size:
                let lSize = lhs.isBrowsableFolder
                    ? (folderSizes[lhs.url]?.totalBytes ?? -1)
                    : (lhs.fileSize ?? -1)
                let rSize = rhs.isBrowsableFolder
                    ? (folderSizes[rhs.url]?.totalBytes ?? -1)
                    : (rhs.fileSize ?? -1)
                if lSize == rSize {
                    comparison = lhs.name.localizedStandardCompare(rhs.name)
                } else {
                    comparison = lSize < rSize ? .orderedAscending : .orderedDescending
                }
            case .kind:
                let typeCmp = lhs.typeDescription.localizedStandardCompare(rhs.typeDescription)
                comparison = typeCmp == .orderedSame
                    ? lhs.name.localizedStandardCompare(rhs.name)
                    : typeCmp
            case .fileExtension:
                let extCmp = lhs.fileExtension.localizedStandardCompare(rhs.fileExtension)
                comparison = extCmp == .orderedSame
                    ? lhs.name.localizedStandardCompare(rhs.name)
                    : extCmp
            }

            if comparison == .orderedSame {
                return lhs.url.path < rhs.url.path
            }
            return config.ascending ? (comparison == .orderedAscending) : (comparison == .orderedDescending)
        }
    }

    /// 递归搜索当前目录下的匹配项（带数量上限与 Task 取消检查）
    public func searchRecursively(
        in rootURL: URL,
        query: String,
        showHidden: Bool,
        maxResults: Int = 500
    ) async -> [FileItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let rootPath = rootURL.standardizedFileURL.path

        return await Task.detached(priority: .userInitiated) { [resourceKeys] in
            var matches: [FileItem] = []
            let options: FileManager.DirectoryEnumerationOptions = showHidden
                ? [.skipsPackageDescendants]
                : [.skipsHiddenFiles, .skipsPackageDescendants]

            guard let enumerator = FileManager.default.enumerator(
                at: rootURL.standardizedFileURL,
                includingPropertiesForKeys: Array(resourceKeys),
                options: options
            ) else {
                return []
            }

            let rootPrefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
            while let next = enumerator.nextObject() as? URL {
                if Task.isCancelled { break }
                let name = next.lastPathComponent
                if name.localizedCaseInsensitiveContains(trimmed) {
                    let fullPath = next.standardizedFileURL.path
                    let relPath = fullPath.hasPrefix(rootPrefix)
                        ? String(fullPath.dropFirst(rootPrefix.count))
                        : name
                    let parentRel = (relPath as NSString).deletingLastPathComponent
                    let displayRel = parentRel.isEmpty ? "." : parentRel
                    matches.append(self.makeFileItem(at: next, relativeSubpath: displayRel))
                    if matches.count >= maxResults { break }
                }
            }
            return matches
        }.value
    }

    /// 预检测复制/移动中会出现的同名冲突项
    public func detectConflict(source: URL, destinationDirectory: URL, isMove: Bool) -> FileConflict? {
        let src = source.standardizedFileURL
        let dst = destinationDirectory.standardizedFileURL.appendingPathComponent(src.lastPathComponent)
        if isMove && src == dst { return nil }
        guard FileManager.default.fileExists(atPath: dst.path) else { return nil }

        let srcItem = makeFileItem(at: src)
        let dstItem = makeFileItem(at: dst)
        return FileConflict(
            sourceURL: src,
            destinationURL: dst,
            sourceSize: srcItem.fileSize,
            destinationSize: dstItem.fileSize,
            sourceModified: srcItem.modificationDate,
            destinationModified: dstItem.modificationDate,
            isMove: isMove
        )
    }

    /// 为避免静默覆盖，自动生成不冲突的目标 URL（如 `name (2).ext`）
    public func uniqueDestinationURL(for sourceName: String, in directoryURL: URL) -> URL {
        let fm = FileManager.default
        let baseDestination = directoryURL.appendingPathComponent(sourceName)
        if !fm.fileExists(atPath: baseDestination.path) {
            return baseDestination
        }

        let ext = (sourceName as NSString).pathExtension
        let stem = ext.isEmpty
            ? sourceName
            : (sourceName as NSString).deletingPathExtension

        var counter = 2
        while true {
            let candidateName = ext.isEmpty
                ? "\(stem) (\(counter))"
                : "\(stem) (\(counter)).\(ext)"
            let candidateURL = directoryURL.appendingPathComponent(candidateName)
            if !fm.fileExists(atPath: candidateURL.path) {
                return candidateURL
            }
            counter += 1
        }
    }

    /// 新建文件夹
    public func createFolder(named rawName: String, in directoryURL: URL) throws -> URL {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw WayfinderError.emptyName }
        guard !trimmed.contains("/") && !trimmed.contains(":") else {
            throw WayfinderError.invalidName(trimmed)
        }
        let targetURL = uniqueDestinationURL(for: trimmed, in: directoryURL)
        try FileManager.default.createDirectory(at: targetURL, withIntermediateDirectories: false)
        return targetURL.standardizedFileURL
    }

    /// 按模板新建文件（自动防重名）
    public func createFile(template: NewFileTemplate, in directoryURL: URL) throws -> URL {
        let targetURL = uniqueDestinationURL(for: template.rawValue, in: directoryURL)
        try Data(template.defaultContent.utf8).write(to: targetURL, options: .atomic)
        return targetURL.standardizedFileURL
    }

    /// 重命名文件或文件夹（禁止静默覆盖已存在项）
    public func renameItem(at sourceURL: URL, to rawNewName: String) throws -> URL {
        let trimmed = rawNewName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw WayfinderError.emptyName }
        guard !trimmed.contains("/") && !trimmed.contains(":") else {
            throw WayfinderError.invalidName(trimmed)
        }

        let standardizedSource = sourceURL.standardizedFileURL
        let destination = standardizedSource
            .deletingLastPathComponent()
            .appendingPathComponent(trimmed)
            .standardizedFileURL

        if standardizedSource == destination {
            return destination
        }

        let isCaseOnlyChange = standardizedSource.path.lowercased() == destination.path.lowercased()
        if !isCaseOnlyChange && FileManager.default.fileExists(atPath: destination.path) {
            throw WayfinderError.destinationConflict(trimmed)
        }

        try FileManager.default.moveItem(at: standardizedSource, to: destination)
        return destination
    }

    /// 按冲突策略复制单个条目（支持 APFS clone，替换时旧文件安全移入废纸篓）
    public func copyItem(
        _ source: URL,
        to destinationDirectory: URL,
        resolution: ConflictResolution = .keepBoth
    ) throws -> URL? {
        let validDest = try validateDirectory(destinationDirectory)
        let src = source.standardizedFileURL
        if isURL(validDest, insideOrEqualTo: src) {
            throw WayfinderError.cannotMoveIntoSelf(src.lastPathComponent)
        }

        let directTarget = validDest.appendingPathComponent(src.lastPathComponent)
        let target: URL
        if FileManager.default.fileExists(atPath: directTarget.path) {
            switch resolution {
            case .skip:
                return nil
            case .keepBoth:
                target = uniqueDestinationURL(for: src.lastPathComponent, in: validDest)
            case .replace:
                if directTarget.standardizedFileURL == src {
                    target = uniqueDestinationURL(for: src.lastPathComponent, in: validDest)
                } else {
                    try FileManager.default.trashItem(at: directTarget, resultingItemURL: nil)
                    target = directTarget
                }
            }
        } else {
            target = directTarget
        }

        try SystemIntegrationService.cloneOrCopyItem(from: src, to: target)
        return target.standardizedFileURL
    }

    /// 批量复制（兼容旧调用，默认 keepBoth 防覆盖）
    public func copyItems(_ sourceURLs: [URL], to destinationDirectory: URL) throws -> [URL] {
        var created: [URL] = []
        for source in sourceURLs {
            if let result = try copyItem(source, to: destinationDirectory, resolution: .keepBoth) {
                created.append(result)
            }
        }
        return created
    }

    /// 按冲突策略安全移动单个条目（同卷原子移动，跨卷复制并执行完整性校验后再移源，替换时旧文件安全入废纸篓）
    public func moveItem(
        _ source: URL,
        to destinationDirectory: URL,
        resolution: ConflictResolution = .keepBoth,
        verificationMode: CrossVolumeVerificationMode = .standard
    ) throws -> URL? {
        let validDest = try validateDirectory(destinationDirectory)
        let src = source.standardizedFileURL
        if src.deletingLastPathComponent().standardizedFileURL == validDest {
            return src
        }
        if isURL(validDest, insideOrEqualTo: src) {
            throw WayfinderError.cannotMoveIntoSelf(src.lastPathComponent)
        }

        let directTarget = validDest.appendingPathComponent(src.lastPathComponent)
        let target: URL
        if FileManager.default.fileExists(atPath: directTarget.path) {
            switch resolution {
            case .skip:
                return nil
            case .keepBoth:
                target = uniqueDestinationURL(for: src.lastPathComponent, in: validDest)
            case .replace:
                try FileManager.default.trashItem(at: directTarget, resultingItemURL: nil)
                target = directTarget
            }
        } else {
            target = directTarget
        }

        try SystemIntegrationService.safeMoveItem(from: src, to: target, verificationMode: verificationMode)
        return target.standardizedFileURL
    }

    /// 批量移动（兼容旧调用，默认 keepBoth 防覆盖）
    public func moveItems(_ sourceURLs: [URL], to destinationDirectory: URL) throws -> [URL] {
        var moved: [URL] = []
        for source in sourceURLs {
            if let result = try moveItem(source, to: destinationDirectory, resolution: .keepBoth) {
                moved.append(result)
            }
        }
        return moved
    }

    /// 同目录复制副本（Duplicate，使用 APFS clone 秒级完成）
    public func duplicateItems(_ sourceURLs: [URL]) throws -> [URL] {
        var created: [URL] = []
        for source in sourceURLs.map(\.standardizedFileURL) {
            let parent = source.deletingLastPathComponent()
            let ext = source.pathExtension
            let stem = ext.isEmpty
                ? source.lastPathComponent
                : (source.lastPathComponent as NSString).deletingPathExtension
            let suggested = ext.isEmpty ? "\(stem) copy" : "\(stem) copy.\(ext)"
            let target = uniqueDestinationURL(for: suggested, in: parent)
            try SystemIntegrationService.cloneOrCopyItem(from: source, to: target)
            created.append(target.standardizedFileURL)
        }
        return created
    }

    /// 创建符号链接
    public func createSymlink(for sourceURL: URL) throws -> URL {
        let src = sourceURL.standardizedFileURL
        let parent = src.deletingLastPathComponent()
        let linkURL = uniqueDestinationURL(for: "\(src.lastPathComponent) symlink", in: parent)
        try FileManager.default.createSymbolicLink(at: linkURL, withDestinationURL: src)
        return linkURL.standardizedFileURL
    }

    /// 安全移入系统废纸篓（永不执行永久 rm），返回原始路径与废纸篓路径映射供撤销还原
    public func moveToTrashWithMapping(_ urls: [URL]) throws -> [(originalURL: URL, trashedURL: URL)] {
        var pairs: [(originalURL: URL, trashedURL: URL)] = []
        for url in urls.map(\.standardizedFileURL) {
            var resultingURL: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &resultingURL)
            if let finalURL = resultingURL as URL? {
                pairs.append((originalURL: url, trashedURL: finalURL.standardizedFileURL))
            }
        }
        return pairs
    }

    /// 安全移入系统废纸篓
    public func moveToTrash(_ urls: [URL]) throws -> [URL] {
        try moveToTrashWithMapping(urls).map(\.trashedURL)
    }

    /// 列出已挂载的磁盘卷
    public func mountedVolumes() -> [VolumeInfo] {
        let keys: [URLResourceKey] = [
            .volumeNameKey,
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey,
            .volumeIsInternalKey,
            .volumeIsRemovableKey,
            .volumeIsEjectableKey
        ]
        guard let urls = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: keys,
            options: [.skipHiddenVolumes]
        ) else {
            return []
        }

        return urls.compactMap { url in
            let values = try? url.resourceValues(forKeys: Set(keys))
            let name = values?.volumeName ?? url.lastPathComponent
            let total = values?.volumeTotalCapacity.map(Int64.init)
            let available = values?.volumeAvailableCapacityForImportantUsage
                ?? values?.volumeAvailableCapacity.map(Int64.init)
            return VolumeInfo(
                url: url.standardizedFileURL,
                name: name.isEmpty ? "Macintosh HD" : name,
                totalCapacity: total,
                availableCapacity: available,
                isInternal: values?.volumeIsInternal ?? true,
                isRemovable: values?.volumeIsRemovable ?? false,
                isEjectable: values?.volumeIsEjectable ?? false
            )
        }
    }

    /// 查询目录所在卷的可用空间
    public func availableDiskSpace(for directoryURL: URL) -> Int64? {
        let values = try? directoryURL.resourceValues(
            forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]
        )
        return values?.volumeAvailableCapacityForImportantUsage
            ?? values?.volumeAvailableCapacity.map(Int64.init)
    }

    /// 分块流式计算单个文件的 MD5 + SHA-256 双哈希
    public func computeChecksums(for fileURL: URL) async throws -> FileChecksums {
        try await Task.detached(priority: .utility) {
            let handle = try FileHandle(forReadingFrom: fileURL)
            defer { try? handle.close() }

            var md5 = Insecure.MD5()
            var sha256 = SHA256()

            while true {
                if Task.isCancelled {
                    throw CancellationError()
                }
                let chunk = try handle.read(upToCount: 1_048_576) ?? Data()
                if chunk.isEmpty { break }
                md5.update(data: chunk)
                sha256.update(data: chunk)
            }

            let md5Hex = md5.finalize().map { String(format: "%02x", $0) }.joined()
            let shaHex = sha256.finalize().map { String(format: "%02x", $0) }.joined()
            return FileChecksums(md5: md5Hex, sha256: shaHex)
        }.value
    }

    /// 读取文本文件的安全前缀用于检视面板预览
    public func readTextPreview(at url: URL, maxBytes: Int = 16_384) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: maxBytes), !data.isEmpty else { return nil }
        if data.prefix(512).contains(0) {
            return nil
        }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
    }

    /// 检查 candidate 是否位于 ancestor 目录内部（或完全相同）
    public func isURL(_ candidate: URL, insideOrEqualTo ancestor: URL) -> Bool {
        let candPath = candidate.standardizedFileURL.path
        let ancPath = ancestor.standardizedFileURL.path
        if candPath == ancPath { return true }
        let prefix = ancPath.hasSuffix("/") ? ancPath : ancPath + "/"
        return candPath.hasPrefix(prefix)
    }

    /// 广度优先（BFS）递归收集可展开子目录快照，供树形视图“一键展开全部”使用
    /// 采用层级优先遍历、符号链接跳过与上限保护，避免超大目录或循环链接卡死主线程
    public func collectTreeExpansion(
        at rootURL: URL,
        showHidden: Bool,
        sort: SortDescriptorConfig,
        folderSizes: [URL: FolderSizeResult] = [:],
        maxDepth: Int = 8,
        maxFolders: Int = 400,
        maxTotalItems: Int = 5_000
    ) -> TreeExpansionSnapshot {
        let rootStd = rootURL.standardizedFileURL
        guard let rootItems = try? listDirectory(
            at: rootStd,
            showHidden: showHidden,
            sort: sort,
            folderSizes: folderSizes
        ) else {
            return TreeExpansionSnapshot(
                expandedFolderURLs: [],
                childrenByFolder: [:],
                totalItemCount: 0,
                reachedLimit: false
            )
        }

        var expanded: Set<URL> = []
        var childrenMap: [URL: [FileItem]] = [:]
        var visitedCanonical: Set<String> = [rootStd.resolvingSymlinksInPath().standardizedFileURL.path]
        var totalItems = rootItems.count
        var reachedLimit = false

        var queue: [(url: URL, depth: Int)] = []
        for item in rootItems where item.isBrowsableFolder && !item.isSymbolicLink {
            queue.append((item.url.standardizedFileURL, 1))
        }

        var head = 0
        while head < queue.count {
            if Task.isCancelled { break }
            let (folderURL, depth) = queue[head]
            head += 1

            if depth > maxDepth {
                reachedLimit = true
                continue
            }
            if expanded.count >= maxFolders || totalItems >= maxTotalItems {
                reachedLimit = true
                break
            }

            let canonical = folderURL.resolvingSymlinksInPath().standardizedFileURL.path
            if visitedCanonical.contains(canonical) {
                continue
            }
            visitedCanonical.insert(canonical)

            guard let children = try? listDirectory(
                at: folderURL,
                showHidden: showHidden,
                sort: sort,
                folderSizes: folderSizes
            ) else {
                continue
            }

            expanded.insert(folderURL)
            childrenMap[folderURL] = children
            totalItems += children.count

            if depth < maxDepth {
                for child in children where child.isBrowsableFolder && !child.isSymbolicLink {
                    queue.append((child.url.standardizedFileURL, depth + 1))
                }
            } else if children.contains(where: { $0.isBrowsableFolder && !$0.isSymbolicLink }) {
                reachedLimit = true
            }
        }

        return TreeExpansionSnapshot(
            expandedFolderURLs: expanded,
            childrenByFolder: childrenMap,
            totalItemCount: totalItems,
            reachedLimit: reachedLimit
        )
    }
}
