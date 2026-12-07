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

/// 页面边栏的多选批量操作。
///
enum SidebarBatchActions {
    /// 只旋转所选页面；未勾选的页面保持不变。
    static func rotate(_ pageIDs: Set<UUID>, in model: EditorModel, clockwise: Bool) {
        for pageID in model.pages.map(\.id) where pageIDs.contains(pageID) {
            model.rotatePage(pageID, clockwise: clockwise)
        }
    }

    /// 删除所选页面；全选整本笔记时拒绝删除，确保文档始终至少有 1 页。
    @discardableResult
    static func delete(_ pageIDs: Set<UUID>, in model: EditorModel) -> Int {
        let targets = model.pages.map(\.id).filter { pageIDs.contains($0) }
        guard !targets.isEmpty, targets.count < model.pages.count else { return 0 }
        for pageID in targets {
            model.deletePage(pageID)
        }
        return targets.count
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
    var onSelectPDFOutlinePage: ((UUID) -> Void)? = nil
    let onClose: () -> Void
    let onAddPage: () -> Void
    let onAddOutline: (UUID) -> Void

    @State private var pendingDelete: Page?
    @State private var isSelecting = false
    @State private var selectedPageIDs: Set<UUID> = []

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
                .allowsHitTesting(false)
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
        .onChange(of: filter) { selectedPageIDs.removeAll() }
        .onChange(of: model.pages.map(\.id)) { _, pageIDs in
            selectedPageIDs.formIntersection(pageIDs)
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

            if tab == .pages {
                if isSelecting {
                    Button(action: toggleSelectAll) {
                        Text(isAllFilteredSelected ? "取消全选" : "全选")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 9)
                            .frame(height: 28)
                            .background(Color.primary.opacity(0.06), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("sidebar.selectAll")
                }

                Button(action: toggleSelectionMode) {
                    Text(isSelecting ? "完成" : "选择")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(isSelecting ? Color.white : Color.primary)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(
                            isSelecting ? Color.accentColor : Color.primary.opacity(0.06),
                            in: Capsule()
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isSelecting ? "完成选择" : "选择页面")
                .accessibilityIdentifier("sidebar.selectMode")
            }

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

    private var isAllFilteredSelected: Bool {
        !filteredPages.isEmpty && filteredPages.allSatisfy { selectedPageIDs.contains($0.page.id) }
    }

    private var canDeleteSelection: Bool {
        !selectedPageIDs.isEmpty && selectedPageIDs.count < model.pages.count
    }

    private var hasSelectedWholeNotebook: Bool {
        !selectedPageIDs.isEmpty && selectedPageIDs.count == model.pages.count
    }

    private func toggleSelectionMode() {
        withAnimation(.easeInOut(duration: 0.15)) {
            if isSelecting {
                exitSelectionMode()
            } else {
                isSelecting = true
            }
        }
    }

    private func exitSelectionMode() {
        isSelecting = false
        selectedPageIDs.removeAll()
    }

    private func toggleSelectAll() {
        let visiblePageIDs = filteredPages.map(\.page.id)
        if isAllFilteredSelected {
            selectedPageIDs.subtract(visiblePageIDs)
        } else {
            selectedPageIDs.formUnion(visiblePageIDs)
        }
    }

    private func toggleSelection(_ pageID: UUID) {
        if selectedPageIDs.contains(pageID) {
            selectedPageIDs.remove(pageID)
        } else {
            selectedPageIDs.insert(pageID)
        }
    }

    private func performBatchDelete() {
        guard canDeleteSelection else { return }
        let deleted = SidebarBatchActions.delete(selectedPageIDs, in: model)
        guard deleted > 0 else { return }
        withAnimation(.easeInOut(duration: 0.15)) {
            exitSelectionMode()
        }
        if let current = model.currentPageID { onSelectPage(current) }
    }

    private var tabSwitcher: some View {
        HStack(spacing: 2) {
            ForEach(EditorSidebarTab.allCases) { option in
                Button {
                    if option != .pages { exitSelectionMode() }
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

            if isSelecting {
                VStack(spacing: 6) {
                    if hasSelectedWholeNotebook {
                        Text("必须保留至少 1 页")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    batchBar
                }
                .padding(12)
            } else {
                addPageButton
                    .padding(12)
            }
        }
    }

    /// 多选时替换“添加新页”的紧凑批量操作栏。
    private var batchBar: some View {
        HStack(spacing: 8) {
            Button {
                SidebarBatchActions.rotate(selectedPageIDs, in: model, clockwise: true)
            } label: {
                Label("旋转", systemImage: "rotate.right")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(
                        Color.accentColor.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                    )
            }
            .buttonStyle(.plain)
            .disabled(selectedPageIDs.isEmpty)
            .accessibilityIdentifier("sidebar.batch.rotateCW")

            Button(role: .destructive) {
                performBatchDelete()
            } label: {
                Label("删除 (\(selectedPageIDs.count))", systemImage: "trash")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(canDeleteSelection ? Color.red : Color.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(
                        Color.red.opacity(canDeleteSelection ? 0.12 : 0.05),
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                    )
            }
            .buttonStyle(.plain)
            .disabled(!canDeleteSelection)
            .accessibilityHint("至少保留 1 页，不能删空整本笔记")
            .accessibilityIdentifier("sidebar.batch.delete")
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
        let isSelected = selectedPageIDs.contains(page.id)
        let isHighlighted = isSelecting ? isSelected : isCurrent
        return VStack(spacing: 5) {
            ZStack(alignment: .topTrailing) {
                Button {
                    if isSelecting {
                        toggleSelection(page.id)
                    } else {
                        onSelectPage(page.id)
                    }
                } label: {
                    thumbnail(page)
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(
                                    isHighlighted ? Color.accentColor : Color.secondary.opacity(0.28),
                                    lineWidth: isHighlighted ? 2.5 : 0.8
                                )
                        }
                        .shadow(color: .black.opacity(0.10), radius: 3, y: 1)
                        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("第 \(pageNumber) 页")
                .accessibilityValue(isSelecting
                    ? (isSelected ? "已选中" : "未选中")
                    : (isCurrent ? "当前页，\(page.template.title)" : page.template.title))
                .accessibilityHint(isSelecting
                    ? "点击勾选或取消勾选这一页"
                    : "点击跳到这一页；长按可复制、旋转、添加到大纲或删除")
                .accessibilityAddTraits(isSelecting && isSelected ? .isSelected : [])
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
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(4)
                .accessibilityLabel(model.isBookmarked(page.id) ? "移除第 \(pageNumber) 页书签" : "添加第 \(pageNumber) 页书签")
                .accessibilityValue(model.isBookmarked(page.id) ? "已加书签" : "未加书签")
                .accessibilityIdentifier("sidebar.bookmark.\(pageNumber)")
            }
            .overlay(alignment: .topLeading) {
                if isSelecting {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(isSelected ? Color.accentColor : .secondary, .white)
                        .frame(width: 20, height: 20)
                        .background(.white, in: Circle())
                        .padding(5)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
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

                // GoodNotes 风格右下角 ⌄：无需长按，一键展开页面快捷菜单。
                Menu {
                    pageQuickMenu(page, index: index)
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 20)
                        .background(
                            Color.primary.opacity(0.08),
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .accessibilityLabel("第 \(pageNumber) 页更多操作")
                .accessibilityHint("插入新页、旋转、复制、书签或删除")
                .accessibilityIdentifier("sidebar.pageMenu.\(pageNumber)")
            }
            .padding(.horizontal, 2)
        }
        .padding(6)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isHighlighted ? Color.accentColor.opacity(0.10) : Color.clear)
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(Rectangle())
    }

    /// 缩略图右下角 ⌄ 菜单：插入、旋转、复制、书签与删除。
    @ViewBuilder
    private func pageQuickMenu(_ page: Page, index: Int) -> some View {
        let pageNumber = index + 1

        Button {
            let inserted = model.addPage(after: page.id, template: page.template)
            onSelectPage(inserted.id)
        } label: {
            Label("在此后插入新页", systemImage: "plus.rectangle.on.rectangle")
        }
        .accessibilityIdentifier("sidebar.pageAction.addAfter.\(pageNumber)")

        Divider()

        Button {
            withAnimation { model.rotatePage(page.id, clockwise: true) }
        } label: {
            Label("顺时针旋转 90°", systemImage: "rotate.right")
        }
        .accessibilityIdentifier("sidebar.pageAction.rotateCW.\(pageNumber)")

        Button {
            withAnimation { model.rotatePage(page.id, clockwise: false) }
        } label: {
            Label("逆时针旋转 90°", systemImage: "rotate.left")
        }
        .accessibilityIdentifier("sidebar.pageAction.rotateCCW.\(pageNumber)")

        Button {
            if let copy = model.duplicatePage(page.id) {
                onSelectPage(copy.id)
            }
        } label: {
            Label("复制页面", systemImage: "doc.on.doc")
        }
        .accessibilityIdentifier("sidebar.pageAction.duplicate.\(pageNumber)")

        Button {
            model.toggleBookmark(page.id)
        } label: {
            Label(
                model.isBookmarked(page.id) ? "移除书签" : "添加书签",
                systemImage: model.isBookmarked(page.id) ? "bookmark.slash" : "bookmark"
            )
        }
        .accessibilityIdentifier("sidebar.pageAction.bookmark.\(pageNumber)")

        Divider()

        Button(role: .destructive) {
            pendingDelete = page
        } label: {
            Label("删除此页", systemImage: "trash")
        }
        .disabled(model.pages.count <= 1)
        .accessibilityIdentifier("sidebar.pageAction.delete.\(pageNumber)")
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
            } else if page.isCoverPage {
                let customImg = page.customCoverAssetID.flatMap {
                    UIImage(contentsOfFile: model.imageURL(assetID: $0).path)
                }
                CoverView(cover: page.coverStyle ?? .forest, customImage: customImg, showsBookPagesEdge: false)
            } else {
                ZStack {
                    page.paperFormat.color.surface
                    PaperBackground(template: page.template, color: page.paperFormat.color, paperSize: page.paperFormat.size)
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
                                    (onSelectPDFOutlinePage ?? onSelectPage)(entry.pageID)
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
