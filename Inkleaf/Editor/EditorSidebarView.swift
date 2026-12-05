import SwiftUI

/// 左侧停靠边栏的标签。
enum EditorSidebarTab: String, CaseIterable, Identifiable {
    case pages
    case outline

    var id: String { rawValue }

    var title: String {
        switch self {
        case .pages: return "页面"
        case .outline: return "大纲"
        }
    }

    var systemImage: String {
        switch self {
        case .pages: return "square.grid.2x2"
        case .outline: return "list.bullet.indent"
        }
    }
}

/// 页面标签下的筛选。
enum SidebarPageFilter: String, CaseIterable, Identifiable {
    case all
    case bookmarked

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "所有页面"
        case .bookmarked: return "已加书签"
        }
    }
}

/// GoodNotes 风格左侧停靠边栏：页面缩略图、书签筛选与大纲同栏切换。
///
/// 边栏与右侧画布并排存在，不使用 modal sheet；点缩略图只负责跳页，边栏保持展开。
struct EditorSidebarView: View {
    @Bindable var model: EditorModel
    @Binding var tab: EditorSidebarTab
    @Binding var filter: SidebarPageFilter
    let currentPageID: UUID?
    let onSelectPage: (UUID) -> Void
    let onClose: () -> Void
    let onAddPage: () -> Void
    let onAddOutline: (UUID) -> Void

    @State private var pendingDelete: Page?

    private struct PageEntry: Identifiable {
        let index: Int
        let page: Page
        var id: UUID { page.id }
    }

    private var bookmarkedCount: Int {
        model.bookmarkedPages().count
    }

