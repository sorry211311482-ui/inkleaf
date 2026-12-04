import Foundation
import PencilKit
import UIKit

/// 每本笔记本的内容索引：文本框文字 + 手写 OCR 结果，按页保存。
struct NotebookTextIndex: Codable {
    struct Entry: Codable, Hashable {
        var pageID: UUID
        var pageNumber: Int
        var text: String
    }

    var entries: [Entry]
}

enum NotebookTextIndexStore {
    static func url(for notebookID: UUID) -> URL {
        NotebookStore.directory(for: notebookID).appendingPathComponent("search-index.json")
    }

    static func load(_ notebookID: UUID) -> NotebookTextIndex? {
        guard let data = try? Data(contentsOf: url(for: notebookID)) else { return nil }
        return try? JSONDecoder.library.decode(NotebookTextIndex.self, from: data)
    }

    static func save(_ index: NotebookTextIndex, for notebookID: UUID) {
        guard let data = try? JSONEncoder.library.encode(index) else { return }
        let file = url(for: notebookID)
        try? FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? data.write(to: file, options: .atomic)
    }

    /// 重建索引：文本框文字直接收录，笔迹用 Vision OCR。
    static func build(
        document: NotebookDocument,
        drawings: [UUID: PKDrawing],
        recognize: (UIImage) async -> String? = { image in
            await withCheckedContinuation { continuation in
                HandwritingRecognizer.recognize(in: image) { continuation.resume(returning: $0) }
            }
        }
    ) async -> NotebookTextIndex {
        var entries: [NotebookTextIndex.Entry] = []
        for (index, page) in document.pages.enumerated() {
            var parts = page.elements.compactMap { element -> String? in
                guard case .text(let box) = element, !box.text.isEmpty else { return nil }
                return box.text
            }
            let drawing = drawings[page.id] ?? PKDrawing()
            if !drawing.bounds.isEmpty {
                let ink = drawing.image(from: drawing.bounds.insetBy(dx: -8, dy: -8), scale: 2)
                if let text = await recognize(ink), !text.isEmpty {
                    parts.append(text)
                }
            }
            let text = parts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                entries.append(.init(pageID: page.id, pageNumber: index + 1, text: text))
            }
        }
        return NotebookTextIndex(entries: entries)
    }

    /// 重建并写盘。编辑器按需加载笔迹时，缺失的页面直接从磁盘补读，保证索引完整。
    static func rebuildAndSave(
        notebookID: UUID,
        document: NotebookDocument,
        drawings: [UUID: PKDrawing]
    ) async {
        var resolved = drawings
        if resolved.count < document.pages.count {
            let store = NotebookStore(notebookID: notebookID)
            for page in document.pages where resolved[page.id] == nil {
                resolved[page.id] = store.loadDrawing(pageID: page.id)
            }
        }
        let index = await build(document: document, drawings: resolved)
        save(index, for: notebookID)
    }
}
