import Foundation
import PDFKit
import UIKit

/// PDF 导入错误。
enum PDFImportError: LocalizedError {
    case unreadable
    case empty

    var errorDescription: String? {
        switch self {
        case .unreadable:
            return "无法读取 PDF：文件可能已损坏或格式不受支持。"
        case .empty:
            return "这个 PDF 没有可导入的页面。"
        }
    }
}

/// 从本地 / 安全作用域 URL 导入 PDF。
///
/// 原 PDF 不被修改；原件复制到笔记本的 `assets/<assetID>.pdf`，页面元数据只记录
/// `PDFPageSource`。导入过程按需读取每页的 `.cropBox`（考虑页面旋转），不会把
/// 200 页内容解码成位图。
enum PDFImporter {
    /// 在安全作用域内执行闭包；`startAccessingSecurityScopedResource` 可嵌套调用。
    static func withSecurityScope<T>(_ url: URL, _ body: () throws -> T) rethrows -> T {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        return try body()
    }

    /// 打开 PDF；自动处理从“文件”或其他应用传入的安全作用域 URL。
    static func openDocument(at url: URL) -> PDFDocument? {
        withSecurityScope(url) {
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            return PDFDocument(url: url)
        }
    }

    /// 页面在 PDF 中的显示尺寸（点）。考虑页面旋转，保证横放页面保持横向比例。
    static func pageSize(of page: PDFPage) -> CGSize {
        var box = page.bounds(for: .cropBox)
        if box.isEmpty {
            box = page.bounds(for: .mediaBox)
        }
        guard !box.isEmpty else { return CGSize(width: 595, height: 842) }
        let rotation = ((page.rotation % 360) + 360) % 360
        if rotation == 90 || rotation == 270 {
            return CGSize(width: box.height, height: box.width)
        }
        return box.size
    }

    /// 根据 PDF 的每一页生成笔记页元数据。
    static func makePages(
        from document: PDFDocument,
        assetID: UUID,
        paperFormat: PaperFormat = PaperFormat(size: .a4, color: .white)
    ) -> [Page] {
        guard document.pageCount > 0 else { return [] }
        var pages: [Page] = []
        pages.reserveCapacity(document.pageCount)
        for index in 0..<document.pageCount {
            autoreleasepool {
                guard let pdfPage = document.page(at: index) else { return }
                let size = pageSize(of: pdfPage)
                guard size.width > 0, size.height > 0 else { return }
                var page = Page(template: .blank, paperFormat: paperFormat)
                page.pdfSource = PDFPageSource(
                    assetID: assetID,
                    pageIndex: index,
                    pageWidth: size.width,
                    pageHeight: size.height
                )
                pages.append(page)
            }
        }
        return pages
    }

    /// 复制 PDF 原件并生成页面元数据。
    ///
    /// - Parameters:
    ///   - url: 源 PDF（可以是安全作用域 URL）。
    ///   - notebookID: 目标笔记本 ID。
    ///   - assetID: 目标资源 ID，对应 `assets/<assetID>.pdf`。
    static func importPDF(from url: URL, notebookID: UUID, assetID: UUID) throws -> [Page] {
        try withSecurityScope(url) {
            guard let document = PDFDocument(url: url) else { throw PDFImportError.unreadable }
            guard document.pageCount > 0 else { throw PDFImportError.empty }

            let store = NotebookStore(notebookID: notebookID)
            try store.savePDF(from: url, assetID: assetID)

            let firstSize = document.page(at: 0).map(pageSize(of:)) ?? CGSize(width: 595, height: 842)
            let format = PaperFormat(
                size: firstSize.width > firstSize.height ? .landscapeA4 : .a4,
                color: .white
            )
            let pages = makePages(from: document, assetID: assetID, paperFormat: format)
            guard !pages.isEmpty else {
                try? FileManager.default.removeItem(at: store.pdfURL(assetID: assetID))
                throw PDFImportError.empty
            }
            return pages
        }
    }
}
