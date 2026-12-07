import SwiftUI

enum GoodNotesChromeMetrics {
    static let navy = Color(red: 0.102, green: 0.176, blue: 0.282)
    static let royal = Color(red: 0.137, green: 0.294, blue: 0.486)
    static let sky = Color(red: 0.486, green: 0.769, blue: 0.973)
    static let selectedInk = Color(red: 19.0 / 255, green: 41.0 / 255, blue: 66.0 / 255)
    static let white = Color.white.opacity(0.92)
    static let tabBarHeight: CGFloat = 36
    static let mainBarHeight: CGFloat = 46
    static var totalHeight: CGFloat { tabBarHeight + mainBarHeight }
}

/// 两层主栏：笔记本标签、居中的工具和两侧文稿操作。
struct GoodNotesTopChrome<ShareContent: View, MoreContent: View>: View {
    let tabs: OpenNotebookTabs
    @Bindable var tools: DrawingToolState
    let isSidebarOpen: Bool
    let isFindOpen: Bool
    let isReadOnlyMode: Bool
    let overlayTool: PageOverlayTool?
    let paperDescription: String
    let pageNumber: Int?
    let pageCount: Int
    let zoom: CGFloat
    let isBookmarked: Bool
    let insertEnabled: Bool
    let pencilTestTriggerEnabled: Bool
    var showsEditorActions = true
    var canJumpBack: Bool = false
    var jumpBackCount: Int = 0
    var isAISidebarOpen: Bool = false
    /// 阅读模式下仍保留 PDF 划词按钮；为 false 时恢复旧版全部禁用。
    var allowPDFTextInReadOnly: Bool = true
    @Binding var showingSharePopover: Bool
    @Binding var showingMoreMenu: Bool

    var onRenameTab: (UUID, String) -> Void
    var onReadOnlyToggle: () -> Void
    var onJumpBack: (() -> Void)? = nil
    var onToggleAISidebar: (() -> Void)? = nil
    var onSelectOverlayTool: (PageOverlayTool?) -> Void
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
    var onRepeatPenTap: (() -> Void)? = nil
    var onStudyFlashcards: (() -> Void)? = nil
    @ViewBuilder var sharePopoverContent: () -> ShareContent
    @ViewBuilder var moreMenuContent: () -> MoreContent

    @State private var infoTabID: UUID?
    @State private var tabNameDraft = ""
    private let tabBarColor = GoodNotesChromeMetrics.navy
    private let mainBarColor = GoodNotesChromeMetrics.royal
    private let mainBarText = GoodNotesChromeMetrics.white

    var body: some View {
        VStack(spacing: 0) {
            tabBar
            if showsEditorActions { mainBar }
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
                HStack(spacing: 0) {
                    ForEach(Array(tabs.openNotebooks.enumerated()), id: \.element.id) { index, notebook in
                        if index > 0, notebook.id != tabs.activeNotebookID,
                           tabs.openNotebooks[index - 1].id != tabs.activeNotebookID {
                            Rectangle()
                                .fill(.white.opacity(0.16))
                                .frame(width: 1, height: 16)
                                .accessibilityHidden(true)
                        }
                        tabItem(notebook)
                    }
                }
                .padding(.trailing, 8)
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)

            if showsEditorActions {
                compatibilityUtilities
                    .padding(.horizontal, 7)
            }
        }
        .frame(height: GoodNotesChromeMetrics.tabBarHeight)
        .background { tabBarColor.ignoresSafeArea(edges: .top) }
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
                    .foregroundStyle(mainBarText)
                    .padding(.leading, 12)
                    .padding(.trailing, 2)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("editor.tab.\(notebook.name)")

            if active && showsEditorActions { tabInfoButton(notebook) }

            Button {
                onCloseTab(notebook.id)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 18, height: 18)
                    .foregroundStyle(mainBarText.opacity(0.74))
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

