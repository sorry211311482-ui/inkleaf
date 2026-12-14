import PDFKit
import PencilKit
import UIKit
import XCTest
@testable import Inkleaf

/// #144（PDF 满幅等比放大与紧凑视口边距）与 #145（PDF 翻页流畅度：位图缓存、预渲染、链接缓存与状态解耦）单元测试。
final class PDFRenderingAndPerformanceTests: XCTestCase {
    private var tempDirectory: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("InkleafPDFPerfTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        PDFDocumentCache.shared.clear()
    }

    override func tearDownWithError() throws {
        PDFDocumentCache.shared.clear()
        if let tempDirectory {
            try? FileManager.default.removeItem(at: tempDirectory)
        }
        try super.tearDownWithError()
    }

    // MARK: - #144 PDF 满幅放大与边距

    func testDrawingTransformScalesUpBeyondOneToOneAcrossAll16Rotations() throws {
        let baseSize = CGSize(width: 400, height: 600)
        for nativeRotation in [0, 90, 180, 270] {
            let pdfURL = try makeSolidColorPDF(
                pageCount: 1,
                pageSize: baseSize,
                fillColor: .systemBlue,
                nativeRotation: nativeRotation
            )
            let pdfDoc = try XCTUnwrap(PDFDocument(url: pdfURL))
            let pdfPage = try XCTUnwrap(pdfDoc.page(at: 0))
            let cgPage = try XCTUnwrap(pdfPage.pageRef)
            let crop = cgPage.getBoxRect(.cropBox)

            for extraRotation in [0, 90, 180, 270] {
                let totalRotation = (nativeRotation + extraRotation) % 360
                let swapped = totalRotation == 90 || totalRotation == 270
                let targetSize = swapped
                    ? CGSize(width: baseSize.height * 2, height: baseSize.width * 2)
                    : CGSize(width: baseSize.width * 2, height: baseSize.height * 2)
                let targetRect = CGRect(origin: .zero, size: targetSize)

                let transform = try XCTUnwrap(
                    PDFPageRenderer.drawingTransform(
                        for: pdfPage,
                        in: targetRect,
                        extraRotation: extraRotation
                    )
                )
                let mapped = crop.applying(transform).standardized
                XCTAssertEqual(mapped.minX, 0, accuracy: 0.05,
                               "native=\(nativeRotation) extra=\(extraRotation) 应贴齐左边界")
                XCTAssertEqual(mapped.minY, 0, accuracy: 0.05,
                               "native=\(nativeRotation) extra=\(extraRotation) 应贴齐底边界")
                XCTAssertEqual(mapped.width, targetSize.width, accuracy: 0.05,
                               "native=\(nativeRotation) extra=\(extraRotation) 应无损放大到 2x 宽")
                XCTAssertEqual(mapped.height, targetSize.height, accuracy: 0.05,
                               "native=\(nativeRotation) extra=\(extraRotation) 应无损放大到 2x 高")
            }
        }
    }

