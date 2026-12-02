import Foundation
import Observation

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

// MARK: - 笔记本

/// 笔记本元数据。
/// 页面内容（笔迹、元素）在后续功能中写入 pages/ 目录，这里只保留页面数量等摘要信息。
struct Notebook: Codable, Identifiable, Hashable {
    var id: UUID
    var name: String
    var cover: CoverStyle
    var paper: PaperTemplate
    var createdAt: Date
    var modifiedAt: Date
    var isFavorite: Bool
    var pageCount: Int

    init(
        name: String,
        cover: CoverStyle = .forest,
        paper: PaperTemplate = .lined,
        now: Date = Date()
    ) {
        self.id = UUID()
        self.name = name
        self.cover = cover
        self.paper = paper
        self.createdAt = now
        self.modifiedAt = now
        self.isFavorite = false
        self.pageCount = 1
    }
}

// MARK: - 存储

/// 书架快照。version 用于以后的数据迁移。
struct LibrarySnapshot: Codable {
    var version: Int
    var notebooks: [Notebook]
    var trash: [TrashedNotebook]

    init(
        version: Int = LibraryStore.currentVersion,
        notebooks: [Notebook] = [],
        trash: [TrashedNotebook] = []
    ) {
        self.version = version
        self.notebooks = notebooks
        self.trash = trash
    }
}

/// 「最近删除」中的笔记本：保留原笔记本与删除时间，以便恢复或展示剩余天数。
struct TrashedNotebook: Codable, Identifiable, Hashable {
    var notebook: Notebook
    var deletedAt: Date

    var id: UUID { notebook.id }
}

/// 负责读写 Documents/library.json。
struct LibraryStore {
    static let currentVersion = 1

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
    private(set) var trash: [TrashedNotebook] = []
    private(set) var lastError: String?

    @ObservationIgnored private let store: LibraryStore

    init(store: LibraryStore = .live, resetOnLaunch: Bool = false) {
        self.store = store
        if resetOnLaunch {
            try? store.reset()
        }
        load()
    }

    func load() {
        do {
            let snapshot = try store.load()
            notebooks = snapshot.notebooks
            trash = Self.purgeExpired(snapshot.trash)
            lastError = nil
        } catch {
            notebooks = []
            trash = []
            lastError = "无法读取书架数据：\(error.localizedDescription)"
        }
    }

    /// 过滤掉超过保留期的条目。
    private static func purgeExpired(_ items: [TrashedNotebook], now: Date = Date()) -> [TrashedNotebook] {
        let limit = now.addingTimeInterval(-Double(trashRetentionDays) * 86_400)
        return items.filter { $0.deletedAt > limit }
    }

    @discardableResult
    func createNotebook(name: String, cover: CoverStyle, paper: PaperTemplate) -> Notebook {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let notebook = Notebook(
            name: trimmed.isEmpty ? "未命名笔记本" : trimmed,
            cover: cover,
            paper: paper
        )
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

    /// 把笔记本移入「最近删除」。
    func delete(id: UUID, now: Date = Date()) {
        guard let index = notebooks.firstIndex(where: { $0.id == id }) else { return }
        let notebook = notebooks.remove(at: index)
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
        trash.remove(at: index)
        persist()
    }

    /// 清空「最近删除」。
    func emptyTrash() {
        guard !trash.isEmpty else { return }
        trash.removeAll()
        persist()
    }

    private func persist() {
        do {
            try store.save(LibrarySnapshot(notebooks: notebooks, trash: trash))
            lastError = nil
        } catch {
            lastError = "保存失败：\(error.localizedDescription)"
        }
    }
}
