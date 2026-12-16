import Foundation
import PencilKit

// MARK: - 页面与文档

/// 单页元数据。笔迹数据单独存为 pages/<id>.drawing。
struct Page: Codable, Identifiable, Hashable {
    var id: UUID
    var template: PaperTemplate
    var paperFormat: PaperFormat
    var rollHeight: CGFloat?
    var elements: [PageElement] = []
    var aiMarginNotes: [AIMarginNote] = []
    /// 大纲标题；为空表示未加入大纲。
    var title: String?
    /// 若该页来自 PDF，记录原 PDF 资源与页码；nil 表示普通纸张页。
    var pdfSource: PDFPageSource?
    /// GoodNotes 真封面页模式：非 nil 时本页渲染对应矢量封面，并支持直接在封面上用 Apple Pencil 题字签名。
    var coverStyle: CoverStyle? = nil
    /// 相册自选图封面资源 ID（存于 assets/<assetID>）。
    var customCoverAssetID: UUID? = nil
    /// 页面旋转角度，规范化为 0 / 90 / 180 / 270。
    var rotationDegrees: Int = 0
    /// 非 PDF 页面的自定义宽高比（宽 / 高）；用于让演算纸继承教材 PDF 页尺寸。
    var customAspectRatio: CGFloat? = nil
    var createdAt: Date
    var modifiedAt: Date

    var isCoverPage: Bool {
        coverStyle != nil || customCoverAssetID != nil
    }

    init(
        template: PaperTemplate,
        paperFormat: PaperFormat = PaperFormat(),
        coverStyle: CoverStyle? = nil,
        customCoverAssetID: UUID? = nil,
        title: String? = nil,
        now: Date = Date()
    ) {
        self.id = UUID()
        self.template = template
        self.paperFormat = paperFormat
        self.coverStyle = coverStyle
        self.customCoverAssetID = customCoverAssetID
        self.title = title
        self.createdAt = now
        self.modifiedAt = now
    }

    private enum CodingKeys: String, CodingKey {
        case id, template, paperFormat, rollHeight, elements, aiMarginNotes, title, pdfSource,
             coverStyle, customCoverAssetID, rotationDegrees, customAspectRatio, createdAt, modifiedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        template = try container.decode(PaperTemplate.self, forKey: .template)
        paperFormat = try container.decodeIfPresent(PaperFormat.self, forKey: .paperFormat) ?? PaperFormat()
        rollHeight = try container.decodeIfPresent(CGFloat.self, forKey: .rollHeight)
        elements = try container.decodeIfPresent([PageElement].self, forKey: .elements) ?? []
        aiMarginNotes = try container.decodeIfPresent([AIMarginNote].self, forKey: .aiMarginNotes) ?? []
        title = try container.decodeIfPresent(String.self, forKey: .title)
        // 旧数据没有 pdfSource，缺失时保持普通纸张页。
        pdfSource = try container.decodeIfPresent(PDFPageSource.self, forKey: .pdfSource)
        coverStyle = try container.decodeIfPresent(CoverStyle.self, forKey: .coverStyle)
        customCoverAssetID = try container.decodeIfPresent(UUID.self, forKey: .customCoverAssetID)
        rotationDegrees = Self.normalizedRotation(
            try container.decodeIfPresent(Int.self, forKey: .rotationDegrees) ?? 0
        )
        // 旧数据没有 customAspectRatio，缺失时继续按纸张格式比例显示。
        customAspectRatio = try container.decodeIfPresent(CGFloat.self, forKey: .customAspectRatio)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        modifiedAt = try container.decode(Date.self, forKey: .modifiedAt)
    }

    /// 旋转后的页面宽高比（宽 / 高）；90° / 270° 时交换宽高。
    var effectiveAspectRatio: CGFloat {
        let base: CGFloat
        if let pdfSource, pdfSource.pageWidth > 0, pdfSource.pageHeight > 0,
           pdfSource.aspectRatio.isFinite, pdfSource.aspectRatio > 0 {
            base = pdfSource.aspectRatio
        } else if let customAspectRatio, customAspectRatio.isFinite, customAspectRatio > 0 {
            base = customAspectRatio
        } else {
            base = paperFormat.size.aspectRatio
        }
        return usesRollHeight || rotationDegrees % 180 == 0 ? base : 1 / base
    }

