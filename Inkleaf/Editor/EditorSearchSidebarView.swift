import SwiftUI
import PDFKit

/// 左侧停靠搜索边栏的「笔记 / 大纲」分段。
enum EditorSearchSidebarTab: String, CaseIterable, Identifiable {
    case notes
    case outline

    var id: String { rawValue }

    var title: String {
        switch self {
        case .notes: return "笔记"
        case .outline: return "大纲"
        }
    }
}

/// 一条「笔记」搜索结果：指向 `FindMatch` 数组的下标、页码与上下文摘要。
struct EditorSearchResult: Identifiable, Equatable {
    let matchIndex: Int
    let pageID: UUID
    let pageNumber: Int
    let snippet: String

    var id: Int { matchIndex }
}

/// 一条「大纲」搜索结果：用户大纲或 PDF 自带目录。
struct EditorSearchOutlineResult: Identifiable, Equatable {
    enum Source: String {
        case user
        case pdf
    }

    let id: String
    let title: String
    let pageID: UUID
    let pageNumber: Int
    let source: Source
}

/// 从长文本中截取包含关键词的上下文摘要。
///
/// 搜索边栏、单元测试共用同一套截断规则：折叠换行与连续空白，只在关键词前后
/// 保留有限字符，被截断的一侧补省略号。
enum SearchSnippet {
    static let ellipsis = "…"

    /// 把换行与连续空白折叠成单个空格，便于在窄边栏中显示 PDF 正文。
    static func normalizedText(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// - Parameters:
    ///   - rawText: 完整页面文字。
    ///   - rawQuery: 关键词；大小写不敏感。
    ///   - occurrence: 第几个匹配（0 开始），用于同页多次出现时给出不同摘要。
    ///   - leading: 关键词前保留的字符数。
    ///   - trailing: 关键词后保留的字符数。
    static func extract(
        from rawText: String,
        matching rawQuery: String,
        occurrence: Int = 0,
        leading: Int = 16,
        trailing: Int = 26
    ) -> String {
        let text = normalizedText(rawText)
        guard !text.isEmpty else { return "" }

        let query = normalizedText(rawQuery)
        guard !query.isEmpty else { return truncated(text, length: max(1, leading + trailing)) }

        var searchRange = text.startIndex..<text.endIndex
        var found: Range<String.Index>?
        for index in 0...max(0, occurrence) {
            guard let range = text.range(of: query, options: .caseInsensitive, range: searchRange)
            else {
                found = nil
                break
            }
            found = range
            guard index < occurrence else { break }
            searchRange = range.upperBound..<text.endIndex
        }

        guard let found else { return truncated(text, length: max(1, leading + trailing)) }

        let start = text.index(
            found.lowerBound,
            offsetBy: -max(0, leading),
            limitedBy: text.startIndex
        ) ?? text.startIndex
        let end = text.index(
            found.upperBound,
            offsetBy: max(0, trailing),
            limitedBy: text.endIndex
        ) ?? text.endIndex

        var snippet = String(text[start..<end])
        if start > text.startIndex { snippet = ellipsis + snippet }
        if end < text.endIndex { snippet += ellipsis }
        return snippet
    }

    private static func truncated(_ text: String, length: Int) -> String {
        guard text.count > length else { return text }
        return String(text.prefix(length)) + ellipsis
    }
}

/// 把 `FindMatch` 转成带页码与摘要的搜索列表条目。
enum SearchResultBuilder {
    static func notes(
        matches: [FindMatch],
        pages: [Page],
        query: String,
        pdfURL: ((UUID) -> URL?)? = nil
    ) -> [EditorSearchResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var pageIndexByID: [UUID: Int] = [:]
        for (index, page) in pages.enumerated() {
            pageIndexByID[page.id] = index
        }

        // PDF 同一页可能有多个命中；按出现顺序依次截取不同摘要。
        var pdfOccurrences: [UUID: Int] = [:]
        return matches.enumerated().compactMap { matchIndex, match in
            guard let pageIndex = pageIndexByID[match.pageID] else { return nil }
            let page = pages[pageIndex]

            let snippet: String
            if let context = match.contextText {
                // 手写 OCR 命中：用识别文本生成摘要，页面级定位。
                snippet = SearchSnippet.extract(from: context, matching: trimmed)
            } else if match.kind == .precise,
                      let textElement = textElement(for: match, in: page) {
                snippet = SearchSnippet.extract(from: textElement.text, matching: trimmed)
            } else if let source = page.pdfSource,
                      let url = pdfURL?(source.assetID),
                      let pdfPage = PDFDocumentCache.shared.page(at: url, index: source.pageIndex),
                      let pageText = pdfPage.string, !pageText.isEmpty {
                let occurrence = pdfOccurrences[match.pageID, default: 0]
                pdfOccurrences[match.pageID] = occurrence + 1
                snippet = SearchSnippet.extract(
                    from: pageText,
                    matching: trimmed,
                    occurrence: occurrence
                )
            } else {
                // 没有 PDF 资源时退回文本框拼接，保证列表始终有上下文。
                let pageText = page.elements.compactMap { element -> String? in
                    guard case .text(let box) = element else { return nil }
                    return box.text
                }.joined(separator: " ")
                snippet = SearchSnippet.extract(from: pageText, matching: trimmed)
            }

            return EditorSearchResult(
                matchIndex: matchIndex,
                pageID: page.id,
                pageNumber: pageIndex + 1,
                snippet: snippet
            )
        }
    }

