import Foundation
import Observation
import PDFKit

// MARK: - 纸张与封面

/// 页面纸张模板。
enum PaperTemplate: String, Codable, CaseIterable, Identifiable {
    case blank
    case lined
    case grid
    case dotted
    case cornell

    var id: String { rawValue }

    var title: String {
        switch self {
        case .blank: return "空白"
        case .lined: return "横线"
        case .grid: return "方格"
        case .dotted: return "点阵"
        case .cornell: return "康奈尔"
        }
    }

    var systemImage: String {
        switch self {
        case .blank: return "rectangle"
        case .lined: return "text.alignleft"
        case .grid: return "squareshape.split.3x3"
        case .dotted: return "circle.grid.3x3"
        case .cornell: return "rectangle.split.3x1"
        }
    }
}

/// 笔记本封面样式。
enum CoverStyle: String, Codable, CaseIterable, Identifiable {
    case forest
    case ocean
    case sunset
    case plum
    case slate
    case sand

    var id: String { rawValue }

    var title: String {
        switch self {
        case .forest: return "松林"
        case .ocean: return "海洋"
        case .sunset: return "落日"
        case .plum: return "梅子"
        case .slate: return "石板"
        case .sand: return "沙丘"
        }
    }
}

/// 书架排序方式。
enum LibrarySort: String, Codable, CaseIterable, Identifiable {
    case modified
    case created
    case name

    var id: String { rawValue }

    var title: String {
        switch self {
        case .modified: return "最近修改"
        case .created: return "创建时间"
        case .name: return "名称"
        }
    }

    var systemImage: String {
        switch self {
        case .modified: return "clock"
        case .created: return "calendar"
        case .name: return "textformat.abc"
        }
    }
}

// MARK: - 笔记本与文件夹

/// 笔记本元数据。
/// 页面内容（笔迹、元素）在后续功能中写入 pages/ 目录，这里只保留页面数量等摘要信息。
struct Notebook: Codable, Identifiable, Hashable {
    var id: UUID
    var name: String
    var cover: CoverStyle
    var paper: PaperTemplate
    var paperFormat: PaperFormat
    var createdAt: Date
    var modifiedAt: Date
    var isFavorite: Bool
    var pageCount: Int
    /// 所在文件夹；nil 表示书架根目录。
    var folderID: UUID?

    init(
        name: String,
        cover: CoverStyle = .forest,
        paper: PaperTemplate = .lined,
        paperFormat: PaperFormat = PaperFormat(),
        folderID: UUID? = nil,
        now: Date = Date()
    ) {
        self.id = UUID()
        self.name = name
        self.cover = cover
        self.paper = paper
        self.paperFormat = paperFormat
        self.createdAt = now
        self.modifiedAt = now
        self.isFavorite = false
        self.pageCount = 1
        self.folderID = folderID
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, cover, paper, paperFormat, createdAt, modifiedAt, isFavorite, pageCount, folderID
    }

    /// 手动解码：早期版本没有 folderID 字段，缺失时按根目录处理。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        cover = try container.decode(CoverStyle.self, forKey: .cover)
        paper = try container.decode(PaperTemplate.self, forKey: .paper)
        paperFormat = try container.decodeIfPresent(PaperFormat.self, forKey: .paperFormat) ?? PaperFormat()
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        modifiedAt = try container.decode(Date.self, forKey: .modifiedAt)
        isFavorite = try container.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        pageCount = try container.decodeIfPresent(Int.self, forKey: .pageCount) ?? 1
        folderID = try container.decodeIfPresent(UUID.self, forKey: .folderID)
    }
}

/// 文件夹元数据。支持嵌套，parentID 为 nil 时位于书架根目录。
struct Folder: Codable, Identifiable, Hashable {
    var id: UUID
    var name: String
    var parentID: UUID?
    var createdAt: Date
    var modifiedAt: Date

    init(name: String, parentID: UUID? = nil, now: Date = Date()) {
        self.id = UUID()
        self.name = name
        self.parentID = parentID
        self.createdAt = now
        self.modifiedAt = now
    }
}

