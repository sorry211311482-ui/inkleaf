import SwiftUI

/// 编辑器右上角「更多」气泡卡片：页眉缩略图、快捷页面操作、模板与危险操作。
///
/// 整个视图独立于 `EditorView`，方便 #108/#109 的悬浮工具栏改造并行开发。
struct EditorMoreMenuView: View {
    @Environment(\.dismiss) private var dismiss

    let model: EditorModel
    let pageID: UUID
    let pageNumber: Int
    let pageCount: Int
    let settings: AppSettings
    var sourceURL: URL? = nil
    var onOpenSourceURL: ((URL) -> Void)? = nil

    var onToggleBookmark: () -> Void
    var onDuplicatePage: () -> Void
    var onRotatePage: (Bool) -> Void
    var onAddToOutline: () -> Void
    var onScrollDirectionChange: (ScrollDirection) -> Void
    var onPageFitModeChange: ((PageFitMode) -> Void)? = nil
    var onResetZoom: (() -> Void)? = nil
    var onFocus: (() -> Void)? = nil
    var onOpenSettings: () -> Void
    var onChangeTemplate: (PaperTemplate) -> Void
    var onJumpToPageNumber: (Int) -> Void
    /// 旧版“弹出第二层前往页 sheet”入口，保留以兼容既有调用方。
    var onGotoPage: (() -> Void)? = nil
    var onClearPage: () -> Void
    var onDeletePage: () -> Void

    @State private var showsTemplates = false
    @State private var showsScrollDirections = false
    @State private var showsPageFitModes = false
    @State private var goToPageDraft = ""
    @Bindable private var layoutSettings = EditorLayoutSettings.shared

    private var page: Page {
        model.pages.first(where: { $0.id == pageID }) ?? Page(template: .blank)
    }

    private var isPDFPage: Bool { page.pdfSource != nil }