    private var filteredPages: [PageEntry] {
        Array(model.pages.enumerated()).compactMap { index, page in
            switch filter {
            case .all:
                return PageEntry(index: index, page: page)
            case .bookmarked:
                return model.isBookmarked(page.id) ? PageEntry(index: index, page: page) : nil
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            tabSwitcher
                .padding(.horizontal, 12)
                .padding(.bottom, 10)

            Divider().opacity(0.5)

            Group {
                switch tab {
                case .pages:
                    pagesTab
                case .outline:
                    outlineTab
                }
            }
        }
        .background(
            Color(uiColor: UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(red: 0.105, green: 0.112, blue: 0.12, alpha: 1)
                    : UIColor(red: 0.965, green: 0.963, blue: 0.955, alpha: 1)
            })
        )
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
        .alert(
            "删除第 \(pendingDelete.flatMap { model.index(of: $0.id).map { $0 + 1 } } ?? 1) 页？",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            )
        ) {
            Button("取消", role: .cancel) { pendingDelete = nil }
            Button("删除", role: .destructive) {
                if let page = pendingDelete {
                    model.deletePage(page.id)
                    if let current = model.currentPageID { onSelectPage(current) }
                }
                pendingDelete = nil
            }
            .accessibilityIdentifier("page.delete.confirm")
        } message: {
            Text("这一页的手写内容会一起删除。")
        }
    }

    // MARK: - 顶部

    private var header: some View {
        HStack(spacing: 8) {
            Text(tab.title)
                .font(.headline)
                .foregroundStyle(.primary)

            Spacer(minLength: 0)

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .frame(width: 28, height: 28)
                    .background(Color.primary.opacity(0.06), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭边栏")
            .accessibilityHint("收起左侧停靠边栏")
            .accessibilityIdentifier("sidebar.close")
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    private var tabSwitcher: some View {
        HStack(spacing: 2) {
            ForEach(EditorSidebarTab.allCases) { option in
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        tab = option
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: option.systemImage)
                            .font(.system(size: 12, weight: .semibold))
                        Text(option.title)
                            .font(.subheadline.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .foregroundStyle(tab == option ? .primary : .secondary)
                    .background {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(tab == option ? Color(uiColor: .systemBackground) : Color.clear)
                            .shadow(color: .black.opacity(tab == option ? 0.10 : 0), radius: 3, y: 1)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(tab == option ? .isSelected : [])
                .accessibilityIdentifier("sidebar.tab.\(option.rawValue)")
            }
        }
        .padding(3)
        .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: - 页面

    private var pagesTab: some View {
        VStack(spacing: 0) {
            filterBar
                .padding(.horizontal, 12)
                .padding(.vertical, 10)

            if filteredPages.isEmpty {
                emptyBookmarks
            } else {
                ScrollView {
                    LazyVGrid(
                        columns: [
                            GridItem(.flexible(), spacing: 10),
                            GridItem(.flexible(), spacing: 10)
                        ],
                        spacing: 12
                    ) {
                        ForEach(filteredPages) { item in
                            pageCard(item.page, index: item.index)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
                }
            }

            Spacer(minLength: 0)

            addPageButton
                .padding(12)
        }
    }

    private var filterBar: some View {
        HStack(spacing: 3) {
            filterButton(.all, count: model.pages.count, identifier: "sidebar.filter.all")
            filterButton(.bookmarked, count: bookmarkedCount, identifier: "sidebar.filter.bookmarked")
        }
        .padding(3)
        .background(Color.primary.opacity(0.06), in: Capsule())
    }

    private func filterButton(_ option: SidebarPageFilter, count: Int,
                              identifier: String) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                filter = option
            }
        } label: {
            Text("\(option.title) \(count)")
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .foregroundStyle(filter == option ? .primary : .secondary)
                .background {
                    Capsule()
                        .fill(filter == option ? Color(uiColor: .systemBackground) : Color.clear)
                        .shadow(color: .black.opacity(filter == option ? 0.10 : 0), radius: 3, y: 1)
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(option.title)
        .accessibilityValue("\(count) 页")
        .accessibilityAddTraits(filter == option ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }

    private func pageCard(_ page: Page, index: Int) -> some View {
        let pageNumber = index + 1
        let isCurrent = page.id == currentPageID
        return VStack(spacing: 5) {
            ZStack(alignment: .topTrailing) {
                Button {
                    onSelectPage(page.id)
                } label: {
                    thumbnail(page)
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(
                                    isCurrent ? Color.accentColor : Color.secondary.opacity(0.28),
                                    lineWidth: isCurrent ? 2.5 : 0.8
                                )
                        }
                        .shadow(color: .black.opacity(0.10), radius: 3, y: 1)
                        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("第 \(pageNumber) 页")
                .accessibilityValue(isCurrent ? "当前页，\(page.template.title)" : page.template.title)
                .accessibilityHint("点击跳到这一页；长按可复制、旋转、添加到大纲或删除")
                .accessibilityIdentifier("pages.page.\(pageNumber)")
                .contextMenu {
                    pageContextMenu(page, index: index)
                }

                Button {
                    model.toggleBookmark(page.id)
                } label: {
                    Image(systemName: model.isBookmarked(page.id) ? "bookmark.fill" : "bookmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(model.isBookmarked(page.id) ? .orange : .secondary)
                        .frame(width: 22, height: 22)
                        .background(.ultraThinMaterial, in: Circle())
                        .overlay {
                            Circle().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5)
                        }
                }
                .buttonStyle(.plain)
                .padding(4)
                .accessibilityLabel(model.isBookmarked(page.id) ? "移除第 \(pageNumber) 页书签" : "添加第 \(pageNumber) 页书签")
                .accessibilityValue(model.isBookmarked(page.id) ? "已加书签" : "未加书签")
                .accessibilityIdentifier("sidebar.bookmark.\(pageNumber)")
            }

            HStack(spacing: 4) {
                Text("\(pageNumber)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(isCurrent ? Color.accentColor : .secondary)
                    .fontWeight(isCurrent ? .semibold : .regular)

                Spacer(minLength: 0)

                Button {
                    if let copy = model.duplicatePage(page.id) {
                        onSelectPage(copy.id)
                    }
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 10, weight: .semibold))
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("复制第 \(pageNumber) 页")
                .accessibilityIdentifier("pages.duplicate.\(pageNumber)")

                Button {
                    pendingDelete = page
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 10, weight: .semibold))
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .disabled(model.pages.count <= 1)
                .accessibilityLabel("删除第 \(pageNumber) 页")
                .accessibilityIdentifier("pages.delete.\(pageNumber)")

                Menu {
                    Button {
                        withAnimation { model.rotatePage(page.id) }
                    } label: {
                        Label("顺时针旋转 90°", systemImage: "rotate.right")
                    }
                    .accessibilityIdentifier("sidebar.rotate.\(pageNumber)")

                    Button {
                        onAddOutline(page.id)
                    } label: {
                        Label("添加到大纲", systemImage: "text.badge.plus")
                    }
                    .accessibilityIdentifier("sidebar.addOutline.\(pageNumber)")

                    Button(role: .destructive) {
                        pendingDelete = page
                    } label: {
                        Label("删除", systemImage: "trash")
                    }
                    .disabled(model.pages.count <= 1)
                    .accessibilityIdentifier("sidebar.delete.\(pageNumber)")
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 10, weight: .bold))
                        .frame(width: 20, height: 20)
                }
                .accessibilityLabel("第 \(pageNumber) 页快捷菜单")
                .accessibilityIdentifier("sidebar.menu.\(pageNumber)")
            }
            .padding(.horizontal, 2)
        }
        .padding(6)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isCurrent ? Color.accentColor.opacity(0.10) : Color.clear)
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(Rectangle())
        .contextMenu {
            pageContextMenu(page, index: index)
        }
    }

    @ViewBuilder
    private func pageContextMenu(_ page: Page, index: Int) -> some View {
        let pageNumber = index + 1
        Button {
            if let copy = model.duplicatePage(page.id) {
                onSelectPage(copy.id)
            }
        } label: {
            Label("复制", systemImage: "doc.on.doc")
        }
        .accessibilityIdentifier("pages.menu.duplicate.\(pageNumber)")

        Button {
            model.movePage(from: page.id, toIndex: 0)
        } label: {
            Label("移到最前", systemImage: "arrow.up.to.line")
        }
        .disabled(index == 0)
        .accessibilityIdentifier("pages.menu.first.\(pageNumber)")

        Button {
            model.movePage(from: page.id, toIndex: model.pages.count - 1)
        } label: {
            Label("移到最后", systemImage: "arrow.down.to.line")
        }
        .disabled(index == model.pages.count - 1)
        .accessibilityIdentifier("pages.menu.last.\(pageNumber)")

        Button {
            withAnimation { model.rotatePage(page.id) }
        } label: {
            Label("顺时针旋转 90°", systemImage: "rotate.right")
        }
        .accessibilityIdentifier("pages.menu.rotate.\(pageNumber)")

        Button {
            onAddOutline(page.id)
        } label: {
            Label("添加到大纲", systemImage: "text.badge.plus")
        }
        .accessibilityIdentifier("pages.menu.addOutline.\(pageNumber)")

        Button(role: .destructive) {
            pendingDelete = page
        } label: {
            Label("删除", systemImage: "trash")
        }
        .disabled(model.pages.count <= 1)
        .accessibilityIdentifier("pages.menu.delete.\(pageNumber)")
    }

    @ViewBuilder
    private func thumbnail(_ page: Page) -> some View {
        GeometryReader { proxy in
            if let source = page.pdfSource {
                PDFThumbnailView(
                    url: model.pdfURL(assetID: source.assetID),
                    pageIndex: source.pageIndex,
                    size: proxy.size,
                    extraRotation: page.rotationDegrees
                )
            } else {
                ZStack {
                    page.paperFormat.color.surface
                    PaperBackground(template: page.template, color: page.paperFormat.color)
                }
            }
        }
        .aspectRatio(page.effectiveAspectRatio, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    private var emptyBookmarks: some View {
        VStack(spacing: 8) {
            Image(systemName: "bookmark")
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(.tertiary)
            Text("还没有已加书签的页面")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("点缩略图右上角的书签角标即可添加")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(20)
        .accessibilityIdentifier("sidebar.bookmarks.empty")
    }

    private var addPageButton: some View {
        Button(action: onAddPage) {
            Label("添加新页", systemImage: "plus")
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("sidebar.addPage")
    }

    // MARK: - 大纲

    private var outlineTab: some View {
        VStack(spacing: 0) {
            Button {
                guard let currentPageID else { return }
                onAddOutline(currentPageID)
            } label: {
                Label("将当前页添加到大纲", systemImage: "text.badge.plus")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(currentPageID == nil)
            .accessibilityIdentifier("sidebar.addOutline")
            .padding(12)

            let entries = model.outlineEntries()
            let pdfEntries = model.pdfOutlineEntries()

            if entries.isEmpty && pdfEntries.isEmpty {
                outlineEmpty
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        if !entries.isEmpty {
                            sectionHeader("我的大纲")
                            ForEach(Array(entries.enumerated()), id: \.element.id) { index, page in
                                outlineButton(
                                    title: page.title ?? "",
                                    subtitle: "第 \(pageNumber(page.id)) 页 · \(page.template.title)",
                                    depth: 0,
                                    identifier: "outline.entry.\(index + 1)",
                                    accessibilityLabel: "\(page.title ?? "")，第 \(pageNumber(page.id)) 页"
                                ) {
                                    onSelectPage(page.id)
                                }
                            }
                        }

                        if !pdfEntries.isEmpty {
                            sectionHeader("PDF 目录")
                            ForEach(Array(pdfEntries.enumerated()), id: \.element.id) { index, entry in
                                outlineButton(
                                    title: entry.title,
                                    subtitle: "第 \(entry.pageNumber) 页",
                                    depth: entry.depth,
                                    identifier: "outline.pdf.\(index + 1)",
                                    accessibilityLabel: "\(entry.title)，第 \(entry.pageNumber) 页"
                                ) {
                                    onSelectPage(entry.pageID)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 12)
                }
            }
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.top, 8)
    }

    private func outlineButton(title: String, subtitle: String, depth: Int,
                               identifier: String, accessibilityLabel: String,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "doc.text")
                    .font(.system(size: 12))
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(depth == 0 ? .semibold : .regular))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(.leading, CGFloat(max(0, depth)) * 14)
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityIdentifier(identifier)
    }

    private var outlineEmpty: some View {
        VStack(spacing: 8) {
            Image(systemName: "list.bullet.indent")
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(.tertiary)
            Text("大纲还是空的")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("点上方按钮把当前页加入大纲；带目录的 PDF 会自动显示。")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(20)
        .accessibilityIdentifier("outline.empty")
    }

    private func pageNumber(_ pageID: UUID) -> Int {
        (model.index(of: pageID) ?? 0) + 1
    }
}