// MARK: - 存储

/// 书架快照。version 用于以后的数据迁移。
struct LibrarySnapshot: Codable {
    var version: Int
    var notebooks: [Notebook]
    var folders: [Folder]
    var trash: [TrashedNotebook]
    var sort: LibrarySort

    init(
        version: Int = LibraryStore.currentVersion,
        notebooks: [Notebook] = [],
        folders: [Folder] = [],
        trash: [TrashedNotebook] = [],
        sort: LibrarySort = .modified
    ) {
        self.version = version
        self.notebooks = notebooks
        self.folders = folders
        self.trash = trash
        self.sort = sort
    }

    private enum CodingKeys: String, CodingKey {
        case version, notebooks, folders, trash, sort
    }

    /// 手动解码：早期快照没有 folders / sort 字段。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        notebooks = try container.decodeIfPresent([Notebook].self, forKey: .notebooks) ?? []
        folders = try container.decodeIfPresent([Folder].self, forKey: .folders) ?? []
        trash = try container.decodeIfPresent([TrashedNotebook].self, forKey: .trash) ?? []
        sort = try container.decodeIfPresent(LibrarySort.self, forKey: .sort) ?? .modified
    }
}

/// 「最近删除」中的笔记本：保留原笔记本与删除时间，以便恢复或展示剩余天数。
struct TrashedNotebook: Codable, Identifiable, Hashable {
    var notebook: Notebook
    var deletedAt: Date

    var id: UUID { notebook.id }
}

/// 内容搜索命中：笔记本、所在路径，以及命中的页与片段。
struct NotebookContentResult: Identifiable, Hashable {
    var notebook: Notebook
    var folderPath: [Folder]
    var hits: [NotebookTextIndex.Entry]

    var id: UUID { notebook.id }

    var folderPathText: String {
        folderPath.isEmpty ? "书架" : folderPath.map(\.name).joined(separator: " / ")
    }
}

/// 名称搜索的命中项：笔记本本身，以及它所在的文件夹路径（从根目录到该文件夹）。
struct NotebookSearchResult: Identifiable, Hashable {
    var notebook: Notebook
    var folderPath: [Folder]

    var id: UUID { notebook.id }

    /// 面包屑文本；位于书架根目录时显示“书架”。
    var folderPathText: String {
        folderPath.isEmpty ? "书架" : folderPath.map(\.name).joined(separator: " / ")
    }
}

/// 负责读写 Documents/library.json。
struct LibraryStore {
    static let currentVersion = 2

    var fileURL: URL

    static var live: LibraryStore {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return LibraryStore(fileURL: documents.appendingPathComponent("library.json"))
    }

    func load() throws -> LibrarySnapshot {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return LibrarySnapshot()
        }
        let data = try Data(contentsOf: fileURL)
        return try JSONDecoder.library.decode(LibrarySnapshot.self, from: data)
    }

    func save(_ snapshot: LibrarySnapshot) throws {
        let data = try JSONEncoder.library.encode(snapshot)
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: fileURL, options: .atomic)
    }

    func reset() throws {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        try FileManager.default.removeItem(at: fileURL)
    }
}

extension JSONEncoder {
    static var library: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
}

extension JSONDecoder {
    static var library: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

// MARK: - 模型

/// 书架模型。所有修改都会立即写盘。
@Observable
final class LibraryModel {
    /// 最近删除保留天数。
    static let trashRetentionDays = 30

    private(set) var notebooks: [Notebook] = []
    private(set) var folders: [Folder] = []
    private(set) var trash: [TrashedNotebook] = []
    private(set) var sort: LibrarySort = .modified
    private(set) var lastError: String?
    private var contentSearchRevision = 0

    @ObservationIgnored private let store: LibraryStore

    init(store: LibraryStore = .live, resetOnLaunch: Bool = false,
         seedPerformancePages: Int = 0, seedPerformancePDFPages: Int = 0) {
        self.store = store
        if resetOnLaunch {
            try? store.reset()
        }
        if seedPerformancePages > 0 {
            notebooks = [PerformanceFixture.makeNotebook(pageCount: seedPerformancePages)]
            persist()
        }
        load()
        if seedPerformancePDFPages > 0 {
            seedPerformancePDF(pageCount: seedPerformancePDFPages)
        }
    }

