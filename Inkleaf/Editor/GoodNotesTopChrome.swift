import SwiftUI

enum GoodNotesChromeMetrics {
    static let tabBarHeight: CGFloat = 36
    static let mainBarHeight: CGFloat = 46
    static var totalHeight: CGFloat { tabBarHeight + mainBarHeight }
}

/// GoodNotes 风格双层顶栏：多笔记本标签 + 主工具栏。
///
/// 原生导航栏由 EditorView 隐藏；返回书架、页面/查找/书签/大纲、插入、分享、
/// 更多菜单与测试触发按钮都集中在这里，避免和后续 FloatingToolBar 的 tool.* ID 冲突。
struct GoodNotesTopChrome<MoreContent: View>: View {
    let tabs: OpenNotebookTabs
    let pageNumber: Int?
    let pageCount: Int
    let zoom: CGFloat
    let isBookmarked: Bool
    let insertEnabled: Bool
    let pencilTestTriggerEnabled: Bool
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
    var onExportPDFAll: () -> Void
    var onExportPDFCurrent: () -> Void
    var onExportImageCurrent: () -> Void
    var onPrint: () -> Void
    var onExportNative: () -> Void
    var onPencilTestTrigger: () -> Void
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
        HStack(spacing: 7) {
            chromeButton(icon: "square.grid.2x2", label: "页面",
                         identifier: "editor.pages", action: onPages)
            chromeButton(icon: "magnifyingglass", label: "查找",
                         identifier: "editor.find", action: onFind)
                .keyboardShortcut("f", modifiers: .command)
            chromeButton(icon: "bookmark", label: "书签列表",
                         identifier: "editor.bookmarks", action: onBookmarks)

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
                chromeIcon("list.bullet.indent")
            }
            .accessibilityLabel("大纲")
            .accessibilityIdentifier("editor.outline")

            if let pageNumber {
                Text("\(pageNumber) / \(pageCount)")
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(mainBarText.opacity(0.78))
                    .accessibilityLabel("第 \(pageNumber) 页，共 \(pageCount) 页")
                    .accessibilityIdentifier("editor.pageIndicator")
                    .padding(.horizontal, 2)
            }

            Spacer(minLength: 6)

            Menu {
                Button("照片", systemImage: "photo", action: onInsertPhoto)
                    .accessibilityIdentifier("editor.insert.photo")
                Button("相机", systemImage: "camera", action: onInsertCamera)
                    .accessibilityIdentifier("editor.insert.camera")
            } label: {
                chromeIcon("plus.circle")
            }
            .disabled(!insertEnabled)
            .accessibilityLabel("插入")
            .accessibilityIdentifier("editor.insert")

            Button(action: onToggleBookmark) {
                chromeIcon(isBookmarked ? "bookmark.fill" : "bookmark")
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isBookmarked ? "移除书签" : "添加书签")
            .accessibilityValue(isBookmarked ? "已加书签" : "未加书签")
            .accessibilityIdentifier("editor.bookmark.toggle")

            Text(zoom, format: .percent.precision(.fractionLength(0)))
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(mainBarText.opacity(0.72))
                .accessibilityIdentifier("editor.zoom")

            chromeButton(icon: "arrow.up.left.and.arrow.down.right", label: "全屏",
                         identifier: "editor.focus", action: onFocus)
            chromeButton(icon: "slider.horizontal.3", label: "设置",
                         identifier: "editor.settings", action: onSettings)

            Spacer(minLength: 6)

            chromeButton(icon: "plus.rectangle.on.rectangle", label: "添加页面",
                         identifier: "editor.addPage", action: onAddPage)
                .keyboardShortcut("n", modifiers: [.command, .shift])

            Menu {
                Button("导出 PDF（全部页面）", action: onExportPDFAll)
                    .accessibilityIdentifier("editor.export.pdfAll")
                Button("导出 PDF（当前页）", action: onExportPDFCurrent)
                    .accessibilityIdentifier("editor.export.pdfCurrent")
                Button("导出图片（当前页）", action: onExportImageCurrent)
                    .accessibilityIdentifier("editor.export.imageCurrent")
                Button("打印", action: onPrint)
                    .accessibilityIdentifier("editor.export.print")
                Button("导出 Inkleaf 文件", action: onExportNative)
                    .accessibilityIdentifier("editor.export.native")
            } label: {
                chromeIcon("square.and.arrow.up")
            }
            .accessibilityLabel("分享")
            .accessibilityIdentifier("editor.share")
            .keyboardShortcut("e", modifiers: [.command, .shift])

            Button {
                showingMoreMenu = true
            } label: {
                chromeIcon("ellipsis.circle")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("更多")
            .accessibilityIdentifier("editor.more")
            .popover(isPresented: $showingMoreMenu, arrowEdge: .top) {
                moreMenuContent()
            }

            if pencilTestTriggerEnabled {
                Button(action: onPencilTestTrigger) {
                    chromeIcon("hand.tap")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("测试 Pencil 捏压")
                .accessibilityIdentifier("editor.test.pencilSqueeze")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: GoodNotesChromeMetrics.mainBarHeight)
        .background(mainBarColor)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(dividerColor)
                .frame(height: 0.5)
        }
    }

    private func chromeButton(icon: String, label: String, identifier: String,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            chromeIcon(icon)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }

    private func chromeIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(mainBarText)
            .frame(width: 30, height: 34)
            .contentShape(Rectangle())
    }
}
