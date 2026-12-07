import XCTest
import SwiftUI
import PencilKit
import UIKit
@testable import Inkleaf

/// #133 手写搜索增量索引测试。全部数据写入临时目录，不接触真实书架。
final class HandwritingSearchIndexTests: XCTestCase {
    private var tempDirectories: [URL] = []

    override func tearDown() {
        for directory in tempDirectories {
            try? FileManager.default.removeItem(at: directory)
        }
        tempDirectories.removeAll()
        super.tearDown()
    }

    // MARK: - Fixtures

    private func makeDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("inkleaf-index-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        tempDirectories.append(url)
        return url
    }

    private func makeDrawing(seed: CGFloat) -> PKDrawing {
        let points = [
            PKStrokePoint(location: CGPoint(x: 10 + seed, y: 10), timeOffset: 0,
                          size: CGSize(width: 6, height: 6), opacity: 1, force: 1,
                          azimuth: 0, altitude: .pi / 2),
            PKStrokePoint(location: CGPoint(x: 80 + seed, y: 40 + seed), timeOffset: 0.1,
                          size: CGSize(width: 6, height: 6), opacity: 1, force: 1,
                          azimuth: 0, altitude: .pi / 2)
        ]
        return PKDrawing(strokes: [
            PKStroke(ink: PKInk(.pen, color: .black),
                     path: PKStrokePath(controlPoints: points, creationDate: Date()))
        ])
    }

    private func makeDocument(pageCount: Int, name: String = "索引测试本") -> NotebookDocument {
        let pages = (0..<pageCount).map { index -> Page in
            var page = Page(template: .lined, now: Date(timeIntervalSince1970: 1_000 + Double(index)))
            page.paperFormat = PaperFormat()
            return page
        }
        return NotebookDocument(id: UUID(), name: name, pages: pages)
    }

    private func textElement(_ text: String, y: CGFloat = 40) -> PageElement {
        .text(TextElement(
            origin: CGPoint(x: 30, y: y),
            width: 240,
            text: text,
            color: ElementColor(Color.black.resolve(in: EnvironmentValues()))
        ))
    }

    private actor OCRProbe {
        private let outputs: [String]
        private var cursor = 0
        private var count = 0

        init(outputs: [String]) {
            self.outputs = outputs
        }

        func next() -> String {
            count += 1
            guard !outputs.isEmpty else { return "" }
            let value = outputs[min(cursor, outputs.count - 1)]
            cursor += 1
            return value
        }

        func callCount() -> Int { count }
    }

    private actor OCRGate {
        private var entered = false
        private var enteredWaiter: CheckedContinuation<Void, Never>?
        private var releaseContinuation: CheckedContinuation<Void, Never>?

        func waitForRelease() async {
            entered = true
            enteredWaiter?.resume()
            enteredWaiter = nil
            await withCheckedContinuation { releaseContinuation = $0 }
        }

        func waitUntilEntered() async {
            guard !entered else { return }
            await withCheckedContinuation { enteredWaiter = $0 }
        }

        func release() {
            releaseContinuation?.resume()
            releaseContinuation = nil
        }
    }

    func testDrawingSignatureIsStableAcrossDiskRoundTrip() throws {
        let drawing = makeDrawing(seed: 17)
        let data = drawing.dataRepresentation()
        let reloaded = try PKDrawing(data: data)
        XCTAssertEqual(
            NotebookTextIndexStore.drawingSignature(for: drawing),
            NotebookTextIndexStore.drawingSignature(for: reloaded),
            "落盘重读后的笔迹指纹必须稳定，否则重启后会误判内容变化"
        )
    }

    // MARK: - 增量与热更新

