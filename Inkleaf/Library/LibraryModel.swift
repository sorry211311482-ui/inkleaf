import Foundation
import Observation
import PDFKit
import UIKit

// MARK: - 纸张、封面、品类与文件夹外观

enum PaperTemplateCategory: String, CaseIterable, Identifiable {
    case essentials
    case academic
    case planner
    case specialty

    var id: String { rawValue }

    var title: String {
        switch self {
        case .essentials: return "基本书写"
        case .academic: return "学术与数理"
        case .planner: return "计划与待办"
        case .specialty: return "闪卡与专业"
        }
    }
}

/// 页面纸张模板。
enum PaperTemplate: String, Codable, CaseIterable, Identifiable {
    case blank
    case dotted
    case grid
    case lined
    case ruledWide
    case cornell
    case twoColumn
    case legal
    case engineeringGrid
    case todo
    case weeklyPlanner
    case monthlyPlanner
    case flashcard
    case music

    var id: String { rawValue }

    var category: PaperTemplateCategory {
        switch self {
        case .blank, .dotted, .grid, .lined, .ruledWide:
            return .essentials
        case .cornell, .twoColumn, .legal, .engineeringGrid:
            return .academic
        case .todo, .weeklyPlanner, .monthlyPlanner:
            return .planner
        case .flashcard, .music:
            return .specialty
        }
    }

    var title: String {
        switch self {
        case .blank: return "空白"
        case .lined: return "横线"
        case .ruledWide: return "宽横线"
        case .grid: return "方格"
        case .dotted: return "点阵"
        case .cornell: return "康奈尔"
        case .twoColumn: return "双栏推导"
        case .legal: return "拍纸簿"
        case .engineeringGrid: return "工程坐标"
        case .todo: return "待办清单"
        case .weeklyPlanner: return "周计划"
        case .monthlyPlanner: return "月计划"
        case .flashcard: return "问答闪卡"
        case .music: return "五线谱"
        }
    }

    var systemImage: String {
        switch self {
        case .blank: return "rectangle"
        case .lined: return "text.alignleft"
        case .ruledWide: return "line.3.horizontal"
        case .grid: return "squareshape.split.3x3"
        case .dotted: return "circle.grid.3x3"
        case .cornell: return "rectangle.split.3x1"
        case .twoColumn: return "rectangle.split.2x1"
        case .legal: return "doc.plaintext"
        case .engineeringGrid: return "grid"
        case .todo: return "checklist"
        case .weeklyPlanner: return "calendar.day.timeline.left"
        case .monthlyPlanner: return "calendar"
        case .flashcard: return "rectangle.on.rectangle.angled"
        case .music: return "music.note.list"
        }
    }
}

enum CoverCategory: String, CaseIterable, Identifiable {
    case kraft
    case enclosed
    case bright
    case artistic

    var id: String { rawValue }

    var title: String {
        switch self {
        case .kraft: return "牛皮装订"
        case .enclosed: return "留白杂志"
        case .bright: return "亮色绑带"
        case .artistic: return "水彩与数理"
        }
    }
}

/// 笔记本封面样式（兼容早期 6 种枚举并扩充至 4 大系列 21 款）。
enum CoverStyle: String, Codable, CaseIterable, Identifiable {
    // 牛皮装订系列（复刻 GoodNotes 经典牛皮纸）
    case kraftClassic
    case kraftBlue
    case kraftSage
    case kraftRose
    case kraftCharcoal
    // 留白杂志系列（含既有 6 款名称兼容）
    case forest
    case ocean
    case sunset
    case plum
    case slate
    case sand
    case enclosedTeal
    case enclosedNavy
    // 亮色松紧绑带手账系列
    case brightSky
    case brightLemon
    case brightCoral
    case brightMint
    // 水彩艺术与数理几何系列
    case watercolorBrush
    case goldSand
    case mathBlueprint
    case geometricWave

    var id: String { rawValue }

    var category: CoverCategory {
        switch self {
        case .kraftClassic, .kraftBlue, .kraftSage, .kraftRose, .kraftCharcoal:
            return .kraft
        case .forest, .ocean, .sunset, .plum, .slate, .sand, .enclosedTeal, .enclosedNavy:
            return .enclosed
        case .brightSky, .brightLemon, .brightCoral, .brightMint:
            return .bright
        case .watercolorBrush, .goldSand, .mathBlueprint, .geometricWave:
            return .artistic
        }
    }

