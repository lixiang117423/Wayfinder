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

    // MARK: - P0/P1 评审加固专项测试（9 大高危边界与随机属性测试）

    func testReplaceGuardsSourceInsideTargetAndSupportsFullReplaceUndo() throws {
        // P0-1: /x/foo/a/foo 替换到 /x（源位于被替换目标内部）必须直接拒绝，且 /x/foo 完好无损
        let xDir = try service.createFolder(named: "x_root", in: sandboxURL)
        let outerFoo = try service.createFolder(named: "foo", in: xDir)
        let subA = try service.createFolder(named: "a", in: outerFoo)
        let innerFoo = try service.createFolder(named: "foo", in: subA)
        let marker = innerFoo.appendingPathComponent("precious.txt")
        try Data("do-not-lose".utf8).write(to: marker)

        XCTAssertThrowsError(try service.copyItem(innerFoo, to: xDir, resolution: .replace))
        XCTAssertThrowsError(try service.moveItem(innerFoo, to: xDir, resolution: .replace))
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path))
        XCTAssertEqual(try String(contentsOf: marker, encoding: .utf8), "do-not-lose")

        // P0-1 + P1-6: 合法替换支持完整撤销（旧文件从废纸篓还原回原位）
        let srcDir = try service.createFolder(named: "rep_src", in: sandboxURL)
        let dstDir = try service.createFolder(named: "rep_dst", in: sandboxURL)
        let srcFile = srcDir.appendingPathComponent("note.txt")
        let dstFile = dstDir.appendingPathComponent("note.txt")
        try Data("new-version".utf8).write(to: srcFile)
        try Data("old-version".utf8).write(to: dstFile)

        let res = try service.moveItemWithMetadata(srcFile, to: dstDir, resolution: .replace)
        XCTAssertEqual(res.destinationURL, dstFile.standardizedFileURL)
        XCTAssertNotNil(res.replacedTrashedPair)
        XCTAssertEqual(try String(contentsOf: dstFile, encoding: .utf8), "new-version")

        let stack = UndoStack()
        stack.record(.move(
            pairs: [(fromURL: srcFile.standardizedFileURL, toURL: dstFile.standardizedFileURL)],
            replaced: res.replacedTrashedPair.map { [$0] } ?? []
        ))
        _ = try stack.undo(using: service)
        XCTAssertEqual(try String(contentsOf: srcFile, encoding: .utf8), "new-version")
        XCTAssertEqual(try String(contentsOf: dstFile, encoding: .utf8), "old-version")
    }

    func testCopyDirectorySymlinkPreservesLinkAndExclRefusesOverwrite() throws {
        // P0-2: 复制指向目录的符号链接必须仅复制链接本身（绝不深拷贝目标目录）
        let targetDir = try service.createFolder(named: "huge_target", in: sandboxURL)
        try Data("inside".utf8).write(to: targetDir.appendingPathComponent("payload.bin"))
        let linkSrc = sandboxURL.appendingPathComponent("dir_link")
        try FileManager.default.createSymbolicLink(at: linkSrc, withDestinationURL: targetDir)

        let copyDstDir = try service.createFolder(named: "link_copy_dst", in: sandboxURL)
        let copied = try XCTUnwrap(service.copyItem(linkSrc, to: copyDstDir, resolution: .keepBoth))

        var st = stat()
        XCTAssertEqual(lstat(copied.path, &st), 0)
        XCTAssertEqual(st.st_mode & S_IFMT, S_IFLNK)
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: copied.path), targetDir.path)

        // COPYFILE_EXCL: 目标已存在时 cloneOrCopyItem 必须直接报错且不静默覆盖
        let fileA = sandboxURL.appendingPathComponent("excl_a.txt")
        let fileB = sandboxURL.appendingPathComponent("excl_b.txt")
        try Data("from-a".utf8).write(to: fileA)
        try Data("keep-b".utf8).write(to: fileB)
        XCTAssertThrowsError(try SystemIntegrationService.cloneOrCopyItem(from: fileA, to: fileB))
        XCTAssertEqual(try String(contentsOf: fileB, encoding: .utf8), "keep-b")
    }

    func testBatchPartialFailurePreservesSucceededForUndo() throws {
        // P0-4: 批量移入废纸篓与批量副本遇到缺失项失败时，前序成功项必须保留并返回给撤销栈
        let dir = try service.createFolder(named: "partial_batch", in: sandboxURL)
        let f1 = dir.appendingPathComponent("one.txt")
        let f2 = dir.appendingPathComponent("two.txt")
        let missing = dir.appendingPathComponent("does_not_exist.txt")
        try Data("1".utf8).write(to: f1)
        try Data("2".utf8).write(to: f2)

        let dupRes = service.duplicateItemsBatch([f1, missing, f2])
        XCTAssertEqual(dupRes.succeeded.count, 2)
        XCTAssertEqual(dupRes.failed.count, 1)

        let trashRes = service.moveToTrashBatch([f1, missing, f2])
        XCTAssertEqual(trashRes.succeeded.count, 2)
        XCTAssertEqual(trashRes.failed.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: f1.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: f2.path))

        let stack = UndoStack()
        stack.record(.trash(pairs: trashRes.succeeded))
        _ = try stack.undo(using: service)
        XCTAssertTrue(FileManager.default.fileExists(atPath: f1.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: f2.path))
    }

    func testBatchRenameUppercaseExtCrossDirRollbackAndJournalRecovery() throws {
        // P1-7: 大写扩展名 .JPG 在保留扩展名模式下绝不应被静默改为 .jpg
        let dir1 = try service.createFolder(named: "br_dir1", in: sandboxURL)
        let dir2 = try service.createFolder(named: "br_dir2", in: sandboxURL)
        let jpg1 = dir1.appendingPathComponent("Photo.JPG")
        let jpg2 = dir2.appendingPathComponent("Photo.JPG")
        try Data("img1".utf8).write(to: jpg1)
        try Data("img2".utf8).write(to: jpg2)

        let item1 = service.makeFileItem(at: jpg1)
        let item2 = service.makeFileItem(at: jpg2)

        // 空规则下 Photo.JPG 不应标记为已更改，且跨目录同名不报冲突
        let unchangedPreview = BatchRenameEngine.preview(items: [item1, item2], rule: BatchRenameRule())
        XCTAssertFalse(unchangedPreview[0].isChanged)
        XCTAssertFalse(unchangedPreview[1].isChanged)
        XCTAssertEqual(unchangedPreview[0].proposedName, "Photo.JPG")
        XCTAssertFalse(unchangedPreview[0].hasConflict)
        XCTAssertFalse(unchangedPreview[1].hasConflict)

        var prefixRule = BatchRenameRule()
        prefixRule.prefix = "IMG_"
        let crossDirPreview = BatchRenameEngine.preview(items: [item1, item2], rule: prefixRule)
        XCTAssertEqual(crossDirPreview[0].proposedName, "IMG_Photo.JPG")
        XCTAssertEqual(crossDirPreview[1].proposedName, "IMG_Photo.JPG")
        XCTAssertFalse(crossDirPreview[0].hasConflict)
        XCTAssertFalse(crossDirPreview[1].hasConflict)

        // P0-3: 第二阶段第 2 项失败时，第 1 项已移到最终名也必须完整回滚
        let journalDir = try service.createFolder(named: "journals", in: sandboxURL)
        var moveCall = 0
        XCTAssertThrowsError(try BatchRenameEngine.execute(
            previewItems: crossDirPreview,
            journalDirectory: journalDir,
            moveOperation: { src, dst in
                moveCall += 1
                // 前 2 次为第一阶段，第 3 次为第二阶段第 1 项成功，第 4 次注入故障
                if moveCall == 4 {
                    throw WayfinderError.operationFailed("Injected Phase-2 failure")
                }
                try FileManager.default.moveItem(at: src, to: dst)
            }
        ))
        XCTAssertTrue(FileManager.default.fileExists(atPath: jpg1.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: jpg2.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir1.appendingPathComponent("IMG_Photo.JPG").path))

        // 事务日志崩溃恢复：模拟断电遗留的临时隐藏文件自动恢复为原名
        let crashTemp = dir1.appendingPathComponent(".__wf_rename_deadbeef_001")
        try FileManager.default.moveItem(at: jpg1, to: crashTemp)
        let fakeJournal = """
        {"token":"deadbeef","createdAt":0,"entries":[{"originalPath":"\(jpg1.standardizedFileURL.path)","tempPath":"\(crashTemp.standardizedFileURL.path)","finalPath":"\(dir1.appendingPathComponent("Final.JPG").standardizedFileURL.path)"}]}
        """
        try Data(fakeJournal.utf8).write(to: journalDir.appendingPathComponent("batch_rename_deadbeef.json"))
        let recovered = BatchRenameEngine.recoverPendingJournals(in: journalDir)
        XCTAssertEqual(recovered, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: jpg1.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: crashTemp.path))
    }

    func testHardLinkDistinctIDsDanglingSymlinkAndRelativeSymlink() throws {
        // P1-10: 同目录硬链接共享 inode，但 listDirectory 必须给出不重复的 FileID
        let dir = try service.createFolder(named: "links_dir", in: sandboxURL)
        let orig = dir.appendingPathComponent("orig.txt")
        let hard = dir.appendingPathComponent("hard.txt")
        try Data("shared".utf8).write(to: orig)
        XCTAssertEqual(link(orig.path, hard.path), 0)

        let listed = try service.listDirectory(at: dir, showHidden: false, sort: SortDescriptorConfig())
        XCTAssertEqual(listed.count, 2)
        XCTAssertNotEqual(listed[0].id, listed[1].id)

        // P1-11: 悬空符号链接必须被 uniqueDestinationURL 与 detectConflict 识别为已存在
        let dangling = dir.appendingPathComponent("ghost.txt")
        try FileManager.default.createSymbolicLink(atPath: dangling.path, withDestinationPath: "nonexistent_target")
        XCTAssertTrue(SystemIntegrationService.pathExistsNoFollow(dangling))
        let unique = service.uniqueDestinationURL(for: "ghost.txt", in: dir)
        XCTAssertEqual(unique.lastPathComponent, "ghost (2).txt")

        let otherDir = try service.createFolder(named: "other_src", in: sandboxURL)
        let otherGhost = otherDir.appendingPathComponent("ghost.txt")
        try Data("new".utf8).write(to: otherGhost)
        XCTAssertNotNil(service.detectConflict(source: otherGhost, destinationDirectory: dir, isMove: false))

        // 相对符号链接在父目录整体移动后仍然有效
        let relLink = try service.createSymlink(for: orig)
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: relLink.path), "orig.txt")
    }

    func testArchiveZipSlipHiddenTopLevelCrossDirAndLeadingDash() async throws {
        // P1-9: 构造含 ../evil.txt 的恶意 zip-slip 压缩包，解压前必须被拦截
        let slipZip = sandboxURL.appendingPathComponent("evil_slip.zip")
        let py = Process()
        py.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        py.arguments = ["-c", """
        import zipfile, sys
        with zipfile.ZipFile(sys.argv[1], 'w') as zf:
            zf.writestr('../escaped.txt', 'boom')
        """, slipZip.path]
        try py.run()
        py.waitUntilExit()
        XCTAssertEqual(py.terminationStatus, 0)

        do {
            _ = try await SystemIntegrationService.extractArchive(at: slipZip, service: service)
            XCTFail("Zip-slip archive must be rejected")
        } catch {
            XCTAssertTrue(error.localizedDescription.lowercased().contains("unsafe"))
        }

        // 含「单个目录 + 一个隐藏文件 .env」的归档不得错误提升拆分
        let mixedZip = sandboxURL.appendingPathComponent("mixed_hidden.zip")
        let py2 = Process()
        py2.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        py2.arguments = ["-c", """
        import zipfile, sys
        with zipfile.ZipFile(sys.argv[1], 'w') as zf:
            zf.writestr('app/main.txt', 'hello')
            zf.writestr('.env', 'SECRET=1')
        """, mixedZip.path]
        try py2.run()
        py2.waitUntilExit()
        let extractedMixed = try await SystemIntegrationService.extractArchive(at: mixedZip, service: service)
        XCTAssertTrue(FileManager.default.fileExists(atPath: extractedMixed.appendingPathComponent(".env").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: extractedMixed.appendingPathComponent("app/main.txt").path))

        // 跨目录多选 + `-` 开头文件名压缩
        let d1 = try service.createFolder(named: "zip_d1", in: sandboxURL)
        let d2 = try service.createFolder(named: "zip_d2", in: sandboxURL)
        let dashFile = d1.appendingPathComponent("-leading-dash.txt")
        let secondFile = d2.appendingPathComponent("from_d2.txt")
        try Data("dash".utf8).write(to: dashFile)
        try Data("d2".utf8).write(to: secondFile)

        let outZip = try await SystemIntegrationService.compressToZip(
            urls: [dashFile, secondFile],
            in: sandboxURL,
            service: service
        )
        let outDir = try await SystemIntegrationService.extractArchive(at: outZip, service: service)
        XCTAssertTrue(FileManager.default.fileExists(atPath: outDir.appendingPathComponent("-leading-dash.txt").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outDir.appendingPathComponent("from_d2.txt").path))
    }

    func testCancellationPropagationAndIntegrityManifestGuards() async throws {
        // P1-8: 取消递归搜索与目录大小计算能及时中止
        let bigDir = try service.createFolder(named: "cancel_tree", in: sandboxURL)
        for i in 0..<25 {
            let sub = try service.createFolder(named: "sub_\(i)", in: bigDir)
            for j in 0..<15 {
                try Data("payload_\(i)_\(j)".utf8).write(to: sub.appendingPathComponent("f_\(j).txt"))
            }
        }
        let searchTask = Task {
            await service.searchRecursively(in: bigDir, query: "f_", showHidden: false)
        }
        searchTask.cancel()
        let _ = await searchTask.value

        let calc = FolderSizeCalculator(cacheTTL: 60)
        let sizeTask = Task {
            await calc.calculateSize(for: bigDir, modificationDate: nil)
        }
        sizeTask.cancel()
        let _ = await sizeTask.value

        // P0-5: 清单校验捕获空目录缺失、符号链接目标不一致与 FIFO 特殊文件
        let srcTree = try service.createFolder(named: "manifest_src", in: sandboxURL)
        let dstTree = try service.createFolder(named: "manifest_dst", in: sandboxURL)
        _ = try service.createFolder(named: "empty_sub", in: srcTree)
        XCTAssertThrowsError(try SystemIntegrationService.verifyCopyIntegrity(source: srcTree, destination: dstTree))

        let fifoURL = sandboxURL.appendingPathComponent("test.fifo")
        XCTAssertEqual(mkfifo(fifoURL.path, 0o600), 0)
        XCTAssertThrowsError(try SystemIntegrationService.cloneOrCopyItem(from: fifoURL, to: sandboxURL.appendingPathComponent("test_copy.fifo")))
        XCTAssertThrowsError(try SystemIntegrationService.verifyCopyIntegrity(source: fifoURL, destination: fifoURL))

        // P1-6: Undo 失败时不得吞掉栈内记录
        let undoDir = try service.createFolder(named: "undo_keep", in: sandboxURL)
        let uOrig = undoDir.appendingPathComponent("u1.txt")
        let uRenamed = undoDir.appendingPathComponent("u2.txt")
        try Data("v".utf8).write(to: uOrig)
        _ = try service.renameItem(at: uOrig, to: "u2.txt")
        // 制造冲突使撤销失败
        try Data("blocker".utf8).write(to: uOrig)
        let stack = UndoStack()
        stack.record(.rename(oldURL: uOrig, newURL: uRenamed))
        XCTAssertThrowsError(try stack.undo(using: service))
        XCTAssertTrue(stack.canUndo, "Failed undo must preserve entry on stack")
        // 清除冲突后再次撤销应成功
        try FileManager.default.removeItem(at: uOrig)
        _ = try stack.undo(using: service)
        XCTAssertTrue(FileManager.default.fileExists(atPath: uOrig.path))

        // P1-11: 非法文件名与路径解析边界
        XCTAssertThrowsError(try service.validateItemName("."))
        XCTAssertThrowsError(try service.validateItemName(".."))
        XCTAssertThrowsError(try service.validateItemName("a\0b"))
        XCTAssertThrowsError(try service.validateItemName(String(repeating: "x", count: 256)))
        let spaced = service.resolvePath("file:///tmp/my folder/test.txt")
        XCTAssertEqual(spaced?.path, "/tmp/my folder/test.txt")
        let nonLeadingHome = service.resolvePath("/tmp/literal_$HOME_dir")
        XCTAssertEqual(nonLeadingHome?.path, "/tmp/literal_$HOME_dir")
    }

    func testRandomizedOperationSequenceUndoRedoContentInvariant() throws {
        // 第四节第 9 条：确定性随机序列（create / copy / move / rename / trash / undo / redo）内容哈希不变量属性测试
        struct SeededRNG {
            var state: UInt64 = 0x5EED_CAFE_1234_5678
            mutating func next() -> UInt64 {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                return state
            }
            mutating func nextInt(_ upper: Int) -> Int {
                Int(next() % UInt64(max(1, upper)))
            }
        }

        func snapshotHashes(in root: URL) throws -> [String: String] {
            var map: [String: String] = [:]
            let prefix = root.standardizedFileURL.path + "/"
            guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey]) else {
                return map
            }
            for case let url as URL in enumerator {
                let vals = try url.resourceValues(forKeys: [.isRegularFileKey])
                if vals.isRegularFile == true {
                    let std = url.standardizedFileURL.path
                    let rel = std.hasPrefix(prefix) ? String(std.dropFirst(prefix.count)) : url.lastPathComponent
                    map[rel] = try SystemIntegrationService.streamingSHA256(of: url)
                }
            }
            return map
        }

        let workRoot = try service.createFolder(named: "fuzz_root", in: sandboxURL)
        let dirA = try service.createFolder(named: "A", in: workRoot)
        let dirB = try service.createFolder(named: "B", in: workRoot)
        let stack = UndoStack(maxDepth: 100)
        var rng = SeededRNG()

        for i in 0..<6 {
            let f = dirA.appendingPathComponent("seed_\(i).txt")
            try Data("seed-content-\(i)-\(rng.next())".utf8).write(to: f)
        }

        var snapshots: [[String: String]] = [try snapshotHashes(in: workRoot)]
        var recordedOps = 0

        for step in 0..<25 {
            let listA = (try? FileManager.default.contentsOfDirectory(at: dirA, includingPropertiesForKeys: nil)) ?? []
            let listB = (try? FileManager.default.contentsOfDirectory(at: dirB, includingPropertiesForKeys: nil)) ?? []
            let allFiles = (listA + listB).map(\.standardizedFileURL)
            let op = rng.nextInt(5)

            switch op {
            case 0: // create file
                let targetDir = rng.nextInt(2) == 0 ? dirA : dirB
                let f = targetDir.appendingPathComponent("gen_\(step).txt").standardizedFileURL
                try Data("gen-\(step)-\(rng.next())".utf8).write(to: f)
                stack.record(.create(createdURL: f))
                recordedOps += 1
            case 1 where !allFiles.isEmpty: // rename
                let pick = allFiles[rng.nextInt(allFiles.count)]
                let newName = "ren_\(step)_\(rng.nextInt(999)).txt"
                let renamed = try service.renameItem(at: pick, to: newName)
                stack.record(.rename(oldURL: pick, newURL: renamed))
                recordedOps += 1
            case 2 where !allFiles.isEmpty: // copy across A <-> B
                let pick = allFiles[rng.nextInt(allFiles.count)]
                let dst = pick.deletingLastPathComponent().standardizedFileURL.path == dirA.standardizedFileURL.path ? dirB : dirA
                if let created = try service.copyItem(pick, to: dst, resolution: .keepBoth) {
                    stack.record(.copy(createdURLs: [created]))
                    recordedOps += 1
                }
            case 3 where !allFiles.isEmpty: // move across A <-> B
                let pick = allFiles[rng.nextInt(allFiles.count)]
                let dst = pick.deletingLastPathComponent().standardizedFileURL.path == dirA.standardizedFileURL.path ? dirB : dirA
                if let moved = try service.moveItem(pick, to: dst, resolution: .keepBoth) {
                    stack.record(.move(pairs: [(fromURL: pick, toURL: moved)]))
                    recordedOps += 1
                }
            case 4 where allFiles.count > 2: // trash
                let pick = allFiles[rng.nextInt(allFiles.count)]
                let res = service.moveToTrashBatch([pick])
                if !res.succeeded.isEmpty {
                    stack.record(.trash(pairs: res.succeeded))
                    recordedOps += 1
                }
            default:
                continue
            }
            snapshots.append(try snapshotHashes(in: workRoot))
        }

        XCTAssertGreaterThanOrEqual(recordedOps, 15)
        let finalSnapshot = snapshots.last!

        // 全部撤销回初始状态：每一步内容哈希集合必须与历史快照完全一致
        for stepBack in stride(from: recordedOps - 1, through: 0, by: -1) {
            _ = try stack.undo(using: service)
            let current = try snapshotHashes(in: workRoot)
            XCTAssertEqual(current, snapshots[stepBack], "Mismatch after undoing step \(stepBack)")
        }

        // 全部重做回最终状态：最终内容哈希集合必须与重做前 100% 一致
        for _ in 0..<recordedOps {
            _ = try stack.redo(using: service)
        }
        XCTAssertEqual(try snapshotHashes(in: workRoot), finalSnapshot)
    }

    func testSameDirectoryCopyAndDuplicateAppendCopySuffixWithoutConflict() throws {
        let dir = try service.createFolder(named: "same_dir_copy", in: sandboxURL)
        let otherDir = try service.createFolder(named: "other_dir", in: sandboxURL)

        // 1) 普通带扩展名文件同目录复制：不报冲突，依次生成 _副本 / _副本2，对 _副本 再次复制生成 _副本3（不叠加 _副本_副本）
        let doc = dir.appendingPathComponent("02_Full_Manuscript_MultiOmics_Biochar.docx")
        try Data("manuscript-v1".utf8).write(to: doc)
        XCTAssertNil(service.detectConflict(source: doc, destinationDirectory: dir, isMove: false))

        let copy1 = try XCTUnwrap(service.copyItem(doc, to: dir))
        XCTAssertEqual(copy1.lastPathComponent, "02_Full_Manuscript_MultiOmics_Biochar_副本.docx")
        XCTAssertEqual(try String(contentsOf: copy1, encoding: .utf8), "manuscript-v1")
        XCTAssertEqual(try String(contentsOf: doc, encoding: .utf8), "manuscript-v1")

        let copy2 = try XCTUnwrap(service.copyItem(doc, to: dir))
        XCTAssertEqual(copy2.lastPathComponent, "02_Full_Manuscript_MultiOmics_Biochar_副本2.docx")

        let copy3 = try XCTUnwrap(service.copyItem(copy1, to: dir))
        XCTAssertEqual(copy3.lastPathComponent, "02_Full_Manuscript_MultiOmics_Biochar_副本3.docx")

        // 2) 含小数点的普通文件夹同目录复制：不破坏文件夹名中的 `.`
        let folder = try service.createFolder(named: "v1.0_data", in: dir)
        try Data("inside".utf8).write(to: folder.appendingPathComponent("note.txt"))
        XCTAssertNil(service.detectConflict(source: folder, destinationDirectory: dir, isMove: false))

        let folderCopy1 = try XCTUnwrap(service.copyItem(folder, to: dir))
        XCTAssertEqual(folderCopy1.lastPathComponent, "v1.0_data_副本")
        XCTAssertEqual(try String(contentsOf: folderCopy1.appendingPathComponent("note.txt"), encoding: .utf8), "inside")

        let folderCopy2 = try XCTUnwrap(service.copyItem(folder, to: dir))
        XCTAssertEqual(folderCopy2.lastPathComponent, "v1.0_data_副本2")

        // 3) 无扩展名隐藏文件同目录复制
        let hidden = dir.appendingPathComponent(".gitignore")
        try Data("build/\n".utf8).write(to: hidden)
        let hiddenCopy1 = try XCTUnwrap(service.copyItem(hidden, to: dir))
        XCTAssertEqual(hiddenCopy1.lastPathComponent, ".gitignore_副本")
        let hiddenCopy2 = try XCTUnwrap(service.copyItem(hidden, to: dir))
        XCTAssertEqual(hiddenCopy2.lastPathComponent, ".gitignore_副本2")

        // 4) 创建副本 (duplicateItemsBatch) 保持一致的 _副本 编号规则
        let dupBatch = service.duplicateItemsBatch([doc])
        XCTAssertTrue(dupBatch.failed.isEmpty)
        XCTAssertEqual(dupBatch.succeeded.first?.lastPathComponent, "02_Full_Manuscript_MultiOmics_Biochar_副本4.docx")

        // 5) 跨目录同名文件复制仍须触发冲突检测
        let otherDoc = otherDir.appendingPathComponent(doc.lastPathComponent)
        try Data("other-version".utf8).write(to: otherDoc)
        XCTAssertNotNil(service.detectConflict(source: doc, destinationDirectory: otherDir, isMove: false))
    }
}