    /// UI 压测入口：生成一份真实多页矢量 PDF，再走与“文件”导入相同的 `importPDF` 路径。
    private func seedPerformancePDF(pageCount: Int) {
        guard let url = try? PerformanceFixture.makePDFFile(pageCount: pageCount) else { return }
        defer { try? FileManager.default.removeItem(at: url) }
        _ = importPDF(from: url)
    }

    func load() {
        do {
            let snapshot = try store.load()
            notebooks = snapshot.notebooks
            folders = snapshot.folders
            sort = snapshot.sort
            trash = Self.purgeExpired(snapshot.trash)
            lastError = nil
        } catch {
            notebooks = []
            folders = []
            trash = []
            lastError = "无法读取书架数据：\(error.localizedDescription)"
        }
    }

    /// 过滤掉超过保留期的条目。
    private static func purgeExpired(_ items: [TrashedNotebook], now: Date = Date()) -> [TrashedNotebook] {
        let limit = now.addingTimeInterval(-Double(trashRetentionDays) * 86_400)
        return items.filter { $0.deletedAt > limit }
    }

    // MARK: 查询

    /// 指定文件夹（nil 为根目录）下的笔记本，按当前排序方式排列。
    func notebooks(in folderID: UUID?) -> [Notebook] {
        let items = notebooks.filter { $0.folderID == folderID }
        return Self.sorted(items, by: sort)
    }