    var title: String {
        switch self {
        case .kraftClassic: return "经典牛皮"
        case .kraftBlue: return "晴空牛皮"
        case .kraftSage: return "青苔牛皮"
        case .kraftRose: return "烟粉牛皮"
        case .kraftCharcoal: return "墨黑牛皮"
        case .forest: return "松林"
        case .ocean: return "海洋"
        case .sunset: return "落日"
        case .plum: return "梅子"
        case .slate: return "石板"
        case .sand: return "沙丘"
        case .enclosedTeal: return "留白青黛"
        case .enclosedNavy: return "留白藏青"
        case .brightSky: return "天青绑带"
        case .brightLemon: return "奶黄绑带"
        case .brightCoral: return "珊瑚绑带"
        case .brightMint: return "薄荷绑带"
        case .watercolorBrush: return "彩色画刷"
        case .goldSand: return "粉金流沙"
        case .mathBlueprint: return "数理蓝图"
        case .geometricWave: return "几何波浪"
        }
    }
}

/// 文稿品类：标准笔记本、QuickNote 速记、无限白板、学习闪卡组。
enum NotebookKind: String, Codable, CaseIterable, Identifiable {
    case notebook
    case quickNote
    case whiteboard
    case flashcards

    var id: String { rawValue }

    var badgeTitle: String? {
        switch self {
        case .notebook: return nil
        case .quickNote: return "速记"
        case .whiteboard: return "白板"
        case .flashcards: return "闪卡"
        }
    }

    var badgeIcon: String? {
        switch self {
        case .notebook: return nil
        case .quickNote: return "bolt.fill"
        case .whiteboard: return "infinity"
        case .flashcards: return "rectangle.stack.fill"
        }
    }
}

/// 文件夹主题颜色。
enum FolderColor: String, Codable, CaseIterable, Identifiable {
    case sky
    case indigo
    case teal
    case emerald
    case amber
    case coral
    case rose
    case purple
    case brown
    case slate

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sky: return "天空蓝"
        case .indigo: return "靛青"
        case .teal: return "青黛"
        case .emerald: return "翠竹绿"
        case .amber: return "琥珀橙"
        case .coral: return "珊瑚红"
        case .rose: return "玫瑰粉"
        case .purple: return "紫罗兰"
        case .brown: return "胡桃棕"
        case .slate: return "石墨灰"
        }
    }
}

/// 文件夹学科与场景图标。
enum FolderIcon: String, Codable, CaseIterable, Identifiable {
    case none
    case mathSum
    case function
    case book
    case paper
    case code
    case graduation
    case lab
    case star
    case lightbulb
    case calendar
    case archive

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: return "纯色"
        case .mathSum: return "代数求和"
        case .function: return "数学分析"
        case .book: return "教材"
        case .paper: return "论文"
        case .code: return "代码算法"
        case .graduation: return "课程讲义"
        case .lab: return "实验推导"
        case .star: return "核心重点"
        case .lightbulb: return "灵感草稿"
        case .calendar: return "学期计划"
        case .archive: return "归档资料"
        }
    }

    var systemImage: String? {
        switch self {
        case .none: return nil
        case .mathSum: return "sum"
        case .function: return "function"
        case .book: return "book.closed.fill"
        case .paper: return "doc.text.fill"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .graduation: return "graduationcap.fill"
        case .lab: return "flask.fill"
        case .star: return "star.fill"
        case .lightbulb: return "lightbulb.fill"
        case .calendar: return "calendar"
        case .archive: return "archivebox.fill"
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
    var kind: NotebookKind
    var hasCoverPage: Bool
    var customCoverAssetID: UUID?
    var createdAt: Date
    var modifiedAt: Date
    var isFavorite: Bool
    var pageCount: Int
    /// 所在文件夹；nil 表示书架根目录。
    var folderID: UUID?
    /// 网页导入来源 URL（普通笔记本为 nil）。
    var sourceURL: URL?
    /// 网页导入时间（普通笔记本为 nil）。
    var importedAt: Date?

    init(
        name: String,
        cover: CoverStyle = .forest,
        paper: PaperTemplate = .lined,
        paperFormat: PaperFormat = PaperFormat(),
        kind: NotebookKind = .notebook,
        hasCoverPage: Bool = false,
        customCoverAssetID: UUID? = nil,
        folderID: UUID? = nil,
        sourceURL: URL? = nil,
        importedAt: Date? = nil,
        now: Date = Date()
    ) {
        self.id = UUID()
        self.name = name
        self.cover = cover
        self.paper = paper
        self.paperFormat = paperFormat
        self.kind = kind
        self.hasCoverPage = hasCoverPage
        self.customCoverAssetID = customCoverAssetID
        self.createdAt = now
        self.modifiedAt = now
        self.isFavorite = false
        self.pageCount = hasCoverPage ? 2 : 1
        self.folderID = folderID
        self.sourceURL = sourceURL
        self.importedAt = importedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, cover, paper, paperFormat, kind, hasCoverPage, customCoverAssetID,
             createdAt, modifiedAt, isFavorite, pageCount, folderID, sourceURL, importedAt
    }

    /// 手动解码：早期版本缺失新字段时平滑回退。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        cover = (try? container.decode(CoverStyle.self, forKey: .cover)) ?? .forest
        paper = (try? container.decode(PaperTemplate.self, forKey: .paper)) ?? .lined
        paperFormat = try container.decodeIfPresent(PaperFormat.self, forKey: .paperFormat) ?? PaperFormat()
        kind = (try? container.decodeIfPresent(NotebookKind.self, forKey: .kind)) ?? .notebook
        hasCoverPage = try container.decodeIfPresent(Bool.self, forKey: .hasCoverPage) ?? false
        customCoverAssetID = try container.decodeIfPresent(UUID.self, forKey: .customCoverAssetID)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        modifiedAt = try container.decode(Date.self, forKey: .modifiedAt)
        isFavorite = try container.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        pageCount = try container.decodeIfPresent(Int.self, forKey: .pageCount) ?? 1
        folderID = try container.decodeIfPresent(UUID.self, forKey: .folderID)
        sourceURL = try container.decodeIfPresent(URL.self, forKey: .sourceURL)
        importedAt = try container.decodeIfPresent(Date.self, forKey: .importedAt)
    }
}

