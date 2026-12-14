import Foundation
import PDFKit
import PencilKit
import SwiftUI
import UIKit

/// 连接 AI 侧边栏与编辑器的能力桥：提取当前页上下文、把 AI 回复写成笔记批注、生成问答闪卡页。
///
/// 所有写入都走 `EditorModel` 的公开编辑入口，因此自动保存、撤销与只读保护与手工编辑一致。
enum AINotebookBridge {
    /// 页面文本上限，避免把整页 PDF 或长手写识别结果塞进请求。
    static let maxExtractedCharacters = 12_000

    // MARK: - 页面上下文

    /// 提取指定页（默认当前页）的 PDF 原文、文本框与手写 OCR 文本。
    ///
    /// - Parameters:
    ///   - pageSize: 页面在编辑器中的显示尺寸；缺省时按 600 pt 宽估算。
    ///   - includeScreenshot: 为真时额外渲染当前页并压缩为 JPEG，供多模态识图解题。
    @MainActor
    static func extractPageContext(
        model: EditorModel,
        pageID: UUID? = nil,
        notebookName: String,
        pageSize: CGSize? = nil,
        includeScreenshot: Bool = false
    ) async -> AIPageContextSnapshot? {
        await extractPageMaterial(
            model: model, pageID: pageID, notebookName: notebookName,
            pageSize: pageSize, includeScreenshot: includeScreenshot
        ).snapshot
    }

    /// PDF 服务以原文件为输入，负责原生正文优先、混合页补识别及去重。批注始终单独读取。
    @MainActor
    static func extractPageMaterial(
        model: EditorModel,
        pageID: UUID? = nil,
        notebookName: String,
        pageSize: CGSize? = nil,
        includeScreenshot: Bool = false,
        textProvider: any PDFPageTextProviding = PDFPageOCRService.shared,
        handwritingRecognizer: @MainActor (PKDrawing, CGSize) async -> String? = recognizeHandwriting,
        screenshotRenderer: @MainActor (EditorModel, Page, PKDrawing, CGSize) -> Data? = renderScreenshot
    ) async -> AIPageMaterialExtractionResult {
        guard !model.loadFailed, let id = pageID ?? model.currentPageID, let index = model.index(of: id)
        else { return .unreadable("笔记或页面无法读取，请重新打开笔记。") }
        let page = model.pages[index]
        let size = resolvedPageSize(for: page, preferred: pageSize)
        model.ensureDrawingLoaded(id)
        guard let drawing = model.drawings[id] else { return .unreadable("无法读取本页笔迹，请重新打开笔记。") }

        let boxes = textBoxTexts(in: page)
        let hasInk = !drawing.strokes.isEmpty
        var sections: [String] = []
        var usedPDFOCR = false
        var failure: AIPageActionFailureReason?
        if let source = page.pdfSource {
            let url = model.pdfURL(assetID: source.assetID)
            do {
                let document = try await textProvider.resolveDocument(
                    for: url, pageIndex: source.pageIndex, forceRefresh: false
                )
                guard document.cacheKey == PDFPageOCRService.cacheKey(for: url, pageIndex: source.pageIndex)
                else { return .unreadable("PDF 原件已更改，请重试。") }
                // 仅页眉、页脚或页码也可能有非空 fullText，不能将其作为正文。
                let text = normalizedText(document.fullText)
                if document.hasUsableBodyText, !document.isBlank, !text.isEmpty {
                    usedPDFOCR = document.source != .native
                    let title: String
                    switch document.source {
                    case .native: title = "PDF 原文"
                    case .ocr: title = "PDF 本地 OCR"
                    case .hybrid: title = "PDF 原文与本地 OCR"
                    }
                    sections.append("【\(title)】\n\(text)")
                }
            } catch PDFPageOCRService.ResolutionError.pageUnavailable {
                return .unreadable("无法打开 PDF 原件或找不到本页，请检查文件后重试。")
            } catch PDFPageOCRService.ResolutionError.sourceChanged {
                return .unreadable("PDF 原件已更改，请重试。")
            } catch {
                failure = .ocrFailed(detail: "本机未能完成 PDF 文字识别，请重试或预览截图后发送。")
            }
        }

        guard !Task.isCancelled else { return .unreadable("已取消读取页面。") }
        if !boxes.isEmpty {
            sections.append("【文本框】\n\(boxes.joined(separator: "\n\n"))")
        }
        if hasInk, let result = await handwritingRecognizer(drawing, size) {
            let text = normalizedText(result)
            if !text.isEmpty { sections.append("【手写识别】\n\(text)") }
        }
        guard !Task.isCancelled, model.index(of: id) == index, model.pages[index].modifiedAt == page.modifiedAt
        else { return .unreadable("页面已更改，请重新提取。") }

        let text = boundedText(sections)
        var screenshot: Data?
        if includeScreenshot {
            screenshot = screenshotRenderer(model, page, drawing, size)
            // OCR 失败或没有正文时，用户仍可明确选择预览并发送截图。
            failure = screenshot?.isEmpty == false ? nil : .screenshotFailed(detail: "未能生成本页截图，请重试。")
        } else if text.isEmpty, failure == nil {
            failure = .noUsableBodyText(pageNumber: index + 1)
        }
        let snapshot = AIPageContextSnapshot(
            notebookName: notebookName, pageID: id, pageNumber: index + 1,
            extractedText: text, screenshotJPEGData: screenshot,
            mayContainAnnotations: hasInk || !page.elements.isEmpty
        )
        return AIPageMaterialExtractionResult(
            snapshot: snapshot, hasUsableBodyText: !text.isEmpty, usedPDFOCR: usedPDFOCR,
            includesTextBoxes: !boxes.isEmpty, includesHandwriting: hasInk, failure: failure
        )
    }