    private var isBookmarked: Bool { model.isBookmarked(pageID) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                header
                quickActions
                pageActions
                dangerActions
            }
            .padding(16)
        }
        .frame(width: 336)
        .frame(maxHeight: 780)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
        .overlay {
            RoundedRectangle(cornerRadius: 24)
                .strokeBorder(Color.primary.opacity(0.08))
        }
        .presentationCompactAdaptation(.popover)
    }

    // MARK: 页眉

    private var header: some View {
        HStack(spacing: 14) {
            EditorMoreThumbnail(model: model, page: page)
                .frame(width: 58)

            VStack(alignment: .leading, spacing: 3) {
                Text("更多")
                    .font(.title3.weight(.bold))
                Text("页面 \(pageNumber) / \(pageCount)")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("editor.more.pageHeader")
            }

            Spacer(minLength: 0)
        }
        .padding(.bottom, 2)
    }

    // MARK: 快捷操作

    private var quickActions: some View {
        group {
            if let sourceURL {
                menuRow(
                    title: "打开原网页",
                    icon: "safari",
                    identifier: "editor.more.openSourceURL",
                    trailing: sourceURL.host() ?? sourceURL.absoluteString,
                    trailingChevron: true,
                    action: { onOpenSourceURL?(sourceURL) }
                )
                divider
            }
            menuRow(title: isBookmarked ? "移除书签" : "添加到书签",
                    icon: isBookmarked ? "bookmark.fill" : "bookmark",
                    identifier: "editor.more.bookmark",
                    action: onToggleBookmark)
            divider
            menuRow(title: "拷贝页面", icon: "doc.on.doc",
                    identifier: "editor.more.duplicate", action: onDuplicatePage)
            divider
            rotationRow
            divider
            menuRow(title: "将页面添加到大纲", icon: "text.badge.plus",
                    identifier: "editor.more.outline", action: onAddToOutline)
            divider
            menuRow(title: "滚动方向", icon: "arrow.up.arrow.down",
                    identifier: "editor.more.scrollDirection",
                    trailing: settings.scrollDirection.title,
                    trailingChevron: true,
                    action: { withAnimation { showsScrollDirections.toggle() } })
            if showsScrollDirections {
                ForEach(ScrollDirection.allCases) { direction in
                    optionRow(title: direction.title,
                              icon: direction == .vertical ? "arrow.up.and.down" : "arrow.left.and.right",
                              isSelected: direction == settings.scrollDirection,
                              identifier: "editor.more.scrollDirection.\(direction.rawValue)") {
                        onScrollDirectionChange(direction)
                        withAnimation { showsScrollDirections = false }
                    }
                }
            }
            if settings.scrollDirection == .horizontal {
                divider
                menuRow(title: "页面适配", icon: "arrow.left.and.right.square",
                        identifier: "editor.more.pageFitMode",
                        trailing: settings.pageFitMode.title,
                        trailingChevron: true,
                        action: { withAnimation { showsPageFitModes.toggle() } })
                if showsPageFitModes {
                    ForEach(PageFitMode.allCases) { mode in
                        optionRow(title: mode.title,
                                  icon: mode == .fitWidth ? "rectangle.arrowtriangle.2.outward" : "rectangle.compress.vertical",
                                  isSelected: mode == settings.pageFitMode,
                                  identifier: "editor.more.pageFitMode.\(mode.rawValue)") {
                            if let onPageFitModeChange {
                                onPageFitModeChange(mode)
                            } else {
                                settings.pageFitMode = mode
                            }
                            withAnimation { showsPageFitModes = false }
                        }
                    }
                }
            }
            if let onResetZoom {
                divider
                menuRow(title: "重置缩放", icon: "arrow.up.left.and.down.right.magnifyingglass",
                        identifier: "editor.more.resetZoom", action: onResetZoom)
            }
            divider
            pullToAddRow
            divider
            undoPositionRow
            if let onFocus {
                divider
                menuRow(title: "全屏专注模式", icon: "arrow.up.left.and.arrow.down.right",
                        identifier: "editor.more.focus", action: onFocus)
            }
            divider
            menuRow(title: "书写与翻页设置", icon: "slider.horizontal.3",
                    identifier: "editor.more.settings", action: onOpenSettings)
        }
    }

    private var pullToAddRow: some View {
        Toggle(isOn: $layoutSettings.pullToAddPageEnabled) {
            HStack(spacing: 12) {
                Image(systemName: "hand.draw")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 22)
                Text("拉动以添加页面")
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Spacer(minLength: 8)
            }
        }
        .toggleStyle(.switch)
        .padding(.horizontal, 14)
        .frame(height: 46)
        .accessibilityIdentifier("editor.more.pullToAddToggle")
    }

    private var undoPositionRow: some View {
        Button {
            withAnimation(.easeOut(duration: 0.16)) {
                layoutSettings.undoRedoOnRight.toggle()
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 22)
                Text("撤销与重做位置")
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(layoutSettings.undoRedoOnRight ? "居右" : "居左")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color.primary.opacity(0.06), in: Capsule())
            }
            .padding(.horizontal, 14)
            .frame(height: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("撤销与重做位置")
        .accessibilityIdentifier("editor.more.undoPosition")
        .accessibilityValue(layoutSettings.undoRedoOnRight ? "居右" : "居左")
    }

    private var rotationRow: some View {
        HStack(spacing: 10) {
            Button {
                onRotatePage(true)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "rotate.right")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(width: 22)
                    Text("旋转页面")
                        .font(.subheadline.weight(.medium))
                    Spacer(minLength: 5)
                    Text("\(page.rotationDegrees)°")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("editor.more.rotate")

            Button {
                onRotatePage(false)
            } label: {
                Image(systemName: "rotate.left")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 32, height: 32)
                    .background(Color.primary.opacity(0.06), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("逆时针旋转")
            .accessibilityIdentifier("editor.more.rotateCCW")

            Button {
                onRotatePage(true)
            } label: {
                Image(systemName: "rotate.right")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 32, height: 32)
                    .background(Color.primary.opacity(0.06), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("顺时针旋转")
            .accessibilityIdentifier("editor.more.rotateCW")
        }
        .padding(.horizontal, 14)
        .frame(height: 46)
    }

    // MARK: 页面操作

    private var pageActions: some View {
        group {
            menuRow(title: "更改模板", icon: "square.grid.2x2",
                    identifier: "editor.more.template",
                    trailing: isPDFPage ? "PDF 页面不可更改模板" : page.template.title,
                    trailingChevron: !isPDFPage,
                    disabled: isPDFPage,
                    action: { withAnimation { showsTemplates.toggle() } })
            if showsTemplates, !isPDFPage {
                ForEach(PaperTemplate.allCases) { template in
                    optionRow(title: template.title,
                              icon: template.systemImage,
                              isSelected: template == page.template,
                              identifier: "editor.more.template.\(template.rawValue)") {
                        onChangeTemplate(template)
                        withAnimation { showsTemplates = false }
                    }
                }
            }
            divider
            gotoPageRow
        }
    }

    /// GoodNotes 式「前往页面」行：页码输入框与跳转按钮直接内联在气泡中。
    private var gotoPageRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.right.square")
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 22)
            Text("前往页面")
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
            Spacer(minLength: 6)

            TextField("1 - \(pageCount)", text: $goToPageDraft)
                .font(.subheadline.monospacedDigit())
                .multilineTextAlignment(.center)
                .keyboardType(.numberPad)
                .submitLabel(.go)
                .onSubmit { jumpToTypedPage() }
                .padding(.vertical, 6)
                .padding(.horizontal, 6)
                .frame(width: 66)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(Color.primary.opacity(0.08))
                }
                .accessibilityLabel("页码")
                .accessibilityIdentifier("editor.more.gotoPage.field")

            Button {
                jumpToTypedPage()
            } label: {
                Text("跳转")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(typedPageNumber == nil ? Color.secondary : Color.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(typedPageNumber == nil ? Color.primary.opacity(0.06) : Color.accentColor,
                                in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(typedPageNumber == nil)
            .accessibilityIdentifier("editor.more.gotoPage.go")
        }
        .padding(.horizontal, 14)
        .frame(height: 46)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("editor.more.gotoPage")
    }

    private var typedPageNumber: Int? {
        let trimmed = goToPageDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let number = Int(trimmed), (1...max(1, pageCount)).contains(number) else { return nil }
        return number
    }

    private func jumpToTypedPage() {
        guard let number = typedPageNumber else { return }
        goToPageDraft = ""
        dismiss()
        DispatchQueue.main.async { onJumpToPageNumber(number) }
    }

    // MARK: 危险操作

    private var dangerActions: some View {
        VStack(spacing: 0) {
            menuRow(title: "清除页面", icon: "eraser.line.diagonal",
                    identifier: "editor.more.clearPage", destructive: true,
                    action: onClearPage)
            divider
            menuRow(title: "删除页面", icon: "trash",
                    identifier: "editor.more.deletePage", destructive: true,
                    disabled: pageCount <= 1,
                    action: onDeletePage)
        }
        .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(Color.red.opacity(0.16))
        }
    }

    // MARK: 组件

    private var divider: some View {
        Divider().padding(.leading, 48)
    }

    private func group<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0, content: content)
            .background(Color(uiColor: .tertiarySystemFill).opacity(0.55),
                        in: RoundedRectangle(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(Color.primary.opacity(0.06))
            }
            .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private func menuRow(title: String, icon: String, identifier: String,
                         trailing: String? = nil, trailingChevron: Bool = false,
                         destructive: Bool = false, disabled: Bool = false,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 22)
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Spacer(minLength: 8)
                if let trailing {
                    Text(trailing)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if trailingChevron {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .foregroundStyle(rowColor(destructive: destructive, disabled: disabled))
            .padding(.horizontal, 14)
            .frame(height: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityIdentifier(identifier)
        .accessibilityValue(disabled ? "不可用" : "")
    }

    private func optionRow(title: String, icon: String, isSelected: Bool,
                           identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 22)
                Text(title)
                    .font(.subheadline)
                Spacer(minLength: 8)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.tint)
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 38)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
        .accessibilityValue(isSelected ? "已选择" : "")
    }

    private func rowColor(destructive: Bool, disabled: Bool) -> Color {
        if disabled { return .secondary.opacity(0.45) }
        if destructive { return .red }
        return .primary
    }
}

