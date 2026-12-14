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
        // 快照用 ISO8601 秒级时间保存；这里用整秒时间戳，避免往返时丢失小数秒。
        let fixedDate = Date(timeIntervalSince1970: 1_800_000_000)
        let notebook = Notebook(name: "往返", cover: .slate, paper: .blank, now: fixedDate)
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

    // MARK: - 文件夹 / 排序 / 收藏 / 复制

    func testCreateFolderAtRootAndNested() {
        let model = makeModel()
        let parent = model.createFolder(name: "课程")
        XCTAssertNotNil(parent)
        let child = model.createFolder(name: "2026 秋", parentID: parent?.id)

        XCTAssertEqual(model.subfolders(in: nil).map(\.name), ["课程"])
        XCTAssertEqual(model.subfolders(in: parent?.id).map(\.name), ["2026 秋"])
        XCTAssertEqual(child?.parentID, parent?.id)
    }

    func testCreateFolderIgnoresBlankName() {
        let model = makeModel()
        XCTAssertNil(model.createFolder(name: "   "))
        XCTAssertTrue(model.folders.isEmpty)
    }

    func testPathToFolderIsOrderedFromRoot() {
        let model = makeModel()
        let a = model.createFolder(name: "课程")!
        let b = model.createFolder(name: "2026 秋", parentID: a.id)!

        XCTAssertEqual(model.path(to: b.id).map(\.name), ["课程", "2026 秋"])
        XCTAssertTrue(model.path(to: nil).isEmpty)
    }

    func testNotebookCreatedInsideFolderIsNotShownAtRoot() {
        let model = makeModel()
        let folder = model.createFolder(name: "课程")!
        model.createNotebook(name: "讲义", cover: .forest, paper: .lined, folderID: folder.id)

        XCTAssertTrue(model.notebooks(in: nil).isEmpty)
        XCTAssertEqual(model.notebooks(in: folder.id).map(\.name), ["讲义"])
    }

    func testMoveNotebookBetweenFolders() {
        let model = makeModel()
        let folder = model.createFolder(name: "课程")!
        let notebook = model.createNotebook(name: "笔记", cover: .forest, paper: .lined)

        model.move(id: notebook.id, to: folder.id)
        XCTAssertEqual(model.notebooks(in: folder.id).count, 1)
        XCTAssertTrue(model.notebooks(in: nil).isEmpty)

        model.move(id: notebook.id, to: nil)
        XCTAssertEqual(model.notebooks(in: nil).count, 1)
    }

    func testSortByNameAndCreated() throws {
        let store = makeStore()
        // 显式拉开创建时间：同一瞬间创建的笔记本排序结果不确定。
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        let alpha = Notebook(name: "Alpha", cover: .forest, paper: .lined, now: base)
        let bravo = Notebook(
            name: "Bravo",
            cover: .forest,
            paper: .lined,
            now: base.addingTimeInterval(120)
        )
        let charlie = Notebook(
            name: "Charlie",
            cover: .forest,
            paper: .lined,
            now: base.addingTimeInterval(60)
        )
        try store.save(LibrarySnapshot(notebooks: [bravo, alpha, charlie]))

        let model = LibraryModel(store: store)

        model.setSort(.name)
        XCTAssertEqual(model.notebooks(in: nil).map(\.name), ["Alpha", "Bravo", "Charlie"])

        model.setSort(.created)
        XCTAssertEqual(
            model.notebooks(in: nil).map(\.name),
            ["Bravo", "Charlie", "Alpha"],
            "创建时间越新越靠前"
        )
    }

    func testSortPersistsAcrossReload() {
        let store = makeStore()
        let model = LibraryModel(store: store)
        model.createNotebook(name: "B", cover: .forest, paper: .lined)
        model.createNotebook(name: "A", cover: .forest, paper: .lined)
        model.setSort(.name)

        let reloaded = LibraryModel(store: store)

        XCTAssertEqual(reloaded.sort, .name)
        XCTAssertEqual(reloaded.notebooks(in: nil).map(\.name), ["A", "B"])
    }

    func testToggleFavoriteAndFavoritesList() {
        let model = makeModel()
        let notebook = model.createNotebook(name: "收藏我", cover: .forest, paper: .lined)

        model.toggleFavorite(id: notebook.id)
        XCTAssertTrue(model.notebooks[0].isFavorite)
        XCTAssertEqual(model.favorites.map(\.id), [notebook.id])

        model.toggleFavorite(id: notebook.id)
        XCTAssertTrue(model.favorites.isEmpty)
    }

    func testCopyNotebookCreatesIndependentCopy() {
        let model = makeModel()
        let original = model.createNotebook(name: "原稿", cover: .ocean, paper: .grid)

        let copy = model.copyNotebook(id: original.id)

        XCTAssertNotNil(copy)
        XCTAssertEqual(copy?.id != original.id, true)
        XCTAssertEqual(copy?.name, "原稿 副本")
        XCTAssertEqual(copy?.cover, original.cover)
        XCTAssertEqual(copy?.paper, original.paper)
        XCTAssertEqual(model.notebooks.count, 2)

        model.rename(id: copy!.id, to: "改名了")
        XCTAssertEqual(model.notebooks.first(where: { $0.id == original.id })?.name, "原稿")
    }

    func testCopyKeepsFolderOfOriginal() {
        let model = makeModel()
        let folder = model.createFolder(name: "课程")!
        let original = model.createNotebook(name: "讲义", cover: .forest, paper: .lined, folderID: folder.id)

        let copy = model.copyNotebook(id: original.id)

        XCTAssertEqual(copy?.folderID, folder.id)
        XCTAssertEqual(model.notebooks(in: folder.id).count, 2)
    }

    func testCopyUnknownNotebookReturnsNil() {
        let model = makeModel()
        XCTAssertNil(model.copyNotebook(id: UUID()))
    }

    func testFoldersPersistAcrossReload() {
        let store = makeStore()
        let model = LibraryModel(store: store)
        let root = model.createFolder(name: "课程")!
        let child = model.createFolder(name: "2026 秋", parentID: root.id)!

        let reloaded = LibraryModel(store: store)

        XCTAssertEqual(reloaded.folders.count, 2)
        XCTAssertEqual(reloaded.folder(id: child.id)?.parentID, root.id)
    }

    func testDecodingSnapshotFromVersion1WithoutFolders() throws {
        let legacy = """
        {
          "version": 1,
          "notebooks": [
            {
              "id": "11111111-1111-1111-1111-111111111111",
              "name": "旧笔记本",
              "cover": "forest",
              "paper": "lined",
              "createdAt": "2026-01-01T00:00:00Z",
              "modifiedAt": "2026-01-01T00:00:00Z",
              "isFavorite": true,
              "pageCount": 3
            }
          ]
        }
        """
        let snapshot = try JSONDecoder.library.decode(LibrarySnapshot.self, from: Data(legacy.utf8))

        XCTAssertEqual(snapshot.notebooks.count, 1)
        XCTAssertEqual(snapshot.notebooks[0].name, "旧笔记本")
        XCTAssertNil(snapshot.notebooks[0].folderID, "旧数据应视为根目录")
        XCTAssertTrue(snapshot.folders.isEmpty)
        XCTAssertEqual(snapshot.sort, .modified)
    }

    // MARK: - 更换封面

    func testChangeCoverUpdatesNotebook() {
        let model = makeModel()
        let notebook = model.createNotebook(name: "换封面", cover: .forest, paper: .lined)

        model.changeCover(id: notebook.id, to: .sunset)

        XCTAssertEqual(model.notebooks[0].cover, .sunset)
    }

    func testChangeCoverPersists() {
        let store = makeStore()
        let model = LibraryModel(store: store)
        let notebook = model.createNotebook(name: "封面", cover: .forest, paper: .lined)
        model.changeCover(id: notebook.id, to: .slate)

        let reloaded = LibraryModel(store: store)

        XCTAssertEqual(reloaded.notebooks[0].cover, .slate)
    }

    func testChangeCoverOfUnknownIDIsIgnored() {
        let model = makeModel()
        model.createNotebook(name: "不变", cover: .forest, paper: .lined)

        model.changeCover(id: UUID(), to: .ocean)

        XCTAssertEqual(model.notebooks[0].cover, .forest)
    }

    // MARK: - 原生格式导入

    func testImportNotebookCopiesDataAndAssignsNewID() throws {
        let model = makeModel()
        let source = tempDirectory.appendingPathComponent("Imported.inkleaf", isDirectory: true)
        let page = Page(template: .grid)
        let document = NotebookDocument(id: UUID(), name: "导入本", pages: [page])
        let sourceStore = NotebookStore(directory: source)
        try sourceStore.save(document)
        try Data([0x01, 0x02]).write(to: sourceStore.drawingURL(pageID: page.id))

        let imported = try XCTUnwrap(model.importNotebook(from: source))

        XCTAssertEqual(imported.name, "导入本")
        XCTAssertEqual(imported.pageCount, 1)
        XCTAssertNotEqual(imported.id, document.id, "导入应分配新 ID")
        let copied = NotebookStore(notebookID: imported.id)
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: copied.drawingURL(pageID: page.id).path),
            "笔迹文件应随目录复制"
        )
        XCTAssertEqual(model.notebooks.first?.id, imported.id)
        try? copied.delete()
    }

    func testImportInvalidDirectoryReturnsNil() {
        let model = makeModel()
        let empty = tempDirectory.appendingPathComponent("Empty.inkleaf", isDirectory: true)
        try? FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        XCTAssertNil(model.importNotebook(from: empty))
    }

    // MARK: - 按名称搜索

    func testSearchMatchesNameSubstring() {
        let model = makeModel()
        model.createNotebook(name: "数学分析", cover: .forest, paper: .lined)
        model.createNotebook(name: "高等数学", cover: .forest, paper: .lined)
        model.createNotebook(name: "英语笔记", cover: .forest, paper: .lined)

        let results = model.searchNotebooks(matching: "数学")

        XCTAssertEqual(Set(results.map(\.notebook.name)), ["数学分析", "高等数学"])
    }

    func testSearchIgnoresCaseAndWidth() {
        let model = makeModel()
        model.createNotebook(name: "Math Notes", cover: .forest, paper: .lined)

        XCTAssertEqual(model.searchNotebooks(matching: "math").count, 1, "应忽略大小写")
        XCTAssertEqual(model.searchNotebooks(matching: "Ｍａｔｈ").count, 1, "应忽略全角与半角")
        XCTAssertEqual(model.searchNotebooks(matching: "  Math  ").count, 1, "应忽略首尾空白")
    }

    func testSearchFindsNotebooksInsideNestedFolders() {
        let model = makeModel()
        let course = model.createFolder(name: "课程")!
        let autumn = model.createFolder(name: "2026 秋", parentID: course.id)!
        model.createNotebook(name: "线性代数讲义", cover: .forest, paper: .lined, folderID: autumn.id)

        let results = model.searchNotebooks(matching: "线性代数")

        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results[0].folderPath.map(\.name), ["课程", "2026 秋"])
        XCTAssertEqual(results[0].folderPathText, "课程 / 2026 秋")
    }

    func testSearchResultAtRootShowsShelfPath() {
        let model = makeModel()
        model.createNotebook(name: "根目录笔记", cover: .forest, paper: .lined)

        let results = model.searchNotebooks(matching: "根目录")

        XCTAssertEqual(results.first?.folderPathText, "书架")
    }

    func testSearchResultsFollowCurrentSort() {
        let model = makeModel()
        model.createNotebook(name: "项目 C", cover: .forest, paper: .lined)
        model.createNotebook(name: "项目 A", cover: .forest, paper: .lined)
        model.createNotebook(name: "项目 B", cover: .forest, paper: .lined)

        model.setSort(.modified)
        XCTAssertEqual(
            model.searchNotebooks(matching: "项目").map(\.notebook.name),
            ["项目 B", "项目 A", "项目 C"],
            "应按最近修改排列"
        )

        model.setSort(.name)
        XCTAssertEqual(
            model.searchNotebooks(matching: "项目").map(\.notebook.name),
            ["项目 A", "项目 B", "项目 C"],
            "应按名称排列"
        )
    }

    func testSearchWithoutMatchReturnsEmpty() {
        let model = makeModel()
        model.createNotebook(name: "英语笔记", cover: .forest, paper: .lined)

        XCTAssertTrue(model.searchNotebooks(matching: "数学").isEmpty)
    }

    func testSearchWithBlankQueryReturnsEmpty() {
        let model = makeModel()
        model.createNotebook(name: "笔记", cover: .forest, paper: .lined)

        XCTAssertTrue(model.searchNotebooks(matching: "").isEmpty)
        XCTAssertTrue(model.searchNotebooks(matching: "   ").isEmpty)
    }

    func testSearchExcludesTrashedNotebooks() {
        let model = makeModel()
        let notebook = model.createNotebook(name: "待删除笔记", cover: .forest, paper: .lined)
        model.delete(id: notebook.id)

        XCTAssertTrue(model.searchNotebooks(matching: "待删除").isEmpty, "最近删除中的笔记本不参与搜索")
    }

    // MARK: - #176 本地化中文相对时间格式化

    func testLibraryDateFormatterRelativeAndCrossYearChineseDates() throws {
        var calendar = Calendar(identifier: .gregorian)
        let timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        calendar.timeZone = timeZone

        func makeDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) throws -> Date {
            try XCTUnwrap(calendar.date(from: DateComponents(
                timeZone: timeZone,
                year: year,
                month: month,
                day: day,
                hour: hour,
                minute: minute
            )))
        }

        let now = try makeDate(2026, 12, 14, 15, 30)
        let today = try makeDate(2026, 12, 14, 9, 5)
        let yesterday = try makeDate(2026, 12, 13, 21, 40)
        let twoDaysAgo = try makeDate(2026, 12, 12, 16, 51)
        let earlierThisYear = try makeDate(2026, 3, 8, 8, 15)
        let lastYear = try makeDate(2025, 11, 20, 18, 0)

        XCTAssertEqual(
            LibraryDateFormatter.string(from: today, now: now, calendar: calendar, timeZone: timeZone),
            "今天 09:05"
        )
        XCTAssertEqual(
            LibraryDateFormatter.string(from: yesterday, now: now, calendar: calendar, timeZone: timeZone),
            "昨天 21:40"
        )
        XCTAssertEqual(
            LibraryDateFormatter.string(from: twoDaysAgo, now: now, calendar: calendar, timeZone: timeZone),
            "前天 16:51"
        )
        XCTAssertEqual(
            LibraryDateFormatter.string(from: earlierThisYear, now: now, calendar: calendar, timeZone: timeZone),
            "3月8日 08:15"
        )
        XCTAssertEqual(
            LibraryDateFormatter.string(from: lastYear, now: now, calendar: calendar, timeZone: timeZone),
            "2025年11月20日 18:00"
        )
    }
}