    /// 超长 PDF 也为后续文本框和笔迹留出空间，短段未用完的额度优先还给正文。
    private static func boundedText(_ sections: [String]) -> String {
        var budget = maxExtractedCharacters - max(0, sections.count - 1) * 2
        var result = sections
        let shortestFirst = sections.indices.sorted { sections[$0].count < sections[$1].count }
        for (offset, index) in shortestFirst.enumerated() {
            let remaining = sections.count - offset
            result[index] = String(sections[index].prefix(budget / remaining))
            budget -= result[index].count
        }
        return result.joined(separator: "\n\n")
    }

    @MainActor
    private static func renderScreenshot(
        model: EditorModel, page: Page, drawing: PKDrawing, size: CGSize
    ) -> Data? {
        // 保持编辑器坐标宽度，只改变像素比例，防止渲染时笔迹与底图错位。
        let height = page.height(forWidth: size.width)
        guard size.width.isFinite, height.isFinite, size.width > 1, height > 1 else { return nil }
        if let source = page.pdfSource {
            guard let pdf = PDFDocumentCache.shared.page(at: model.pdfURL(assetID: source.assetID), index: source.pageIndex),
                  pdf.pageRef != nil else { return nil }
        }
        let scale = min(2, 1200 / size.width, 2400 / height)
        guard size.width * scale >= 1, height * scale >= 1 else { return nil }
        let image = PageExporter.image(
            page: page, drawing: drawing, elements: page.elements,
            imageURL: model.imageURL(assetID:), width: size.width, scale: scale, pdfURL: model.pdfURL(assetID:)
        )
        return image.jpegData(compressionQuality: 0.72)
    }

    // MARK: - 写入笔记

    /// 把 AI 回复写成当前页的文本框批注；只读笔记或空文本不写入。
    @discardableResult
    static func insertTextNote(
        _ text: String,
        on pageID: UUID,
        pageSize: CGSize,
        model: EditorModel,
        undoManager: UndoManager?
    ) -> TextElement? {
        guard !model.loadFailed, model.index(of: pageID) != nil,
              pageSize.width > 1, pageSize.height > 1 else { return nil }
        let normalized = normalizedText(text)
        guard !normalized.isEmpty else { return nil }

        let margin = min(max(12, pageSize.width * 0.04), 28)
        let availableWidth = max(1, pageSize.width - margin * 2)
        let preferredWidth = min(max(240, pageSize.width * 0.62), 440)
        let width = min(preferredWidth, availableWidth)
        let x = min(max(margin, (pageSize.width - width) / 2),
                    max(0, pageSize.width - width - margin))

        let color = ElementColor(Color.black.resolve(in: EnvironmentValues()))
        var element = TextElement(
            origin: CGPoint(x: x, y: max(margin, pageSize.height * 0.10)),
            width: width,
            text: normalized,
            color: color
        )

        // 已有文本框时向下错开，避免连续插入完全重叠；页面右缘仍保留安全边距。
        let existing = textFrames(on: pageID, model: model)
        var originY = element.origin.y
        for _ in 0...existing.count {
            element.origin.y = originY
            let frame = textFrame(for: element)
            guard let overlap = existing
                .filter({ $0.insetBy(dx: -6, dy: -6).intersects(frame) })
                .max(by: { $0.maxY < $1.maxY }) else { break }
            originY = overlap.maxY + 12
        }
        let maximumY = max(margin, pageSize.height - element.displayHeight - margin)
        element.origin.y = min(max(margin, element.origin.y), maximumY)

        model.addElement(.text(element), to: pageID, undoManager: undoManager)
        return element
    }

