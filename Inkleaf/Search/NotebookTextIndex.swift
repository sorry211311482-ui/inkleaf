import Foundation
import PDFKit
import PencilKit
import UIKit

/// 每本笔记本的内容索引：文本框文字 + PDF 文字 + 手写 OCR 结果，按页保存。
///
/// `entries` 是给书架搜索直接使用的合并文本（每页最多一条），保持与旧版
/// `search-index.json` 的兼容。`pages` 是增量索引状态：每页分别记录文本框 /
/// PDF 文本、手写 OCR、内容指纹与最近一次 OCR 对应的笔迹指纹，用于只重认内容
/// 变化的页面，并在页面排序 / 删除后修正页码。旧索引没有 `pages` 时仍可读取，
/// 首次增量更新会从笔记本原始数据重建每页状态。
struct NotebookTextIndex: Codable {
    struct Entry: Codable, Hashable {
        var pageID: UUID
        var pageNumber: Int
        var text: String
    }

    struct PDFTextSnapshot: Codable, Hashable {
        var fingerprint: PDFSourceFingerprint
        var pageIndex: Int
        var text: String
    }

    /// 单页索引状态。笔迹指纹与 OCR 指纹不一致表示该页手写等待重新识别。
    struct PageState: Codable, Hashable {
        var pageID: UUID
        var pageNumber: Int
        var text: String
        var handwriting: String
        var textSignature: String
        var modifiedAt: Double?
        var drawingSignature: String
        var ocrSignature: String?
        var pdfText: PDFTextSnapshot? = nil
    }

    static let currentVersion = 2

    var entries: [Entry]
    var pages: [PageState]?
    var version: Int?

    init(entries: [Entry], pages: [PageState]? = nil) {
        self.entries = entries
        self.pages = pages
        self.version = pages == nil ? nil : Self.currentVersion
    }

    /// 合并一页的文本框 / PDF 文字与手写 OCR，供书架搜索。
    static func makeEntries(from states: [PageState]) -> [Entry] {
        states.compactMap { state in
            let text = state.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let handwriting = state.handwriting.trimmingCharacters(in: .whitespacesAndNewlines)
            let merged: String
            if text.isEmpty {
                merged = handwriting
            } else if handwriting.isEmpty {
                merged = text
            } else if text == handwriting || text.contains(handwriting) {
                merged = text
            } else if handwriting.contains(text) {
                merged = handwriting
            } else {
                merged = text + " " + handwriting
            }
            guard !merged.isEmpty else { return nil }
            return Entry(pageID: state.pageID, pageNumber: state.pageNumber, text: merged)
        }
    }
}

enum NotebookTextIndexStore {
    /// 一次增量更新中需要重新 OCR 的页面。
    struct HandwritingRequest {
        var pageID: UUID
        var signature: String
        var drawing: PKDrawing
    }

    struct OCRResult {
        var pageID: UUID
        var signature: String
        var text: String
    }

    struct ReconcileResult {
        var index: NotebookTextIndex
        var ocrRequests: [HandwritingRequest]
    }

    /// `directory` 为笔记本目录，测试可传入隔离临时目录；默认使用正式存储位置。
    static func url(for notebookID: UUID, directory: URL? = nil) -> URL {
        let base = directory ?? NotebookStore.directory(for: notebookID)
        return base.appendingPathComponent("search-index.json")
    }

    static func load(_ notebookID: UUID, directory: URL? = nil) -> NotebookTextIndex? {
        guard let data = try? Data(contentsOf: url(for: notebookID, directory: directory))
        else { return nil }
        return try? JSONDecoder.library.decode(NotebookTextIndex.self, from: data)
    }

    static func save(_ index: NotebookTextIndex, for notebookID: UUID,
                     directory: URL? = nil, createDirectory: Bool = true) {
        guard let data = try? JSONEncoder.library.encode(index) else { return }
        let file = url(for: notebookID, directory: directory)
        if createDirectory {
            try? FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
        }
        try? data.write(to: file, options: .atomic)
    }