    private func tabInfoButton(_ notebook: Notebook) -> some View {
        Button {
            tabNameDraft = notebook.name
            infoTabID = notebook.id
        } label: {
            Image(systemName: "chevron.down")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(mainBarText)
                .frame(width: 20, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("文稿信息")
        .accessibilityIdentifier("editor.tab.info")
        .popover(isPresented: Binding(
            get: { infoTabID == notebook.id },
            set: { if !$0 { infoTabID = nil } }
        ), arrowEdge: .top) {
            VStack(alignment: .leading, spacing: 12) {
                Text("文稿信息").font(.headline)
                TextField("文稿名称", text: $tabNameDraft)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("editor.tab.info.name")
                    .onSubmit { renameTab(notebook.id) }

                LabeledContent("总页数", value: "\(pageCount) 页")
                LabeledContent("当前纸张", value: paperDescription)
                Button("完成") { renameTab(notebook.id) }
                    .buttonStyle(.borderedProminent)
                    .disabled(tabNameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("editor.tab.info.done")
            }
            .font(.subheadline)
            .padding(18)
            .frame(width: 285)
        }
    }

    private func renameTab(_ id: UUID) {
        guard !tabNameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        onRenameTab(id, tabNameDraft)
        infoTabID = nil
    }

    // MARK: 第二层：主工具栏

    private var mainBar: some View {
        ViewThatFits(in: .horizontal) {
            centeredMainBar
                .frame(minWidth: canJumpBack ? 760 : 640)
            ScrollView(.horizontal, showsIndicators: false) { compactMainBar }
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        }
        .padding(.horizontal, 8)
        .frame(height: GoodNotesChromeMetrics.mainBarHeight)
        .background(mainBarColor)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(.white.opacity(0.10))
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

            barButton(icon: isReadOnlyMode ? "book.pages" : "pencil.and.outline",
                      label: isReadOnlyMode ? "恢复编辑" : "进入阅读模式",
                      identifier: "editor.readOnlyToggle", isSelected: isReadOnlyMode,
                      action: onReadOnlyToggle)

            if canJumpBack, let onJumpBack {
                Button(action: onJumpBack) {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.uturn.backward")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text("返回跳转前")
                            .font(.system(size: 11.5, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(mainBarText)
                    .padding(.horizontal, 8)
                    .frame(height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(GoodNotesChromeMetrics.sky.opacity(0.22))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(GoodNotesChromeMetrics.sky.opacity(0.55), lineWidth: 0.8)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
                .fixedSize()
                .accessibilityLabel("返回跳转前")
                .accessibilityValue("\(max(1, jumpBackCount)) 步")
                .accessibilityHint("回到 PDF 链接或目录跳转前的位置")
                .accessibilityIdentifier("editor.pdf.jumpBack")
                .padding(.leading, 2)
            }

            if let onStudyFlashcards {
                Button(action: onStudyFlashcards) {
                    HStack(spacing: 4) {
                        Image(systemName: "rectangle.stack.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text("练习闪卡")
                            .font(.system(size: 11.5, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(mainBarText)
                    .padding(.horizontal, 9)
                    .frame(height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(GoodNotesChromeMetrics.sky.opacity(0.24))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(GoodNotesChromeMetrics.sky.opacity(0.55), lineWidth: 0.8)
                    )
                }
                .buttonStyle(.plain)
                .fixedSize()
                .accessibilityIdentifier("editor.studyFlashcards")
                .padding(.leading, 2)
            }
        }
    }

    // Keep older controls directly reachable without adding a second row of primary icons.
    private var compatibilityUtilities: some View {
        HStack(spacing: 1) {
            auxiliaryButton("bookmark", "书签列表", "editor.bookmarks", action: onBookmarks)
            Menu {
                Button("添加到大纲", systemImage: "text.badge.plus", action: onOutlineAdd)
                    .disabled(isReadOnlyMode)
                    .accessibilityIdentifier("editor.outline.add")
                Button("查看大纲", systemImage: "list.bullet.indent", action: onOutlineView)
                    .accessibilityIdentifier("editor.outline.view")
            } label: {
                auxiliaryIcon("list.bullet.indent")
            }
            .accessibilityLabel("大纲")
            .accessibilityIdentifier("editor.outline")
            if let pageNumber { pageBadge(number: pageNumber) }
            Menu {
                Button("照片", systemImage: "photo", action: onInsertPhoto)
                    .accessibilityIdentifier("editor.insert.photo")
                Button("相机", systemImage: "camera", action: onInsertCamera)
                    .accessibilityIdentifier("editor.insert.camera")
            } label: {
                auxiliaryIcon("plus.circle")
            }
            .disabled(!insertEnabled || isReadOnlyMode)
            .accessibilityLabel("插入")
            .accessibilityIdentifier("editor.insert")
            zoomBadge
            auxiliaryButton(isBookmarked ? "bookmark.fill" : "bookmark",
                            isBookmarked ? "移除书签" : "添加书签", "editor.bookmark.toggle",
                            action: onToggleBookmark)
                .accessibilityValue(isBookmarked ? "已加书签" : "未加书签")
            auxiliaryButton("arrow.up.left.and.arrow.down.right", "全屏", "editor.focus", action: onFocus)
            auxiliaryButton("slider.horizontal.3", "设置", "editor.settings", action: onSettings)
            if pencilTestTriggerEnabled {
                auxiliaryButton("hand.tap", "测试 Pencil 捏压", "editor.test.pencilSqueeze",
                                action: onPencilTestTrigger)
            }
        }
        .fixedSize()
        .foregroundStyle(Color.white.opacity(0.54))
        .opacity(0.36)
        .accessibilityElement(children: .contain)
    }

    private func auxiliaryButton(_ icon: String, _ label: String, _ id: String,
                                 action: @escaping () -> Void) -> some View {
        Button(action: action) { auxiliaryIcon(icon) }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            .accessibilityIdentifier(id)
    }

    private func auxiliaryIcon(_ icon: String) -> some View {
        Image(systemName: icon)
            .font(.system(size: 9, weight: .medium))
            .frame(width: 20, height: 32)
            .contentShape(Rectangle())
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

    // MARK: 中间分区：一级主工具

    private var primaryToolGroup: some View {
        HStack(spacing: 3) {
            barButton(icon: "lasso", label: "套索", identifier: "tool.lasso",
                      isSelected: !isReadOnlyMode && overlayTool == nil && (tools.mode == .lasso || tools.mode == .transform)) {
                selectPrimary { tools.select(.lasso) }
            }
            .disabled(isReadOnlyMode)

            primaryPenButton
                .disabled(isReadOnlyMode)

            barButton(icon: "eraser", label: "橡皮擦", identifier: "tool.eraser",
                      isSelected: !isReadOnlyMode && overlayTool == nil && tools.mode == .eraser) {
                selectPrimary { tools.select(.eraser) }
            }
            .disabled(isReadOnlyMode)

            barButton(icon: "character.textbox", label: "文本工具", identifier: "tool.text",
                      isSelected: !isReadOnlyMode && overlayTool == nil && tools.mode == .text) {
                selectPrimary { tools.select(.text) }
            }
            .disabled(isReadOnlyMode)

            shapeMenu
                .disabled(isReadOnlyMode)

            barButton(icon: "photo.on.rectangle", label: "选取图片", identifier: "tool.image",
                      isSelected: !isReadOnlyMode && overlayTool == nil && tools.mode == .image) {
                selectPrimary { tools.select(.image) }
            }
            .disabled(isReadOnlyMode)

            barButton(icon: "bandage", label: "遮挡胶带", identifier: "tool.tape",
                      isSelected: !isReadOnlyMode && overlayTool == .tape) { onSelectOverlayTool(.tape) }
                .disabled(isReadOnlyMode)

            barButton(icon: "wand.and.rays", label: "激光笔", identifier: "tool.laser",
                      isSelected: !isReadOnlyMode && overlayTool == .laser) { onSelectOverlayTool(.laser) }
                .disabled(isReadOnlyMode)

            // 阅读模式下仍允许一键开关 PDF 划词；进入阅读模式时不自动选中它，
            // 以保证页内链接与翻页滚动默认不被遮挡。
            barButton(icon: "character.cursor.ibeam", label: "PDF 文字选择",
                      identifier: "tool.pdfText",
                      isSelected: overlayTool == nil && tools.mode == .pdfText) {
                let shouldSelect = overlayTool != nil || tools.mode != .pdfText
                selectPrimary { tools.select(shouldSelect ? .pdfText : .ink) }
            }
            .disabled(isReadOnlyMode && !allowPDFTextInReadOnly)
        }
    }

    private func selectPrimary(_ action: () -> Void) {
        onSelectOverlayTool(nil)
        action()
    }

    private var primaryPenButton: some View {
        let isSelected = !isReadOnlyMode && overlayTool == nil && tools.mode == .ink
        return barButton(icon: "pencil.and.scribble", label: "画笔，\(tools.kind.title)",
                         identifier: tools.mode == .ink ? "tool.inkPrimary" : "tool.pen",
                         isSelected: isSelected) {
            if isSelected {
                onRepeatPenTap?()
            } else {
                selectPrimary { tools.select(tools.kind) }
            }
        }
    }

    private var shapeMenu: some View {
        let isSelected = !isReadOnlyMode && overlayTool == nil && tools.mode == .shape
        return Menu {
            ForEach(ShapeKind.allCases) { kind in
                Button(kind.title, systemImage: kind.systemImage) { selectPrimary { tools.selectShape(kind) } }
                    .accessibilityIdentifier("tool.shape.\(kind.rawValue)")
            }
        } label: {
            barIcon(isSelected && !tools.isAutoShape ? tools.shapeKind.systemImage : "square.on.circle",
                    isSelected: isSelected)
        } primaryAction: {
            selectPrimary { tools.selectAutoShape() }
        }
        .accessibilityLabel("形状工具")
        .accessibilityValue(isSelected ? (tools.isAutoShape ? "智能识形" : tools.shapeKind.title) : "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("tool.shape")
    }

    // MARK: 右侧分区

    private var trailingGroup: some View {
        HStack(spacing: 3) {
            if let onToggleAISidebar {
                barButton(icon: "sparkles", label: "AI 助手", identifier: "editor.aiSidebar",
                          isHighlighted: isAISidebarOpen, action: onToggleAISidebar)
                    .keyboardShortcut("a", modifiers: [.command, .shift])
            }

            barButton(icon: "doc.badge.plus", label: "添加页面",
                      identifier: "editor.addPage", action: onAddPage)
                .disabled(isReadOnlyMode)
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
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? GoodNotesChromeMetrics.sky : (isHighlighted ? .white.opacity(0.14) : .clear))
            Image(systemName: name)
                .font(.system(size: 14, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? GoodNotesChromeMetrics.selectedInk : mainBarText)
        }
        .frame(width: 34, height: 32)
        .contentShape(Rectangle())
    }
}
