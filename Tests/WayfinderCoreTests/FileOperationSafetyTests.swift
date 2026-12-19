// 真实文件系统安全与边界集成测试：覆盖冲突矩阵、跨卷校验、撤销防护、剪贴板防误剪切、特殊文件名/Unicode/权限拒绝、树形截断上限与无 fd 搜索回退

import Foundation
import XCTest
@testable import WayfinderCore

final class FileOperationSafetyTests: XCTestCase {
    private var sandboxURL: URL!
    private let service = FileSystemService.shared

    override func setUpWithError() throws {
        // 使用项目内 tmp 目录（严禁写入系统 /tmp）
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let baseTmp = projectRoot.appendingPathComponent("tmp/safety_tests", isDirectory: true)
        try FileManager.default.createDirectory(at: baseTmp, withIntermediateDirectories: true)
        sandboxURL = baseTmp.appendingPathComponent("run_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: sandboxURL, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        // 测试后将沙箱移入废纸篓或还原权限，不调用 rm
        if let sandboxURL {
            // 恢复任何只读/无权限目录以便系统清理
            if let enumerator = FileManager.default.enumerator(at: sandboxURL, includingPropertiesForKeys: nil) {
                for case let url as URL in enumerator {
                    try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
                }
            }
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: sandboxURL.path)
            try? FileManager.default.trashItem(at: sandboxURL, resultingItemURL: nil)
        }
    }