    func testSecondUpdateWithoutChangesSkipsOCRAndOnlyChangedPageIsReprocessed() async throws {
        let directory = try makeDirectory()
        let notebookID = UUID()
        let store = NotebookStore(directory: directory)
        let document = makeDocument(pageCount: 2)
        let firstDrawing = makeDrawing(seed: 5)
        let secondDrawing = makeDrawing(seed: 40)
        try store.save(document)
        try store.saveDrawing(firstDrawing, pageID: document.pages[0].id)
        try store.saveDrawing(secondDrawing, pageID: document.pages[1].id)

        let probe = OCRProbe(outputs: ["ALPHA_WORD", "BETA_WORD"])
        let first = await NotebookTextIndexUpdater.shared.update(
            notebookID: notebookID,
            document: document,
            drawings: [document.pages[0].id: firstDrawing,
                       document.pages[1].id: secondDrawing],
            directory: directory,
            recognize: { _ in await probe.next() }
        )
        let firstCallCount = await probe.callCount()
        XCTAssertEqual(firstCallCount, 2)
        XCTAssertTrue(first.entries.contains { $0.text.contains("ALPHA_WORD") })
        XCTAssertTrue(first.entries.contains { $0.text.contains("BETA_WORD") })

        // 内容未变：不得再触发任何 OCR，也不得整本重建。
        _ = await NotebookTextIndexUpdater.shared.update(
            notebookID: notebookID,
            document: document,
            drawings: [document.pages[0].id: firstDrawing,
                       document.pages[1].id: secondDrawing],
            directory: directory,
            recognize: { _ in
                XCTFail("内容未变化时不应重新 OCR")
                return "UNEXPECTED"
            }
        )
        let unchangedCallCount = await probe.callCount()
        XCTAssertEqual(unchangedCallCount, 2)

        // 只改第二页笔迹：只重认第二页，第一页结果保留，第二页旧结果被替换。
        var changedDocument = document
        changedDocument.pages[1].modifiedAt = Date()
        let changedDrawing = makeDrawing(seed: 90)
        try store.save(changedDocument)
        try store.saveDrawing(changedDrawing, pageID: document.pages[1].id)

        let secondProbe = OCRProbe(outputs: ["GAMMA_WORD"])
        let updated = await NotebookTextIndexUpdater.shared.update(
            notebookID: notebookID,
            document: changedDocument,
            drawings: [document.pages[0].id: firstDrawing,
                       document.pages[1].id: changedDrawing],
            directory: directory,
            recognize: { _ in await secondProbe.next() }
        )
        let secondCallCount = await secondProbe.callCount()
        XCTAssertEqual(secondCallCount, 1, "只应重认第二页")
        let loaded = try XCTUnwrap(NotebookTextIndexStore.load(notebookID, directory: directory))
        XCTAssertEqual(updated.entries, loaded.entries)
        XCTAssertTrue(loaded.entries.contains { $0.pageID == document.pages[0].id
            && $0.text.contains("ALPHA_WORD") })
        XCTAssertTrue(loaded.entries.contains { $0.pageID == document.pages[1].id
            && $0.text.contains("GAMMA_WORD") })
        XCTAssertFalse(loaded.entries.contains { $0.text.contains("BETA_WORD") },
                       "修改笔迹后旧 OCR 结果必须移除")
    }

    func testOverlappingOCRResultsCannotOverwriteNewerDrawing() async throws {
        let directory = try makeDirectory()
        let notebookID = UUID()
        let store = NotebookStore(directory: directory)
        let document = makeDocument(pageCount: 1)
        let oldDrawing = makeDrawing(seed: 12)
        try store.save(document)
        try store.saveDrawing(oldDrawing, pageID: document.pages[0].id)

        let gate = OCRGate()
        let oldTask = Task {
            await NotebookTextIndexUpdater.shared.update(
                notebookID: notebookID,
                document: document,
                drawings: [document.pages[0].id: oldDrawing],
                directory: directory,
                recognize: { _ in
                    await gate.waitForRelease()
                    return "OLD_HANDWRITING"
                }
            )
        }
        await gate.waitUntilEntered()

        // 第一次 OCR 被挂起时笔迹已经变化：第二次更新必须胜出。
        var changedDocument = document
        changedDocument.pages[0].modifiedAt = Date()
        let newDrawing = makeDrawing(seed: 70)
        try store.save(changedDocument)
        try store.saveDrawing(newDrawing, pageID: document.pages[0].id)
        _ = await NotebookTextIndexUpdater.shared.update(
            notebookID: notebookID,
            document: changedDocument,
            drawings: [document.pages[0].id: newDrawing],
            directory: directory,
            recognize: { _ in "NEW_HANDWRITING" }
        )

        await gate.release()
        _ = await oldTask.value

        let loaded = try XCTUnwrap(NotebookTextIndexStore.load(notebookID, directory: directory))
        let state = try XCTUnwrap(loaded.pages?.first)
        XCTAssertEqual(state.handwriting, "NEW_HANDWRITING")
        XCTAssertFalse(loaded.entries.contains { $0.text.contains("OLD_HANDWRITING") },
                       "旧 OCR 任务晚到也不能覆盖新结果")
    }

