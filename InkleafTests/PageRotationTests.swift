import XCTest
import PDFKit
import PencilKit
import UIKit
@testable import Inkleaf

/// #113 页面旋转：宽高比、持久化与 PDF 渲染方向。
final class PageRotationTests: XCTestCase {
    private var tempDirectory: URL!
    private var createdNotebookIDs: [UUID] = []

    override func setUpWithError() throws {
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        for id in createdNotebookIDs {
            try? NotebookStore(notebookID: id).delete()
        }
        createdNotebookIDs.removeAll()
        try? FileManager.default.removeItem(at: tempDirectory)
    }

    // MARK: - 普通页面

    func testPaperPageRotationSwapsAspectAndPersists() throws {
        let notebook = Notebook(name: "旋转测试", paper: .lined)
        createdNotebookIDs.append(notebook.id)
        let store = NotebookStore(notebookID: notebook.id)
        let model = EditorModel(notebook: notebook, store: store)
        let pageID = try XCTUnwrap(model.pages.first?.id)

        XCTAssertEqual(model.pages[0].rotationDegrees, 0)
        XCTAssertGreaterThan(model.pages[0].height(forWidth: 600), 600, "初始应为竖版")
        XCTAssertEqual(model.pages[0].effectiveAspectRatio, 210.0 / 297.0, accuracy: 0.001)

        model.rotatePage(pageID, clockwise: true)
        XCTAssertEqual(model.pages[0].rotationDegrees, 90)
        XCTAssertLessThan(model.pages[0].height(forWidth: 600), 600, "旋转 90° 后应变为横版")
        XCTAssertEqual(model.pages[0].effectiveAspectRatio, 297.0 / 210.0, accuracy: 0.001)

        model.rotatePage(pageID, clockwise: false)
        XCTAssertEqual(model.pages[0].rotationDegrees, 0)
        XCTAssertGreaterThan(model.pages[0].height(forWidth: 600), 600, "逆时针旋回应恢复竖版")

        for _ in 0..<4 {
            model.rotatePage(pageID, clockwise: true)
        }
        XCTAssertEqual(model.pages[0].rotationDegrees, 0, "连续顺时针四次应回到 0°")

        model.rotatePage(pageID, clockwise: true)
        model.saveNow()

        let reloaded = EditorModel(notebook: notebook, store: store)
        XCTAssertEqual(reloaded.pages[0].rotationDegrees, 90, "旋转角度应持久化")
        XCTAssertLessThan(reloaded.pages[0].height(forWidth: 600), 600)
    }

    func testLegacyPageWithoutRotationDecodesToZero() throws {
        var page = Page(template: .lined)
        page.rotationDegrees = 90
        let data = try JSONEncoder.library.encode(page)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object.removeValue(forKey: "rotationDegrees")
        let legacyData = try JSONSerialization.data(withJSONObject: object)
        let decoded = try JSONDecoder.library.decode(Page.self, from: legacyData)
        XCTAssertEqual(decoded.rotationDegrees, 0)

        object["rotationDegrees"] = 450
        let normalizedData = try JSONSerialization.data(withJSONObject: object)
        let normalized = try JSONDecoder.library.decode(Page.self, from: normalizedData)
        XCTAssertEqual(normalized.rotationDegrees, 90, "读取时应规范化到 0/90/180/270")
    }

    func testRollPageKeepsAspectWhenRotated() {
        var page = Page(template: .grid, paperFormat: PaperFormat(size: .roll, color: .white))
        page.rollHeight = 1600
        let aspect = page.effectiveAspectRatio
        let height = page.height(forWidth: 500)
        page.rotationDegrees = 90
        XCTAssertEqual(page.effectiveAspectRatio, aspect, accuracy: 0.001,
                       "长卷页面不做宽高互换")
        XCTAssertEqual(page.height(forWidth: 500), height, accuracy: 0.001)
    }

    // MARK: - PDF 旋转方向

    func testPDFRendererRotatesClockwiseAsymmetricContent() throws {
        let pdfURL = try writeAsymmetricPDF()
        let document = try XCTUnwrap(PDFDocument(url: pdfURL))
        let page = try XCTUnwrap(document.page(at: 0))
        let landscape = CGSize(width: 300, height: 200)

        let rendered = try XCTUnwrap(PDFPageRenderer.render(
            page: page, size: landscape, scale: 1, extraRotation: 90
        ))
        let centroid = try XCTUnwrap(darkCentroid(in: rendered))
        print("INKLEAF_ROTATION renderCentroid=\(centroid.point) count=\(centroid.count)")
        XCTAssertGreaterThan(centroid.point.x, landscape.width * 0.6,
                             "顺时针旋转后左上角标记应移动到右上角")
        XCTAssertLessThan(centroid.point.y, landscape.height * 0.4)
    }