    func testConflictMatrixReplaceKeepBothSkipAndFileVsDirectory() throws {
        let srcDir = try service.createFolder(named: "src", in: sandboxURL)
        let dstDir = try service.createFolder(named: "dst", in: sandboxURL)

        let srcFile = srcDir.appendingPathComponent("item.txt")
        let dstFile = dstDir.appendingPathComponent("item.txt")
        try Data("NEW_DATA".utf8).write(to: srcFile)
        try Data("OLD_DATA".utf8).write(to: dstFile)

        // 1) 冲突检测应命中
        let conflict = service.detectConflict(source: srcFile, destinationDirectory: dstDir, isMove: false)
        XCTAssertNotNil(conflict)
        XCTAssertEqual(conflict?.sourceSize, 8)
        XCTAssertEqual(conflict?.destinationSize, 8)

        // 2) Skip 策略：返回 nil 且旧文件保持原样
        let skipped = try service.copyItem(srcFile, to: dstDir, resolution: .skip)
        XCTAssertNil(skipped)
        XCTAssertEqual(try String(contentsOf: dstFile, encoding: .utf8), "OLD_DATA")

        // 3) KeepBoth 策略：保留原文件并生成 "item (2).txt"
        let kept = try service.copyItem(srcFile, to: dstDir, resolution: .keepBoth)
        XCTAssertEqual(kept?.lastPathComponent, "item (2).txt")
        XCTAssertEqual(try String(contentsOf: dstFile, encoding: .utf8), "OLD_DATA")

        // 4) Replace 策略：旧文件安全入废纸篓，目标更新为新内容
        let replaced = try service.copyItem(srcFile, to: dstDir, resolution: .replace)
        XCTAssertEqual(replaced, dstFile.standardizedFileURL)
        XCTAssertEqual(try String(contentsOf: dstFile, encoding: .utf8), "NEW_DATA")

        // 5) 源为文件而目标为同名目录：detectConflict 命中，keepBoth 不覆盖目录
        let collidingFolder = try service.createFolder(named: "clash", in: dstDir)
        let nestedInside = collidingFolder.appendingPathComponent("keep_me.txt")
        try Data("safe".utf8).write(to: nestedInside)
        let srcClashFile = srcDir.appendingPathComponent("clash")
        try Data("file_body".utf8).write(to: srcClashFile)

        XCTAssertNotNil(service.detectConflict(source: srcClashFile, destinationDirectory: dstDir, isMove: false))
        let safeCopy = try service.copyItem(srcClashFile, to: dstDir, resolution: .keepBoth)
        XCTAssertEqual(safeCopy?.lastPathComponent, "clash (2)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: nestedInside.path))
    }

    func testCrossVolumeVerificationSizeMtimeDirectoryAndSHA256() throws {
        let dir = try service.createFolder(named: "verify", in: sandboxURL)
        let src = dir.appendingPathComponent("source.bin")
        let dstGood = dir.appendingPathComponent("good.bin")
        let dstSizeBad = dir.appendingPathComponent("size_bad.bin")
        let dstHashBad = dir.appendingPathComponent("hash_bad.bin")

        let payload = Data("ABCD1234EFGH5678".utf8)
        try payload.write(to: src)
        try SystemIntegrationService.cloneOrCopyItem(from: src, to: dstGood)

        // 完全一致：标准与严格 SHA-256 均应通过
        XCTAssertNoThrow(try SystemIntegrationService.verifyCopyIntegrity(source: src, destination: dstGood, mode: .standard))
        XCTAssertNoThrow(try SystemIntegrationService.verifyCopyIntegrity(source: src, destination: dstGood, mode: .strictSHA256))

        // 目标缺失应报错
        XCTAssertThrowsError(try SystemIntegrationService.verifyCopyIntegrity(source: src, destination: dir.appendingPathComponent("missing.bin"), mode: .standard))

        // 字节数不一致应报错
        try Data("SHORT".utf8).write(to: dstSizeBad)
        XCTAssertThrowsError(try SystemIntegrationService.verifyCopyIntegrity(source: src, destination: dstSizeBad, mode: .standard))

        // 同大小同 mtime 但字节被篡改：严格 SHA-256 必须拦下
        try Data("XXXX1234EFGH5678".utf8).write(to: dstHashBad)
        let srcDate = try src.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate!
        try FileManager.default.setAttributes([.modificationDate: srcDate], ofItemAtPath: dstHashBad.path)
        XCTAssertThrowsError(try SystemIntegrationService.verifyCopyIntegrity(source: src, destination: dstHashBad, mode: .strictSHA256))

        // 目录级递归校验：缺失子文件或内容被改均应报错
        let srcFolder = try service.createFolder(named: "folder_src", in: dir)
        let sub = try service.createFolder(named: "nested", in: srcFolder)
        try Data("hello".utf8).write(to: sub.appendingPathComponent("a.txt"))
        let dstFolder = dir.appendingPathComponent("folder_dst")
        try SystemIntegrationService.cloneOrCopyItem(from: srcFolder, to: dstFolder)
        XCTAssertNoThrow(try SystemIntegrationService.verifyCopyIntegrity(source: srcFolder, destination: dstFolder, mode: .strictSHA256))

        // 篡改目标子文件内容
        try Data("HELLO".utf8).write(to: dstFolder.appendingPathComponent("nested/a.txt"))
        XCTAssertThrowsError(try SystemIntegrationService.verifyCopyIntegrity(source: srcFolder, destination: dstFolder, mode: .strictSHA256))
    }

    func testUndoGuardsAgainstExternalModificationsAndTrashRestore() throws {
        let undo = UndoStack()
        let dir = try service.createFolder(named: "undo_guard", in: sandboxURL)
        let original = dir.appendingPathComponent("draft.txt")
        try Data("v1".utf8).write(to: original)

        // 1) 重命名后，外部在原路径重建了新文件：撤销必须拒绝覆盖并抛冲突错误
        let renamed = try service.renameItem(at: original, to: "published.txt")
        undo.record(.rename(oldURL: original, newURL: renamed))
        try Data("external_new_file".utf8).write(to: original)

        XCTAssertThrowsError(try undo.undo(using: service))
        XCTAssertEqual(try String(contentsOf: original, encoding: .utf8), "external_new_file")
        XCTAssertTrue(FileManager.default.fileExists(atPath: renamed.path))

        // 2) 移入废纸篓后撤销还原，且当原路径被外部占用时安全避让
        let trashTarget = dir.appendingPathComponent("notes.md")
        try Data("trashed_content".utf8).write(to: trashTarget)
        let pairs = try service.moveToTrashWithMapping([trashTarget])
        XCTAssertFalse(FileManager.default.fileExists(atPath: trashTarget.path))
        undo.record(.trash(pairs: pairs))

        try Data("occupied".utf8).write(to: trashTarget)
        _ = try undo.undo(using: service)
        XCTAssertEqual(try String(contentsOf: trashTarget, encoding: .utf8), "occupied")
        let restoredAlt = dir.appendingPathComponent("notes (2).md")
        XCTAssertTrue(FileManager.default.fileExists(atPath: restoredAlt.path))
        XCTAssertEqual(try String(contentsOf: restoredAlt, encoding: .utf8), "trashed_content")
    }

    func testCutClipboardDegradesSafelyWhenPasteboardOverwritten() {
        let f1 = sandboxURL.appendingPathComponent("cut_me.txt")
        let extFile = sandboxURL.appendingPathComponent("from_finder.txt")
        let clip = FileClipboard(urls: [f1], operation: .cut, pasteboardChangeCount: 10)

        // changeCount 未变且匹配：保持 Cut 移动语义
        let same = FileClipboard.resolvePaste(
            internalClipboard: clip,
            pasteboardURLs: [f1],
            currentChangeCount: 10
        )
        XCTAssertEqual(same?.urls, [f1])
        XCTAssertEqual(same?.isMove, true)

        // 其他应用复制了纯文本（changeCount 变化、文件 URL 为空）：绝不误执行旧 Cut
        let overwrittenWithText = FileClipboard.resolvePaste(
            internalClipboard: clip,
            pasteboardURLs: [],
            currentChangeCount: 11
        )
        XCTAssertNil(overwrittenWithText)

        // 其他应用复制了别的文件（changeCount 变化、有外部文件 URL）：退化为安全 Copy 外部文件
        let overwrittenWithFiles = FileClipboard.resolvePaste(
            internalClipboard: clip,
            pasteboardURLs: [extFile],
            currentChangeCount: 12
        )
        XCTAssertEqual(overwrittenWithFiles?.urls, [extFile.standardizedFileURL])
        XCTAssertEqual(overwrittenWithFiles?.isMove, false)
    }

    func testSpecialFilenamesUnicodeSymlinksAndPermissionDenied() throws {
        let dir = try service.createFolder(named: "special", in: sandboxURL)
        let emojiFile = dir.appendingPathComponent("🧬_实验报告.txt")
        let spacedFile = dir.appendingPathComponent(" leading and trailing .txt")
        let shellCharsFile = dir.appendingPathComponent("a'b\"c$d.txt")
        let unicodeNFD = dir.appendingPathComponent("cafe\u{0301}.txt")

        for u in [emojiFile, spacedFile, shellCharsFile, unicodeNFD] {
            try Data("ok".utf8).write(to: u)
        }

        // 创建符号链接并验证目标元数据解析
        let linkURL = try service.createSymlink(for: emojiFile)
        let items = try service.listDirectory(at: dir, showHidden: true, sort: SortDescriptorConfig())
        XCTAssertEqual(items.count, 5)
        let linkItem = items.first(where: { $0.url == linkURL.standardizedFileURL })
        XCTAssertEqual(linkItem?.isSymbolicLink, true)
        XCTAssertNotNil(linkItem?.symlinkTarget)

        // Shell 引号转义包含单引号的文件名必须安全转义
        let quoted = SystemIntegrationService.formatPath(shellCharsFile, style: .shellQuoted)
        XCTAssertTrue(quoted.contains("'\\''"))

        // 权限拒绝目录：列目录抛错，但树形展开应安全跳过且不崩溃
        let lockedDir = try service.createFolder(named: "no_access", in: dir)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: lockedDir.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: lockedDir.path)
        }
        // root 之外普通用户应无法读取 000 目录
        if geteuid() != 0 {
            XCTAssertThrowsError(try service.listDirectory(at: lockedDir, showHidden: false, sort: SortDescriptorConfig()))
            let tree = service.collectTreeExpansion(at: dir, showHidden: false, sort: SortDescriptorConfig())
            XCTAssertFalse(tree.expandedFolderURLs.contains(lockedDir.standardizedFileURL))
        }
    }

    func testTreeExpansionDepthAndTotalItemCapsAndNativeSearchFallback() async throws {
        // 构造 10 层嵌套目录验证 maxDepth = 8 截断
        var cursor = try service.createFolder(named: "deep_root", in: sandboxURL)
        let deepRoot = cursor
        for level in 1...10 {
            cursor = try service.createFolder(named: "L\(level)", in: cursor)
            try Data("lvl\(level)".utf8).write(to: cursor.appendingPathComponent("file_\(level).txt"))
        }

        let depthCapped = service.collectTreeExpansion(
            at: deepRoot,
            showHidden: false,
            sort: SortDescriptorConfig(),
            maxDepth: 8
        )
        XCTAssertTrue(depthCapped.reachedLimit)
        XCTAssertEqual(depthCapped.expandedFolderURLs.count, 8)

        // 验证 maxTotalItems 截断
        let itemCapped = service.collectTreeExpansion(
            at: deepRoot,
            showHidden: false,
            sort: SortDescriptorConfig(),
            maxDepth: 10,
            maxFolders: 100,
            maxTotalItems: 5
        )
        XCTAssertTrue(itemCapped.reachedLimit)

        // 验证无 fd 时的原生递归搜索回退路径
        let fallbackHits = await SearchEngine.fastSubfolderSearch(
            in: deepRoot,
            query: "file_9",
            showHidden: false,
            preferFD: false,
            service: service
        )
        XCTAssertEqual(fallbackHits.first?.name, "file_9.txt")
    }
}
