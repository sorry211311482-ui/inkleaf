import SwiftUI

enum GoodNotesChromeMetrics {
    // 现代深浅色自适应主顶栏色板（#164）
    static let lightTabBar = Color(red: 0.949, green: 0.957, blue: 0.969)    // #F2F4F7
    static let darkTabBar = Color(red: 0.078, green: 0.086, blue: 0.098)     // #141619
    static let darkMainBar = Color(red: 0.110, green: 0.118, blue: 0.133)    // #1C1E22
    static let lightAccent = Color(red: 0.08, green: 0.46, blue: 0.96)
    static let darkAccent = Color(red: 0.30, green: 0.66, blue: 1.0)
    static let lightInk = Color(red: 0.18, green: 0.20, blue: 0.25)
    static let darkInk = Color.white.opacity(0.86)
    static let tabBarHeight: CGFloat = 34
    static let mainBarHeight: CGFloat = 44
    static var totalHeight: CGFloat { tabBarHeight + mainBarHeight }

    static func accent(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? darkAccent : lightAccent
    }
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

    @Environment(\.colorScheme) private var colorScheme
    @Namespace private var primarySelectionNamespace
    @State private var infoTabID: UUID?
    @State private var tabNameDraft = ""

    private var isDark: Bool { colorScheme == .dark }
    private var tabBarColor: Color { isDark ? GoodNotesChromeMetrics.darkTabBar : GoodNotesChromeMetrics.lightTabBar }
    private var activeTabFill: Color { isDark ? GoodNotesChromeMetrics.darkMainBar : Color.white.opacity(0.96) }
    private var accentColor: Color { GoodNotesChromeMetrics.accent(for: colorScheme) }
    private var mainBarIconColor: Color { isDark ? GoodNotesChromeMetrics.darkInk : GoodNotesChromeMetrics.lightInk }
    private var activeTabTextColor: Color { isDark ? Color.white.opacity(0.94) : Color(red: 0.11, green: 0.13, blue: 0.18) }
    private var inactiveTabTextColor: Color { isDark ? Color.white.opacity(0.62) : Color(red: 0.38, green: 0.41, blue: 0.47) }
    private var tabIconMutedColor: Color { isDark ? Color.white.opacity(0.76) : Color(red: 0.28, green: 0.31, blue: 0.37) }
    private var tabDividerColor: Color { isDark ? Color.white.opacity(0.12) : Color.black.opacity(0.09) }
    private var bottomHairlineColor: Color { isDark ? Color.white.opacity(0.09) : Color.black.opacity(0.08) }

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
                    .font(.system(size: 15.5, weight: .medium))
                    .frame(width: 44, height: GoodNotesChromeMetrics.tabBarHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(tabIconMutedColor)
            .accessibilityLabel("返回书架")
            .accessibilityIdentifier("editor.backToLibrary")

            GeometryReader { geometry in
                let tabWidth = resolvedTabWidth(for: geometry.size.width)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 0) {
                        ForEach(Array(tabs.openNotebooks.enumerated()), id: \.element.id) { index, notebook in
                            if index > 0, notebook.id != tabs.activeNotebookID,
                               tabs.openNotebooks[index - 1].id != tabs.activeNotebookID {
                                Rectangle()
                                    .fill(tabDividerColor)
                                    .frame(width: 1, height: 15)
                                    .accessibilityHidden(true)
                            }
                            tabItem(notebook, width: tabWidth)
                        }
                    }
                    .padding(.trailing, 8)
                }
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            }
            .frame(maxWidth: .infinity, maxHeight: GoodNotesChromeMetrics.tabBarHeight)
        }
        .frame(height: GoodNotesChromeMetrics.tabBarHeight)
        .background { tabBarColor.ignoresSafeArea(edges: .top) }
    }

    /// 宽敞均布的标签宽度计算：标签数量较少时提供 148–240pt 舒展弹性宽度，超多标签时按 148pt 平滑横滑。
    private func resolvedTabWidth(for availableWidth: CGFloat) -> CGFloat {
        let usableWidth = max(148, availableWidth - 8)
        let count = max(1, tabs.openNotebooks.count)
        let dividerWidth = CGFloat(max(0, count - 1))
        let evenWidth = floor((usableWidth - dividerWidth) / CGFloat(count))
        return min(240, max(148, evenWidth))
    }

    private func tabItem(_ notebook: Notebook, width: CGFloat) -> some View {
        let active = tabs.activeNotebookID == notebook.id
        return HStack(spacing: 4) {
            Button {
                onSelectTab(notebook.id)
            } label: {
                HStack(spacing: 0) {
                    Text(notebook.name)
                        .font(.system(size: 13.5, weight: active ? .semibold : .regular))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .foregroundStyle(active ? activeTabTextColor : inactiveTabTextColor)
                    Spacer(minLength: 0)
                }
                .padding(.leading, 14)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("editor.tab.\(notebook.name)")

            HStack(spacing: 2) {
                if active && showsEditorActions { tabInfoButton(notebook) }

                Button {
                    onCloseTab(notebook.id)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .semibold))
                        .frame(width: 22, height: 24)
                        .foregroundStyle(active ? tabIconMutedColor : inactiveTabTextColor.opacity(0.75))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭标签 \(notebook.name)")
                .accessibilityIdentifier("editor.tab.close.\(notebook.name)")
            }
            .padding(.trailing, 8)
        }
        .frame(width: width, height: GoodNotesChromeMetrics.tabBarHeight)
        .background {
            if active {
                UnevenRoundedRectangle(
                    topLeadingRadius: 10,
                    bottomLeadingRadius: 0,
                    bottomTrailingRadius: 0,
                    topTrailingRadius: 10,
                    style: .continuous
                )
                .fill(activeTabFill)
                .overlay {
                    if !isDark {
                        UnevenRoundedRectangle(
                            topLeadingRadius: 10,
                            bottomLeadingRadius: 0,
                            bottomTrailingRadius: 0,
                            topTrailingRadius: 10,
                            style: .continuous
                        )
                        .strokeBorder(Color.black.opacity(0.05), lineWidth: 0.5)
                    }
                }
                .padding(.top, 2)
            }
        }
        .background(alignment: .leading) {
            if active && showsEditorActions {
                HStack(spacing: 0) {
                    if let pageNumber {
                        Text("\(pageNumber) / \(pageCount)")
                            .font(.system(size: 1))
                            .opacity(0.001)
                            .frame(width: 1, height: 1)
                            .allowsHitTesting(false)
                            .accessibilityLabel("第 \(pageNumber) 页，共 \(pageCount) 页")
                            .accessibilityIdentifier("editor.pageIndicator")
                    }
                    Text("\(Int((zoom * 100).rounded()))%")
                        .font(.system(size: 1))
                        .opacity(0.001)
                        .frame(width: 1, height: 1)
                        .allowsHitTesting(false)
                        .accessibilityLabel("缩放 \(Int((zoom * 100).rounded()))%")
                        .accessibilityIdentifier("editor.zoom")
                }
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
                .foregroundStyle(tabIconMutedColor)
                .frame(width: 20, height: 26)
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
                .frame(minWidth: (canJumpBack || onStudyFlashcards != nil) ? 860 : 748)
            ScrollView(.horizontal, showsIndicators: false) { compactMainBar }
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        }
        .padding(.horizontal, 12)
        .frame(height: GoodNotesChromeMetrics.mainBarHeight)
        .background {
            if isDark {
                GoodNotesChromeMetrics.darkMainBar
            } else {
                ZStack {
                    Rectangle().fill(.regularMaterial)
                    Color.white.opacity(0.88)
                }
            }
        }
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(bottomHairlineColor)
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
        HStack(spacing: 6) {
            leadingGroup
            Spacer(minLength: 4)
            primaryToolGroup
            Spacer(minLength: 4)
            trailingGroup
        }
        .frame(height: GoodNotesChromeMetrics.mainBarHeight)
    }

    // MARK: 左侧分区

    private var leadingGroup: some View {
        HStack(spacing: 6) {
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
                            .font(.system(size: 12, weight: .semibold))
                        Text("返回跳转前")
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(accentColor)
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(
                        Capsule()
                            .fill(accentColor.opacity(isDark ? 0.20 : 0.12))
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(accentColor.opacity(isDark ? 0.36 : 0.24), lineWidth: 0.65)
                    )
                    .contentShape(Capsule())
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
                            .font(.system(size: 12, weight: .semibold))
                        Text("练习闪卡")
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(accentColor)
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(
                        Capsule()
                            .fill(accentColor.opacity(isDark ? 0.20 : 0.12))
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(accentColor.opacity(isDark ? 0.36 : 0.24), lineWidth: 0.65)
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .fixedSize()
                .accessibilityIdentifier("editor.studyFlashcards")
                .padding(.leading, 2)
            }
        }
    }

    // MARK: 中间分区：一级主工具

    private var primaryToolGroup: some View {
        HStack(spacing: 5) {
            barButton(icon: "lasso", label: "套索", identifier: "tool.lasso",
                      isSelected: !isReadOnlyMode && overlayTool == nil && (tools.mode == .lasso || tools.mode == .transform),
                      isPrimaryTool: true) {
                selectPrimary { tools.select(.lasso) }
            }
            .disabled(isReadOnlyMode)

            primaryPenButton
                .disabled(isReadOnlyMode)

            barButton(icon: "eraser", label: "橡皮擦", identifier: "tool.eraser",
                      isSelected: !isReadOnlyMode && overlayTool == nil && tools.mode == .eraser,
                      isPrimaryTool: true) {
                selectPrimary { tools.select(.eraser) }
            }
            .disabled(isReadOnlyMode)

            barButton(icon: "character.textbox", label: "文本工具", identifier: "tool.text",
                      isSelected: !isReadOnlyMode && overlayTool == nil && tools.mode == .text,
                      isPrimaryTool: true) {
                selectPrimary { tools.select(.text) }
            }
            .disabled(isReadOnlyMode)

            shapeMenu
                .disabled(isReadOnlyMode)

            barButton(icon: "photo.on.rectangle", label: "选取图片", identifier: "tool.image",
                      isSelected: !isReadOnlyMode && overlayTool == nil && tools.mode == .image,
                      isPrimaryTool: true) {
                selectPrimary { tools.select(.image) }
            }
            .disabled(isReadOnlyMode)

            barButton(icon: "bandage", label: "遮挡胶带", identifier: "tool.tape",
                      isSelected: !isReadOnlyMode && overlayTool == .tape,
                      isPrimaryTool: true) { onSelectOverlayTool(.tape) }
                .disabled(isReadOnlyMode)

            barButton(icon: "wand.and.rays", label: "激光笔", identifier: "tool.laser",
                      isSelected: !isReadOnlyMode && overlayTool == .laser,
                      isPrimaryTool: true) { onSelectOverlayTool(.laser) }
                .disabled(isReadOnlyMode)

            // 阅读模式下仍允许一键开关 PDF 划词；进入阅读模式时不自动选中它，
            // 以保证页内链接与翻页滚动默认不被遮挡。
            barButton(icon: "character.cursor.ibeam", label: "PDF 文字选择",
                      identifier: "tool.pdfText",
                      isSelected: overlayTool == nil && tools.mode == .pdfText,
                      isPrimaryTool: true) {
                let shouldSelect = overlayTool != nil || tools.mode != .pdfText
                selectPrimary { tools.select(shouldSelect ? .pdfText : .ink) }
            }
            .disabled(isReadOnlyMode && !allowPDFTextInReadOnly)
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.84), value: tools.mode)
        .animation(.spring(response: 0.28, dampingFraction: 0.84), value: overlayTool)
    }

    private func selectPrimary(_ action: () -> Void) {
        onSelectOverlayTool(nil)
        action()
    }

    private var primaryPenButton: some View {
        let isSelected = !isReadOnlyMode && overlayTool == nil && tools.mode == .ink
        return barButton(icon: "pencil.and.scribble", label: "画笔，\(tools.kind.title)",
                         identifier: tools.mode == .ink ? "tool.inkPrimary" : "tool.pen",
                         isSelected: isSelected,
                         isPrimaryTool: true) {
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
                    isSelected: isSelected,
                    isPrimaryTool: true)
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
        HStack(spacing: 6) {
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
                barIcon("square.and.arrow.up", isHighlighted: showingSharePopover)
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
                barIcon("ellipsis.circle", isHighlighted: showingMoreMenu)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("更多")
            .accessibilityIdentifier("editor.more")
            .popover(isPresented: $showingMoreMenu, arrowEdge: .top) {
                moreMenuContent()
            }
        }
    }

    // MARK: 通用按钮

    private func barButton(icon: String, label: String, identifier: String,
                           isSelected: Bool = false, isHighlighted: Bool = false,
                           isPrimaryTool: Bool = false,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            barIcon(icon, isSelected: isSelected, isHighlighted: isHighlighted, isPrimaryTool: isPrimaryTool)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }

    private func barIcon(_ name: String, isSelected: Bool = false,
                         isHighlighted: Bool = false,
                         isPrimaryTool: Bool = false) -> some View {
        ZStack {
            if isSelected {
                if isPrimaryTool {
                    Capsule()
                        .fill(accentColor.opacity(isDark ? 0.22 : 0.14))
                        .matchedGeometryEffect(id: "primaryToolSelection", in: primarySelectionNamespace)
                } else {
                    Capsule()
                        .fill(accentColor.opacity(isDark ? 0.22 : 0.14))
                }
            } else if isHighlighted {
                Capsule()
                    .fill(isDark ? Color.white.opacity(0.12) : Color.black.opacity(0.06))
            }
            Image(systemName: name)
                .font(.system(size: 16, weight: (isSelected || isHighlighted) ? .semibold : .medium))
                .foregroundStyle(isSelected ? accentColor : (isHighlighted ? activeTabTextColor : mainBarIconColor))
        }
        .frame(width: 38, height: 32)
        .contentShape(Capsule())
    }
}
