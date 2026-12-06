import XCTest
import SwiftUI
import PDFKit
@testable import Inkleaf

/// #118 GoodNotes 风格左侧停靠搜索边栏：摘要提取与大纲筛选。
final class SearchSidebarTests: XCTestCase {
    // MARK: - 上下文摘要

    func testSnippetTruncatesBothSidesWithEllipses() {
        let text = "前面的文字很长很长，用来验证左侧截断；关键词出现在中间；后面的文字也很长很长，用来验证右侧截断。"

        let snippet = SearchSnippet.extract(from: text, matching: "关键词", leading: 6, trailing: 8)

        XCTAssertTrue(snippet.hasPrefix(SearchSnippet.ellipsis), "关键词前被截断时应补前省略号：\(snippet)")
        XCTAssertTrue(snippet.hasSuffix(SearchSnippet.ellipsis), "关键词后被截断时应补后省略号：\(snippet)")
        XCTAssertTrue(snippet.contains("关键词"))
        XCTAssertLessThan(snippet.count, text.count, "摘要应短于原文")
    }

    func testSnippetKeepsStartWithoutLeadingEllipsis() {
        let text = "关键词在最前面，后面还有很多很多文字需要截断。"

        let snippet = SearchSnippet.extract(from: text, matching: "关键词", leading: 10, trailing: 6)

        XCTAssertFalse(snippet.hasPrefix(SearchSnippet.ellipsis), "关键词位于开头时不应补前省略号：\(snippet)")
        XCTAssertTrue(snippet.hasSuffix(SearchSnippet.ellipsis), "关键词后仍有文字时应补后省略号：\(snippet)")
        XCTAssertTrue(snippet.hasPrefix("关键词"))
    }

    func testSnippetKeepsEndWithoutTrailingEllipsis() {
        let text = "前面有很多很多文字，最后才出现关键词"

        let snippet = SearchSnippet.extract(from: text, matching: "关键词", leading: 6, trailing: 10)

        XCTAssertTrue(snippet.hasPrefix(SearchSnippet.ellipsis), "关键词前有文字时应补前省略号：\(snippet)")
        XCTAssertFalse(snippet.hasSuffix(SearchSnippet.ellipsis), "关键词位于结尾时不应补后省略号：\(snippet)")
        XCTAssertTrue(snippet.hasSuffix("关键词"))
    }

    func testSnippetUsesRequestedOccurrence() {
        let text = "第一个 needle 附近写着甲甲甲；第二个 needle 附近写着乙乙乙"

        let first = SearchSnippet.extract(from: text, matching: "needle", occurrence: 0,
                                         leading: 2, trailing: 8)
        let second = SearchSnippet.extract(from: text, matching: "needle", occurrence: 1,
                                          leading: 2, trailing: 8)

        XCTAssertTrue(first.contains("甲甲甲"))
        XCTAssertFalse(first.contains("乙乙乙"))
        XCTAssertTrue(second.contains("乙乙乙"))
        XCTAssertFalse(second.contains("甲甲甲"))
    }

    func testSnippetFoldsWhitespaceInPDFText() {
        let text = "第一行\n第二行 needle\t后面的文字"

        let snippet = SearchSnippet.extract(from: text, matching: "needle", leading: 8, trailing: 8)

        XCTAssertFalse(snippet.contains("\n"))
        XCTAssertFalse(snippet.contains("\t"))
        XCTAssertTrue(snippet.contains("needle"))
    }

    func testSnippetFallsBackWhenKeywordMissing() {
        let text = "这段文字没有目标词，但依然需要一段可以显示的摘要。"

        let snippet = SearchSnippet.extract(from: text, matching: "不存在", leading: 4, trailing: 4)

        XCTAssertTrue(snippet.hasSuffix(SearchSnippet.ellipsis))
        XCTAssertFalse(snippet.isEmpty)
    }

    // MARK: - 列表条目

    func testNoteResultsCarryPageNumberAndSnippet() {
        var first = Page(template: .blank)
        first.elements = [.text(TextElement(
            origin: CGPoint(x: 30, y: 40),
            width: 200,
            text: "第一页有很多内容，这里藏着 QUARTZ_FINCH。",
            color: ElementColor(Color.black.resolve(in: EnvironmentValues()))
        ))]
        var second = Page(template: .blank)
        second.elements = [.text(TextElement(
            origin: CGPoint(x: 30, y: 40),
            width: 200,
            text: "第二页写着别的文字。",
            color: ElementColor(Color.black.resolve(in: EnvironmentValues()))
        ))]

        let matches = FindIndexer.matches(query: "quartz_finch", pages: [first, second])
        let results = SearchResultBuilder.notes(matches: matches, pages: [first, second],
                                                query: "quartz_finch")

        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first?.pageNumber, 1)
        XCTAssertTrue(results.first?.snippet.contains("QUARTZ_FINCH") == true,
                      "摘要应保留原文关键词大小写与上下文：\(results.first?.snippet ?? "")")
        XCTAssertEqual(results.first?.matchIndex, 0)
    }

    // MARK: - 大纲筛选

    private func makeOutlinePages() -> [Page] {
        var first = Page(template: .blank)
        first.title = "第一章 总览"
        var second = Page(template: .blank)
        second.title = "第二章 方法"
        let third = Page(template: .blank)
        return [first, second, third]
    }

    func testOutlineFilterMatchesUserEntriesCaseInsensitively() {
        let pages = makeOutlinePages()

        let results = SearchOutlineFilter.items(pages: pages, pdfEntries: [], query: "第一章")

        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first?.title, "第一章 总览")
        XCTAssertEqual(results.first?.pageNumber, 1)
        XCTAssertEqual(results.first?.source, .user)
    }

    func testOutlineFilterMatchesPDFEntries() {
        let pages = makeOutlinePages()
        let pdfEntries = [
            PDFOutlineEntry(id: "pdf-a", title: "Chapter Three", depth: 0,
                            pageID: pages[2].id, pageNumber: 3),
            PDFOutlineEntry(id: "pdf-b", title: "Appendix", depth: 1,
                            pageID: pages[1].id, pageNumber: 2)
        ]

        let results = SearchOutlineFilter.items(pages: pages, pdfEntries: pdfEntries,
                                                query: "chapter")

        XCTAssertEqual(results.count, 1, "PDF 目录筛选应不区分大小写")
        XCTAssertEqual(results.first?.title, "Chapter Three")
        XCTAssertEqual(results.first?.pageNumber, 3)
        XCTAssertEqual(results.first?.source, .pdf)
    }

    func testOutlineFilterCombinesUserAndPDFEntriesAndShowsAllWhenEmpty() {
        let pages = makeOutlinePages()
        let pdfEntries = [
            PDFOutlineEntry(id: "pdf-a", title: "第一章 PDF 目录", depth: 0,
                            pageID: pages[2].id, pageNumber: 3)
        ]

        let all = SearchOutlineFilter.items(pages: pages, pdfEntries: pdfEntries, query: "")
        XCTAssertEqual(all.map(\.source), [.user, .user, .pdf])
        XCTAssertEqual(all.map(\.pageNumber), [1, 2, 3])

        let query = SearchOutlineFilter.items(pages: pages, pdfEntries: pdfEntries,
                                              query: "第一章")
        XCTAssertEqual(query.count, 2)
        XCTAssertEqual(query.map(\.source), [.user, .pdf])
    }
}