    func testDrawingTransformRespectsNonZeroCropBoxAndFillsEdges() throws {
        let mediaBox = CGRect(x: 0, y: 0, width: 500, height: 600)
        let cropBox = CGRect(x: 50, y: 80, width: 300, height: 400)
        let pdfURL = try makeCropBoxPDF(mediaBox: mediaBox, cropBox: cropBox, cropFillColor: .systemRed)
        let pdfDoc = try XCTUnwrap(PDFDocument(url: pdfURL))
        let pdfPage = try XCTUnwrap(pdfDoc.page(at: 0))

        let targetSize = CGSize(width: 600, height: 800) // 恰好 2x cropBox
        let transform = try XCTUnwrap(
            PDFPageRenderer.drawingTransform(
                for: pdfPage,
                in: CGRect(origin: .zero, size: targetSize)
            )
        )
        let mappedCrop = cropBox.applying(transform).standardized
        XCTAssertEqual(mappedCrop.minX, 0, accuracy: 0.05)
        XCTAssertEqual(mappedCrop.minY, 0, accuracy: 0.05)
        XCTAssertEqual(mappedCrop.width, targetSize.width, accuracy: 0.05)
        XCTAssertEqual(mappedCrop.height, targetSize.height, accuracy: 0.05)

        let image = try XCTUnwrap(
            PDFPageRenderer.render(page: pdfPage, size: targetSize, scale: 1)
        )
        // 检查四边内缩 6px 处均被红色裁切区铺满，没有 1:1 导致的白色假边距。
        for sample in [
            CGPoint(x: 6, y: targetSize.height / 2),
            CGPoint(x: targetSize.width - 6, y: targetSize.height / 2),
            CGPoint(x: targetSize.width / 2, y: 6),
            CGPoint(x: targetSize.width / 2, y: targetSize.height - 6)
        ] {
            let rgba = try pixelRGBA(in: image, at: sample)
            XCTAssertGreaterThan(rgba.r, 180, "像素 \(sample) 应为红色填充，实际 \(rgba)")
            XCTAssertLessThan(rgba.b, 120, "像素 \(sample) 不应为白色假白边，实际 \(rgba)")
        }
    }

    func testRenderedUpscaledA4PDFFillsCardEdgesWithoutFakeWhiteMargins() throws {
        // 标准 A4 (595×842) 渲染到 iPad 13 寸大画布卡片 (810×1146)，必须无假白边。
        let a4 = CGSize(width: 595, height: 842)
        let cardSize = CGSize(width: 810, height: 1146)
        let pdfURL = try makeSolidColorPDF(pageCount: 1, pageSize: a4, fillColor: .systemBlue)
        let pdfDoc = try XCTUnwrap(PDFDocument(url: pdfURL))
        let pdfPage = try XCTUnwrap(pdfDoc.page(at: 0))

        let image = try XCTUnwrap(PDFPageRenderer.render(page: pdfPage, size: cardSize, scale: 1))
        for sample in [
            CGPoint(x: 8, y: cardSize.height / 2),
            CGPoint(x: cardSize.width - 8, y: cardSize.height / 2),
            CGPoint(x: cardSize.width / 2, y: 8),
            CGPoint(x: cardSize.width / 2, y: cardSize.height - 8)
        ] {
            let rgba = try pixelRGBA(in: image, at: sample)
            XCTAssertGreaterThan(rgba.b, 180, "A4 放大至 \(cardSize) 后边缘 \(sample) 应被内容铺满，实际 \(rgba)")
            XCTAssertLessThan(rgba.r, 100, "A4 放大至 \(cardSize) 后边缘 \(sample) 不应留白，实际 \(rgba)")
        }
    }

    func testLinkAndSelectionTransformsAlignWithPageRendererOnUpscaledPage() throws {
        let baseSize = CGSize(width: 300, height: 400)
        let enlargedSize = CGSize(width: 600, height: 800)
        let pdfURL = try makeSolidColorPDF(pageCount: 1, pageSize: baseSize, fillColor: .white)
        let pdfDoc = try XCTUnwrap(PDFDocument(url: pdfURL))
        let pdfPage = try XCTUnwrap(pdfDoc.page(at: 0))
        let pdfBounds = CGRect(x: 30, y: 100, width: 120, height: 40)

        for rotation in [0, 90, 180, 270] {
            let pageSize = (rotation == 90 || rotation == 270)
                ? CGSize(width: enlargedSize.height, height: enlargedSize.width)
                : enlargedSize
            let renderTransform = try XCTUnwrap(
                PDFPageRenderer.drawingTransform(
                    for: pdfPage,
                    in: CGRect(origin: .zero, size: pageSize),
                    extraRotation: rotation
                )
            )
            let selectionTransform = try XCTUnwrap(
                PDFTextSelectionView.drawingTransform(
                    for: pdfPage,
                    pageSize: pageSize,
                    extraRotation: rotation
                )
            )
            XCTAssertEqual(renderTransform, selectionTransform, "rotation=\(rotation) 渲染与选区变换应完全一致")

            let linkRect = try XCTUnwrap(
                PDFLinkExtractor.annotationRect(
                    pdfBounds,
                    on: pdfPage,
                    pageSize: pageSize,
                    extraRotation: rotation
                )
            )
            var expected = pdfBounds.applying(renderTransform).standardized
            expected.origin.y = pageSize.height - expected.maxY
            XCTAssertEqual(linkRect.minX, expected.minX, accuracy: 0.05)
            XCTAssertEqual(linkRect.minY, expected.minY, accuracy: 0.05)
            XCTAssertEqual(linkRect.width, expected.width, accuracy: 0.05)
            XCTAssertEqual(linkRect.height, expected.height, accuracy: 0.05)
        }
    }

