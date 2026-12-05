import XCTest
@testable import Inkleaf

/// #114 编辑器多笔记本标签状态。
final class OpenNotebookTabsTests: XCTestCase {
    private func notebook(_ name: String) -> Notebook {
        Notebook(name: name)
    }

    func testOpenDoesNotDuplicateAndActivatesNotebook() {
        let tabs = OpenNotebookTabs()
        let a = notebook("A")
        let b = notebook("B")

        tabs.open(a)
        tabs.open(b)
        XCTAssertEqual(tabs.openNotebooks.map(\.name), ["A", "B"])
        XCTAssertEqual(tabs.activeNotebookID, b.id)

        tabs.open(a)
        XCTAssertEqual(tabs.openNotebooks.count, 2, "重复打开同一本不应新增标签")
        XCTAssertEqual(tabs.activeNotebookID, a.id)
        XCTAssertEqual(tabs.openNotebooks.map(\.name), ["A", "B"], "重复打开应保持原顺序")
    }

    func testSelectChangesActiveTab() {
        let tabs = OpenNotebookTabs()
        let a = notebook("A")
        let b = notebook("B")
        tabs.open(a)
        tabs.open(b)
        tabs.select(a.id)
        XCTAssertEqual(tabs.activeNotebookID, a.id)
        XCTAssertEqual(tabs.activeNotebook?.id, a.id)

        tabs.select(UUID())
        XCTAssertEqual(tabs.activeNotebookID, a.id, "不存在的标签不应改变活跃项")
    }

    func testCloseNonActiveKeepsActiveAndCloseActiveChoosesAdjacent() {
        let tabs = OpenNotebookTabs()
        let a = notebook("A")
        let b = notebook("B")
        let c = notebook("C")
        tabs.open(a)
        tabs.open(b)
        tabs.open(c)
        tabs.select(b.id)

        tabs.close(a.id)
        XCTAssertEqual(tabs.openNotebooks.map(\.name), ["B", "C"])
        XCTAssertEqual(tabs.activeNotebookID, b.id, "关闭非活跃标签不应切换活跃项")

        tabs.close(b.id)
        XCTAssertEqual(tabs.openNotebooks.map(\.name), ["C"])
        XCTAssertEqual(tabs.activeNotebookID, c.id, "关闭当前标签应切到右侧相邻标签")

        tabs.close(c.id)
        XCTAssertTrue(tabs.openNotebooks.isEmpty)
        XCTAssertNil(tabs.activeNotebookID)
    }

    func testCloseLastInRowFallsBackToLeftNeighbor() {
        let tabs = OpenNotebookTabs()
        let a = notebook("A")
        let b = notebook("B")
        tabs.open(a)
        tabs.open(b)
        tabs.select(b.id)

        tabs.close(b.id)
        XCTAssertEqual(tabs.activeNotebookID, a.id, "没有右侧标签时应回到左侧")
        XCTAssertEqual(tabs.openNotebooks.map(\.name), ["A"])
    }

    func testSyncUpdatesRenameAndRemovesDeletedNotebooks() {
        let tabs = OpenNotebookTabs()
        var a = notebook("A")
        let b = notebook("B")
        tabs.open(a)
        tabs.open(b)

        a.name = "A 重命名"
        let laterA = a
        tabs.sync(with: [laterA])
        XCTAssertEqual(tabs.openNotebooks.map(\.name), ["A 重命名"])
        XCTAssertEqual(tabs.activeNotebookID, a.id, "活跃笔记本仍在时应保留")

        tabs.select(b.id)
        tabs.sync(with: [laterA])
        XCTAssertEqual(tabs.activeNotebookID, a.id,
                       "活跃笔记本被删除后应自动切到剩余标签")
    }
}