/// 文件夹元数据。支持嵌套，parentID 为 nil 时位于书架根目录。
struct Folder: Codable, Identifiable, Hashable {
    var id: UUID
    var name: String
    var parentID: UUID?
    var color: FolderColor
    var icon: FolderIcon
    var createdAt: Date
    var modifiedAt: Date

    init(
        name: String,
        parentID: UUID? = nil,
        color: FolderColor = .sky,
        icon: FolderIcon = .none,
        now: Date = Date()
    ) {
        self.id = UUID()
        self.name = name
        self.parentID = parentID
        self.color = color
        self.icon = icon
        self.createdAt = now
        self.modifiedAt = now
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, parentID, color, icon, createdAt, modifiedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        parentID = try container.decodeIfPresent(UUID.self, forKey: .parentID)
        color = (try? container.decodeIfPresent(FolderColor.self, forKey: .color)) ?? .sky
        icon = (try? container.decodeIfPresent(FolderIcon.self, forKey: .icon)) ?? .none
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        modifiedAt = try container.decode(Date.self, forKey: .modifiedAt)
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
        guard let notebook = importPDF(from: url), PerformanceProbe.seededMarginNoteCount > 0 else { return }
        do {
            try PerformanceFixture.seedMarginNotes(count: PerformanceProbe.seededMarginNoteCount, in: notebook)
        } catch {
            lastError = "生成批注测试数据失败，\(error.localizedDescription)"
        }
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
        folderID: UUID? = nil,
        hasCoverPage: Bool = false,
        customCoverData: Data? = nil,
        kind: NotebookKind = .notebook,
        initialInnerPageCount: Int = 1
    ) -> Notebook {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let defaultName: String = switch kind {
        case .notebook: "未命名笔记本"
        case .quickNote: "速记草稿"
        case .whiteboard: "未命名白板"
        case .flashcards: "未命名闪卡组"
        }
        var notebook = Notebook(
            name: trimmed.isEmpty ? defaultName : trimmed,
            cover: cover,
            paper: paper,
            paperFormat: paperFormat,
            kind: kind,
            hasCoverPage: hasCoverPage,
            folderID: folderID
        )
        let innerCount = max(1, initialInnerPageCount)
        if hasCoverPage || customCoverData != nil || innerCount > 1 {
            let store = NotebookStore(notebookID: notebook.id)
            var customAssetID: UUID? = nil
            if let customCoverData, !customCoverData.isEmpty {
                let assetID = UUID()
                if (try? store.saveImage(customCoverData, assetID: assetID)) != nil {
                    customAssetID = assetID
                    notebook.customCoverAssetID = assetID
                }
            }
            var pages: [Page] = []
            if hasCoverPage {
                pages.append(
                    Page(
                        template: .blank,
                        paperFormat: paperFormat,
                        coverStyle: customAssetID == nil ? cover : nil,
                        customCoverAssetID: customAssetID,
                        title: "封面"
                    )
                )
            }
            let innerPages = (0..<innerCount).map { idx -> Page in
                Page(
                    template: paper,
                    paperFormat: paperFormat,
                    title: kind == .flashcards ? "卡片 \(idx + 1)" : nil
                )
            }
            pages.append(contentsOf: innerPages)
            notebook.pageCount = pages.count
            let document = NotebookDocument(
                id: notebook.id,
                name: notebook.name,
                pages: pages,
                lastOpenedPageID: innerPages.first?.id ?? pages.first?.id
            )
            try? store.save(document)
        }
        notebooks.insert(notebook, at: 0)
        persist()
        return notebook
    }