    func testHorizontalPageWidthUsesCompactGoodNotesMargins() {
        var page = Page(template: .blank)
        page.pdfSource = PDFPageSource(assetID: UUID(), pageIndex: 0, pageWidth: 595, pageHeight: 842)

        // 默认「适应宽度」：无论竖屏还是横屏，文献与笔记都铺满视口宽度（单边仅 6pt GoodNotes 级窄边框）。
        let portraitViewport = CGSize(width: 834, height: 1120)
        let portraitFitWidth = EditorView.horizontalPageWidth(for: page, in: portraitViewport, fitMode: .fitWidth)
        XCTAssertEqual(portraitFitWidth, 834 - EditorCanvasMetrics.horizontalFitWidthMargin * 2, accuracy: 0.5)

        let landscapeViewport = CGSize(width: 1194, height: 760)
        let landscapeFitWidth = EditorView.horizontalPageWidth(for: page, in: landscapeViewport, fitMode: .fitWidth)
        XCTAssertEqual(landscapeFitWidth, 1194 - EditorCanvasMetrics.horizontalFitWidthMargin * 2, accuracy: 0.5)

        // 「适应整页」：四边各 4pt 极窄留白，扣除可选悬浮胶囊高度后按比例完整呈现整页。
        let portraitFitPage = EditorView.horizontalPageWidth(
            for: page,
            in: portraitViewport,
            fitMode: .fitPage,
            topFloatingInset: 0
        )
        XCTAssertEqual(portraitFitPage, min(834 - 8, (1120 - 8) * (595.0 / 842.0)), accuracy: 0.5)
        XCTAssertGreaterThan(portraitFitPage, 780)

        let landscapeFitPage = EditorView.horizontalPageWidth(
            for: page,
            in: landscapeViewport,
            fitMode: .fitPage,
            topFloatingInset: EditorCanvasMetrics.floatingToolbarInset
        )
        let expectedLandscapeFitPage = (760 - EditorCanvasMetrics.floatingToolbarInset - 8) * (595.0 / 842.0)
        XCTAssertEqual(landscapeFitPage, expectedLandscapeFitPage, accuracy: 0.5)

        // 无限白板不受纸张边距限制。
        let whiteboardPage = Page(template: .blank, paperFormat: PaperFormat(size: .whiteboard, color: .white))
        XCTAssertGreaterThanOrEqual(
            EditorView.horizontalPageWidth(for: whiteboardPage, in: landscapeViewport, isWhiteboard: true),
            2200
        )
    }

    // MARK: - #145 PDF 翻页性能：位图缓存、预渲染、链接缓存与状态解耦

