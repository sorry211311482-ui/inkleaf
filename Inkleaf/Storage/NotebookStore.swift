import Foundation
import PencilKit

// MARK: - 页面与文档

/// 单页元数据。笔迹数据单独存为 pages/<id>.drawing。
struct Page: Codable, Identifiable, Hashable {
    var id: UUID
    var template: PaperTemplate
    var createdAt: Date
    var modifiedAt: Date

    init(template: PaperTemplate, now: Date = Date()) {
        self.id = UUID()
        self.template = template
        self.createdAt = now
        self.modifiedAt = now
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

    init(id: UUID, name: String, pages: [Page], lastOpenedPageID: UUID? = nil) {
        self.version = Self.currentVersion
        self.id = id
        self.name = name
        self.pages = pages
        self.lastOpenedPageID = lastOpenedPageID
    }

    private enum CodingKeys: String, CodingKey {
        case version, id, name, pages, lastOpenedPageID
    }

    /// 兼容早期没有 lastOpenedPageID 的数据。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        pages = try container.decode([Page].self, forKey: .pages)
        lastOpenedPageID = try container.decodeIfPresent(UUID.self, forKey: .lastOpenedPageID)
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

    /// 打开笔记本；文件不存在时按给定名称创建只有一页的新文档并写入。
    func loadOrCreate(name: String, defaultTemplate: PaperTemplate) throws -> NotebookDocument {
        let exists = FileManager.default.fileExists(atPath: documentURL.path)
        if exists {
            let data = try Data(contentsOf: documentURL)
            return try JSONDecoder.library.decode(NotebookDocument.self, from: data)
        }
        let document = NotebookDocument(
            id: UUID(),
            name: name,
            pages: [Page(template: defaultTemplate)]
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

    func loadDrawing(pageID: UUID) -> PKDrawing {
        let url = drawingURL(pageID: pageID)
        guard let data = try? Data(contentsOf: url),
              let drawing = try? PKDrawing(data: data)
        else {
            return PKDrawing()
        }
        return drawing
    }

    func saveDrawing(_ drawing: PKDrawing, pageID: UUID) throws {
        try FileManager.default.createDirectory(at: pagesDirectory, withIntermediateDirectories: true)
        try drawing.dataRepresentation().write(to: drawingURL(pageID: pageID), options: .atomic)
    }

    /// 页面缩略图缓存目录。
    var thumbnailsDirectory: URL { directory.appendingPathComponent("thumbs", isDirectory: true) }

    /// 删除整本笔记本。
    func delete() throws {
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        try FileManager.default.removeItem(at: directory)
    }
}