    /// 在当前页后插入一张标准问答闪卡页，并按纸张模板的上 / 下半区写入问题与答案。
    @discardableResult
    static func insertFlashcardPage(
        _ draft: AIFlashcardDraft,
        after pageID: UUID?,
        referencePageSize: CGSize,
        model: EditorModel
    ) -> Page? {
        guard !model.loadFailed else { return nil }

        let question = normalizedText(draft.question)
        let answer = normalizedText(draft.answer)
        let page = model.addPage(after: pageID, template: .flashcard)

        // 新页会继承参考页的显示比例；按参考页宽度计算实际页高，
        // 保证分界位置与 PaperBackground.flashcard 的 splitY = 0.45 对齐。
        let layoutWidth = referencePageSize.width > 1
            ? referencePageSize.width
            : model.paperFormat.size.canonicalWidthPoints
        let layoutHeight = max(1, page.height(forWidth: layoutWidth))
        let pageSize = CGSize(width: layoutWidth, height: layoutHeight)

        let color = ElementColor(Color.black.resolve(in: EnvironmentValues()))
        let questionBox = TextElement(
            origin: CGPoint(x: pageSize.width * 0.06, y: pageSize.height * 0.10),
            width: pageSize.width * 0.88,
            text: question,
            color: color
        )
        let answerBox = TextElement(
            origin: CGPoint(x: pageSize.width * 0.06, y: pageSize.height * 0.53),
            width: pageSize.width * 0.88,
            text: answer,
            color: color
        )

        model.replaceElements([.text(questionBox), .text(answerBox)], on: page.id, undoManager: nil)
        let title = outlineTitle(from: question)
        if !title.isEmpty {
            model.setTitle(title, for: page.id)
        }
        return page
    }

    // MARK: - 文本整理

    /// 保留段落可读性：统一换行、去掉行尾空白、合并多余空行。
    static func normalizedText(_ text: String) -> String {
        let lines = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.replacingOccurrences(of: "[ \\t]+$", with: "", options: .regularExpression) }

        var result: [String] = []
        var blankRun = 0
        for line in lines {
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                blankRun += 1
                if blankRun == 1 { result.append("") }
            } else {
                blankRun = 0
                result.append(line)
            }
        }
        return result
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - 私有工具

    private static func resolvedPageSize(for page: Page, preferred: CGSize?) -> CGSize {
        if let preferred, preferred.width > 1, preferred.height > 1 {
            return preferred
        }
        let width: CGFloat = 600
        return CGSize(width: width, height: max(1, page.height(forWidth: width)))
    }

    private static func textBoxTexts(in page: Page) -> [String] {
        page.elements.compactMap { element -> String? in
            guard case .text(let box) = element else { return nil }
            let text = box.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        }
    }

    private static func textFrames(on pageID: UUID, model: EditorModel) -> [CGRect] {
        guard let index = model.index(of: pageID) else { return [] }
        return model.pages[index].elements.compactMap { element -> CGRect? in
            guard case .text(let box) = element else { return nil }
            return textFrame(for: box)
        }
    }

    private static func textFrame(for element: TextElement) -> CGRect {
        CGRect(origin: element.origin,
               size: CGSize(width: element.width, height: element.displayHeight))
    }

    private static func outlineTitle(from question: String) -> String {
        let singleLine = question
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .split(separator: " ", omittingEmptySubsequences: true)
            .joined(separator: " ")
        guard singleLine.count > 20 else { return singleLine }
        return String(singleLine.prefix(20))
    }

    @MainActor
    private static func recognizeHandwriting(in drawing: PKDrawing, pageSize: CGSize) async -> String? {
        let pageBounds = CGRect(origin: .zero, size: pageSize)
        let bounds = drawing.bounds.insetBy(dx: -16, dy: -16).intersection(pageBounds)
        guard bounds.width > 8, bounds.height > 8 else { return nil }

        let scale: CGFloat = 2
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: bounds.size, format: format).image { context in
            let cg = context.cgContext
            cg.setFillColor(UIColor.white.cgColor)
            cg.fill(CGRect(origin: .zero, size: bounds.size))
            let ink = drawing.literalImage(from: pageBounds, scale: scale)
            ink.draw(at: CGPoint(x: -bounds.minX, y: -bounds.minY))
        }

        return await withCheckedContinuation { continuation in
            HandwritingRecognizer.recognize(in: image) { text in
                continuation.resume(returning: text)
            }
        }
    }
}