    func testPageImageCacheRespectsPixelCapCountAndByteBudget() throws {
        // 验证长边封顶 2048px 规则。
        let cappedScale = PDFDocumentCache.effectivePageRenderScale(
            for: CGSize(width: 1000, height: 1500),
            displayScale: 2
        )
        XCTAssertEqual(cappedScale * 1500, 2048, accuracy: 0.5)

        let nativeScale = PDFDocumentCache.effectivePageRenderScale(
            for: CGSize(width: 600, height: 800),
            displayScale: 2
        )
        XCTAssertEqual(nativeScale, 2, accuracy: 0.001)

        let pdfURL = try makeSolidColorPDF(pageCount: 6, pageSize: CGSize(width: 400, height: 500), fillColor: .systemGreen)
        let cache = PDFDocumentCache(
            documentLimit: 2,
            thumbnailLimit: 4,
            pageImageLimit: 3,
            pageImageByteLimit: 10 * 1024 * 1024
        )
        let renderSize = CGSize(width: 400, height: 500)
        for index in 0..<5 {
            let img = cache.pageImage(for: pdfURL, pageIndex: index, size: renderSize, scale: 1)
            XCTAssertNotNil(img)
        }
        XCTAssertLessThanOrEqual(cache.cachedPageImageCount, 3, "高清页位图缓存应严格遵守页数上限")
        XCTAssertLessThanOrEqual(cache.cachedPageImageBytes, 10 * 1024 * 1024, "高清页位图缓存应严格遵守字节上限")
        XCTAssertNil(cache.cachedPageImage(for: pdfURL, pageIndex: 0, size: renderSize, scale: 1),
                     "最早的页面应按 LRU 淘汰")
        XCTAssertNotNil(cache.cachedPageImage(for: pdfURL, pageIndex: 4, size: renderSize, scale: 1),
                        "最近访问页面应命中缓存")
        XCTAssertNotNil(cache.cachedAnyPageImage(for: pdfURL, pageIndex: 4),
                        "cachedAnyPageImage 应命中最近页面以支持零闪白过渡")

        cache.clearRenderedBitmaps()
        XCTAssertEqual(cache.cachedPageImageCount, 0)
        XCTAssertEqual(cache.cachedPageImageBytes, 0)
        XCTAssertEqual(cache.cachedDocumentCount, 1, "clearRenderedBitmaps 应保留已解析文档避免重读")

        cache.clear()
        XCTAssertEqual(cache.cachedDocumentCount, 0)
    }

    func testPrefetchPagesWarmsNeighborCacheForInstantHits() throws {
        let pdfURL = try makeSolidColorPDF(pageCount: 5, pageSize: CGSize(width: 300, height: 400), fillColor: .systemOrange)
        let cache = PDFDocumentCache(documentLimit: 2, thumbnailLimit: 8, pageImageLimit: 7)
        let size = CGSize(width: 300, height: 400)
        let requests = [0, 1, 2].map {
            PDFPageRenderRequest(url: pdfURL, pageIndex: $0, size: size, scale: 1, extraRotation: 0)
        }
        cache.prefetchPages(requests)

        let warmed = expectation(description: "邻页预渲染应写入高清位图缓存")
        let deadline = Date().addingTimeInterval(5)
        func poll() {
            let allReady = [0, 1, 2].allSatisfy {
                cache.cachedPageImage(for: pdfURL, pageIndex: $0, size: size, scale: 1) != nil
            }
            if allReady {
                warmed.fulfill()
            } else if Date() < deadline {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: poll)
            }
        }
        poll()
        wait(for: [warmed], timeout: 6)

