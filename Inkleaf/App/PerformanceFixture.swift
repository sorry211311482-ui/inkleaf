import Foundation
import Darwin
import PencilKit
import UIKit

/// 仅用于性能验收的进程内存探针与 200 页测试数据生成器。
/// 只有带 `-perfProbe` / `-seedPerformanceNotebook <页数>` 启动参数时才启用。
enum PerformanceProbe {
    static var isEnabled: Bool {
        CommandLine.arguments.contains("-perfProbe")
    }

    /// 从启动参数读取要生成的性能测试页数。
    static var seededPageCount: Int {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "-seedPerformanceNotebook"),
              arguments.indices.contains(index + 1),
              let count = Int(arguments[index + 1]), count > 0
        else { return 0 }
        return count
    }

    /// 从启动参数读取要生成的 PDF 测试页数（`-seedPerformancePDF <页数>`）。
    static var seededPDFPageCount: Int {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "-seedPerformancePDF"),
              arguments.indices.contains(index + 1),
              let count = Int(arguments[index + 1]), count > 0
        else { return 0 }
        return count
    }

    /// 当前进程的物理内存占用（MB）。
    static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size
        )
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), rebound, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        return Double(info.phys_footprint) / 1024 / 1024
    }

    // MARK: 打开耗时（仅在 -perfProbe 下启用）

    private static let openLock = NSLock()
    private static var notebookOpenStart: CFAbsoluteTime?

    /// 记录用户点按书架笔记本卡片的时刻。
    static func markNotebookOpenStart() {
        guard isEnabled else { return }
        openLock.withLock { notebookOpenStart = CFAbsoluteTimeGetCurrent() }
    }

    /// 首页显示完成时结束计时，返回毫秒；没有进行中的计时返回 nil。
    static func finishNotebookOpen() -> Double? {
        guard isEnabled else { return nil }
        openLock.lock()
        defer { openLock.unlock() }
        guard let start = notebookOpenStart else { return nil }
        notebookOpenStart = nil
        return (CFAbsoluteTimeGetCurrent() - start) * 1000
    }
}

/// 生成带笔迹的多页笔记本，供 #95 的 200 页压测使用。
enum PerformanceFixture {
    /// 生成一份指定页数、带矢量文字和图形的真实 PDF 文件。
    /// UI 测试通过 `-seedPerformancePDF <页数>` 调用，随后走正常 `importPDF` 路径。
    static func makePDFFile(pageCount: Int) throws -> URL {
        let data = makePDFData(pageCount: pageCount)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("PDF 性能测试 \(pageCount) 页.pdf")
        try data.write(to: url, options: .atomic)
        return url
    }