    func testPDFThumbnailCacheHonorsRotation() throws {
        let pdfURL = try writeAsymmetricPDF()
        let cache = PDFDocumentCache(documentLimit: 1, thumbnailLimit: 4)
        let size = CGSize(width: 300, height: 200)

        let rotated = try XCTUnwrap(cache.thumbnail(
            for: pdfURL, pageIndex: 0, size: size, extraRotation: 90
        ))
        let centroid = try XCTUnwrap(darkCentroid(in: rotated))
        print("INKLEAF_ROTATION thumbnailCentroid=\(centroid.point) count=\(centroid.count)")
        XCTAssertGreaterThan(centroid.point.x, 180)
        XCTAssertLessThan(centroid.point.y, 80)

        XCTAssertNotNil(cache.cachedThumbnail(for: pdfURL, pageIndex: 0,
                                              size: size, extraRotation: 90))
        XCTAssertNil(cache.cachedThumbnail(for: pdfURL, pageIndex: 0,
                                           size: size, extraRotation: 0),
                     "不同旋转角度应使用不同缩略图缓存")
    }

    func testPageExporterRotatesPDFClockwiseAndUsesLandscapeSize() throws {        let pdfURL = try writeAsymmetricPDF()
        var page = Page(template: .blank,
                        paperFormat: PaperFormat(size: .a4, color: .white))
        page.pdfSource = PDFPageSource(assetID: UUID(), pageIndex: 0,
                                       pageWidth: 200, pageHeight: 300)
        page.rotationDegrees = 90

        XCTAssertEqual(page.height(forWidth: 300), 200, accuracy: 0.5)
        let image = PageExporter.image(
            page: page,
            drawing: PKDrawing(),
            elements: [],
            imageURL: { _ in nil },
            width: 300,
            scale: 1,
            pdfURL: { _ in pdfURL }
        )
        XCTAssertEqual(image.size.width, 300, accuracy: 0.5)
        XCTAssertEqual(image.size.height, 200, accuracy: 0.5)

        let centroid = try XCTUnwrap(darkCentroid(in: image))
        print("INKLEAF_ROTATION exportCentroid=\(centroid.point) count=\(centroid.count)")
        XCTAssertGreaterThan(centroid.point.x, 180,
                             "导出的 PNG 应与屏幕一样顺时针旋转")
        XCTAssertLessThan(centroid.point.y, 80)
    }

    // MARK: - 工具

    private func writeAsymmetricPDF() throws -> URL {
        let pageSize = CGSize(width: 200, height: 300)
        let bounds = CGRect(origin: .zero, size: pageSize)
        let data = UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
            context.beginPage()
            let cg = context.cgContext
            cg.setFillColor(UIColor.white.cgColor)
            cg.fill(bounds)
            cg.setFillColor(UIColor.black.cgColor)
            cg.fill(CGRect(x: 20, y: 20, width: 40, height: 40))
        }
        let url = tempDirectory.appendingPathComponent("asymmetric.pdf")
        try data.write(to: url, options: .atomic)
        return url
    }

    private func darkCentroid(in image: UIImage) -> (point: CGPoint, count: Int)? {
        guard let cg = image.cgImage else { return nil }
        let width = cg.width
        let height = cg.height
        guard width > 0, height > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(
            data: &buffer,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))

        var sumX = 0
        var sumY = 0
        var count = 0
        for y in 0..<height {
            for x in 0..<width {
                let offset = (y * width + x) * 4
                let brightness = 0.299 * Double(buffer[offset])
                    + 0.587 * Double(buffer[offset + 1])
                    + 0.114 * Double(buffer[offset + 2])
                if brightness < 80 {
                    sumX += x
                    sumY += y
                    count += 1
                }
            }
        }
        guard count > 0 else { return nil }
        return (CGPoint(x: CGFloat(sumX) / CGFloat(count),
                        y: CGFloat(sumY) / CGFloat(count)), count)
    }
}