    /// QuickNote 秒开草稿：免弹窗按偏好规格（默认横向 A4 + 护眼米黄 + 方格纸）直接创建。
    @discardableResult
    func createQuickNote(folderID: UUID? = nil) -> Notebook {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HH:mm"
        let title = "速记 · \(formatter.string(from: Date()))"
        let savedPaper = UserDefaults.standard.string(forKey: "newNotebook.lastPaper")
            .flatMap(PaperTemplate.init(rawValue:)) ?? .grid
        let savedColor = UserDefaults.standard.string(forKey: "newNotebook.lastColor")
            .flatMap(PaperColor.init(rawValue:)) ?? .cream
        let savedSize = UserDefaults.standard.string(forKey: "newNotebook.lastSize")
            .flatMap(PaperSize.init(rawValue:)) ?? .landscapeA4
        let effectiveSize = (savedSize == .whiteboard || savedSize == .roll) ? .landscapeA4 : savedSize
        return createNotebook(
            name: title,
            cover: .kraftClassic,
            paper: savedPaper,
            paperFormat: PaperFormat(size: effectiveSize, color: savedColor),
            folderID: folderID,
            hasCoverPage: false,
            kind: .quickNote
        )
    }

    /// 创建无限白板：宽幅大画布，支持 25%–400% 自由缩放平移与点阵/方格/坐标底纹。
    @discardableResult
    func createWhiteboard(
        name: String,
        template: PaperTemplate = .dotted,
        color: PaperColor = .white,
        folderID: UUID? = nil
    ) -> Notebook {
        createNotebook(
            name: name,
            cover: .mathBlueprint,
            paper: template,
            paperFormat: PaperFormat(size: .whiteboard, color: color),
            folderID: folderID,
            hasCoverPage: false,
            kind: .whiteboard
        )
    }

    /// 创建学习闪卡组：每页为「问题 / 答案」双区闪卡，支持在编辑器内一键开启遮盖自测。
    @discardableResult
    func createStudySet(
        name: String,
        cover: CoverStyle = .brightSky,
        color: PaperColor = .cream,
        cardCount: Int = 5,
        folderID: UUID? = nil
    ) -> Notebook {
        createNotebook(
            name: name,
            cover: cover,
            paper: .flashcard,
            paperFormat: PaperFormat(size: .landscapeB5, color: color),
            folderID: folderID,
            hasCoverPage: false,
            kind: .flashcards,
            initialInnerPageCount: max(1, cardCount)
        )
    }

    /// 将扫描仪或相册多选的图片序列合成为高清多页可批注笔记本。
    @discardableResult
    func createNotebookFromImages(
        _ images: [UIImage],
        name: String,
        folderID: UUID? = nil
    ) -> Notebook? {
        guard !images.isEmpty else { return nil }
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("inkleaf-scan-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let pdfData = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842)).pdfData { ctx in
            for image in images {
                let rawW = max(1, image.size.width)
                let rawH = max(1, image.size.height)
                let maxEdge: CGFloat = 1400
                let factor = min(1.0, maxEdge / max(rawW, rawH))
                let pageRect = CGRect(
                    x: 0,
                    y: 0,
                    width: max(200, round(rawW * factor)),
                    height: max(200, round(rawH * factor))
                )
                ctx.beginPage(withBounds: pageRect, pageInfo: [:])
                UIColor.white.setFill()
                ctx.cgContext.fill(pageRect)
                image.draw(in: pageRect)
            }
        }

        do {
            try pdfData.write(to: tempURL, options: .atomic)
            return importPDF(from: tempURL, preferredName: name, folderID: folderID)
        } catch {
            lastError = "无法从图像创建笔记本：\(error.localizedDescription)"
            return nil
        }
    }

