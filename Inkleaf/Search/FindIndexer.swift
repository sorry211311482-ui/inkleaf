import Foundation
import CoreGraphics
import PDFKit
import PencilKit

/// 当前笔记本内的文本查找：文本框内容 + PDF 页面文字。
enum FindIndexer {
    /// 查找文本框与 PDF 文字。
    ///
    /// - Parameters:
    ///   - pages: 笔记本页面。
    ///   - pdfURL: 把 `PDFPageSource.assetID` 映射到本机 PDF 原件路径；nil 时跳过 PDF 文字。
    ///   - pageWidth: 当前渲染的页面宽度（点），用于把 PDF 选区矩形换算到视图坐标。
    static func matches(
        query: String,
        pages: [Page],
        pdfURL: ((UUID) -> URL?)? = nil,
        pageWidth: CGFloat = 600
    ) -> [FindMatch] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        var results: [FindMatch] = []
        for page in pages {
            for element in page.elements {
                guard case .text(let box) = element,
                      box.text.localizedCaseInsensitiveContains(trimmed) else { continue }
                results.append(FindMatch(
                    pageID: page.id,
                    rect: CGRect(origin: box.origin, size: CGSize(width: box.width, height: box.displayHeight))
                ))
            }
            if let pdfMatches = pdfMatches(query: trimmed, page: page, pdfURL: pdfURL, pageWidth: pageWidth) {
                results.append(contentsOf: pdfMatches)
            }
        }
        return results
    }

    /// 在单页 PDF 文字中查找所有匹配子串，并返回该页视图坐标下的高亮矩形。
    private static func pdfMatches(
        query: String,
        page: Page,
        pdfURL: ((UUID) -> URL?)?,
        pageWidth: CGFloat
    ) -> [FindMatch]? {
        guard let source = page.pdfSource,
              let url = pdfURL?(source.assetID),
              let pdfPage = PDFDocumentCache.shared.page(at: url, index: source.pageIndex),
              let pageText = pdfPage.string, !pageText.isEmpty,
              let pdfPageSize = viewPageSize(for: page, width: pageWidth)
        else { return nil }

        let text = pageText as NSString
        // PDFPage 的选区范围以该页文字为坐标系。
        guard text.length > 0 else { return nil }
        var searchRange = NSRange(location: 0, length: text.length)
        var matches: [FindMatch] = []
        while searchRange.length > 0 {
            let found = text.range(of: query, options: .caseInsensitive, range: searchRange)
            guard found.location != NSNotFound else { break }
            if let selection = pdfPage.selection(for: found) {
                let bounds = selection.bounds(for: pdfPage)
                let rect = PDFTextSelectionView.pdfRectToViewRect(
                    bounds, page: pdfPage, pageSize: pdfPageSize,
                    extraRotation: page.rotationDegrees
                )
                if rect.width > 0.5, rect.height > 0.5, rect.intersects(CGRect(origin: .zero, size: pdfPageSize)) {
                    matches.append(FindMatch(pageID: page.id, rect: rect))
                }
            }
            let next = found.location + max(found.length, 1)
            guard next < text.length else { break }
            searchRange = NSRange(location: next, length: text.length - next)
        }
        return matches
    }

    /// PDF 页在当前编辑器宽度下的显示尺寸，保持原文档宽高比。
    private static func viewPageSize(for page: Page, width: CGFloat) -> CGSize? {
        guard page.pdfSource != nil, width > 0 else { return nil }
        return CGSize(width: width, height: width / max(0.0001, page.effectiveAspectRatio))
    }

    // MARK: - 手写索引

    /// 从持久化索引里找手写 OCR 命中。
    ///
    /// 手写没有可靠的文本坐标，因此只返回页级命中（`kind == .page`、零矩形），
    /// 文本框 / PDF 文字仍由 `matches` 返回精确高亮。已加载页会用当前笔迹指纹
    /// 校验，笔迹改动后、OCR 完成前的旧结果会被跳过；页面不存在时同样跳过。
    static func handwritingMatches(
        query: String,
        pages: [Page],
        index: NotebookTextIndex?,
        drawings: [UUID: PKDrawing],
        excluding precisePageIDs: Set<UUID> = []
    ) -> [FindMatch] {
        guard let index else { return [] }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let pageIDs = Set(pages.map(\.id))
        var results: [FindMatch] = []

        if let states = index.pages {
            for state in states {
                guard pageIDs.contains(state.pageID),
                      !precisePageIDs.contains(state.pageID),
                      !state.handwriting.isEmpty,
                      state.handwriting.localizedCaseInsensitiveContains(trimmed)
                else { continue }
                if let drawing = drawings[state.pageID] {
                    let signature = NotebookTextIndexStore.drawingSignature(for: drawing)
                    guard state.drawingSignature == signature,
                          state.ocrSignature == signature
                    else { continue }
                }
                results.append(FindMatch(
                    pageID: state.pageID,
                    rect: .zero,
                    kind: .page,
                    contextText: state.handwriting
                ))
            }
            return results
        }

        // 旧版索引没有每页状态：手写与文字混在合并条目里，只能按页命中。
        for entry in index.entries {
            guard pageIDs.contains(entry.pageID),
                  !precisePageIDs.contains(entry.pageID),
                  entry.text.localizedCaseInsensitiveContains(trimmed)
            else { continue }
            results.append(FindMatch(
                pageID: entry.pageID,
                rect: .zero,
                kind: .page,
                contextText: entry.text
            ))
        }
        return results
    }
}
