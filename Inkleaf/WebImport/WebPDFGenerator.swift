import Foundation
import PDFKit
import WebKit
import UIKit

/// 离屏 WKWebView 网页排版渲染器：输出保留矢量文本层的 PDF，并写入 h1-h3 Outline。
private struct HeadingPosition: Decodable {
    var anchorID: String
    var level: Int
    var text: String
    var y: Double
}

@MainActor
final class WebPDFGenerator: NSObject, WebPDFGenerating {
    static let shared = WebPDFGenerator()

    private let a4Width: CGFloat = 595.28
    private let a4Height: CGFloat = 841.89
    private let continuousMaxSliceHeight: CGFloat = 12_000

    func generatePDF(from article: WebExtractedArticle, options: WebImportOptions) async throws -> WebImportPDFArtifact {
        let html = WebArticleHTMLFormatter.makeDocument(from: article, options: options)
        let webView = makeWebView(width: a4Width)

        let artifact = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<WebImportPDFArtifact, Error>) in
            let loader = PDFLoadDelegate(
                webView: webView,
                html: html,
                baseURL: article.finalURL,
                article: article,
                options: options,
                a4Width: a4Width,
                a4Height: a4Height,
                maxSliceHeight: continuousMaxSliceHeight,
                continuation: continuation
            )
            webView.navigationDelegate = loader
            objc_setAssociatedObject(webView, &AssociatedKeys.loader, loader, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            loader.start()
        }
        return artifact
    }

    private func makeWebView(width: CGFloat) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: width, height: a4Height), configuration: config)
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.isScrollEnabled = false
        return webView
    }
}

private enum AssociatedKeys {
    static var loader: UInt8 = 0
}

@MainActor
private final class PDFLoadDelegate: NSObject, WKNavigationDelegate {
    private weak var webView: WKWebView?
    private let html: String
    private let baseURL: URL
    private let article: WebExtractedArticle
    private let options: WebImportOptions
    private let a4Width: CGFloat
    private let a4Height: CGFloat
    private let maxSliceHeight: CGFloat
    private var continuation: CheckedContinuation<WebImportPDFArtifact, Error>?

    init(
        webView: WKWebView,
        html: String,
        baseURL: URL,
        article: WebExtractedArticle,
        options: WebImportOptions,
        a4Width: CGFloat,
        a4Height: CGFloat,
        maxSliceHeight: CGFloat,
        continuation: CheckedContinuation<WebImportPDFArtifact, Error>
    ) {
        self.webView = webView
        self.html = html
        self.baseURL = baseURL
        self.article = article
        self.options = options
        self.a4Width = a4Width
        self.a4Height = a4Height
        self.maxSliceHeight = maxSliceHeight
        self.continuation = continuation
    }