    var usesRollHeight: Bool {
        guard paperFormat.size == .roll, pdfSource == nil else { return false }
        guard let customAspectRatio else { return true }
        return !customAspectRatio.isFinite || customAspectRatio <= 0
    }

    func height(forWidth width: CGFloat) -> CGFloat {
        let baseHeight = width / max(0.0001, effectiveAspectRatio)
        return usesRollHeight ? max(baseHeight, rollHeight ?? 0) : baseHeight
    }

    /// 把任意角度规范到 0 / 90 / 180 / 270。
    static func normalizedRotation(_ raw: Int) -> Int {
        let value = ((raw % 360) + 360) % 360
        return (value / 90) * 90
    }
}

/// 笔记本文件内容（Notebooks/<id>.inkleaf/notebook.json）。
struct NotebookDocument: Codable {
    static let currentVersion = 1

    var version: Int
    var id: UUID
    var name: String
    var pages: [Page]
    var lastOpenedPageID: UUID?
    /// 加了书签的页面 ID，按添加顺序保存。
    var bookmarks: [UUID]
    /// 网页导入来源 URL（普通笔记本为 nil）。
    var sourceURL: URL?
    /// 网页导入时间（普通笔记本为 nil）。
    var importedAt: Date?

    init(id: UUID, name: String, pages: [Page], lastOpenedPageID: UUID? = nil,
         bookmarks: [UUID] = [], sourceURL: URL? = nil, importedAt: Date? = nil) {
        self.version = Self.currentVersion
        self.id = id
        self.name = name
        self.pages = pages
        self.lastOpenedPageID = lastOpenedPageID
        self.bookmarks = bookmarks
        self.sourceURL = sourceURL
        self.importedAt = importedAt
    }

    private enum CodingKeys: String, CodingKey {
        case version, id, name, pages, lastOpenedPageID, bookmarks, sourceURL, importedAt
    }

    /// 兼容早期没有 lastOpenedPageID / bookmarks / 网页来源元数据的数据。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        pages = try container.decode([Page].self, forKey: .pages)
        lastOpenedPageID = try container.decodeIfPresent(UUID.self, forKey: .lastOpenedPageID)
        bookmarks = try container.decodeIfPresent([UUID].self, forKey: .bookmarks) ?? []
        sourceURL = try container.decodeIfPresent(URL.self, forKey: .sourceURL)
        importedAt = try container.decodeIfPresent(Date.self, forKey: .importedAt)
    }
}

// MARK: - 存储

/// 读写单个笔记本目录：Documents/Notebooks/<UUID>.inkleaf/
struct NotebookStore {
    var directory: URL

