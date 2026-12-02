import XCTest
@testable import Inkleaf

/// 单元测试：存储与模型逻辑。
final class LibraryModelTests: XCTestCase {
    private var tempDirectory: URL!

    override func setUpWithError() throws {
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(
            at: tempDirectory,
            withIntermediateDirectories: true
        )
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDirectory)
    }

    private func makeStore() -> LibraryStore {
        LibraryStore(fileURL: tempDirectory.appendingPathComponent("library.json"))
    }

    private func makeModel() -> LibraryModel {
        LibraryModel(store: makeStore())
    }

    func testNewLibraryIsEmpty() {
        let model = makeModel()
        XCTAssertTrue(model.notebooks.isEmpty)
        XCTAssertNil(model.lastError)
    }

    func testCreateNotebookAddsToFront() {
        let model = makeModel()
        let first = model.createNotebook(name: "第一本", cover: .ocean, paper: .grid)
        let second = model.createNotebook(name: "第二本", cover: .plum, paper: .dotted)

        XCTAssertEqual(model.notebooks.count, 2)
        XCTAssertEqual(model.notebooks.first?.id, second.id)
        XCTAssertEqual(model.notebooks.last?.id, first.id)
        XCTAssertEqual(model.notebooks.first?.name, "第二本")
        XCTAssertEqual(model.notebooks.first?.cover, .plum)
        XCTAssertEqual(model.notebooks.first?.paper, .dotted)
        XCTAssertEqual(model.notebooks.first?.pageCount, 1)
    }

    func testCreateNotebookTrimsNameAndFallsBackForEmptyName() {
        let model = makeModel()
        let trimmed = model.createNotebook(name: "  数学  ", cover: .forest, paper: .lined)
        let empty = model.createNotebook(name: "   ", cover: .forest, paper: .lined)

        XCTAssertEqual(trimmed.name, "数学")
        XCTAssertEqual(empty.name, "未命名笔记本")
    }

    func testNotebooksPersistAcrossReload() {
        let store = makeStore()
        let model = LibraryModel(store: store)
        model.createNotebook(name: "密码学笔记", cover: .sunset, paper: .cornell)
        let original = model.notebooks[0]

        let reloaded = LibraryModel(store: store)

        XCTAssertEqual(reloaded.notebooks.count, 1)
        XCTAssertEqual(reloaded.notebooks[0].id, original.id)
        XCTAssertEqual(reloaded.notebooks[0].name, original.name)
        XCTAssertEqual(reloaded.notebooks[0].cover, original.cover)
        XCTAssertEqual(reloaded.notebooks[0].paper, original.paper)
        XCTAssertEqual(
            reloaded.notebooks[0].createdAt.timeIntervalSince1970,
            original.createdAt.timeIntervalSince1970,
            accuracy: 1
        )
    }

    func testCorruptedFileReportsErrorWithoutCrashing() throws {
        let store = makeStore()
        try Data("not json".utf8).write(to: store.fileURL)

        let model = LibraryModel(store: store)

        XCTAssertTrue(model.notebooks.isEmpty)
        XCTAssertNotNil(model.lastError)
    }

    func testSnapshotRoundTrip() throws {
        let store = makeStore()
        let notebook = Notebook(name: "往返", cover: .slate, paper: .blank)
        try store.save(LibrarySnapshot(notebooks: [notebook]))

        let loaded = try store.load()

        XCTAssertEqual(loaded.version, LibraryStore.currentVersion)
        XCTAssertEqual(loaded.notebooks, [notebook])
    }

    // MARK: - 重命名 / 最近删除

    func testRenameUpdatesNameAndModifiedDate() {
        let model = makeModel()
        let notebook = model.createNotebook(name: "旧名字", cover: .forest, paper: .lined)
        let before = model.notebooks[0].modifiedAt

        model.rename(id: notebook.id, to: "  新名字  ")

        XCTAssertEqual(model.notebooks[0].name, "新名字")
        XCTAssertGreaterThanOrEqual(model.notebooks[0].modifiedAt, before)
    }

    func testRenameIgnoresBlankName() {
        let model = makeModel()
        let notebook = model.createNotebook(name: "保持", cover: .forest, paper: .lined)

        model.rename(id: notebook.id, to: "   ")

        XCTAssertEqual(model.notebooks[0].name, "保持")
    }

    func testDeleteMovesNotebookToTrash() {
        let model = makeModel()
        let notebook = model.createNotebook(name: "待删除", cover: .forest, paper: .lined)

        model.delete(id: notebook.id)

        XCTAssertTrue(model.notebooks.isEmpty)
        XCTAssertEqual(model.trash.count, 1)
        XCTAssertEqual(model.trash[0].notebook.id, notebook.id)
    }

    func testRestorePutsNotebookBackOnShelf() {
        let model = makeModel()
        let notebook = model.createNotebook(name: "恢复我", cover: .forest, paper: .lined)
        model.delete(id: notebook.id)

        model.restore(id: notebook.id)

        XCTAssertEqual(model.notebooks.count, 1)
        XCTAssertEqual(model.notebooks[0].id, notebook.id)
        XCTAssertTrue(model.trash.isEmpty)
    }

    func testPermanentlyDeleteRemovesFromTrash() {
        let model = makeModel()
        let notebook = model.createNotebook(name: "永久删除", cover: .forest, paper: .lined)
        model.delete(id: notebook.id)

        model.permanentlyDelete(id: notebook.id)

        XCTAssertTrue(model.trash.isEmpty)
        XCTAssertTrue(model.notebooks.isEmpty)
    }

    func testTrashAndRemainingNotebooksPersist() {
        let store = makeStore()
        let model = LibraryModel(store: store)
        let kept = model.createNotebook(name: "保留", cover: .ocean, paper: .grid)
        let removed = model.createNotebook(name: "删除", cover: .plum, paper: .dotted)
        model.delete(id: removed.id)

        let reloaded = LibraryModel(store: store)

        XCTAssertEqual(reloaded.notebooks.map(\.id), [kept.id])
        XCTAssertEqual(reloaded.trash.map(\.id), [removed.id])
    }

    func testExpiredTrashIsPurgedOnLoad() throws {
        let store = makeStore()
        let oldNotebook = Notebook(name: "过期", cover: .slate, paper: .blank)
        let oldItem = TrashedNotebook(
            notebook: oldNotebook,
            deletedAt: Date().addingTimeInterval(-31 * 86_400)
        )
        try store.save(LibrarySnapshot(notebooks: [], trash: [oldItem]))

        let model = LibraryModel(store: store)

        XCTAssertTrue(model.trash.isEmpty, "超过 30 天的条目应在加载时清除")
    }

    func testRecentTrashIsKept() throws {
        let store = makeStore()
        let item = TrashedNotebook(
            notebook: Notebook(name: "最近", cover: .sand, paper: .lined),
            deletedAt: Date().addingTimeInterval(-3 * 86_400)
        )
        try store.save(LibrarySnapshot(notebooks: [], trash: [item]))

        let model = LibraryModel(store: store)

        XCTAssertEqual(model.trash.count, 1)
    }

    func testDeleteOfUnknownIDIsIgnored() {
        let model = makeModel()
        model.createNotebook(name: "保留", cover: .forest, paper: .lined)

        model.delete(id: UUID())

        XCTAssertEqual(model.notebooks.count, 1)
        XCTAssertTrue(model.trash.isEmpty)
    }
}