        // 预渲染命中后，loadPageImage 应直接同步回调且返回 nil token（不再排队）。
        var syncImage: UIImage?
        let token = cache.loadPageImage(for: pdfURL, pageIndex: 1, size: size, scale: 1) { image in
            syncImage = image
        }
        XCTAssertNil(token, "命中预渲染缓存时应立即返回而无需创建异步任务")
        XCTAssertNotNil(syncImage)
    }

    func testPDFLinkExtractorCachesAndInvalidatesOnRevisionOrClear() throws {
        let pdfURL = try makeLinkedPDF()
        let assetID = UUID()
        var page1 = Page(template: .blank)
        page1.pdfSource = PDFPageSource(assetID: assetID, pageIndex: 0, pageWidth: 300, pageHeight: 400)
        var page2 = Page(template: .blank)
        page2.pdfSource = PDFPageSource(assetID: assetID, pageIndex: 1, pageWidth: 300, pageHeight: 400)
        let pages = [page1, page2]
        let notebookID = UUID()

        PDFLinkExtractor.clearCache()
        XCTAssertEqual(PDFLinkExtractor.cachedEntryCount, 0)

        let first = PDFLinkExtractor.links(
            for: page1,
            in: pages,
            pageSize: CGSize(width: 300, height: 400),
            mappingRevision: (notebookID, 0),
            pdfURL: { _ in pdfURL }
        )
        XCTAssertEqual(first.count, 1)
        XCTAssertEqual(first[0].destination, .page(page2.id))
        XCTAssertEqual(PDFLinkExtractor.cachedEntryCount, 1)

        // 相同修订号二次调用应直接命中同一缓存条目。
        let second = PDFLinkExtractor.links(
            for: page1,
            in: pages,
            pageSize: CGSize(width: 300, height: 400),
            mappingRevision: (notebookID, 0),
            pdfURL: { _ in pdfURL }
        )
        XCTAssertEqual(second, first)
        XCTAssertEqual(PDFLinkExtractor.cachedEntryCount, 1)

        // 删除目标页并递增修订号后，链接目标应立即失效不再指向旧页。
        let afterDelete = PDFLinkExtractor.links(
            for: page1,
            in: [page1],
            pageSize: CGSize(width: 300, height: 400),
            mappingRevision: (notebookID, 1),
            pdfURL: { _ in pdfURL }
        )
        XCTAssertTrue(afterDelete.isEmpty, "目标页删除并递增修订号后不应返回过期内链")

        PDFDocumentCache.shared.clear()
        XCTAssertEqual(PDFLinkExtractor.cachedEntryCount, 0, "PDFDocumentCache.clear 应联动清理链接缓存")
    }

    @MainActor
    func testSetCurrentPageDecouplesDocumentMutationAndPersistsOnSaveNow() throws {
        let store = NotebookStore(directory: tempDirectory.appendingPathComponent("nb.inkleaf", isDirectory: true))
        let notebook = Notebook(name: "SwipePerf", cover: .forest, paper: .blank)
        let model = EditorModel(notebook: notebook, store: store, loadDrawings: false)
        let page1 = model.pages[0]
        let page2 = model.addPage(after: page1.id, template: .blank)
        let page3 = model.addPage(after: page2.id, template: .blank)
        model.saveNow()

        let structureBefore = model.structureRevision
        let contentBefore = model.contentRevision
        let docLastOpenedBefore = model.document.lastOpenedPageID

        model.setCurrentPage(page1.id)
        XCTAssertEqual(model.currentPageID, page1.id)
        XCTAssertEqual(model.document.lastOpenedPageID, docLastOpenedBefore,
                       "翻页时不应修改 @Observable document，避免触发整棵编辑器视图第二次重建")
        XCTAssertEqual(model.structureRevision, structureBefore)
        XCTAssertEqual(model.contentRevision, contentBefore)

        model.saveNow()
        let reloaded = try store.loadOrCreate(name: notebook.name, defaultTemplate: .blank)
        XCTAssertEqual(reloaded.lastOpenedPageID, page1.id, "saveNow 应将最新 currentPageID 同步落盘")

        // 无笔迹页应零磁盘文件、同步就绪。
        XCTAssertFalse(store.hasDrawingFile(pageID: page3.id))
        model.ensureDrawingLoadedAsync(page3.id)
        XCTAssertTrue(model.isDrawingLoaded(page3.id))

        // 写笔迹只递增 contentRevision，不使 structureRevision（PDF 链接缓存）失效。
        model.updateDrawing(PKDrawing(), pageID: page1.id)
        XCTAssertEqual(model.structureRevision, structureBefore)
        XCTAssertEqual(model.contentRevision, contentBefore + 1)

        // 旋转页面会同时递增 structureRevision 与 contentRevision。
        model.rotatePage(page1.id)
        XCTAssertEqual(model.structureRevision, structureBefore + 1)
        XCTAssertEqual(model.contentRevision, contentBefore + 2)
    }

    // MARK: - 测试夹具

    private func makeSolidColorPDF(
        pageCount: Int,
        pageSize: CGSize,
        fillColor: UIColor,
        nativeRotation: Int = 0
    ) throws -> URL {
        let url = tempDirectory.appendingPathComponent("solid-\(UUID().uuidString).pdf")
        let data = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: pageSize)).pdfData { context in
            for _ in 0..<pageCount {
                context.beginPage()
                fillColor.setFill()
                context.fill(CGRect(origin: .zero, size: pageSize))
            }
        }
        if nativeRotation == 0 {
            try data.write(to: url, options: .atomic)
            return url
        }
        let doc = try XCTUnwrap(PDFDocument(data: data))
        for i in 0..<doc.pageCount {
            doc.page(at: i)?.rotation = nativeRotation
        }
        XCTAssertTrue(doc.write(to: url))
        return url
    }

    private func makeCropBoxPDF(
        mediaBox: CGRect,
        cropBox: CGRect,
        cropFillColor: UIColor
    ) throws -> URL {
        let url = tempDirectory.appendingPathComponent("crop-\(UUID().uuidString).pdf")
        let data = UIGraphicsPDFRenderer(bounds: mediaBox).pdfData { context in
            context.beginPage()
            UIColor.white.setFill()
            context.fill(mediaBox)
            // UIGraphicsPDFRenderer y 向下；把 PDF cropBox 转为 UIKit 坐标系填充颜色。
            let uiKitCrop = CGRect(
                x: cropBox.minX,
                y: mediaBox.height - cropBox.maxY,
                width: cropBox.width,
                height: cropBox.height
            )
            cropFillColor.setFill()
            context.fill(uiKitCrop)
        }
        let doc = try XCTUnwrap(PDFDocument(data: data))
        let page = try XCTUnwrap(doc.page(at: 0))
        page.setBounds(cropBox, for: .cropBox)
        XCTAssertTrue(doc.write(to: url))
        return url
    }

    private func makeLinkedPDF() throws -> URL {
        let url = tempDirectory.appendingPathComponent("linked-\(UUID().uuidString).pdf")
        let objects: [String] = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] /Annots [5 0 R] >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] >>",
            "<< /Type /Annot /Subtype /Link /Rect [40 200 160 240] /Border [0 0 0] /Dest [4 0 R /Fit] >>"
        ]
        var pdf = "%PDF-1.4\n"
        var offsets: [Int] = [0]
        for (index, body) in objects.enumerated() {
            offsets.append(pdf.utf8.count)
            pdf += "\(index + 1) 0 obj\n\(body)\nendobj\n"
        }
        let xrefOffset = pdf.utf8.count
        pdf += "xref\n0 \(objects.count + 1)\n"
        pdf += "0000000000 65535 f \n"
        for offset in offsets.dropFirst() {
            pdf += String(format: "%010d 00000 n \n", offset)
        }
        pdf += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(xrefOffset)\n%%EOF\n"
        try Data(pdf.utf8).write(to: url, options: .atomic)
        return url
    }

    private func pixelRGBA(in image: UIImage, at point: CGPoint) throws -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
        let cgImage = try XCTUnwrap(image.cgImage)
        let x = max(0, min(cgImage.width - 1, Int(point.x.rounded())))
        let y = max(0, min(cgImage.height - 1, Int(point.y.rounded())))
        var pixel: [UInt8] = [0, 0, 0, 0]
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            XCTFail("无法创建像素采样上下文")
            return (0, 0, 0, 0)
        }
        ctx.draw(
            cgImage,
            in: CGRect(x: -CGFloat(x), y: -CGFloat(cgImage.height - 1 - y),
                       width: CGFloat(cgImage.width), height: CGFloat(cgImage.height))
        )
        return (pixel[0], pixel[1], pixel[2], pixel[3])
    }
}