/// 「更多」页眉中的当前页缩略图：普通纸张绘制模板、颜色与页面元素，PDF 页使用异步缩略图。
private struct EditorMoreThumbnail: View {
    let model: EditorModel
    let page: Page

    private var baseAspectRatio: CGFloat {
        if let source = page.pdfSource, source.pageWidth > 0 {
            return source.pageWidth / max(1, source.pageHeight)
        }
        return max(0.2, page.paperFormat.size.aspectRatio)
    }

    private var size: CGSize {
        let width: CGFloat = 58
        return CGSize(width: width, height: min(86, width / max(0.2, page.effectiveAspectRatio)))
    }

    /// 普通纸张页旋转前的内容尺寸；旋转 90° / 270° 时交换宽高后再整体旋转。
    private var baseContentSize: CGSize {
        if page.rotationDegrees % 180 == 0 {
            return size
        }
        return CGSize(width: size.width * baseAspectRatio, height: size.width)
    }

    var body: some View {
        Group {
            if let source = page.pdfSource {
                PDFThumbnailView(url: model.pdfURL(assetID: source.assetID),
                                 pageIndex: source.pageIndex, size: size,
                                 extraRotation: page.rotationDegrees)
            } else {
                ZStack(alignment: .topLeading) {
                    if page.isCoverPage {
                        let customImg = page.customCoverAssetID.flatMap {
                            UIImage(contentsOfFile: model.imageURL(assetID: $0).path)
                        }
                        CoverView(cover: page.coverStyle ?? .forest, customImage: customImg, showsBookPagesEdge: false)
                    } else {
                        page.paperFormat.color.surface
                        PaperBackground(template: page.template, color: page.paperFormat.color, paperSize: page.paperFormat.size)
                    }
                    PageElementsView(elements: page.elements,
                                     imageURL: model.imageURL(assetID:))
                        .scaleEffect(baseContentSize.width / 600, anchor: .topLeading)
                }
                .frame(width: baseContentSize.width, height: baseContentSize.height)
                .clipped()
                .rotationEffect(.degrees(Double(page.rotationDegrees)))
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(Color.primary.opacity(0.14))
        }
        .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
        .accessibilityIdentifier("editor.more.thumbnail")
    }
}

/// 「前往页面」轻量输入表单。
struct GotoPageSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var pageText: String
    let pageCount: Int
    let onConfirm: (Int) -> Void

    private var pageNumber: Int? {
        let trimmed = pageText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let number = Int(trimmed),
              (1...max(1, pageCount)).contains(number) else { return nil }
        return number
    }

    private func submit() {
        guard let pageNumber else { return }
        onConfirm(pageNumber)
        dismiss()
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("页码", text: $pageText)
                        .keyboardType(.numberPad)
                        .submitLabel(.go)
                        .onSubmit(submit)
                        .accessibilityIdentifier("editor.gotoPage.field")
                } header: {
                    Text("输入页码")
                } footer: {
                    Text("请输入 1 - \(max(1, pageCount)) 之间的页码")
                }
            }
            .navigationTitle("前往页面")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("前往", action: submit)
                        .disabled(pageNumber == nil)
                        .accessibilityIdentifier("editor.gotoPage.confirm")
                }
            }
        }
        .presentationDetents([.height(260)])
        .presentationDragIndicator(.visible)
    }
}