    /// 指定文件夹（nil 为根目录）下的子文件夹。
    func subfolders(in folderID: UUID?) -> [Folder] {
        folders
            .filter { $0.parentID == folderID }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// 收藏的笔记本。
    var favorites: [Notebook] {
        Self.sorted(notebooks.filter(\.isFavorite), by: sort)
    }

    /// 按名称搜索全部笔记本，跨文件夹并忽略收藏状态。
    /// 匹配忽略大小写、全半角与音标差异；结果按当前排序方式排列。
    /// 空查询返回空数组，调用方据此回到普通书架。
    func searchNotebooks(matching query: String) -> [NotebookSearchResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let matched = notebooks.filter { Self.name($0.name, contains: trimmed) }
        return Self.sorted(matched, by: sort).map { notebook in
            NotebookSearchResult(
                notebook: notebook,
                folderPath: path(to: notebook.folderID)
            )
        }
    }

    /// 按内容搜索：文本框文字、PDF 文字与手写 OCR 索引。
    ///
    /// 命中页会对照当前 `notebook.json` 校验：页面被删除后不再返回，排序后的页码
    /// 以当前文档顺序为准，避免打开已删除页或显示旧页码。
    func searchContent(matching query: String) -> [NotebookContentResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        _ = contentSearchRevision
        return Self.sorted(notebooks, by: sort).compactMap { notebook in
            guard let index = NotebookTextIndexStore.load(notebook.id) else { return nil }
            let hits = index.entries.filter {
                $0.text.localizedCaseInsensitiveContains(trimmed)
            }
            guard !hits.isEmpty else { return nil }
            let currentHits = Self.currentHits(
                hits,
                query: trimmed,
                index: index,
                notebookID: notebook.id
            )
            guard !currentHits.isEmpty else { return nil }
            return NotebookContentResult(
                notebook: notebook,
                folderPath: path(to: notebook.folderID),
                hits: currentHits
            )
        }
    }

    /// 让已经打开的书架搜索及时读取后台更新后的索引。
    func contentIndexDidUpdate() {
        contentSearchRevision &+= 1
    }

    /// 用当前页面顺序校正索引命中；页面已删除时丢弃该条，仅手写命中且笔迹
    /// 已变化（尚未完成重认）时也不再返回旧词。文字命中不受笔迹变化影响。
    private static func currentHits(
        _ hits: [NotebookTextIndex.Entry],
        query: String,
        index: NotebookTextIndex,
        notebookID: UUID
    ) -> [NotebookTextIndex.Entry] {
        let store = NotebookStore(notebookID: notebookID)
        let url = store.directory.appendingPathComponent("notebook.json")
        guard let data = try? Data(contentsOf: url),
              let document = try? JSONDecoder.library.decode(NotebookDocument.self, from: data)
        else { return hits }
        var pageNumberByID: [UUID: Int] = [:]
        for (pageIndex, page) in document.pages.enumerated() {
            pageNumberByID[page.id] = pageIndex + 1
        }
        let statesByPage = Dictionary((index.pages ?? []).map { ($0.pageID, $0) },
                                      uniquingKeysWith: { first, _ in first })
        var seenPageIDs: Set<UUID> = []
        return hits.compactMap { hit in
            guard let pageNumber = pageNumberByID[hit.pageID],
                  !seenPageIDs.contains(hit.pageID),
                  NotebookTextIndexStore.entryIsCurrent(statesByPage[hit.pageID], query: query, loadDrawing: {
                      store.loadDrawing(pageID: hit.pageID)
                  }) else { return nil }
            seenPageIDs.insert(hit.pageID)
            var updated = hit
            updated.pageNumber = pageNumber
            return updated
        }.sorted { $0.pageNumber < $1.pageNumber }
    }

    /// `searchContent` 的简写，语义更贴近“内容搜索”。
    func contentSearch(query: String) -> [NotebookContentResult] {
        searchContent(matching: query)
    }

    private static func name(_ name: String, contains query: String) -> Bool {
        name.range(
            of: query,
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: .current
        ) != nil
    }

    /// 编辑器返回后重新读取笔记本目录里的页面数。
    func refreshFromDisk() {
        var changed = false
        for index in notebooks.indices {
            let store = NotebookStore(notebookID: notebooks[index].id)
            let url = store.directory.appendingPathComponent("notebook.json")
            guard let data = try? Data(contentsOf: url),
                  let document = try? JSONDecoder.library.decode(NotebookDocument.self, from: data)
            else { continue }
            if notebooks[index].pageCount != document.pages.count {
                notebooks[index].pageCount = document.pages.count
                changed = true
            }
        }
        if changed { persist() }
    }

    func folder(id: UUID) -> Folder? {
        folders.first { $0.id == id }
    }

    /// 从根目录到指定文件夹的路径，用于面包屑。
    func path(to folderID: UUID?) -> [Folder] {
        var result: [Folder] = []
        var current = folderID
        var guardCount = 0
        while let id = current, guardCount < 64, let folder = folder(id: id) {
            result.insert(folder, at: 0)
            current = folder.parentID
            guardCount += 1
        }
        return result
    }

    private static func sorted(_ items: [Notebook], by sort: LibrarySort) -> [Notebook] {
        switch sort {
        case .modified:
            return items.sorted { $0.modifiedAt > $1.modifiedAt }
        case .created:
            return items.sorted { $0.createdAt > $1.createdAt }
        case .name:
            return items.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }

    // MARK: 修改

    func setSort(_ newSort: LibrarySort) {
        guard newSort != sort else { return }
        sort = newSort
        persist()
    }

    @discardableResult
    func createNotebook(
        name: String,
        cover: CoverStyle,
        paper: PaperTemplate,
        paperFormat: PaperFormat = PaperFormat(),
        folderID: UUID? = nil
    ) -> Notebook {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let notebook = Notebook(
            name: trimmed.isEmpty ? "未命名笔记本" : trimmed,
            cover: cover,
            paper: paper,
            paperFormat: paperFormat,
            folderID: folderID
        )
        notebooks.insert(notebook, at: 0)
        persist()
        return notebook
    }

    @discardableResult
    func createFolder(name: String, parentID: UUID? = nil) -> Folder? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let folder = Folder(name: trimmed, parentID: parentID)
        folders.append(folder)
        persist()
        return folder
    }

    /// 复制笔记本，名称后缀“ 副本”，放在与原笔记本相同的文件夹。
    @discardableResult
    func copyNotebook(id: UUID) -> Notebook? {
        guard let original = notebooks.first(where: { $0.id == id }) else { return nil }
        var copy = original
        copy.id = UUID()
        copy.name = "\(original.name) 副本"
        copy.createdAt = Date()
        copy.modifiedAt = copy.createdAt
        copy.isFavorite = false
        if let index = notebooks.firstIndex(where: { $0.id == id }) {
            notebooks.insert(copy, at: index)
        } else {
            notebooks.insert(copy, at: 0)
        }
        copyNotebookData(from: original.id, to: copy.id)
        persist()
        return copy
    }

    /// 复制笔记本的数据目录（页面与笔迹）。失败不影响元数据复制。
    private func copyNotebookData(from sourceID: UUID, to destinationID: UUID) {
        let source = NotebookStore.directory(for: sourceID)
        let destination = NotebookStore.directory(for: destinationID)
        guard FileManager.default.fileExists(atPath: source.path) else {
            // 尚未打开过的笔记本没有目录，新建一个空文档即可。
            return
        }
        try? FileManager.default.copyItem(at: source, to: destination)
        let store = NotebookStore(directory: destination)
        guard let data = try? Data(contentsOf: destination.appendingPathComponent("notebook.json")),
              var document = try? JSONDecoder.library.decode(NotebookDocument.self, from: data)
        else { return }
        document.id = destinationID
        document.lastOpenedPageID = nil
        try? store.save(document)
    }

    /// 从「文件」或其他应用导入 PDF，生成一本新的 PDF 笔记本。
    ///
    /// - 支持从系统文件选择器 / “共享”传入的安全作用域 URL。
    /// - 原 PDF 复制到 `assets/<assetID>.pdf`，页面只保存引用。
    /// - 校验失败（损坏、0 页）时不留下半成品笔记本。
    @discardableResult
    func importPDF(from url: URL, folderID: UUID? = nil) -> Notebook? {
        let rawName = url.deletingPathExtension().lastPathComponent
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let name = rawName.isEmpty ? "PDF 文档" : rawName
        let assetID = UUID()

        var notebook = Notebook(
            name: name,
            cover: .slate,
            paper: .blank,
            paperFormat: PaperFormat(size: .a4, color: .white),
            folderID: folderID
        )
        let store = NotebookStore(notebookID: notebook.id)
        do {
            let pages = try PDFImporter.importPDF(
                from: url,
                notebookID: notebook.id,
                assetID: assetID
            )
            guard let firstSource = pages.first?.pdfSource else {
                throw PDFImportError.empty
            }
            if firstSource.pageWidth > firstSource.pageHeight {
                notebook.paperFormat = PaperFormat(size: .landscapeA4, color: .white)
            }
            notebook.pageCount = pages.count
            let document = NotebookDocument(id: notebook.id, name: notebook.name, pages: pages)
            try store.save(document)
            // 快速建立文本框 + PDF 文字索引，让书架搜索在导入后立即可用；
            // 手写 OCR 仍由编辑器退出时的完整索引补上。
            NotebookTextIndexStore.buildTextOnlyAndSave(
                notebookID: notebook.id,
                document: document,
                pdfURL: store.pdfURL(assetID:)
            )
            notebooks.insert(notebook, at: 0)
            persist()
            return notebook
        } catch {
            try? store.delete()
            lastError = (error as? LocalizedError)?.errorDescription
                ?? "无法导入 PDF：\(error.localizedDescription)"
            return nil
        }
    }

    /// 从「文件」导入 `.inkleaf` 目录（或包含它的目录）。
    /// 若选中的是 PDF 文件，则走 `importPDF` 生成 PDF 笔记本。
    /// 复制整份页面数据（含笔迹、文本、图片资源），并为导入的笔记本分配新 ID。
    @discardableResult
    func importNotebook(from url: URL, folderID: UUID? = nil) -> Notebook? {
        if url.pathExtension.lowercased() == "pdf" {
            return importPDF(from: url, folderID: folderID)
        }

        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }

        var source = url
        if url.pathExtension != "inkleaf" {
            let children = (try? FileManager.default.contentsOfDirectory(
                at: url, includingPropertiesForKeys: nil
            )) ?? []
            guard let directory = children.first(where: { $0.pathExtension == "inkleaf" }) else {
                return nil
            }
            source = directory
        }

        guard let data = try? Data(contentsOf: source.appendingPathComponent("notebook.json")),
              var document = try? JSONDecoder.library.decode(NotebookDocument.self, from: data)
        else { return nil }

        let newID = UUID()
        let destination = NotebookStore.directory(for: newID)
        try? FileManager.default.createDirectory(
            at: destination.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? FileManager.default.removeItem(at: destination)
        guard (try? FileManager.default.copyItem(at: source, to: destination)) != nil else {
            return nil
        }

        document.id = newID
        document.lastOpenedPageID = nil
        try? NotebookStore(directory: destination).save(document)

        var notebook = Notebook(
            name: document.name,
            cover: .forest,
            paper: document.pages.first?.template ?? .lined,
            folderID: folderID
        )
        notebook.id = newID
        notebook.pageCount = document.pages.count
        notebooks.insert(notebook, at: 0)
        persist()
        return notebook
    }

    /// 重命名笔记本。重名允许存在，因为 id 才是唯一标识。
    func rename(id: UUID, to newName: String) {
        guard let index = notebooks.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != notebooks[index].name else { return }
        notebooks[index].name = trimmed
        notebooks[index].modifiedAt = Date()
        persist()
    }

    /// 修改笔记本封面。
    func changeCover(id: UUID, to cover: CoverStyle) {
        guard let index = notebooks.firstIndex(where: { $0.id == id }) else { return }
        guard notebooks[index].cover != cover else { return }
        notebooks[index].cover = cover
        notebooks[index].modifiedAt = Date()
        persist()
    }

    func toggleFavorite(id: UUID) {
        guard let index = notebooks.firstIndex(where: { $0.id == id }) else { return }
        notebooks[index].isFavorite.toggle()
        notebooks[index].modifiedAt = Date()
        persist()
    }

    /// 把笔记本移动到指定文件夹（nil 为根目录）。
    func move(id: UUID, to folderID: UUID?) {
        guard let index = notebooks.firstIndex(where: { $0.id == id }) else { return }
        guard notebooks[index].folderID != folderID else { return }
        notebooks[index].folderID = folderID
        notebooks[index].modifiedAt = Date()
        persist()
    }

    /// 把笔记本移入「最近删除」。
    func delete(id: UUID, now: Date = Date()) {
        guard let index = notebooks.firstIndex(where: { $0.id == id }) else { return }
        let notebook = notebooks.remove(at: index)
        // 数据目录暂时保留，恢复时可直接使用；永久删除时才清理。
        trash.insert(TrashedNotebook(notebook: notebook, deletedAt: now), at: 0)
        trash = Self.purgeExpired(trash, now: now)
        persist()
    }

    /// 从「最近删除」恢复到书架顶部。
    func restore(id: UUID) {
        guard let index = trash.firstIndex(where: { $0.id == id }) else { return }
        let item = trash.remove(at: index)
        notebooks.insert(item.notebook, at: 0)
        persist()
    }

    /// 永久删除。
    func permanentlyDelete(id: UUID) {
        guard let index = trash.firstIndex(where: { $0.id == id }) else { return }
        let id = trash[index].id
        trash.remove(at: index)
        try? NotebookStore(notebookID: id).delete()
        persist()
    }

    /// 清空「最近删除」。
    func emptyTrash() {
        guard !trash.isEmpty else { return }
        for item in trash {
            try? NotebookStore(notebookID: item.id).delete()
        }
        trash.removeAll()
        persist()
    }

    private func persist() {
        do {
            try store.save(
                LibrarySnapshot(
                    notebooks: notebooks,
                    folders: folders,
                    trash: trash,
                    sort: sort
                )
            )
            lastError = nil
        } catch {
            lastError = "保存失败：\(error.localizedDescription)"
        }
    }
}