    /// 文本框查找返回的矩形就是文本框 origin + width，可用它定位摘要来源。
    private static func textElement(for match: FindMatch, in page: Page) -> TextElement? {
        for element in page.elements {
            guard case .text(let box) = element else { continue }
            if abs(box.origin.x - match.rect.minX) < 0.5,
               abs(box.origin.y - match.rect.minY) < 0.5,
               abs(box.width - match.rect.width) < 0.5 {
                return box
            }
        }
        return nil
    }
}

/// 按关键词筛选用户大纲与 PDF 目录；空关键词展示全部条目。
enum SearchOutlineFilter {
    static func items(
        pages: [Page],
        pdfEntries: [PDFOutlineEntry],
        query: String,
        userOutline: [Page]? = nil
    ) -> [EditorSearchOutlineResult] {
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines)
        func matches(_ title: String) -> Bool {
            keyword.isEmpty || title.localizedCaseInsensitiveContains(keyword)
        }

        var pageIndexByID: [UUID: Int] = [:]
        for (index, page) in pages.enumerated() {
            pageIndexByID[page.id] = index
        }

        var results: [EditorSearchOutlineResult] = []
        for page in userOutline ?? pages {
            guard let title = page.title?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !title.isEmpty,
                  matches(title),
                  let pageIndex = pageIndexByID[page.id]
            else { continue }
            results.append(EditorSearchOutlineResult(
                id: "user-\(page.id.uuidString)",
                title: title,
                pageID: page.id,
                pageNumber: pageIndex + 1,
                source: .user
            ))
        }

        for entry in pdfEntries where matches(entry.title) {
            results.append(EditorSearchOutlineResult(
                id: "pdf-\(entry.id)",
                title: entry.title,
                pageID: entry.pageID,
                pageNumber: entry.pageNumber,
                source: .pdf
            ))
        }
        return results
    }
}

/// GoodNotes 风格左侧停靠搜索边栏。
///
/// 与页面/大纲边栏一样占据 HStack 的固定宽度，让右侧画布实时缩放而不是被覆盖。
/// 「笔记」分段列出当前笔记本内文本框与 PDF 文字的命中及摘要；点结果只负责跳页
/// 和高亮，边栏保持展开，方便连续浏览。
struct EditorSearchSidebarView: View {
    @Bindable var model: EditorModel
    @Binding var query: String
    let matches: [FindMatch]
    let matchIndex: Int
    let pdfURL: (UUID) -> URL?
    let onQueryChange: () -> Void
    let onSelectMatch: (Int) -> Void
    let onStep: (Int) -> Void
    let onSelectPage: (UUID) -> Void
    var onSelectPDFOutlinePage: ((UUID) -> Void)? = nil
    let onClose: () -> Void

    @State private var tab: EditorSearchSidebarTab = .notes

    private var results: [EditorSearchResult] {
        SearchResultBuilder.notes(
            matches: matches,
            pages: model.pages,
            query: query,
            pdfURL: pdfURL
        )
    }

    private var outlineResults: [EditorSearchOutlineResult] {
        SearchOutlineFilter.items(
            pages: model.pages,
            pdfEntries: model.pdfOutlineEntries(),
            query: query,
            userOutline: model.outlineEntries()
        )
    }

    private var isQueryEmpty: Bool {
        query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            header

            searchField
                .padding(.horizontal, 12)

            navigationRow
                .padding(.horizontal, 12)
                .padding(.top, 7)

            tabSwitcher
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 10)

            Divider().opacity(0.5)

