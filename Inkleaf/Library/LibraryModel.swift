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

    init(version: Int = LibraryStore.currentVersion, notebooks: [Notebook] = []) {
        self.version = version
        self.notebooks = notebooks
    }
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
    private(set) var notebooks: [Notebook] = []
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
            notebooks = try store.load().notebooks
            lastError = nil
        } catch {
            notebooks = []
            lastError = "无法读取书架数据：\(error.localizedDescription)"
        }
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

    private func persist() {
        do {
            try store.save(LibrarySnapshot(notebooks: notebooks))
            lastError = nil
        } catch {
            lastError = "保存失败：\(error.localizedDescription)"
        }
    }
}