    @discardableResult
    func createFolder(
        name: String,
        parentID: UUID? = nil,
        color: FolderColor = .sky,
        icon: FolderIcon = .none
    ) -> Folder? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let folder = Folder(name: trimmed, parentID: parentID, color: color, icon: icon)
        folders.append(folder)
        persist()
        return folder
    }

    func updateFolder(id: UUID, name: String, color: FolderColor, icon: FolderIcon) {
        guard let index = folders.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            folders[index].name = trimmed
        }
        folders[index].color = color
        folders[index].icon = icon
        folders[index].modifiedAt = Date()
        persist()
    }

    func deleteFolder(id: UUID, now: Date = Date()) {
        guard let target = folder(id: id) else { return }
        // 子文件夹上移到被删文件夹的父级，内部笔记本移入最近删除，避免产生孤儿节点。
        for idx in folders.indices where folders[idx].parentID == id {
            folders[idx].parentID = target.parentID
        }
        let childNotebookIDs = notebooks.filter { $0.folderID == id }.map(\.id)
        for nbID in childNotebookIDs {
            delete(id: nbID, now: now)
        }
        folders.removeAll { $0.id == id }
        persist()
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
    func importPDF(from url: URL, preferredName: String? = nil, folderID: UUID? = nil) -> Notebook? {
        let rawName = (preferredName ?? url.deletingPathExtension().lastPathComponent)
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

    /// 导入网页渲染出的矢量 PDF（#156/#157）：复用 PDFImporter + 全文索引，写入来源元数据。
    ///
    /// - 校验失败（损坏、0 页）时不留下半成品笔记本。
    @discardableResult
    func importWebPDF(
        from url: URL,
        title: String,
        sourceURL: URL,
        importedAt: Date = Date(),
        paperColor: PaperColor = .white,
        folderID: UUID? = nil
    ) -> Notebook? {
        let rawName = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = rawName.isEmpty ? "网页导入" : rawName
        let assetID = UUID()

        var notebook = Notebook(
            name: name,
            cover: .slate,
            paper: .blank,
            paperFormat: PaperFormat(size: .a4, color: paperColor),
            folderID: folderID,
            sourceURL: sourceURL,
            importedAt: importedAt
        )
        let store = NotebookStore(notebookID: notebook.id)
        do {
            let pages = try PDFImporter.importPDF(
                from: url,
                notebookID: notebook.id,
                assetID: assetID
            )
            guard !pages.isEmpty else { throw PDFImportError.empty }
            // Web PDF 可能是连续长卷（自定义宽高比），保留导入页自身尺寸但保留所选底色。
            notebook.pageCount = pages.count
            if let first = pages.first {
                notebook.paperFormat = PaperFormat(size: first.paperFormat.size, color: paperColor)
            }
            let document = NotebookDocument(
                id: notebook.id,
                name: notebook.name,
                pages: pages,
                sourceURL: sourceURL,
                importedAt: importedAt
            )
            try store.save(document)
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
                ?? "无法导入网页 PDF：\(error.localizedDescription)"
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

    /// 修改笔记本封面（含可选相册自选图封面，并同步更新真封面页的第 1 页）。
    func changeCover(id: UUID, to cover: CoverStyle, customCoverData: Data? = nil) {
        guard let index = notebooks.firstIndex(where: { $0.id == id }) else { return }
        let store = NotebookStore(notebookID: id)
        var newCustomAssetID: UUID? = nil
        if let customCoverData, !customCoverData.isEmpty {
            let assetID = UUID()
            if (try? store.saveImage(customCoverData, assetID: assetID)) != nil {
                newCustomAssetID = assetID
            }
        }
        guard notebooks[index].cover != cover || newCustomAssetID != nil || notebooks[index].customCoverAssetID != nil else { return }
        notebooks[index].cover = cover
        notebooks[index].customCoverAssetID = newCustomAssetID
        notebooks[index].modifiedAt = Date()

        // 若该笔记本启用了真封面页模式，同步更新文档第 1 页封面样式。
        let docURL = store.directory.appendingPathComponent("notebook.json")
        if let data = try? Data(contentsOf: docURL),
           var document = try? JSONDecoder.library.decode(NotebookDocument.self, from: data),
           let first = document.pages.first, first.isCoverPage {
            document.pages[0].coverStyle = newCustomAssetID == nil ? cover : nil
            document.pages[0].customCoverAssetID = newCustomAssetID
            try? store.save(document)
        }
        LibraryCoverSnapshotCache.shared.invalidate(notebookID: id)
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