            content
        }
        .background(sidebarBackground)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(Color.primary.opacity(0.14))
                .frame(width: 0.5)
        }
        .overlay(alignment: .trailing) {
            LinearGradient(
                colors: [Color.black.opacity(0.06), Color.clear],
                startPoint: .trailing,
                endPoint: .leading
            )
            .frame(width: 5)
            .allowsHitTesting(false)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("searchSidebar")
    }

    // MARK: - 顶部

    private var header: some View {
        ZStack {
            Text("搜索")
                .font(.headline)
                .foregroundStyle(.primary)

            HStack(spacing: 0) {
                Spacer(minLength: 0)

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .frame(width: 28, height: 28)
                        .background(Color.primary.opacity(0.06), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭搜索")
                .accessibilityHint("收起左侧停靠搜索边栏并清除高亮")
                .accessibilityIdentifier("searchSidebar.close")
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }

    private var searchField: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(blueTint)

            TextField("搜索", text: $query)
                .textFieldStyle(.plain)
                .font(.subheadline)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .onChange(of: query) { _, _ in onQueryChange() }
                .accessibilityIdentifier("find.field")

            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
                .accessibilityIdentifier("searchSidebar.clear")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(uiColor: .systemBackground))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(blueTint.opacity(0.85), lineWidth: 1.6)
        }
    }

    /// 旧查找栏的上下条按钮、命中计数与「完成」入口保持原 ID，兼容既有测试。
    private var navigationRow: some View {
        HStack(spacing: 6) {
            Text(matches.isEmpty ? "0" : "\(matchIndex + 1)/\(matches.count)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("find.count")

            Spacer(minLength: 0)

            Button { onStep(-1) } label: {
                Image(systemName: "chevron.up")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 26, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(matches.isEmpty)
            .accessibilityLabel("上一处")
            .accessibilityIdentifier("find.previous")

            Button { onStep(1) } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 26, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(matches.isEmpty)
            .accessibilityLabel("下一处")
            .accessibilityIdentifier("find.next")

            Button("完成", action: onClose)
                .buttonStyle(.plain)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("find.done")
        }
    }

    private var tabSwitcher: some View {
        HStack(spacing: 2) {
            ForEach(EditorSearchSidebarTab.allCases) { option in
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        tab = option
                    }
                } label: {
                    Text(option.title)
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .foregroundStyle(tab == option ? .primary : .secondary)
                        .background {
                            Capsule()
                                .fill(tab == option
                                      ? Color(uiColor: .systemBackground)
                                      : Color.clear)
                                .shadow(color: .black.opacity(tab == option ? 0.10 : 0),
                                        radius: 3, y: 1)
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(tab == option ? .isSelected : [])
                .accessibilityIdentifier("searchSidebar.tab.\(option.rawValue)")
            }
        }
        .padding(3)
        .background(Color.primary.opacity(0.07), in: Capsule())
    }

    // MARK: - 内容

    @ViewBuilder
    private var content: some View {
        switch tab {
        case .notes:
            notesContent
        case .outline:
            outlineContent
        }
    }

    @ViewBuilder
    private var notesContent: some View {
        if isQueryEmpty {
            emptyState(
                icon: "doc.text.magnifyingglass",
                title: "搜索当前笔记本中的文本框、PDF 文字与大纲",
                identifier: "searchSidebar.empty"
            )
        } else if results.isEmpty {
            emptyState(
                icon: "magnifyingglass",
                title: "没有找到匹配内容",
                identifier: "searchSidebar.noResults"
            )
        } else {
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(Array(results.enumerated()), id: \.element.id) { index, result in
                        resultRow(result, index: index)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 10)
            }
        }
    }

    @ViewBuilder
    private var outlineContent: some View {
        if outlineResults.isEmpty {
            emptyState(
                icon: "list.bullet.indent",
                title: isQueryEmpty ? "还没有大纲内容" : "没有匹配的大纲条目",
                identifier: "searchSidebar.outlineEmpty"
            )
        } else {
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(Array(outlineResults.enumerated()), id: \.element.id) { index, item in
                        outlineRow(item, index: index)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 8)
            }
        }
    }

    private func resultRow(_ result: EditorSearchResult, index: Int) -> some View {
        let selected = result.matchIndex == matchIndex
        return Button {
            onSelectMatch(result.matchIndex)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("第 \(result.pageNumber) 页")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(blueTint)

                    Spacer(minLength: 0)

                    if selected {
                        Image(systemName: "scope")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }

                Text(result.snippet)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(selected
                          ? blueTint.opacity(0.14)
                          : Color.primary.opacity(0.035))
            }
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("第 \(result.pageNumber) 页，\(result.snippet)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("searchSidebar.result.\(index + 1)")
    }

    private func outlineRow(_ item: EditorSearchOutlineResult, index: Int) -> some View {
        Button {
            if item.source == .pdf, let onSelectPDFOutlinePage {
                onSelectPDFOutlinePage(item.pageID)
            } else {
                onSelectPage(item.pageID)
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: item.source == .pdf ? "doc.richtext" : "text.alignleft")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(blueTint)
                    .frame(width: 18)

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    HStack(spacing: 6) {
                        Text("第 \(item.pageNumber) 页")
                        Text(item.source == .pdf ? "PDF 目录" : "我的大纲")
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }

                Spacer(minLength: 0)

                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(item.title)，第 \(item.pageNumber) 页")
        .accessibilityIdentifier("searchSidebar.outlineResult.\(index + 1)")
    }

    private func emptyState(icon: String, title: String, identifier: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(.tertiary)

            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier)
    }

    private var blueTint: Color {
        Color(uiColor: .systemBlue)
    }

    private var sidebarBackground: some View {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.105, green: 0.112, blue: 0.12, alpha: 1)
                : UIColor(red: 0.965, green: 0.963, blue: 0.955, alpha: 1)
        })
    }
}