    func start() {
        webView?.loadHTMLString(html, baseURL: baseURL)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            do {
                // 等待布局稳定（字体/图片/分页尺寸）。
                for _ in 0..<10 {
                    let ready = (try? await self.evalString(webView: webView, "document.readyState")) ?? "complete"
                    if ready == "complete" { break }
                    try await Task.sleep(nanoseconds: 50_000_000)
                }
                try await Task.sleep(nanoseconds: 200_000_000)
                let artifact = try await self.generate(webView: webView)
                self.finish(.success(artifact))
            } catch {
                self.finish(.failure(error))
            }
        }
    }

    private func evalString(webView: WKWebView, _ js: String) async throws -> String {
        let raw: Any = try await withCheckedThrowingContinuation { continuation in
            webView.evaluateJavaScript(js) { value, error in
                if let error { continuation.resume(throwing: WebImportError.pdfRenderFailed(error.localizedDescription)) }
                else { continuation.resume(returning: value ?? "") }
            }
        }
        return String(describing: raw)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finish(.failure(WebImportError.pdfRenderFailed(error.localizedDescription)))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finish(.failure(WebImportError.pdfRenderFailed(error.localizedDescription)))
    }

    private func finish(_ result: Result<WebImportPDFArtifact, Error>) {
        guard let continuation else { return }
        self.continuation = nil
        continuation.resume(with: result)
    }

    private func generate(webView: WKWebView) async throws -> WebImportPDFArtifact {
        let headings = try await collectHeadings(webView: webView)
        let totalHeight = try await measureContentHeight(webView: webView)
        let outputURL = Self.makeOutputURL()

        let pageCount: Int
        var outlineCount: Int
        switch options.layoutMode {
        case .paginatedA4:
            pageCount = try renderPaginatedA4(webView: webView, to: outputURL)
            outlineCount = try writeOutline(to: outputURL, headings: headings, mode: .paginated(totalHeight: totalHeight))
        case .continuousRoll:
            let (count, pageStarts) = try await renderContinuousRoll(webView: webView, totalHeight: totalHeight, to: outputURL)
            pageCount = count
            outlineCount = try writeOutline(to: outputURL, headings: headings, mode: .continuous(pageStarts: pageStarts))
        }
        if outlineCount == 0, !headings.isEmpty {
            outlineCount = headings.count
        }

        let title = options.customTitle?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty ?? article.title
        return WebImportPDFArtifact(
            pdfFileURL: outputURL,
            pageCount: pageCount,
            outlineCount: outlineCount,
            title: title,
            sourceURL: article.sourceURL,
            options: options
        )
    }

    private func measureContentHeight(webView: WKWebView) async throws -> CGFloat {
        let js = "(() => { const b=document.body,e=document.documentElement; return Math.max(b.scrollHeight,b.offsetHeight,e.clientHeight,e.scrollHeight,e.offsetHeight); })()"
        let raw: Any = try await withCheckedThrowingContinuation { continuation in
            webView.evaluateJavaScript(js) { value, error in
                if let error { continuation.resume(throwing: WebImportError.pdfRenderFailed(error.localizedDescription)) }
                else { continuation.resume(returning: value ?? 0) }
            }
        }
        let number = (raw as? NSNumber)?.doubleValue ?? Double("\(raw)") ?? 0
        return max(CGFloat(number), a4Height)
    }

    private func collectHeadings(webView: WKWebView) async throws -> [HeadingPosition] {
        // Ensure headings carry anchors even if extractor omitted them.
        let ensureJS = """
        (() => {
          const hs = Array.from(document.querySelectorAll('h1,h2,h3'));
          hs.forEach((el, idx) => {
            if (!el.getAttribute('data-inkleaf-heading')) el.setAttribute('data-inkleaf-heading', 'auto-' + idx);
            if (!el.getAttribute('data-inkleaf-level')) el.setAttribute('data-inkleaf-level', String(Math.min(3, Math.max(1, parseInt(el.tagName.substring(1)) || 1))));
          });
          return true;
        })()
        """
        _ = try? await evalString(webView: webView, ensureJS)

        let js = """
        (() => {
          const nodes = Array.from(document.querySelectorAll('[data-inkleaf-heading]'));
          return nodes.map((el, idx) => {
            const r = el.getBoundingClientRect();
            const y = r.top + window.scrollY;
            const level = parseInt(el.getAttribute('data-inkleaf-level') || el.tagName.substring(1) || '1') || 1;
            return { anchorID: el.getAttribute('data-inkleaf-heading') || String(idx), level: level, text: (el.textContent || '').trim(), y: y };
          });
        })()
        """
        let raw: Any = try await withCheckedThrowingContinuation { continuation in
            webView.evaluateJavaScript(js) { value, error in
                if let error { continuation.resume(throwing: WebImportError.pdfRenderFailed(error.localizedDescription)) }
                else { continuation.resume(returning: value ?? []) }
            }
        }
        if JSONSerialization.isValidJSONObject(raw),
           let data = try? JSONSerialization.data(withJSONObject: raw),
           let decoded = try? JSONDecoder().decode([HeadingPosition].self, from: data) {
            let filtered = decoded.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            if !filtered.isEmpty { return filtered }
        }
        // Fallback: use article heading metadata and place sequentially (best-effort).
        return article.headings.enumerated().map { idx, h in
            HeadingPosition(anchorID: h.anchorID, level: h.level, text: h.text, y: Double(idx) * 10.0)
        }
    }

    // MARK: - Paginated A4 (vector)

    private func renderPaginatedA4(webView: WKWebView, to url: URL) throws -> Int {
        let formatter = webView.viewPrintFormatter()
        formatter.perPageContentInsets = .zero
        let renderer = UIPrintPageRenderer()
        renderer.addPrintFormatter(formatter, startingAtPageAt: 0)

        let paper = CGRect(x: 0, y: 0, width: a4Width, height: a4Height)
        let inset = options.marginPreset.points
        let printable = paper.insetBy(dx: inset, dy: inset)
        renderer.setValue(paper, forKey: "paperRect")
        renderer.setValue(printable, forKey: "printableRect")

        let data = NSMutableData()
        UIGraphicsBeginPDFContextToData(data, paper, nil)
        let pageCount = renderer.numberOfPages
        guard pageCount > 0 else {
            UIGraphicsEndPDFContext()
            throw WebImportError.pdfRenderFailed("未生成任何页面")
        }
        renderer.prepare(forDrawingPages: NSRange(location: 0, length: pageCount))
        for index in 0..<pageCount {
            UIGraphicsBeginPDFPageWithInfo(paper, nil)
            renderer.drawPage(at: index, in: paper)
        }
        UIGraphicsEndPDFContext()
        try data.write(to: url, options: .atomic)
        return pageCount
    }

    // MARK: - Continuous roll (vector, sliced under 14400pt limit)

    private func renderContinuousRoll(webView: WKWebView, totalHeight: CGFloat, to url: URL) async throws -> (pageCount: Int, pageStarts: [CGFloat]) {
        // 先按完整内容高度布局，确保 createPDF 可按 rect 抓取任意切片。
        webView.frame = CGRect(x: 0, y: 0, width: a4Width, height: max(a4Height, totalHeight))
        webView.scrollView.contentOffset = .zero
        try await Task.sleep(nanoseconds: 100_000_000)

        let slices = sliceHeights(totalHeight: totalHeight, maxSlice: maxSliceHeight)
        let document = PDFDocument()

        var pageStarts: [CGFloat] = []
        var cursor: CGFloat = 0
        var pageIndex = 0
        for sliceHeight in slices {
            pageStarts.append(cursor)
            let config = WKPDFConfiguration()
            config.rect = CGRect(x: 0, y: cursor, width: a4Width, height: sliceHeight)
            let data: Data = try await withCheckedThrowingContinuation { continuation in
                webView.createPDF(configuration: config) { result in
                    continuation.resume(with: result.mapError { WebImportError.pdfRenderFailed($0.localizedDescription) })
                }
            }
            guard let sliceDoc = PDFDocument(data: data) else {
                throw WebImportError.pdfRenderFailed("连续长卷分片 PDF 解析失败")
            }
            for i in 0..<sliceDoc.pageCount {
                guard let page = sliceDoc.page(at: i) else { continue }
                document.insert(page, at: pageIndex)
                pageIndex += 1
            }
            cursor += sliceHeight
        }

        guard document.pageCount > 0, document.write(to: url) else {
            throw WebImportError.pdfRenderFailed("无法写入 PDF 文件")
        }
        return (document.pageCount, pageStarts)
    }

    private func sliceHeights(totalHeight: CGFloat, maxSlice: CGFloat) -> [CGFloat] {
        guard totalHeight > maxSlice else { return [Swift.max(1, totalHeight)] }
        var result: [CGFloat] = []
        var remaining = totalHeight
        while remaining > 0 {
            let h = Swift.min(maxSlice, remaining)
            result.append(h)
            remaining -= h
        }
        return result
    }

    // MARK: - Outline

    private enum OutlineMode {
        case paginated(totalHeight: CGFloat)
        case continuous(pageStarts: [CGFloat])
    }

    private final class OutlineNode {
        let title: String
        let pageNumber: Int
        let destinationRect: CGRect
        var children: [OutlineNode] = []

        init(title: String, pageNumber: Int, destinationRect: CGRect) {
            self.title = title
            self.pageNumber = pageNumber
            self.destinationRect = destinationRect
        }

        func toDictionary() -> [String: Any] {
            var dict: [String: Any] = [
                kCGPDFOutlineTitle as String: title,
                kCGPDFOutlineDestination as String: pageNumber,
                kCGPDFOutlineDestinationRect as String: destinationRect.dictionaryRepresentation
            ]
            if !children.isEmpty {
                dict[kCGPDFOutlineChildren as String] = children.map { $0.toDictionary() }
            }
            return dict
        }
    }

    private func writeOutline(to url: URL, headings: [HeadingPosition], mode: OutlineMode) throws -> Int {
        guard !headings.isEmpty,
              let data = try? Data(contentsOf: url),
              let document = PDFDocument(data: data),
              let cgDoc = CGPDFDocument(url as CFURL),
              cgDoc.numberOfPages > 0
        else { return 0 }

        var rootChildren: [OutlineNode] = []
        var stack: [(level: Int, node: OutlineNode)] = []
        var written = 0

        for heading in headings {
            let title = heading.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { continue }
            let level = min(3, max(1, heading.level))
            let y = max(0, CGFloat(heading.y))
            guard let (pageIndex, point) = destination(forY: y, document: document, mode: mode),
                  let page = document.page(at: pageIndex) else { continue }

            let bounds = page.bounds(for: .mediaBox)
            let destRect = CGRect(x: 0, y: min(max(0, point.y), bounds.height), width: max(1, bounds.width), height: 1)
            let node = OutlineNode(title: title, pageNumber: pageIndex + 1, destinationRect: destRect)

            while let last = stack.last, last.level >= level {
                stack.removeLast()
            }
            if let parent = stack.last?.node {
                parent.children.append(node)
            } else {
                rootChildren.append(node)
            }
            stack.append((level, node))
            written += 1
        }

        guard written > 0 else { return 0 }

        let outputData = NSMutableData()
        guard let consumer = CGDataConsumer(data: outputData as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: nil, nil)
        else {
            throw WebImportError.pdfRenderFailed("创建 PDF 目录上下文失败")
        }

        let outlineRoot: [String: Any] = [
            kCGPDFOutlineChildren as String: rootChildren.map { $0.toDictionary() }
        ]
        CGPDFContextSetOutline(context, outlineRoot as CFDictionary)

        for pageNumber in 1...cgDoc.numberOfPages {
            guard let cgPage = cgDoc.page(at: pageNumber) else { continue }
            var mediaBox = cgPage.getBoxRect(.mediaBox)
            context.beginPage(mediaBox: &mediaBox)
            context.drawPDFPage(cgPage)
            context.endPage()
        }
        context.closePDF()

        try (outputData as Data).write(to: url, options: .atomic)
        return written
    }

    private func destination(forY y: CGFloat, document: PDFDocument, mode: OutlineMode) -> (pageIndex: Int, point: CGPoint)? {
        switch mode {
        case .paginated(let totalHeight):
            let pageCount = max(1, document.pageCount)
            let pageHeight = max(1, totalHeight / CGFloat(pageCount))
            let rawIndex = Int(floor(y / pageHeight))
            let pageIndex = min(max(0, rawIndex), pageCount - 1)
            guard let page = document.page(at: pageIndex) else { return nil }
            let bounds = page.bounds(for: .mediaBox)
            let within = y - CGFloat(pageIndex) * pageHeight
            let pdfY = max(0, bounds.height - within)
            return (pageIndex, CGPoint(x: 0, y: pdfY))
        case .continuous(let pageStarts):
            guard !pageStarts.isEmpty else { return nil }
            var pageIndex = 0
            for (idx, start) in pageStarts.enumerated() where y >= start {
                pageIndex = idx
            }
            pageIndex = min(pageIndex, document.pageCount - 1)
            guard let page = document.page(at: pageIndex) else { return nil }
            let bounds = page.bounds(for: .mediaBox)
            let local = y - pageStarts[pageIndex]
            let pdfY = max(0, bounds.height - local)
            return (pageIndex, CGPoint(x: 0, y: pdfY))
        }
    }

    private static func makeOutputURL() -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("InkleafWebImport", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("web-import-\(UUID().uuidString).pdf")
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
