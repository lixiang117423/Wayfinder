// WayfinderCore 完整单元测试：覆盖稳定 FileID、Diff、分组、撤销重做栈、批量重命名、冲突处理、压缩解压、路径补全与双哈希

import Foundation
import XCTest
@testable import WayfinderCore

final class WayfinderCoreTests: XCTestCase {
    private var sandboxURL: URL!
    private let service = FileSystemService()

    override func setUpWithError() throws {
        let base = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("tmp/wayfinder_tests", isDirectory: true)
        sandboxURL = base.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: sandboxURL, withIntermediateDirectories: true)
    }

    func testFoldersFirstAndNaturalSorting() throws {
        try FileManager.default.createDirectory(
            at: sandboxURL.appendingPathComponent("z_folder"),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: sandboxURL.appendingPathComponent("a_folder"),
            withIntermediateDirectories: true
        )
        try Data("1".utf8).write(to: sandboxURL.appendingPathComponent("file10.txt"))
        try Data("2".utf8).write(to: sandboxURL.appendingPathComponent("file2.txt"))
        try Data("3".utf8).write(to: sandboxURL.appendingPathComponent(".secret"))

        let visible = try service.listDirectory(
            at: sandboxURL,
            showHidden: false,
            sort: SortDescriptorConfig(field: .name, ascending: true, foldersFirst: true)
        )
        XCTAssertEqual(visible.map(\.name), ["a_folder", "z_folder", "file2.txt", "file10.txt"])

        let withHidden = try service.listDirectory(
            at: sandboxURL,
            showHidden: true,
            sort: SortDescriptorConfig(field: .name, ascending: true, foldersFirst: true)
        )
        XCTAssertTrue(withHidden.contains(where: { $0.name == ".secret" }))
    }

    func testStableFileIDAcrossRenameAndDirectoryDiff() throws {
        let fileA = sandboxURL.appendingPathComponent("alpha.txt")
        let fileB = sandboxURL.appendingPathComponent("beta.txt")
        try Data("hello".utf8).write(to: fileA)
        try Data("world".utf8).write(to: fileB)

        let beforeItems = try service.listDirectory(at: sandboxURL, showHidden: false, sort: SortDescriptorConfig())
        let originalAlphaID = try XCTUnwrap(beforeItems.first(where: { $0.name == "alpha.txt" })?.id)

        // 重命名后 FileID (dev + inode) 保持不变
        let renamedURL = try service.renameItem(at: fileA, to: "alpha_renamed.txt")
        let fileC = sandboxURL.appendingPathComponent("gamma.txt")
        try Data("new".utf8).write(to: fileC)

        let afterItems = try service.listDirectory(at: sandboxURL, showHidden: false, sort: SortDescriptorConfig())
        let renamedAlphaID = try XCTUnwrap(afterItems.first(where: { $0.url == renamedURL })?.id)
        XCTAssertEqual(originalAlphaID, renamedAlphaID)

        let diff = DirectoryOrganizer.diff(old: beforeItems, new: afterItems)
        XCTAssertEqual(diff.inserted.count, 1)
        XCTAssertTrue(diff.updated.contains(originalAlphaID))
        XCTAssertTrue(diff.removed.isEmpty)
    }

    func testGroupingAndQuickFilters() throws {
        try FileManager.default.createDirectory(at: sandboxURL.appendingPathComponent("DocsDir"), withIntermediateDirectories: true)
        try Data("print('hi')".utf8).write(to: sandboxURL.appendingPathComponent("script.py"))
        try Data(repeating: 0, count: 200).write(to: sandboxURL.appendingPathComponent("photo.png"))

        let items = try service.listDirectory(at: sandboxURL, showHidden: false, sort: SortDescriptorConfig())
        let groupedByKind = DirectoryOrganizer.group(items, by: .kind)
        XCTAssertGreaterThanOrEqual(groupedByKind.count, 2)
        XCTAssertEqual(groupedByKind.first?.title, "Folders")

        let codeOnly = items.filter { DirectoryOrganizer.matchesQuickFilter($0, filter: .code) }
        XCTAssertEqual(codeOnly.map(\.name), ["script.py"])

        let imagesOnly = items.filter { DirectoryOrganizer.matchesQuickFilter($0, filter: .images) }
        XCTAssertEqual(imagesOnly.map(\.name), ["photo.png"])
    }

    func testSafeCopyMoveConflictAndUndoRedoStack() throws {
        let dirA = try service.createFolder(named: "FolderA", in: sandboxURL)
        let dirB = try service.createFolder(named: "FolderB", in: sandboxURL)

        let srcFile = dirA.appendingPathComponent("report.txt")
        try Data("hello wayfinder".utf8).write(to: srcFile)

        // 复制并检测冲突
        let copied1 = try service.copyItems([srcFile], to: dirB)
        XCTAssertEqual(copied1.first?.lastPathComponent, "report.txt")
        XCTAssertNotNil(service.detectConflict(source: srcFile, destinationDirectory: dirB, isMove: false))

        // keepBoth 自动避免覆盖
        let copied2 = try service.copyItems([srcFile], to: dirB)
        XCTAssertEqual(copied2.first?.lastPathComponent, "report (2).txt")

        // 禁止移动到自身内部
        XCTAssertThrowsError(try service.moveItems([dirA], to: dirA))

        // 撤销与重做：重命名 + 移动
        let undoStack = UndoStack()
        let renamed = try service.renameItem(at: copied2[0], to: "final.txt")
        undoStack.record(.rename(oldURL: copied2[0], newURL: renamed))
        XCTAssertTrue(FileManager.default.fileExists(atPath: renamed.path))

        _ = try undoStack.undo(using: service)
        XCTAssertTrue(FileManager.default.fileExists(atPath: copied2[0].path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: renamed.path))

        _ = try undoStack.redo(using: service)
        XCTAssertTrue(FileManager.default.fileExists(atPath: renamed.path))
    }

    func testBatchRenameRegexNumberingAndTwoPhaseSwap() throws {
        let f1 = sandboxURL.appendingPathComponent("img_a.png")
        let f2 = sandboxURL.appendingPathComponent("img_b.png")
        try Data("1".utf8).write(to: f1)
        try Data("2".utf8).write(to: f2)

        let items = try service.listDirectory(at: sandboxURL, showHidden: false, sort: SortDescriptorConfig())
        var rule = BatchRenameRule()
        rule.findText = "^img_"
        rule.replaceText = "fig_"
        rule.useRegex = true
        rule.addSequenceNumber = true
        rule.sequenceStart = 1
        rule.sequenceDigits = 2

        let preview = BatchRenameEngine.preview(items: items, rule: rule)
        XCTAssertEqual(preview.map(\.proposedName), ["fig_a_01.png", "fig_b_02.png"])
        XCTAssertFalse(preview.contains(where: \.hasConflict))

        let pairs = try BatchRenameEngine.execute(previewItems: preview)
        XCTAssertEqual(pairs.count, 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: sandboxURL.appendingPathComponent("fig_a_01.png").path))

        // 验证撤销批量重命名
        let undoStack = UndoStack()
        undoStack.record(.batchRename(pairs: pairs))
        _ = try undoStack.undo(using: service)
        XCTAssertTrue(FileManager.default.fileExists(atPath: f1.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: f2.path))
    }

    func testZipCompressExtractAndPathAutocomplete() async throws {
        let dir = try service.createFolder(named: "ProjectAlpha", in: sandboxURL)
        let note = dir.appendingPathComponent("readme.txt")
        try Data("archive test".utf8).write(to: note)

        // 路径自动补全
        let ac = SystemIntegrationService.autocompletePath(sandboxURL.path + "/Pro")
        XCTAssertTrue(ac.completed.hasSuffix("/ProjectAlpha/"))
        XCTAssertEqual(ac.suggestions, ["ProjectAlpha"])

        // 压缩与解压闭环
        let zipURL = try await SystemIntegrationService.compressToZip(urls: [note], in: dir, service: service)
        XCTAssertTrue(FileManager.default.fileExists(atPath: zipURL.path))
        let extractedDir = try await SystemIntegrationService.extractArchive(at: zipURL, service: service)
        XCTAssertTrue(FileManager.default.fileExists(atPath: extractedDir.appendingPathComponent("readme.txt").path))

        // 路径格式
        let quoted = SystemIntegrationService.formatPath(URL(fileURLWithPath: "/tmp/my file.txt"), style: .shellQuoted)
        XCTAssertEqual(quoted, "'/tmp/my file.txt'")
    }

    func testRecursiveSearchAndFolderSize() async throws {
        let nested = sandboxURL.appendingPathComponent("alpha/beta", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        let payload = Data(repeating: 65, count: 4096)
        let fileURL = nested.appendingPathComponent("target_notes.md")
        try payload.write(to: fileURL)

        let hits = await service.searchRecursively(in: sandboxURL, query: "target_notes", showHidden: false)
        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits.first?.name, "target_notes.md")
        XCTAssertEqual(hits.first?.relativeSubpath, "alpha/beta")

        let calculator = FolderSizeCalculator()
        let sizeResult = await calculator.calculateSize(for: sandboxURL.appendingPathComponent("alpha"), modificationDate: nil)
        XCTAssertGreaterThanOrEqual(sizeResult.totalBytes, 4096)
        XCTAssertEqual(sizeResult.itemCount, 2)
    }

    func testPathResolutionAndChecksums() async throws {
        let resolvedHome = service.resolvePath("~")
        XCTAssertEqual(resolvedHome, FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL)
        let resolvedQuoted = service.resolvePath("\"\(sandboxURL.path)\"")
        XCTAssertEqual(resolvedQuoted, sandboxURL.standardizedFileURL)

        let file = sandboxURL.appendingPathComponent("hash.txt")
        try Data("abc".utf8).write(to: file)
        let sums = try await service.computeChecksums(for: file)
        XCTAssertEqual(sums.md5, "900150983cd24fb0d6963f7d28e17f72")
        XCTAssertEqual(sums.sha256, "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    func testRaycastStyleFuzzyScoringAndFastSearch() async throws {
        let now = Date()
        let oldDate = now.addingTimeInterval(-86_400 * 60)

        let exact = FileItem(url: sandboxURL.appendingPathComponent("Wayfinder.app"), name: "Wayfinder.app", isDirectory: true, isPackage: true, modificationDate: oldDate)
        let prefix = FileItem(url: sandboxURL.appendingPathComponent("WayfinderCore.swift"), name: "WayfinderCore.swift", isDirectory: false, modificationDate: now)
        let fuzzy = FileItem(url: sandboxURL.appendingPathComponent("work_flow_notes.md"), name: "work_flow_notes.md", isDirectory: false, modificationDate: oldDate)
        let unrelated = FileItem(url: sandboxURL.appendingPathComponent("readme.txt"), name: "readme.txt", isDirectory: false, modificationDate: now)

        // 缩写模糊匹配 "wf" 应命中 Wayfinder 与 work_flow，且不命中 readme
        let rankedWF = FuzzySearchScorer.rank(items: [unrelated, fuzzy, prefix, exact], query: "wf", now: now)
        XCTAssertEqual(rankedWF.count, 3)
        XCTAssertFalse(rankedWF.contains(where: { $0.name == "readme.txt" }))

        // 精确主文件名优先于前缀匹配
        let rankedExact = FuzzySearchScorer.rank(items: [prefix, exact], query: "wayfinder", now: now)
        XCTAssertEqual(rankedExact.first?.name, "Wayfinder.app")

        // 多词空格匹配与 fd 极速子目录搜索
        let nested = sandboxURL.appendingPathComponent("soybean/rnaseq", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        let targetFile = nested.appendingPathComponent("soy_rna_counts.tsv")
        try Data("gene\tcount\n".utf8).write(to: targetFile)

        let fastHits = await SearchEngine.fastSubfolderSearch(
            in: sandboxURL,
            query: "soy counts",
            showHidden: false,
            service: service
        )
        XCTAssertEqual(fastHits.first?.name, "soy_rna_counts.tsv")

        // Raycast 官方 Deeplink 构造校验
        let deeplink = SearchEngine.raycastFileSearchURL(query: "soy rna")
        XCTAssertEqual(deeplink?.scheme, "raycast")
        XCTAssertTrue(deeplink?.absoluteString.contains("file-search/search-files") == true)
        XCTAssertTrue(deeplink?.absoluteString.contains("fallbackText=") == true)
    }

    func testCollectTreeExpansionAndAppearancePreferences() throws {
        // 构造三级目录树 + 隐藏子目录 + 循环符号链接
        let dirA = sandboxURL.appendingPathComponent("A", isDirectory: true)
        let dirA1 = dirA.appendingPathComponent("A1", isDirectory: true)
        let dirA2 = dirA1.appendingPathComponent("A2", isDirectory: true)
        let dirB = sandboxURL.appendingPathComponent("B", isDirectory: true)
        let hiddenDir = sandboxURL.appendingPathComponent(".hidden_dir", isDirectory: true)
        try FileManager.default.createDirectory(at: dirA2, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dirB, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: hiddenDir, withIntermediateDirectories: true)
        try Data("a".utf8).write(to: dirA2.appendingPathComponent("leaf.txt"))
        try Data("b".utf8).write(to: dirB.appendingPathComponent("notes.md"))
        try Data("h".utf8).write(to: hiddenDir.appendingPathComponent("secret.txt"))
        try FileManager.default.createSymbolicLink(
            at: dirB.appendingPathComponent("loop_link"),
            withDestinationURL: sandboxURL
        )

        // 默认不显示隐藏目录，应展开 A, B, A1, A2 共 4 个目录且无死循环
        let snapshot = service.collectTreeExpansion(
            at: sandboxURL,
            showHidden: false,
            sort: SortDescriptorConfig()
        )
        XCTAssertEqual(snapshot.expandedFolderURLs.count, 4)
        XCTAssertFalse(snapshot.reachedLimit)
        XCTAssertTrue(snapshot.expandedFolderURLs.contains(dirA2.standardizedFileURL))
        XCTAssertFalse(snapshot.expandedFolderURLs.contains(hiddenDir.standardizedFileURL))

        // 显示隐藏目录时应包含 .hidden_dir（共 5 个目录）
        let snapshotHidden = service.collectTreeExpansion(
            at: sandboxURL,
            showHidden: true,
            sort: SortDescriptorConfig()
        )
        XCTAssertEqual(snapshotHidden.expandedFolderURLs.count, 5)
        XCTAssertTrue(snapshotHidden.expandedFolderURLs.contains(hiddenDir.standardizedFileURL))

        // BFS 上限保护：maxFolders = 2 时优先展开顶层 A 与 B 并标记 reachedLimit
        let capped = service.collectTreeExpansion(
            at: sandboxURL,
            showHidden: false,
            sort: SortDescriptorConfig(),
            maxFolders: 2
        )
        XCTAssertEqual(capped.expandedFolderURLs.count, 2)
        XCTAssertTrue(capped.reachedLimit)
        XCTAssertTrue(capped.expandedFolderURLs.contains(dirA.standardizedFileURL))
        XCTAssertTrue(capped.expandedFolderURLs.contains(dirB.standardizedFileURL))

        // 旧版 AppPreferences JSON（无 appearanceStyle / lockRightPaneToDownloads 字段）向后兼容默认值
        let legacyJSON = #"{"language":"zh-Hans","showFileExtensions":true}"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(AppPreferences.self, from: legacyJSON)
        XCTAssertEqual(decoded.appearanceStyle, .liquidGlass)
        XCTAssertTrue(decoded.lockRightPaneToDownloads)

        let unlockedJSON = #"{"lockRightPaneToDownloads":false}"#.data(using: .utf8)!
        let unlocked = try JSONDecoder().decode(AppPreferences.self, from: unlockedJSON)
        XCTAssertFalse(unlocked.lockRightPaneToDownloads)

        // 标签栏绝对路径从后往前按完整目录层自适应截断
        let samplePath = "/Users/lixiang/Work/01_projects/manuscript/01_Nature_Food"
        let charWidth: (String) -> Double = { Double($0.count) }
        // 宽度足够时显示完整绝对路径
        XCTAssertEqual(
            SystemIntegrationService.abbreviatePathFromEnd(samplePath, maxWidth: 80, measure: charWidth),
            samplePath
        )
        // 宽度仅够容纳后两层时按完整目录边界截断为 …/manuscript/01_Nature_Food
        XCTAssertEqual(
            SystemIntegrationService.abbreviatePathFromEnd(samplePath, maxWidth: 30, measure: charWidth),
            "…/manuscript/01_Nature_Food"
        )
        // 更窄时仅保留最后一层
        XCTAssertEqual(
            SystemIntegrationService.abbreviatePathFromEnd(samplePath, maxWidth: 18, measure: charWidth),
            "…/01_Nature_Food"
        )

        // 鼠标拖动框选（Marquee）矩形归一化与普通/Cmd/Shift 多选集合运算
        let rect = MarqueeSelectionMath.normalizedRect(from: CGPoint(x: 200, y: 180), to: CGPoint(x: 40, y: 30))
        XCTAssertEqual(rect, CGRect(x: 40, y: 30, width: 160, height: 150))

        let idA = FileID(device: 1, inode: 101)
        let idB = FileID(device: 1, inode: 102)
        let idC = FileID(device: 1, inode: 103)
        XCTAssertEqual(
            MarqueeSelectionMath.computeSelection(hitIDs: [idB, idC], baseSelection: [idA], isCommand: false, isShift: false),
            [idB, idC]
        )
        XCTAssertEqual(
            MarqueeSelectionMath.computeSelection(hitIDs: [idB, idC], baseSelection: [idA, idB], isCommand: false, isShift: true),
            [idA, idB, idC]
        )
        XCTAssertEqual(
            MarqueeSelectionMath.computeSelection(hitIDs: [idB, idC], baseSelection: [idA, idB], isCommand: true, isShift: false),
            [idA, idC]
        )
    }

    func testBreadcrumbFoldingLocalizedKindAndDisplayPreferences() throws {
        // 1. 面包屑从尾部保留并折叠左侧前缀，始终保证当前目录（最后一段）不被裁切
        let segs = ["/", "Users", "lixiang", "Work", "01_projects", "01_微塑料Meta"]
        let measure: (String) -> Double = { Double($0.count * 8) }

        let allFit = SystemIntegrationService.visibleBreadcrumbSegments(
            segs, maxWidth: 600, ellipsisWidth: 26, separatorWidth: 14, measure: measure
        )
        XCTAssertTrue(allFit.hidden.isEmpty)
        XCTAssertEqual(allFit.shown, segs)

        let partial = SystemIntegrationService.visibleBreadcrumbSegments(
            segs, maxWidth: 240, ellipsisWidth: 26, separatorWidth: 14, measure: measure
        )
        XCTAssertFalse(partial.hidden.isEmpty)
        XCTAssertEqual(partial.shown.last, "01_微塑料Meta")
        XCTAssertEqual(partial.hidden + partial.shown, segs)

        let narrow = SystemIntegrationService.visibleBreadcrumbSegments(
            segs, maxWidth: 60, ellipsisWidth: 26, separatorWidth: 14, measure: measure
        )
        XCTAssertEqual(narrow.shown, ["01_微塑料Meta"])
        XCTAssertEqual(narrow.hidden.count, segs.count - 1)

        // 2. 种类列本地化 + 办公/科研扩展名映射表
        XCTAssertEqual(
            SystemIntegrationService.localizedKindDescription(
                fileExtension: "", isDirectory: true, isPackage: false, isSymbolicLink: false, language: .zhHans
            ),
            "文件夹"
        )
        XCTAssertEqual(
            SystemIntegrationService.localizedKindDescription(
                fileExtension: "docx", isDirectory: false, isPackage: false, isSymbolicLink: false, language: .zhHans
            ),
            "Word 文档"
        )
        XCTAssertEqual(
            SystemIntegrationService.localizedKindDescription(
                fileExtension: "xlsx", isDirectory: false, isPackage: false, isSymbolicLink: false, language: .zhHans
            ),
            "Excel 表格"
        )
        XCTAssertEqual(
            SystemIntegrationService.localizedKindDescription(
                fileExtension: "fasta", isDirectory: false, isPackage: false, isSymbolicLink: false, language: .zhHans
            ),
            "FASTA 序列"
        )
        XCTAssertEqual(
            SystemIntegrationService.localizedKindDescription(
                fileExtension: "bib", isDirectory: false, isPackage: false, isSymbolicLink: false, language: .zhHans
            ),
            "BibTeX 文献"
        )
        XCTAssertEqual(
            SystemIntegrationService.localizedKindDescription(
                fileExtension: "zip", isDirectory: false, isPackage: false, isSymbolicLink: false, language: .zhHans
            ),
            "ZIP 压缩包"
        )
        XCTAssertEqual(
            SystemIntegrationService.localizedKindDescription(
                fileExtension: "docx", isDirectory: false, isPackage: false, isSymbolicLink: false, language: .en
            ),
            "Word Document"
        )

        // 3. 新版显示偏好向后兼容解码（默认单标签隐藏标签栏、标准行高、右键菜单默认顺序）
        let legacyDecoded = try JSONDecoder().decode(AppPreferences.self, from: Data("{}".utf8))
        XCTAssertFalse(legacyDecoded.alwaysShowTabBar)
        XCTAssertTrue(legacyDecoded.focusFollowsMouse)
        XCTAssertEqual(legacyDecoded.listRowDensity, .standard)
        XCTAssertEqual(legacyDecoded.contextMenuOrder, FileContextMenuAction.defaultOrder)
        XCTAssertTrue(legacyDecoded.hiddenContextMenuActions.isEmpty)

        // 4. 自定义右键菜单顺序归一化、隐藏过滤与上下文条件（含一级直达压缩/解压）
        let normalized = FileContextMenuAction.normalizedOrder([.compress, .copy, .compress])
        XCTAssertEqual(normalized.prefix(2), [.compress, .copy])
        XCTAssertEqual(normalized.count, FileContextMenuAction.allCases.count)

        let dummyZip = FileItem(url: URL(fileURLWithPath: "/tmp/demo.zip"), name: "demo.zip", isDirectory: false)
        let visibleForZip = FileContextMenuAction.visibleActions(
            for: dummyZip,
            isDualPane: false,
            hasClipboard: false,
            selectedCount: 1,
            isArchive: true,
            order: [.compress, .extractArchive, .copy, .moveToTrash],
            hidden: [.airDrop, .tags]
        )
        XCTAssertEqual(Array(visibleForZip.prefix(4)), [.compress, .extractArchive, .copy, .moveToTrash])
        XCTAssertFalse(visibleForZip.contains(.airDrop))
        XCTAssertFalse(visibleForZip.contains(.paste))
        XCTAssertFalse(visibleForZip.contains(.copyToOppositePane))
        XCTAssertFalse(visibleForZip.contains(.toggleExpandFolder))
    }
}
