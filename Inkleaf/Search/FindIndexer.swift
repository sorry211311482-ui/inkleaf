import Foundation
import CoreGraphics

/// 当前笔记本内的文本查找（文本框内容）。PDF 文本可在 PDF 模型合并后接入同一入口。
enum FindIndexer {
    static func matches(query: String, pages: [Page]) -> [FindMatch] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        var results: [FindMatch] = []
        for page in pages {
            for element in page.elements {
                guard case .text(let box) = element,
                      box.text.localizedCaseInsensitiveContains(trimmed) else { continue }
                results.append(FindMatch(
                    pageID: page.id,
                    rect: CGRect(origin: box.origin, size: CGSize(width: box.width, height: box.displayHeight))
                ))
            }
        }
        return results
    }
}