    func testPendingOCRDoesNotRecreateDeletedNotebookDirectory() async throws {
        let directory = try makeDirectory()
        let store = NotebookStore(directory: directory)
        let document = makeDocument(pageCount: 1)
        let drawing = makeDrawing(seed: 24)
        try store.save(document)

        let gate = OCRGate()
        let pending = Task {
            await NotebookTextIndexUpdater.shared.update(
                notebookID: document.id,
                document: document,
                drawings: [document.pages[0].id: drawing],
                directory: directory,
                recognize: { _ in
                    await gate.waitForRelease()
                    return "DELETED_HANDWRITING"
                }
            )
        }
        await gate.waitUntilEntered()
        XCTAssertNotNil(NotebookTextIndexStore.load(document.id, directory: directory))
        XCTAssertNoThrow(try store.delete())

        await gate.release()
        _ = await pending.value
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    // MARK: - 页面顺序与删除

    func testReorderAndDeleteRemapsPageNumbersAndDropsRemovedPage() async throws {
        let directory = try makeDirectory()
        let notebookID = UUID()
        let store = NotebookStore(directory: directory)
        let document = makeDocument(pageCount: 3)
        let drawings = [
            document.pages[0].id: makeDrawing(seed: 1),
            document.pages[1].id: makeDrawing(seed: 2),
            document.pages[2].id: makeDrawing(seed: 3)
        ]
        try store.save(document)
        for (pageID, drawing) in drawings {
            try store.saveDrawing(drawing, pageID: pageID)
        }

        let probe = OCRProbe(outputs: ["PAGE_ONE", "PAGE_TWO", "PAGE_THREE"])
        _ = await NotebookTextIndexUpdater.shared.update(
            notebookID: notebookID,
            document: document,
            drawings: drawings,
            directory: directory,
            recognize: { _ in await probe.next() }
        )
        let initialCallCount = await probe.callCount()
        XCTAssertEqual(initialCallCount, 3)

        let deletedPageID = document.pages[1].id
        let keptSecond = document.pages[2]
        let keptFirst = document.pages[0]
        var reordered = document
        reordered.pages = [keptSecond, keptFirst]
        try store.save(reordered)

        let noOCR = OCRProbe(outputs: ["SHOULD_NOT_RUN"])
        let updated = await NotebookTextIndexUpdater.shared.update(
            notebookID: notebookID,
            document: reordered,
            drawings: [keptSecond.id: drawings[keptSecond.id]!,
                       keptFirst.id: drawings[keptFirst.id]!],
            directory: directory,
            recognize: { _ in await noOCR.next() }
        )
        let reorderCallCount = await noOCR.callCount()
        XCTAssertEqual(reorderCallCount, 0, "仅排序/删除不应重认笔迹")
        XCTAssertEqual(updated.entries.map(\.pageNumber), [1, 2])
        XCTAssertEqual(updated.entries.first?.pageID, keptSecond.id)
        XCTAssertEqual(updated.entries.last?.pageID, keptFirst.id)
        XCTAssertFalse(updated.entries.contains { $0.pageID == deletedPageID },
                       "已删除页面不能再出现在搜索结果中")
    }

    // MARK: - 旧索引与文字索引兼容

    func testDuplicatePageIDsInDerivedIndexAreSafeToRebuild() throws {
        let directory = try makeDirectory()
        var document = makeDocument(pageCount: 1)
        document.pages[0].elements = [textElement("CURRENT_TEXT")]
        let current = NotebookTextIndexStore.buildTextOnly(document: document)
        let entry = try XCTUnwrap(current.entries.first)
        let state = try XCTUnwrap(current.pages?.first)
        let duplicates = NotebookTextIndex(entries: [entry, entry], pages: [state, state])
        let legacyDuplicates = NotebookTextIndex(entries: [entry, entry])

        for oldIndex in [legacyDuplicates, duplicates] {
            let rebuilt = NotebookTextIndexStore.reconcile(
                document: document, drawings: [:], previous: oldIndex
            )
            XCTAssertEqual(rebuilt.index.entries, [entry])
            XCTAssertEqual(rebuilt.index.pages?.map(\.pageID), [state.pageID])
        }

        NotebookTextIndexStore.save(duplicates, for: document.id, directory: directory)
        NotebookTextIndexStore.buildTextOnlyAndSave(
            notebookID: document.id, document: document, directory: directory
        )
        XCTAssertEqual(NotebookTextIndexStore.load(document.id, directory: directory)?.entries, [entry])
    }

    func testLegacyIndexLoadsAndIsSearchableThenRebuilds() async throws {
        let directory = try makeDirectory()
        let notebookID = UUID()
        let document = makeDocument(pageCount: 1)
        var documentWithText = document
        documentWithText.pages[0].elements = [textElement("LEGACY_TEXT")]
        let drawing = makeDrawing(seed: 8)
        try NotebookStore(directory: directory).save(documentWithText)
        try NotebookStore(directory: directory).saveDrawing(drawing, pageID: documentWithText.pages[0].id)

        // 旧版 search-index.json：只有合并 entries，没有 pages / version。
        struct LegacyIndex: Codable {
            struct Entry: Codable {
                var pageID: UUID
                var pageNumber: Int
                var text: String
            }
            var entries: [Entry]
        }
        let legacy = LegacyIndex(entries: [
            .init(pageID: documentWithText.pages[0].id, pageNumber: 1,
                  text: "LEGACY_TEXT LEGACY_HANDWRITING")
        ])
        let indexURL = NotebookTextIndexStore.url(for: notebookID, directory: directory)
        try JSONEncoder.library.encode(legacy).write(to: indexURL)

        let loaded = try XCTUnwrap(NotebookTextIndexStore.load(notebookID, directory: directory))
        XCTAssertNil(loaded.pages)
        XCTAssertEqual(loaded.entries.count, 1)

        let legacyMatches = FindIndexer.handwritingMatches(
            query: "legacy_handwriting",
            pages: documentWithText.pages,
            index: loaded,
            drawings: [:]
        )
        XCTAssertEqual(legacyMatches.count, 1, "旧索引仍应可搜索")
        XCTAssertEqual(legacyMatches.first?.kind, .page)

        let updated = await NotebookTextIndexUpdater.shared.update(
            notebookID: notebookID,
            document: documentWithText,
            drawings: [documentWithText.pages[0].id: drawing],
            directory: directory,
            recognize: { _ in "REBUILT_HANDWRITING" }
        )
        XCTAssertNotNil(updated.pages, "增量更新后应写入每页状态")
        XCTAssertTrue(updated.entries.contains { $0.text.contains("LEGACY_TEXT") })
        XCTAssertTrue(updated.entries.contains { $0.text.contains("REBUILT_HANDWRITING") })
        XCTAssertTrue(NotebookTextIndexStore.load(notebookID, directory: directory)?.pages != nil,
                      "新格式索引应可再次读取")
    }

    func testTextOnlySavePreservesExistingHandwriting() async throws {
        let directory = try makeDirectory()
        let notebookID = UUID()
        let document = makeDocument(pageCount: 1)
        let drawing = makeDrawing(seed: 22)
        try NotebookStore(directory: directory).save(document)
        try NotebookStore(directory: directory).saveDrawing(drawing, pageID: document.pages[0].id)

        _ = await NotebookTextIndexUpdater.shared.update(
            notebookID: notebookID,
            document: document,
            drawings: [document.pages[0].id: drawing],
            directory: directory,
            recognize: { _ in "KEEP_ME" }
        )

        NotebookTextIndexStore.buildTextOnlyAndSave(
            notebookID: notebookID,
            document: document,
            directory: directory
        )
        let loaded = try XCTUnwrap(NotebookTextIndexStore.load(notebookID, directory: directory))
        XCTAssertTrue(loaded.entries.contains { $0.text.contains("KEEP_ME") },
                      "PDF/文字索引刷新不得清空手写 OCR")
        let state = try XCTUnwrap(loaded.pages?.first)
        XCTAssertEqual(state.handwriting, "KEEP_ME")
    }

    // MARK: - 本内搜索行为

    func testFindIndexerHandwritingIsPageOnlyAndStaleDrawingIsSkipped() throws {
        let document = makeDocument(pageCount: 2)
        var pages = document.pages
        pages[0].elements = [textElement("PRECISE_WORD")]
        let drawing = makeDrawing(seed: 15)
        let signature = NotebookTextIndexStore.drawingSignature(for: drawing)
        let index = NotebookTextIndex(
            entries: [
                .init(pageID: pages[0].id, pageNumber: 1, text: "PRECISE_WORD"),
                .init(pageID: pages[1].id, pageNumber: 2, text: "HANDWRITTEN_WORD")
            ],
            pages: [
                .init(pageID: pages[0].id, pageNumber: 1, text: "PRECISE_WORD",
                      handwriting: "", textSignature: "t1", modifiedAt: 1,
                      drawingSignature: "", ocrSignature: nil),
                .init(pageID: pages[1].id, pageNumber: 2, text: "",
                      handwriting: "HANDWRITTEN_WORD", textSignature: "t2", modifiedAt: 2,
                      drawingSignature: signature, ocrSignature: signature)
            ]
        )

        let precise = FindIndexer.matches(query: "precise_word", pages: pages)
        XCTAssertEqual(precise.count, 1)
        XCTAssertEqual(precise.first?.kind, .precise)
        XCTAssertGreaterThan(precise.first?.rect.width ?? 0, 1)

        let handwriting = FindIndexer.handwritingMatches(
            query: "handwritten_word",
            pages: pages,
            index: index,
            drawings: [pages[1].id: drawing]
        )
        XCTAssertEqual(handwriting.count, 1)
        XCTAssertEqual(handwriting.first?.kind, .page)
        XCTAssertEqual(handwriting.first?.rect, .zero, "手写不应伪造精确高亮")
        XCTAssertEqual(handwriting.first?.contextText, "HANDWRITTEN_WORD")

        // 同一页已有精确文字命中时，不再返回重复的手写页级结果。
        let excluded = FindIndexer.handwritingMatches(
            query: "handwritten_word",
            pages: pages,
            index: index,
            drawings: [pages[1].id: drawing],
            excluding: [pages[1].id]
        )
        XCTAssertTrue(excluded.isEmpty)

        // 笔迹改动后、OCR 完成前，旧结果不可再命中。
        let changed = makeDrawing(seed: 99)
        let stale = FindIndexer.handwritingMatches(
            query: "handwritten_word",
            pages: pages,
            index: index,
            drawings: [pages[1].id: changed]
        )
        XCTAssertTrue(stale.isEmpty)
    }

    func testStaleHandwritingEntryIsHiddenButTextEntrySurvives() throws {
        let drawing = makeDrawing(seed: 4)
        let changed = makeDrawing(seed: 77)
        let signature = NotebookTextIndexStore.drawingSignature(for: drawing)
        let state = NotebookTextIndex.PageState(
            pageID: UUID(), pageNumber: 1, text: "TEXT_WORD", handwriting: "HAND_WORD",
            textSignature: "t", modifiedAt: 1, drawingSignature: signature, ocrSignature: signature
        )
        XCTAssertTrue(NotebookTextIndexStore.entryIsCurrent(
            state, query: "hand_word", loadDrawing: { drawing }
        ))
        XCTAssertFalse(NotebookTextIndexStore.entryIsCurrent(
            state, query: "hand_word", loadDrawing: { changed }
        ), "笔迹变化后旧手写命中应立即失效")
        XCTAssertTrue(NotebookTextIndexStore.entryIsCurrent(
            state, query: "text_word", loadDrawing: {
                XCTFail("文本框/PDF 文字命中不必读取笔迹文件")
                return nil
            }
        ), "文本框/PDF 文字命中不受笔迹变化影响")
        XCTAssertTrue(NotebookTextIndexStore.entryIsCurrent(nil, query: "old_word", loadDrawing: {
            XCTFail("旧版索引没有可用于比对的笔迹指纹")
            return nil
        }))
    }

    func testLoadFailureIsExposedSoEditorDoesNotWriteIndex() throws {
        let directory = try makeDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("not a notebook".utf8).write(to: directory.appendingPathComponent("notebook.json"))

        let notebook = Notebook(name: "损坏的笔记", cover: .forest, paper: .lined)
        let store = NotebookStore(directory: directory)
        let model = EditorModel(notebook: notebook, store: store, loadDrawings: false)

        XCTAssertTrue(model.loadFailed, "#129 读取失败时必须阻止离开编辑器时写索引")
        XCTAssertNil(NotebookTextIndexStore.load(notebook.id, directory: directory))
    }

    func testLibraryEntriesContainHandwritingForSameQuery() async throws {
        let directory = try makeDirectory()
        let notebookID = UUID()
        let document = makeDocument(pageCount: 1)
        let drawing = makeDrawing(seed: 33)
        try NotebookStore(directory: directory).save(document)
        try NotebookStore(directory: directory).saveDrawing(drawing, pageID: document.pages[0].id)

        _ = await NotebookTextIndexUpdater.shared.update(
            notebookID: notebookID,
            document: document,
            drawings: [document.pages[0].id: drawing],
            directory: directory,
            recognize: { _ in "SAME_HANDWRITING" }
        )
        let loaded = try XCTUnwrap(NotebookTextIndexStore.load(notebookID, directory: directory))
        let hits = loaded.entries.filter { $0.text.localizedCaseInsensitiveContains("same_handwriting") }
        XCTAssertEqual(hits.count, 1, "书架使用的 entries 应包含同一份手写 OCR")
        XCTAssertEqual(hits.first?.pageID, document.pages[0].id)
        XCTAssertEqual(hits.first?.pageNumber, 1)
    }
}
