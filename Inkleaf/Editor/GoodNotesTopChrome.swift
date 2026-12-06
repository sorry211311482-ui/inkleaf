import SwiftUI

enum GoodNotesChromeMetrics {
    static let tabBarHeight: CGFloat = 36
    static let mainBarHeight: CGFloat = 46
    static var totalHeight: CGFloat { tabBarHeight + mainBarHeight }
}

/// GoodNotes 风格三层顶栏的前两层：多笔记本标签 + 蓝灰主工具栏。
///
/// Row 1 保留多笔记本标签；Row 2 严格分为左 / 中 / 右三区，中间是 7 个一级主工具，
/// 左侧是页面、搜索、书签与页码，右侧是插入、缩放、添加页面、分享与更多等操作。
/// 画笔主入口在 `.ink` 模式下使用 `tool.inkPrimary`，其余模式才使用 `tool.pen`，
/// 让 Row 2 与 Row 3 的二级属性胶囊始终没有重复 ID。
struct GoodNotesTopChrome<ShareContent: View, MoreContent: View>: View {
    let tabs: OpenNotebookTabs
    @Bindable var tools: DrawingToolState
    let isSidebarOpen: Bool
    let isFindOpen: Bool
    let pageNumber: Int?
    let pageCount: Int
    let zoom: CGFloat
    let isBookmarked: Bool
    let insertEnabled: Bool
    let pencilTestTriggerEnabled: Bool
    @Binding var showingSharePopover: Bool
    @Binding var showingMoreMenu: Bool

    var onBackToLibrary: () -> Void
    var onSelectTab: (UUID) -> Void
    var onCloseTab: (UUID) -> Void
    var onPages: () -> Void
    var onFind: () -> Void
    var onBookmarks: () -> Void
    var onOutlineAdd: () -> Void
    var onOutlineView: () -> Void
    var onInsertPhoto: () -> Void
    var onInsertCamera: () -> Void
    var onToggleBookmark: () -> Void
    var onFocus: () -> Void
    var onSettings: () -> Void
    var onAddPage: () -> Void
    var onPencilTestTrigger: () -> Void
    @ViewBuilder var sharePopoverContent: () -> ShareContent
    @ViewBuilder var moreMenuContent: () -> MoreContent

    @Environment(\.colorScheme) private var colorScheme