    static func makePDFData(pageCount: Int) -> Data {
        let pageSize = CGSize(width: 595, height: 842)   // A4，单位 PDF 点
        let bounds = CGRect(origin: .zero, size: pageSize)
        let renderer = UIGraphicsPDFRenderer(bounds: bounds)
        let titleAttributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 22, weight: .semibold),
            .foregroundColor: UIColor(red: 0.12, green: 0.20, blue: 0.34, alpha: 1)
        ]
        let bodyAttributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 9),
            .foregroundColor: UIColor(white: 0.12, alpha: 1)
        ]
        let numberAttributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.monospacedDigitSystemFont(ofSize: 48, weight: .bold),
            .foregroundColor: UIColor(red: 0.82, green: 0.25, blue: 0.20, alpha: 1)
        ]
        let keywordAttributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.monospacedSystemFont(ofSize: 16, weight: .bold),
            .foregroundColor: UIColor(red: 0.12, green: 0.32, blue: 0.62, alpha: 1)
        ]
        // #105 要求测试样本同时包含矢量文字与嵌入图片；图片只在生成时绘制一次。
        let embeddedImage = makeEmbeddedImage()
        return renderer.pdfData { context in
            for index in 0..<pageCount {
                autoreleasepool {
                    context.beginPage()
                    let cg = context.cgContext
                    cg.saveGState()

                    // 矢量图形：色块、圆与细线，用于检查 PDF 背景是否清晰。
                    cg.setFillColor(UIColor(red: 0.20, green: 0.45, blue: 0.65, alpha: 0.25).cgColor)
                    cg.fill(CGRect(x: 42, y: 150, width: pageSize.width - 84, height: 120))
                    cg.setStrokeColor(UIColor(red: 0.82, green: 0.25, blue: 0.20, alpha: 1).cgColor)
                    cg.setLineWidth(2.5)
                    cg.strokeEllipse(in: CGRect(x: pageSize.width - 190, y: 300, width: 120, height: 120))
                    cg.setStrokeColor(UIColor(white: 0.45, alpha: 1).cgColor)
                    cg.setLineWidth(0.8)
                    for line in 0..<8 {
                        let y = CGFloat(320 + line * 18)
                        cg.move(to: CGPoint(x: 42, y: y))
                        cg.addLine(to: CGPoint(x: pageSize.width - 42, y: y))
                    }
                    cg.strokePath()

                    UIGraphicsPushContext(cg)
                    ("Inkleaf PDF 性能测试 · 第 \(index + 1) 页" as NSString)
                        .draw(at: CGPoint(x: 42, y: 48), withAttributes: titleAttributes)
                    for line in 0..<10 {
                        let text = "第 \(index + 1) 页第 \(line + 1) 行：Inkleaf 使用矢量文字与图形验证 400% 缩放清晰度。"
                        (text as NSString).draw(
                            at: CGPoint(x: 42, y: CGFloat(96 + line * 13)),
                            withAttributes: bodyAttributes
                        )
                    }
                    ("\(index + 1)" as NSString).draw(
                        at: CGPoint(x: pageSize.width - 150, y: pageSize.height - 130),
                        withAttributes: numberAttributes
                    )
                    // 每页唯一、可搜索且可选择的矢量关键词，供 #84 / #105 验证。
                    // 放在正文下方、首屏可见的位置，便于搜索后直接看到橙色高亮。
                    let keyword = String(format: "INKLEAF_PDF_PAGE_%03d", index + 1)
                    (keyword as NSString).draw(
                        at: CGPoint(x: 42, y: 232),
                        withAttributes: keywordAttributes
                    )
                    embeddedImage.draw(in: CGRect(x: pageSize.width - 210, y: pageSize.height - 210,
                                                  width: 168, height: 112))
                    UIGraphicsPopContext()

                    cg.restoreGState()
                }
            }
        }
    }

    /// 生成一张 240×160 的小图，嵌入测试 PDF 的每一页。
    private static func makeEmbeddedImage() -> UIImage {
        let size = CGSize(width: 240, height: 160)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            let colors = [
                UIColor(red: 0.18, green: 0.48, blue: 0.72, alpha: 1).cgColor,
                UIColor(red: 0.86, green: 0.62, blue: 0.28, alpha: 1).cgColor
            ] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                         colors: colors, locations: [0, 1]) {
                cg.drawLinearGradient(gradient,
                                      start: .zero,
                                      end: CGPoint(x: size.width, y: size.height),
                                      options: [])
            }
            UIColor.white.withAlphaComponent(0.9).setFill()
            for row in 0..<4 {
                let rect = CGRect(x: 18, y: 22 + row * 30, width: 204 - row * 22, height: 10)
                UIBezierPath(roundedRect: rect, cornerRadius: 5).fill()
            }
            ("INKLEAF" as NSString).draw(
                at: CGPoint(x: 18, y: 128),
                withAttributes: [
                    .font: UIFont.systemFont(ofSize: 14, weight: .heavy),
                    .foregroundColor: UIColor.white
                ]
            )
        }
    }

    static func makeNotebook(pageCount: Int) -> Notebook {
        var notebook = Notebook(name: "性能测试 \(pageCount) 页", cover: .slate,
                                paper: .grid, paperFormat: PaperFormat(size: .a4, color: .white))
        notebook.pageCount = pageCount
        let store = NotebookStore(notebookID: notebook.id)
        let pages = (0..<pageCount).map { _ in
            Page(template: .grid, paperFormat: notebook.paperFormat)
        }
        let document = NotebookDocument(id: notebook.id, name: notebook.name, pages: pages)
        try? store.save(document)
        for (index, page) in pages.enumerated() {
            autoreleasepool {
                try? store.saveDrawing(drawing(for: index), pageID: page.id)
            }
        }
        return notebook
    }

    /// 每页 24 条笔迹、每条 24 个点，用来制造接近真实的多页负载。
    private static func drawing(for pageIndex: Int) -> PKDrawing {
        let strokes: [PKStroke] = (0..<24).map { strokeIndex in
            let points = (0..<24).map { pointIndex -> PKStrokePoint in
                let x = CGFloat(60 + pointIndex * 20)
                let y = CGFloat(80 + strokeIndex * 34 + (pointIndex % 4) * 3)
                return PKStrokePoint(
                    location: CGPoint(x: x, y: y),
                    timeOffset: TimeInterval(pointIndex) * 0.01,
                    size: CGSize(width: 2.5, height: 2.5),
                    opacity: 1,
                    force: 0.6,
                    azimuth: 0,
                    altitude: .pi / 2
                )
            }
            let path = PKStrokePath(controlPoints: points, creationDate: Date())
            let ink = PKInk(.pen, color: pageIndex.isMultiple(of: 2) ? .black : .blue)
            return PKStroke(ink: ink, path: path)
        }
        return PKDrawing(strokes: strokes)
    }
}