    /// 完整重建索引：文本框文字与 PDF 文字直接收录，笔迹用 Vision OCR。
    ///
    /// `drawings` 中没有的页面按空笔迹处理，供单测与显式全量重建使用；
    /// 编辑器离开时的增量更新请使用 `NotebookTextIndexUpdater`。
    static func build(
        document: NotebookDocument,
        drawings: [UUID: PKDrawing],
        pdfURL: ((UUID) -> URL?)? = nil,
        recognize: (UIImage) async -> String? = recognizeWithVision
    ) async -> NotebookTextIndex {
        var states: [NotebookTextIndex.PageState] = []
        for (index, page) in document.pages.enumerated() {
            let parts = textParts(for: page, pdfURL: pdfURL)
            let text = parts.text
            let drawing = drawings[page.id] ?? PKDrawing()
            let signature = drawingSignature(for: drawing)
            var handwriting = ""
            if let image = inkImage(for: drawing),
               let recognized = await recognize(image), !recognized.isEmpty {
                handwriting = recognized.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            states.append(.init(
                pageID: page.id,
                pageNumber: index + 1,
                text: text,
                handwriting: handwriting,
                textSignature: fingerprint(text),
                modifiedAt: page.modifiedAt.timeIntervalSince1970,
                drawingSignature: signature,
                ocrSignature: signature,
                pdfText: parts.pdfText
            ))
        }
        return NotebookTextIndex(entries: NotebookTextIndex.makeEntries(from: states), pages: states)
    }

    /// 轻量快速索引：只收录文本框文字与 PDF 文字，不跑 Vision 手写 OCR。
    ///
    /// 导入 PDF 后立即调用，书架搜索无需先打开再退出就能命中 PDF 内的关键词。
    static func buildTextOnly(document: NotebookDocument,
                              pdfURL: ((UUID) -> URL?)? = nil) -> NotebookTextIndex {
        var states: [NotebookTextIndex.PageState] = []
        for (index, page) in document.pages.enumerated() {
            let parts = textParts(for: page, pdfURL: pdfURL)
            let text = parts.text
            states.append(.init(
                pageID: page.id,
                pageNumber: index + 1,
                text: text,
                handwriting: "",
                textSignature: fingerprint(text),
                modifiedAt: page.modifiedAt.timeIntervalSince1970,
                // 空字符串表示“尚未了解该页笔迹指纹”，下次增量更新会补读。
                drawingSignature: "",
                ocrSignature: nil,
                pdfText: parts.pdfText
            ))
        }
        return NotebookTextIndex(entries: NotebookTextIndex.makeEntries(from: states), pages: states)
    }

    /// 只建文本框 + PDF 文字索引并立即写盘（不执行耗时的 Vision OCR）。
    ///
    /// 若已有索引，保留原手写 OCR 与笔迹指纹，避免导入/刷新文字时把手写搜索清空。
    static func buildTextOnlyAndSave(notebookID: UUID,
                                     document: NotebookDocument,
                                     pdfURL: ((UUID) -> URL?)? = nil,
                                     directory: URL? = nil) {
        let fresh = buildTextOnly(document: document, pdfURL: pdfURL)
        let merged = mergingTextOnly(fresh, preserving: load(notebookID, directory: directory))
        save(merged, for: notebookID, directory: directory)
    }

    /// 用旧索引的手写状态补全轻量文字索引。
    private static func mergingTextOnly(
        _ fresh: NotebookTextIndex,
        preserving previous: NotebookTextIndex?
    ) -> NotebookTextIndex {
        guard let previousStates = previous?.pages, !previousStates.isEmpty,
              var states = fresh.pages else { return fresh }
        let byID = Dictionary(previousStates.map { ($0.pageID, $0) }, uniquingKeysWith: { first, _ in first })
        for index in states.indices {
            guard let existing = byID[states[index].pageID] else { continue }
            states[index].handwriting = existing.handwriting
            states[index].drawingSignature = existing.drawingSignature
            states[index].ocrSignature = existing.ocrSignature
        }
        return NotebookTextIndex(entries: NotebookTextIndex.makeEntries(from: states), pages: states)
    }

    /// 显式全量重建并写盘（保留旧 API）。编辑器按需加载笔迹时，缺失的页面直接
    /// 从磁盘补读，保证索引完整。日常离开编辑器使用增量更新，不再整本 OCR。
    static func rebuildAndSave(
        notebookID: UUID,
        document: NotebookDocument,
        drawings: [UUID: PKDrawing],
        pdfURL: ((UUID) -> URL?)? = nil,
        directory: URL? = nil
    ) async {
        let store = NotebookStore(directory: directory ?? NotebookStore.directory(for: notebookID))
        var resolved = drawings
        for page in document.pages where resolved[page.id] == nil {
            resolved[page.id] = store.loadDrawing(pageID: page.id)
        }
        let index = await build(
            document: document,
            drawings: resolved,
            pdfURL: pdfURL ?? store.pdfURL(assetID:)
        )
        save(index, for: notebookID, directory: directory, createDirectory: false)
    }

    // MARK: - 增量更新

    /// 对齐页面顺序与文字内容，并找出需要重新 OCR 的笔迹页。
    ///
    /// - 文本指纹 / 修改时间未变的页面复用原标题文字，不重复解析 PDF。
    /// - 笔迹指纹未变的页面保留原 OCR 文本，不触发 Vision。
    /// - 页面被删除时其索引状态自然消失；排序后页码按当前文档顺序重排。
    /// - 笔迹已改变时先清空该页旧 OCR，避免搜索继续命中旧内容。
    static func reconcile(
        document: NotebookDocument,
        drawings: [UUID: PKDrawing],
        previous: NotebookTextIndex?,
        pdfURL: ((UUID) -> URL?)? = nil,
        loadDrawing: ((UUID) -> PKDrawing)? = nil
    ) -> ReconcileResult {
        let previousStates = Dictionary((previous?.pages ?? []).map { ($0.pageID, $0) },
                                        uniquingKeysWith: { first, _ in first })
        let isLegacy = previous != nil && (previous?.pages == nil)
        let legacyText = isLegacy
            ? Dictionary((previous?.entries ?? []).map { ($0.pageID, $0.text) },
                         uniquingKeysWith: { first, _ in first })
            : [:]

        var states: [NotebookTextIndex.PageState] = []
        var requests: [HandwritingRequest] = []
        for (index, page) in document.pages.enumerated() {
            let existing = previousStates[page.id]
            let modifiedAt = page.modifiedAt.timeIntervalSince1970
            let unchanged = existing.map { sameInstant($0.modifiedAt, modifiedAt) } ?? false

            let text: String
            let textSignature: String
            let pdfText: NotebookTextIndex.PDFTextSnapshot?
            if let existing, unchanged, pdfURL == nil || (page.pdfSource == nil && existing.pdfText == nil) {
                text = existing.text
                textSignature = existing.textSignature
                pdfText = existing.pdfText
            } else {
                let parts = textParts(for: page, pdfURL: pdfURL, previousPDFText: existing?.pdfText)
                text = parts.text
                textSignature = fingerprint(text)
                pdfText = parts.pdfText
            }

            var resolvedDrawing: PKDrawing?
            var drawingSignatureValue: String
            let settledSignature = existing.flatMap { state -> String? in
                guard unchanged,
                      !state.drawingSignature.isEmpty,
                      state.ocrSignature == state.drawingSignature
                else { return nil }
                return state.drawingSignature
            }
            if let provided = drawings[page.id] {
                resolvedDrawing = provided
                drawingSignatureValue = drawingSignature(for: provided)
            } else if let settledSignature {
                drawingSignatureValue = settledSignature
            } else {
                let loaded = loadDrawing?(page.id) ?? PKDrawing()
                resolvedDrawing = loaded
                drawingSignatureValue = drawingSignature(for: loaded)
            }

            var handwriting = existing?.handwriting ?? ""
            var ocrSignature = existing?.ocrSignature
            if let existing, existing.drawingSignature != drawingSignatureValue {
                // 笔迹内容变化：旧 OCR 立即失效。
                handwriting = ""
            } else if existing == nil, let legacy = legacyText[page.id],
                      let drawing = resolvedDrawing, !drawing.bounds.isEmpty {
                // 旧版索引只有合并文本：先保留为手写候选，等 OCR 完成后替换。
                handwriting = legacy
            }

            if drawingSignatureValue != ocrSignature {
                if resolvedDrawing == nil {
                    resolvedDrawing = loadDrawing?(page.id) ?? PKDrawing()
                }
                if let drawing = resolvedDrawing, inkBounds(for: drawing) != nil {
                    requests.append(HandwritingRequest(
                        pageID: page.id,
                        signature: drawingSignatureValue,
                        drawing: drawing
                    ))
                } else {
                    handwriting = ""
                    ocrSignature = drawingSignatureValue
                }
            }

            states.append(.init(
                pageID: page.id,
                pageNumber: index + 1,
                text: text,
                handwriting: handwriting,
                textSignature: textSignature,
                modifiedAt: modifiedAt,
                drawingSignature: drawingSignatureValue,
                ocrSignature: ocrSignature,
                pdfText: pdfText
            ))
        }
        return ReconcileResult(
            index: NotebookTextIndex(entries: NotebookTextIndex.makeEntries(from: states), pages: states),
            ocrRequests: requests
        )
    }

    /// 把 OCR 结果合并回最新索引。只接受与当前页笔迹指纹一致的结果，因此旧的
    /// OCR 任务即使晚到也无法覆盖新笔迹；已被删除或移动的页面按最新顺序处理。
    static func applyingOCRResults(
        _ results: [OCRResult],
        to index: NotebookTextIndex
    ) -> NotebookTextIndex {
        guard var states = index.pages, !states.isEmpty, !results.isEmpty else { return index }
        let resultsByPage = Dictionary(grouping: results, by: \.pageID)
        for position in states.indices {
            guard let pageResults = resultsByPage[states[position].pageID] else { continue }
            guard let result = pageResults.last(where: {
                $0.signature == states[position].drawingSignature
            }) else { continue }
            states[position].handwriting = result.text
                .trimmingCharacters(in: .whitespacesAndNewlines)
            states[position].ocrSignature = result.signature
        }
        return NotebookTextIndex(entries: NotebookTextIndex.makeEntries(from: states), pages: states)
    }

    /// 书架搜索时校验一条命中是否仍对应当前页面：文本命中始终有效；
    /// 仅手写命中时要求磁盘上的笔迹指纹仍与索引一致，避免擦除后继续显示旧词。
    static func entryIsCurrent(
        _ state: NotebookTextIndex.PageState?,
        query: String,
        loadDrawing: () -> PKDrawing?
    ) -> Bool {
        guard let state,
              !state.drawingSignature.isEmpty,
              !state.text.localizedCaseInsensitiveContains(query),
              let drawing = loadDrawing()
        else { return true }
        return state.drawingSignature == drawingSignature(for: drawing)
    }

    /// 稳定的内容指纹（FNV-1a 64）；跨进程一致，可安全写入 JSON。
    static func fingerprint(_ text: String) -> String {
        fingerprint(Data(text.utf8))
    }

    static func drawingSignature(for drawing: PKDrawing) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        func absorb(_ byte: UInt8) {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        func absorb(_ value: Int64) {
            var little = UInt64(bitPattern: value).littleEndian
            withUnsafeBytes(of: &little) { buffer in
                for byte in buffer { absorb(byte) }
            }
        }
        func absorb(_ value: CGFloat) {
            // 量化到 1/1000 pt，兼容落盘序列化对浮点位级的差异。
            absorb(Int64((Double(value) * 1_000).rounded()))
        }
        func absorb(_ text: String) {
            for byte in text.utf8 { absorb(byte) }
            absorb(Int64(text.utf8.count))
        }
        func absorb(_ color: UIColor) {
            var red: CGFloat = 0
            var green: CGFloat = 0
            var blue: CGFloat = 0
            var alpha: CGFloat = 0
            if color.getRed(&red, green: &green, blue: &blue, alpha: &alpha) {
                absorb(Int64((Double(red) * 10_000).rounded()))
                absorb(Int64((Double(green) * 10_000).rounded()))
                absorb(Int64((Double(blue) * 10_000).rounded()))
                absorb(Int64((Double(alpha) * 10_000).rounded()))
            } else {
                absorb(Int64(color.cgColor.components?.count ?? 0))
            }
        }
        func absorb(_ path: CGPath) {
            path.applyWithBlock { elementPointer in
                let element = elementPointer.pointee
                absorb(Int64(element.type.rawValue))
                let count: Int
                switch element.type {
                case .moveToPoint, .addLineToPoint: count = 1
                case .addQuadCurveToPoint: count = 2
                case .addCurveToPoint: count = 3
                @unknown default: count = 0
                }
                for index in 0..<count {
                    absorb(element.points[index].x)
                    absorb(element.points[index].y)
                }
            }
        }

        absorb(Int64(drawing.strokes.count))
        for stroke in drawing.strokes {
            absorb(stroke.ink.inkType.rawValue)
            absorb(stroke.ink.color)
            absorb(Int64(stroke.path.count))
            for point in stroke.path {
                absorb(point.location.x)
                absorb(point.location.y)
                absorb(point.timeOffset)
                absorb(point.size.width)
                absorb(point.size.height)
                absorb(point.opacity)
                absorb(point.force)
                absorb(point.azimuth)
                absorb(point.altitude)
            }
            absorb(stroke.transform.a)
            absorb(stroke.transform.b)
            absorb(stroke.transform.c)
            absorb(stroke.transform.d)
            absorb(stroke.transform.tx)
            absorb(stroke.transform.ty)
            if let mask = stroke.mask?.cgPath {
                absorb(Int64(1))
                absorb(mask)
            } else {
                absorb(Int64(0))
            }
        }
        return String(hash, radix: 16)
    }

    static func fingerprint(_ data: Data) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in data {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(hash, radix: 16)
    }

    /// 默认手写识别：复用现有 Vision 实现与本地语言配置，测试可注入回调。
    static func recognizeWithVision(_ image: UIImage) async -> String? {
        await withCheckedContinuation { continuation in
            HandwritingRecognizer.recognize(in: image) { continuation.resume(returning: $0) }
        }
    }

    // MARK: - 文本提取

    private struct PageText {
        var parts: [String]
        var pdfText: NotebookTextIndex.PDFTextSnapshot?
        var text: String {
            parts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    /// 复用已按需解析的页面。建索引时只读取缓存或原生文字，不启动 PDF 底图 OCR。
    private static func textParts(
        for page: Page, pdfURL: ((UUID) -> URL?)?,
        previousPDFText: NotebookTextIndex.PDFTextSnapshot? = nil
    ) -> PageText {
        var parts = page.elements.compactMap { element -> String? in
            guard case .text(let box) = element, !box.text.isEmpty else { return nil }
            return box.text
        }
        guard let source = page.pdfSource, let url = pdfURL?(source.assetID),
              let key = PDFPageOCRService.cacheKey(for: url, pageIndex: source.pageIndex)
        else { return PageText(parts: parts) }

        let text: String
        if let cached = PDFPageOCRService.shared.cachedDocument(for: url, pageIndex: source.pageIndex),
           cached.cacheKey == key, cached.source != .native {
            text = cached.fullText
        } else if let previousPDFText,
                  previousPDFText.fingerprint == key.fingerprint, previousPDFText.pageIndex == source.pageIndex {
            text = previousPDFText.text
        } else {
            text = PDFDocumentCache.shared.page(at: url, index: source.pageIndex)?.string ?? ""
        }
        let pdfText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !pdfText.isEmpty { parts.append(pdfText) }
        return PageText(parts: parts, pdfText: .init(fingerprint: key.fingerprint,
                                                    pageIndex: source.pageIndex, text: pdfText))
    }

    private static func inkBounds(for drawing: PKDrawing) -> CGRect? {
        let bounds = drawing.bounds
        guard !bounds.isEmpty else { return nil }
        let padded = bounds.insetBy(dx: -8, dy: -8)
        guard padded.origin.x.isFinite, padded.origin.y.isFinite,
              padded.width.isFinite, padded.height.isFinite else { return nil }
        return padded
    }

    fileprivate static func inkImage(for drawing: PKDrawing) -> UIImage? {
        guard let bounds = inkBounds(for: drawing) else { return nil }
        return drawing.literalImage(from: bounds, scale: 2)
    }

    private static func sameInstant(_ stored: Double?, _ current: Double?) -> Bool {
        guard let stored, let current else { return stored == nil && current == nil }
        // notebook.json 的 ISO 8601 日期精度较低，重开时必要的补读优先于合并同秒内的修改。
        return abs(stored - current) < 0.001
    }
}

/// 串行化的增量索引更新器。OCR 结果只在笔迹指纹仍匹配时合并；并发 / 重叠的
/// 多次更新因此不会用旧结果覆盖新结果，最终落盘始终来自最新一次对齐。
actor NotebookTextIndexUpdater {
    static let shared = NotebookTextIndexUpdater()

    @discardableResult
    func update(
        notebookID: UUID,
        document: NotebookDocument,
        drawings: [UUID: PKDrawing],
        directory: URL? = nil,
        pdfURL: ((UUID) -> URL?)? = nil,
        recognize: @escaping (UIImage) async -> String? = NotebookTextIndexStore.recognizeWithVision
    ) async -> NotebookTextIndex {
        let resolvedDirectory = directory ?? NotebookStore.directory(for: notebookID)
        let store = NotebookStore(directory: resolvedDirectory)
        let previous = NotebookTextIndexStore.load(notebookID, directory: resolvedDirectory)
        guard !Task.isCancelled else { return previous ?? NotebookTextIndex(entries: []) }
        let reconcile = NotebookTextIndexStore.reconcile(
            document: document,
            drawings: drawings,
            previous: previous,
            pdfURL: pdfURL,
            loadDrawing: { store.loadDrawing(pageID: $0) }
        )
        // 先落盘文字内容与页码；即使 OCR 尚未完成，书架搜索也不会打开已删除页。
        NotebookTextIndexStore.save(reconcile.index, for: notebookID,
                                    directory: resolvedDirectory, createDirectory: false)
        guard !reconcile.ocrRequests.isEmpty else { return reconcile.index }

        var results: [NotebookTextIndexStore.OCRResult] = []
        for request in reconcile.ocrRequests {
            if Task.isCancelled { break }
            guard let image = NotebookTextIndexStore.inkImage(for: request.drawing) else { continue }
            let recognized = await recognize(image) ?? ""
            results.append(.init(
                pageID: request.pageID,
                signature: request.signature,
                text: recognized
            ))
        }

        // OCR 期间目录或缓存可能已被删除。没有最新索引时不可再保存旧快照。
        guard let latest = NotebookTextIndexStore.load(notebookID, directory: resolvedDirectory)
        else { return reconcile.index }
        guard !Task.isCancelled, !results.isEmpty else { return latest }
        let merged = NotebookTextIndexStore.applyingOCRResults(results, to: latest)
        NotebookTextIndexStore.save(merged, for: notebookID,
                                    directory: resolvedDirectory, createDirectory: false)
        return merged
    }
}