    private var isDark: Bool { colorScheme == .dark }
    private var tabBarColor: Color {
        isDark ? Color(red: 0.106, green: 0.157, blue: 0.227)   // #1B283A
            : Color(red: 0.165, green: 0.282, blue: 0.424)      // #2A486C
    }
    private var mainBarColor: Color {
        isDark ? Color(red: 0.169, green: 0.259, blue: 0.369)   // #2B425E
            : Color(red: 0.949, green: 0.957, blue: 0.969)      // #F2F4F7
    }
    private var mainBarText: Color {
        isDark ? Color(red: 0.949, green: 0.957, blue: 0.969) : Color(red: 0.165, green: 0.282, blue: 0.424)
    }
    private var activeTabText: Color {
        isDark ? Color(red: 0.949, green: 0.957, blue: 0.969) : Color(red: 0.106, green: 0.176, blue: 0.278)
    }
    private var dividerColor: Color {
        isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.08)
    }
    private var highlightFill: Color {
        isDark ? Color.white.opacity(0.14) : Color(red: 0.165, green: 0.282, blue: 0.424).opacity(0.10)
    }
    private var selectedFill: Color {
        Color.accentColor.opacity(isDark ? 0.30 : 0.16)
    }

    var body: some View {
        VStack(spacing: 0) {
            tabBar
            mainBar
        }
        .background(tabBarColor)
    }

    // MARK: 第一层：标签栏

    private var tabBar: some View {
        HStack(spacing: 0) {
            Button(action: onBackToLibrary) {
                Image(systemName: "house")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 42, height: GoodNotesChromeMetrics.tabBarHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white.opacity(0.92))
            .accessibilityLabel("返回书架")
            .accessibilityIdentifier("editor.backToLibrary")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .bottom, spacing: 4) {
                    ForEach(tabs.openNotebooks) { notebook in
                        tabItem(notebook)
                    }
                }
                .padding(.trailing, 8)
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        }
        .frame(height: GoodNotesChromeMetrics.tabBarHeight)
        .background(tabBarColor)
    }

    private func tabItem(_ notebook: Notebook) -> some View {
        let active = tabs.activeNotebookID == notebook.id
        return HStack(spacing: 2) {
            Button {
                onSelectTab(notebook.id)
            } label: {
                Text(notebook.name)
                    .font(.system(size: 13, weight: active ? .semibold : .regular))
                    .lineLimit(1)
                    .foregroundStyle(active ? activeTabText : Color.white.opacity(0.68))
                    .padding(.leading, 12)
                    .padding(.trailing, 2)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("editor.tab.\(notebook.name)")

            Button {
                onCloseTab(notebook.id)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 18, height: 18)
                    .foregroundStyle(active ? activeTabText.opacity(0.62) : Color.white.opacity(0.52))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭标签 \(notebook.name)")
            .accessibilityIdentifier("editor.tab.close.\(notebook.name)")
        }
        .padding(.trailing, 8)
        .frame(height: GoodNotesChromeMetrics.tabBarHeight)
        .background {
            if active {
                UnevenRoundedRectangle(
                    topLeadingRadius: 9,
                    bottomLeadingRadius: 0,
                    bottomTrailingRadius: 0,
                    topTrailingRadius: 9
                )
                .fill(mainBarColor)
            }
        }
    }

    // MARK: 第二层：主工具栏

    private var mainBar: some View {
        ViewThatFits(in: .horizontal) {
            centeredMainBar
                .frame(minWidth: pencilTestTriggerEnabled ? 940 : 790)
            compactMainBar
        }
        .padding(.horizontal, 8)
        .frame(height: GoodNotesChromeMetrics.mainBarHeight)
        .background(mainBarColor)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(dividerColor)
                .frame(height: 0.5)
        }
    }

    private var centeredMainBar: some View {
        ZStack {
            primaryToolGroup
                .frame(maxWidth: .infinity)
            HStack(spacing: 0) {
                leadingGroup
                Spacer(minLength: 0)
            }
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                trailingGroup
            }
        }
        .frame(height: GoodNotesChromeMetrics.mainBarHeight)
    }

    private var compactMainBar: some View {
        HStack(spacing: 4) {
            leadingGroup
            Spacer(minLength: 2)
            primaryToolGroup
            Spacer(minLength: 2)
            trailingGroup
        }
        .frame(height: GoodNotesChromeMetrics.mainBarHeight)
    }

    // MARK: 左侧分区

    private var leadingGroup: some View {
        HStack(spacing: 3) {
            barButton(icon: "sidebar.left", label: "页面", identifier: "editor.pages",
                      isHighlighted: isSidebarOpen, action: onPages)

            barButton(icon: "magnifyingglass", label: "查找", identifier: "editor.find",
                      isHighlighted: isFindOpen, action: onFind)
                .keyboardShortcut("f", modifiers: .command)

            barButton(icon: "bookmark", label: "书签列表", identifier: "editor.bookmarks",
                      action: onBookmarks)

            Menu {
                Button {
                    onOutlineAdd()
                } label: {
                    Label("添加到大纲", systemImage: "text.badge.plus")
                }
                .accessibilityIdentifier("editor.outline.add")

                Button {
                    onOutlineView()
                } label: {
                    Label("查看大纲", systemImage: "list.bullet.indent")
                }
                .accessibilityIdentifier("editor.outline.view")
            } label: {
                barIcon("list.bullet.indent")
            }
            .accessibilityLabel("大纲")
            .accessibilityIdentifier("editor.outline")

            if let pageNumber {
                pageBadge(number: pageNumber)
            }
        }
    }

    private func pageBadge(number: Int) -> some View {
        Text("\(number) / \(pageCount)")
            .font(.system(size: 11, weight: .semibold).monospacedDigit())
            .foregroundStyle(mainBarText.opacity(0.86))
            .lineLimit(1)
            .padding(.horizontal, 5)
            .frame(height: 22)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(mainBarText.opacity(0.08))
            )
            .accessibilityLabel("第 \(number) 页，共 \(pageCount) 页")
            .accessibilityIdentifier("editor.pageIndicator")
    }

    // MARK: 中间分区：7 个一级主工具

    private var primaryToolGroup: some View {
        HStack(spacing: 3) {
            barButton(icon: "lasso", label: "套索", identifier: "tool.lasso",
                      isSelected: tools.mode == .lasso || tools.mode == .transform) {
                tools.select(.lasso)
            }

            primaryPenButton

            barButton(icon: "eraser", label: "橡皮擦", identifier: "tool.eraser",
                      isSelected: tools.mode == .eraser) {
                tools.select(.eraser)
            }

            shapeMenu

            barButton(icon: "character.textbox", label: "文本工具", identifier: "tool.text",
                      isSelected: tools.mode == .text) {
                tools.select(.text)
            }

            barButton(icon: "photo.on.rectangle", label: "选取图片", identifier: "tool.image",
                      isSelected: tools.mode == .image) {
                tools.select(.image)
            }

            barButton(icon: "character.cursor.ibeam", label: "PDF 文字选择",
                      identifier: "tool.pdfText", isSelected: tools.mode == .pdfText) {
                tools.select(tools.mode == .pdfText ? .ink : .pdfText)
            }
        }
    }

    private var primaryPenButton: some View {
        let isSelected = tools.mode == .ink
        return Button {
            tools.select(tools.kind)
        } label: {
            barIcon(tools.kind.systemImage, isSelected: isSelected)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("画笔，\(tools.kind.title)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(isSelected ? "tool.inkPrimary" : "tool.pen")
    }

    private var shapeMenu: some View {
        let isSelected = tools.mode == .shape
        return Menu {
            ForEach(ShapeKind.allCases) { kind in
                Button(kind.title, systemImage: kind.systemImage) { tools.selectShape(kind) }
                    .accessibilityIdentifier("tool.shape.\(kind.rawValue)")
            }
        } label: {
            barIcon(isSelected ? tools.shapeKind.systemImage : "square.on.circle",
                    isSelected: isSelected)
        }
        .accessibilityLabel("形状工具")
        .accessibilityValue(isSelected ? tools.shapeKind.title : "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("tool.shape")
    }

    // MARK: 右侧分区

    private var trailingGroup: some View {
        HStack(spacing: 3) {
            Menu {
                Button("照片", systemImage: "photo", action: onInsertPhoto)
                    .accessibilityIdentifier("editor.insert.photo")
                Button("相机", systemImage: "camera", action: onInsertCamera)
                    .accessibilityIdentifier("editor.insert.camera")
            } label: {
                barIcon("plus.circle")
            }
            .disabled(!insertEnabled)
            .accessibilityLabel("插入")
            .accessibilityIdentifier("editor.insert")

            zoomBadge

            Button(action: onToggleBookmark) {
                barIcon(isBookmarked ? "bookmark.fill" : "bookmark")
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isBookmarked ? "移除书签" : "添加书签")
            .accessibilityValue(isBookmarked ? "已加书签" : "未加书签")
            .accessibilityIdentifier("editor.bookmark.toggle")

            barButton(icon: "plus.rectangle.on.rectangle", label: "添加页面",
                      identifier: "editor.addPage", action: onAddPage)
                .keyboardShortcut("n", modifiers: [.command, .shift])

            Button {
                showingSharePopover = true
            } label: {
                barIcon("square.and.arrow.up")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("分享")
            .accessibilityIdentifier("editor.share")
            .keyboardShortcut("e", modifiers: [.command, .shift])
            .popover(isPresented: $showingSharePopover, arrowEdge: .top) {
                sharePopoverContent()
            }

            barButton(icon: "arrow.up.left.and.arrow.down.right", label: "全屏",
                      identifier: "editor.focus", action: onFocus)

            barButton(icon: "slider.horizontal.3", label: "设置",
                      identifier: "editor.settings", action: onSettings)

            Button {
                showingMoreMenu = true
            } label: {
                barIcon("ellipsis.circle")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("更多")
            .accessibilityIdentifier("editor.more")
            .popover(isPresented: $showingMoreMenu, arrowEdge: .top) {
                moreMenuContent()
            }

            if pencilTestTriggerEnabled {
                barButton(icon: "hand.tap", label: "测试 Pencil 捏压",
                          identifier: "editor.test.pencilSqueeze", action: onPencilTestTrigger)
            }
        }
    }

    private var zoomBadge: some View {
        Text(zoom, format: .percent.precision(.fractionLength(0)))
            .font(.system(size: 10, weight: .semibold).monospacedDigit())
            .foregroundStyle(mainBarText.opacity(0.78))
            .lineLimit(1)
            .padding(.horizontal, 4)
            .frame(minWidth: 34, minHeight: 22)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(mainBarText.opacity(0.08))
            )
            .accessibilityIdentifier("editor.zoom")
    }

    // MARK: 通用按钮

    private func barButton(icon: String, label: String, identifier: String,
                           isSelected: Bool = false, isHighlighted: Bool = false,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            barIcon(icon, isSelected: isSelected, isHighlighted: isHighlighted)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }

    private func barIcon(_ name: String, isSelected: Bool = false,
                         isHighlighted: Bool = false) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(isSelected ? selectedFill : (isHighlighted ? highlightFill : Color.clear))
            Image(systemName: name)
                .font(.system(size: 14, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? Color.accentColor : mainBarText)
        }
        .frame(width: 28, height: 32)
        .contentShape(Rectangle())
    }
}