    static var root: URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documents.appendingPathComponent("Notebooks", isDirectory: true)
    }

    static func directory(for id: UUID) -> URL {
        root.appendingPathComponent("\(id.uuidString).inkleaf", isDirectory: true)
    }

    init(directory: URL) {
        self.directory = directory
    }

    init(notebookID: UUID) {
        self.directory = Self.directory(for: notebookID)
    }

    private var documentURL: URL { directory.appendingPathComponent("notebook.json") }
    private var pagesDirectory: URL { directory.appendingPathComponent("pages", isDirectory: true) }

    /// 打开笔记本；尚无数据的笔记本才创建并写入新文档。
    func loadOrCreate(
        name: String,
        defaultTemplate: PaperTemplate,
        paperFormat: PaperFormat = PaperFormat(),
        hasCoverPage: Bool = false,
        coverStyle: CoverStyle? = nil,
        customCoverAssetID: UUID? = nil
    ) throws -> NotebookDocument {
        do {
            let data = try Data(contentsOf: documentURL)
            return try JSONDecoder.library.decode(NotebookDocument.self, from: data)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            // 有旧数据却找不到元数据时，不把它当作从未打开过的新笔记本。
            let files: [String]
            do {
                files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            } catch let directoryError as CocoaError where directoryError.code == .fileReadNoSuchFile
                || directoryError.code == .fileNoSuchFile {
                files = []
            }
            guard files.isEmpty else { throw error }
        }
        let innerPage = Page(template: defaultTemplate, paperFormat: paperFormat)
        let pages: [Page]
        let initialOpenID: UUID?
        if hasCoverPage {
            let coverPage = Page(
                template: .blank,
                paperFormat: paperFormat,
                coverStyle: customCoverAssetID == nil ? (coverStyle ?? .forest) : nil,
                customCoverAssetID: customCoverAssetID,
                title: "封面"
            )
            pages = [coverPage, innerPage]
            initialOpenID = innerPage.id
        } else {
            pages = [innerPage]
            initialOpenID = innerPage.id
        }
        let document = NotebookDocument(
            id: UUID(),
            name: name,
            pages: pages,
            lastOpenedPageID: initialOpenID
        )
        try save(document)
        return document
    }

    func save(_ document: NotebookDocument) throws {
        try FileManager.default.createDirectory(at: pagesDirectory, withIntermediateDirectories: true)
        let data = try JSONEncoder.library.encode(document)
        try data.write(to: documentURL, options: .atomic)
    }

    func drawingURL(pageID: UUID) -> URL {
        pagesDirectory.appendingPathComponent("\(pageID.uuidString).drawing")
    }

    func hasDrawingFile(pageID: UUID) -> Bool {
        FileManager.default.fileExists(atPath: drawingURL(pageID: pageID).path)
    }

    /// A missing file means a new blank page. I/O and decoding errors must reach editable callers.
    func readDrawing(pageID: UUID) throws -> (drawing: PKDrawing, byteCount: Int) {
        let data: Data
        do {
            data = try Data(contentsOf: drawingURL(pageID: pageID))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return (PKDrawing(), 0)
        }
        return (try PKDrawing(data: data), data.count)
    }

    func loadDrawing(pageID: UUID) -> PKDrawing {
        (try? readDrawing(pageID: pageID).drawing) ?? PKDrawing()
    }

    @discardableResult
    func saveDrawing(_ drawing: PKDrawing, pageID: UUID) throws -> Int {
        try FileManager.default.createDirectory(at: pagesDirectory, withIntermediateDirectories: true)
        let data = drawing.dataRepresentation()
        try data.write(to: drawingURL(pageID: pageID), options: .atomic)
        return data.count
    }

    private var assetsDirectory: URL { directory.appendingPathComponent("assets", isDirectory: true) }

    func imageURL(assetID: UUID) -> URL {
        assetsDirectory.appendingPathComponent(assetID.uuidString)
    }

    func saveImage(_ data: Data, assetID: UUID) throws {
        try FileManager.default.createDirectory(at: assetsDirectory, withIntermediateDirectories: true)
        try data.write(to: imageURL(assetID: assetID), options: .atomic)
    }

    /// 导入的 PDF 原件路径：`assets/<assetID>.pdf`。
    func pdfURL(assetID: UUID) -> URL {
        assetsDirectory.appendingPathComponent("\(assetID.uuidString).pdf")
    }

    /// 把 PDF 原件复制进笔记本；原文件保持不变。
    func savePDF(from sourceURL: URL, assetID: UUID) throws {
        try FileManager.default.createDirectory(at: assetsDirectory, withIntermediateDirectories: true)
        let destination = pdfURL(assetID: assetID)
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.copyItem(at: sourceURL, to: destination)
    }

    /// 写入内存中的 PDF 数据（性能测试与单元测试使用）。
    func savePDF(_ data: Data, assetID: UUID) throws {
        try FileManager.default.createDirectory(at: assetsDirectory, withIntermediateDirectories: true)
        try data.write(to: pdfURL(assetID: assetID), options: .atomic)
    }

    /// 页面缩略图缓存目录。
    var thumbnailsDirectory: URL { directory.appendingPathComponent("thumbs", isDirectory: true) }

    /// 删除整本笔记本。
    func delete() throws {
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        try FileManager.default.removeItem(at: directory)
    }
}
