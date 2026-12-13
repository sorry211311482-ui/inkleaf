import Foundation
import CoreGraphics
import PDFKit
import PencilKit

/// 当前笔记本内的文本查找：文本框、PDF 原文和原始底图 OCR。
enum FindIndexer {
    /// 快速返回文本框、原生 PDF 和已缓存的 OCR 命中。
    static func matches(
        query: String,
        pages: [Page],
        pdfURL: ((UUID) -> URL?)? = nil,
        pageWidth: CGFloat = 600,
        textProvider: any PDFPageTextProviding = PDFPageOCRService.shared
    ) -> [FindMatch] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        return pages.flatMap { page in
            var matches = textBoxMatches(query: query, page: page)
            if let source = page.pdfSource, let url = pdfURL?(source.assetID) {
                let document = textProvider.cachedDocument(for: url, pageIndex: source.pageIndex)
                matches += pdfMatches(query: query, page: page, url: url, pageWidth: pageWidth, document: document)
            }
            return matches
        }
    }

    /// 用户明确发起笔记内搜索时按页解析扫描文字。调用方取消查询时会释放正在解析的页。
    @MainActor
    static func resolveMatches(
        query: String,
        pages: [Page],
        pdfURL: ((UUID) -> URL?)? = nil,
        pageWidth: CGFloat = 600,
        textProvider: any PDFPageTextProviding = PDFPageOCRService.shared
    ) async throws -> [FindMatch] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        var matches: [FindMatch] = []
        for page in pages {
            try Task.checkCancellation()
            matches += textBoxMatches(query: query, page: page)
            guard let source = page.pdfSource, let url = pdfURL?(source.assetID) else { continue }
            let document: PDFPageTextDocument?
            do {
                document = try await textProvider.resolveDocument(for: url, pageIndex: source.pageIndex, forceRefresh: false)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try Task.checkCancellation()
                document = nil
            }
            try Task.checkCancellation()
            matches += pdfMatches(query: query, page: page, url: url, pageWidth: pageWidth, document: document)
        }
        return matches
    }

    private static func textBoxMatches(query: String, page: Page) -> [FindMatch] {
        page.elements.compactMap { element in
            guard case .text(let box) = element,
                  box.text.localizedCaseInsensitiveContains(query) else { return nil }
            return FindMatch(
                pageID: page.id,
                rect: CGRect(origin: box.origin, size: CGSize(width: box.width, height: box.displayHeight)),
                contextText: box.text
            )
        }
    }

    private static func pdfMatches(
        query: String, page: Page, url: URL, pageWidth: CGFloat, document: PDFPageTextDocument?
    ) -> [FindMatch] {
        guard let source = page.pdfSource,
              let pdfPage = PDFDocumentCache.shared.page(at: url, index: source.pageIndex),
              let size = viewPageSize(for: page, width: pageWidth)
        else { return [] }

        let resolved = document.flatMap { candidate in
            candidate.cacheKey == PDFPageOCRService.cacheKey(for: url, pageIndex: source.pageIndex) ? candidate : nil
        }
        func match(_ bounds: CGRect, context: String) -> FindMatch? {
            guard !bounds.isNull, !bounds.isEmpty else { return nil }
            let rect = PDFTextSelectionView.pdfRectToViewRect(
                bounds, page: pdfPage, pageSize: size, extraRotation: page.rotationDegrees
            ).intersection(CGRect(origin: .zero, size: size))
            guard !rect.isNull, rect.width > 0.5, rect.height > 0.5 else { return nil }
            return FindMatch(pageID: page.id, rect: rect, contextText: context)
        }
        if let resolved, resolved.source != .native {
            let text = resolved.fullText as NSString
            return occurrences(of: query, in: text).compactMap { range in
                let bounds = enclosingTokens(for: range, in: resolved.tokens)
                    .reduce(CGRect.null) { $0.union($1.pdfRect) }
                return match(bounds, context: text as String)
            }
        }
        guard let native = pdfPage.string else { return [] }
        let text = native as NSString
        var matches: [FindMatch] = []
        for range in occurrences(of: query, in: text) {
            guard let selection = pdfPage.selection(for: range),
                  let candidate = match(selection.bounds(for: pdfPage), context: native) else { continue }
            if matches.contains(where: { existing in
                let overlap = existing.rect.intersection(candidate.rect)
                return overlap.width >= candidate.rect.width * 0.8 && overlap.height >= candidate.rect.height * 0.8
            }) { continue }
            matches.append(candidate)
        }
        return matches
    }

    private static func occurrences(of query: String, in text: NSString) -> [NSRange] {
        var start = 0
        var results: [NSRange] = []
        while start < text.length {
            let remaining = NSRange(location: start, length: text.length - start)
            let found = text.range(of: query, options: .caseInsensitive, range: remaining)
            guard found.location != NSNotFound else { break }
            results.append(found)
            start = NSMaxRange(found)
        }
        return results
    }

    private static func enclosingTokens(for range: NSRange, in tokens: [PDFTextToken]) -> ArraySlice<PDFTextToken> {
        var low = 0
        var high = tokens.count
        while low < high {
            let middle = low + (high - low) / 2
            if NSMaxRange(tokens[middle].utf16Range) <= range.location {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return tokens[low...].prefix { $0.utf16Range.location < NSMaxRange(range) }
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
