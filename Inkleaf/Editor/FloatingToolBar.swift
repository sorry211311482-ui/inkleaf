import SwiftUI

/// GoodNotes 风格的顶部双悬浮胶囊工具栏。
///
/// 左侧胶囊只放撤销 / 重做；右侧主胶囊承载笔种、内联笔粗 / 常用颜色、工具切换与
/// 上下文操作，并支持水平滚动以适配竖屏与分屏窄宽。所有既有 accessibilityIdentifier
/// 与原底部工具栏保持一致，底部区域完全留给纸张与手掌防误触书写。
struct FloatingToolBar: View {
    @Bindable var tools: DrawingToolState
    let controller: CanvasController
    let settings: AppSettings
    var showPaletteRequest: Int = 0
    var onShapeFill: ((ElementColor?) -> Void)?
    var onCopyMixedSelection: (() -> Void)?
    var onConvertToText: (() -> Void)?
    var textFormatting: TextFormattingController?
    var onCropImage: (() -> Void)?
    var onDeleteImage: (() -> Void)?
    @Environment(\.self) private var environment
    @State private var showingColors = false

    private var current: PenSettings { tools.settings(for: tools.kind) }
    private var showsLassoControls: Bool { tools.mode == .lasso || tools.mode == .transform }
    private var isDrawing: Bool { tools.mode == .ink }
    private var lassoHint: String {
        if tools.mode == .transform { return "圈住要调整的笔迹。拖动手柄缩放或旋转，轻点“颜色”改色。" }
        if onCopyMixedSelection != nil { return "拖动选区可一起移动笔迹和页面元素，也可以复制选区。" }
        return "轻点选中的笔迹可剪切、复制或删除。轻点空白取消选区，再长按空白处粘贴。"
    }

    private struct QuickWidthOption: Identifiable {
        let value: CGFloat
        let height: CGFloat
        let title: String
        let id: String
    }

    private struct QuickColorOption: Identifiable {
        let name: String
        let color: Color
        let id: String
    }

    private static let quickWidths: [QuickWidthOption] = [
        QuickWidthOption(value: 2, height: 1.6, title: "细", id: "tool.quickWidth.thin"),
        QuickWidthOption(value: 5, height: 3.2, title: "中", id: "tool.quickWidth.medium"),
        QuickWidthOption(value: 9, height: 5.2, title: "粗", id: "tool.quickWidth.thick")
    ]

    private static let quickColors: [QuickColorOption] = [
        QuickColorOption(name: "黑色", color: .black, id: "tool.quickColor.black"),
        QuickColorOption(name: "蓝色", color: .blue, id: "tool.quickColor.blue"),
        QuickColorOption(name: "红色", color: .red, id: "tool.quickColor.red"),
        QuickColorOption(name: "绿色", color: .green, id: "tool.quickColor.green"),
        QuickColorOption(name: "橙色", color: .orange, id: "tool.quickColor.orange")
    ]

    var body: some View {
        VStack(spacing: 6) {
            HStack(alignment: .center, spacing: 10) {
                historyCapsule
                mainCapsule
            }

            if showsLassoControls {
                Text(lassoHint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(.thinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8))
                    .accessibilityIdentifier("tool.lasso.hint")
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 6)
        .onChange(of: showPaletteRequest) { _, _ in
            showingColors = true
        }
    }

    // MARK: - 胶囊容器

    private var historyCapsule: some View {
        HStack(spacing: 4) {
            undoButton
            redoButton
        }
        .padding(.horizontal, 6)
        .frame(height: 44)
        .background { capsuleBackground(cornerRadius: 22) }
        .overlay { capsuleBorder(cornerRadius: 22) }
        .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
    }

    private var mainCapsule: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                penButtons

                if isDrawing {
                    smallDivider
                    quickWidthButtons
                    quickColorButtons
                }

                smallDivider
                toolButtons
                colorButton
                widthMenu
                contextControls
                favoriteControls
            }
            .padding(.horizontal, 9)
            .frame(height: 48)
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .frame(maxWidth: .infinity)
        .background { capsuleBackground(cornerRadius: 24) }
        .overlay { capsuleBorder(cornerRadius: 24) }
        .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
    }

    @ViewBuilder
    private func capsuleBackground(cornerRadius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(.regularMaterial)
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color.primary.opacity(0.03))
            }
    }

    @ViewBuilder
    private func capsuleBorder(cornerRadius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .strokeBorder(
                LinearGradient(
                    colors: [Color.white.opacity(0.35), Color.primary.opacity(0.10)],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                lineWidth: 0.8
            )
    }

    private var smallDivider: some View {
        Capsule()
            .fill(Color.primary.opacity(0.12))
            .frame(width: 1, height: 24)
            .padding(.horizontal, 2)
            .accessibilityHidden(true)
    }

    // MARK: - 撤销 / 重做

    private var undoButton: some View {
        Button {
            controller.undo()
        } label: {
            Image(systemName: "arrow.uturn.backward")
                .font(.system(size: 17, weight: .medium))
                .frame(width: 36, height: 36)
        }
        .buttonStyle(.plain)
        .disabled(textFormatting != nil || !(controller.revision >= 0 && controller.canUndo))
        .accessibilityLabel("撤销")
        .accessibilityIdentifier("tool.undo")
        .keyboardShortcut("z", modifiers: .command)
    }

    private var redoButton: some View {
        Button {
            controller.redo()
        } label: {
            Image(systemName: "arrow.uturn.forward")
                .font(.system(size: 17, weight: .medium))
                .frame(width: 36, height: 36)
        }
        .buttonStyle(.plain)
        .disabled(textFormatting != nil || !(controller.revision >= 0 && controller.canRedo))
        .accessibilityLabel("重做")
        .accessibilityIdentifier("tool.redo")
        .keyboardShortcut("z", modifiers: [.command, .shift])
    }

    // MARK: - 笔种与内联笔粗 / 颜色

    private var penButtons: some View {
        ForEach(PenKind.allCases) { kind in
            toolButton(
                title: kind.title,
                systemImage: kind.systemImage,
                isSelected: tools.kind == kind && tools.mode == .ink,
                identifier: "tool.\(kind.rawValue)"
            ) {
                tools.select(kind)
            }
        }
    }

    private var quickWidthButtons: some View {
        ForEach(Self.quickWidths) { option in
            let isSelected = Self.selectedQuickWidth(for: current.width) == option.value
            Button {
                tools.update(width: option.value, for: tools.kind)
            } label: {
                ZStack {
                    Circle()
                        .fill(isSelected ? Color.accentColor.opacity(0.20) : Color.clear)
                        .frame(width: 30, height: 30)
                    Capsule()
                        .fill(isSelected ? Color.accentColor : Color.primary.opacity(0.75))
                        .frame(width: 19, height: option.height)
                }
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(option.title)笔粗")
            .accessibilityValue(isSelected ? "已选择，\(Int(option.value)) pt" : "\(Int(option.value)) pt")
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityIdentifier(option.id)
        }
    }

    private var quickColorButtons: some View {
        ForEach(Self.quickColors) { option in
            let isSelected = current.color == option.color
            Button {
                tools.update(color: option.color, for: tools.kind)
            } label: {
                Circle()
                    .fill(option.color)
                    .frame(width: 20, height: 20)
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.55), lineWidth: 0.8))
                    .padding(4)
                    .background {
                        Circle()
                            .fill(isSelected ? Color.accentColor.opacity(0.20) : Color.clear)
                            .overlay {
                                Circle()
                                    .strokeBorder(isSelected ? Color.accentColor : Color.clear,
                                                  lineWidth: 1.6)
                            }
                    }
                    .frame(width: 30, height: 30)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("快捷颜色，\(option.name)")
            .accessibilityValue(isSelected ? "已选择" : "")
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityIdentifier(option.id)
        }
    }

    private static func selectedQuickWidth(for width: CGFloat) -> CGFloat {
        quickWidths.map(\.value).min {
            abs($0 - width) < abs($1 - width)
        } ?? 2
    }

    // MARK: - 工具

    @ViewBuilder
    private var toolButtons: some View {
        toolButton(
            title: "橡皮擦",
            systemImage: "eraser",
            isSelected: tools.mode == .eraser,
            identifier: "tool.eraser"
        ) {
            tools.select(.eraser)
        }

        toolButton(
            title: "套索",
            systemImage: "lasso",
            isSelected: tools.mode == .lasso,
            identifier: "tool.lasso"
        ) {
            tools.select(.lasso)
        }
        .accessibilityHint("圈住笔迹后，拖动可移动，轻点可打开编辑菜单")

        toolButton(
            title: "PDF 文字选择",
            systemImage: "character.cursor.ibeam",
            isSelected: tools.mode == .pdfText,
            identifier: "tool.pdfText"
        ) {
            tools.select(tools.mode == .pdfText ? .ink : .pdfText)
        }
        .accessibilityHint("在 PDF 文字上拖动选择文字，然后点“复制”")

        toolButton(
            title: "调整笔迹",
            systemImage: "arrow.up.left.and.arrow.down.right",
            isSelected: tools.mode == .transform,
            identifier: "tool.transform"
        ) {
            tools.select(tools.mode == .transform ? .lasso : .transform)
        }
        .accessibilityHint("缩放、旋转或更改所选笔迹的颜色")

        shapeMenu

        toolButton(title: "文本工具", systemImage: "textformat", isSelected: tools.mode == .text,
                   identifier: "tool.text") { tools.select(.text) }

        toolButton(title: "选取图片", systemImage: "photo.on.rectangle", isSelected: tools.mode == .image,
                   identifier: "tool.image") { tools.select(.image) }
    }

    private var shapeMenu: some View {
        Menu {
            ForEach(ShapeKind.allCases) { kind in
                Button(kind.title, systemImage: kind.systemImage) { tools.selectShape(kind) }
                    .accessibilityIdentifier("tool.shape.\(kind.rawValue)")
            }
        } label: {
            Image(systemName: tools.mode == .shape ? tools.shapeKind.systemImage : "square.on.circle")
                .font(.system(size: 17, weight: .medium))
                .frame(width: 32, height: 32)
                .foregroundStyle(tools.mode == .shape ? .primary : .secondary)
                .background {
                    RoundedRectangle(cornerRadius: 9)
                        .fill(tools.mode == .shape ? Color.accentColor.opacity(0.20) : Color.clear)
                }
        }
        .accessibilityLabel("形状工具")
        .accessibilityValue(tools.mode == .shape ? tools.shapeKind.title : "")
        .accessibilityIdentifier("tool.shape")
    }

    // MARK: - 颜色 / 粗细 / 收藏

    private var colorButton: some View {
        Button {
            showingColors = true
        } label: {
            Circle()
                .fill(current.color)
                .frame(width: 22, height: 22)
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.25), lineWidth: 1))
                .frame(width: 32, height: 32)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(showsLassoControls)
        .accessibilityLabel("颜色")
        .accessibilityIdentifier("tool.color")
        .popover(isPresented: $showingColors) {
            ColorPalette(selected: current.color, recentColors: settings.recentColors) { color in
                settings.addRecentColor(color)
                tools.update(color: color, for: tools.kind)
                showingColors = false
            }
        }
    }

    private var widthMenu: some View {
        Menu {
            if tools.mode == .eraser {
                ForEach([10.0, 20.0, 40.0], id: \.self) { width in
                    Button("\(Int(width)) pt") { tools.eraserWidth = width }
                }
            } else {
                ForEach(PenSettings.presetWidths(for: tools.kind), id: \.self) { width in
                    Button("\(width, specifier: "%.1f") pt") {
                        tools.update(width: width, for: tools.kind)
                    }
                }
            }
        } label: {
            Image(systemName: "lineweight")
                .font(.system(size: 17, weight: .medium))
                .frame(width: 32, height: 32)
        }
        .disabled(showsLassoControls)
        .accessibilityLabel("粗细")
        .accessibilityValue("\(current.width, specifier: "%g") pt")
        .accessibilityIdentifier("tool.width")
    }

    @ViewBuilder
    private var favoriteControls: some View {
        smallDivider

        Button("添加到收藏笔", systemImage: "star") {
            settings.addFavoritePen(FavoritePen(kind: tools.kind, width: current.width,
                                                color: current.color.resolve(in: environment)))
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.plain)
        .frame(width: 32, height: 32)
        .disabled(tools.mode != .ink)
        .accessibilityLabel("添加到收藏笔")
        .accessibilityIdentifier("tool.favorite.add")

        ForEach(settings.favoritePens) { favorite in
            Button {
                tools.select(favorite)
            } label: {
                Image(systemName: favorite.kind.systemImage)
                    .frame(width: 32, height: 32)
                    .overlay(alignment: .bottomTrailing) {
                        Circle().fill(favorite.color)
                            .overlay(Circle().strokeBorder(.secondary, lineWidth: 1))
                            .frame(width: 10, height: 10)
                            .padding(2)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("收藏笔，\(favorite.kind.title)")
            .accessibilityValue("\(favorite.width, specifier: "%g") pt")
            .accessibilityIdentifier("tool.favorite.\(favorite.id.uuidString)")
            .contextMenu {
                Button("取消收藏", role: .destructive) { settings.removeFavoritePen(favorite.id) }
            }
        }
    }

    // MARK: - 上下文操作

    @ViewBuilder
    private var contextControls: some View {
        if let onShapeFill {
            smallDivider
            Menu {
                Button("浅蓝色") {
                    let blue = Color(red: 0.63, green: 0.83, blue: 0.98)
                    onShapeFill(ElementColor(blue.resolve(in: environment)))
                }
                ForEach(InkPalette.presets, id: \.name) { preset in
                    Button(preset.name) { onShapeFill(ElementColor(preset.color.resolve(in: environment))) }
                }
                Button("无填充") { onShapeFill(nil) }
            } label: {
                Label("填充", systemImage: "paintbrush.pointed.fill")
                    .labelStyle(.iconOnly)
                    .frame(width: 32, height: 32)
            }
            .accessibilityIdentifier("tool.shape.fill")
        }

        if let onCopyMixedSelection {
            Button(action: onCopyMixedSelection) {
                Label("复制", systemImage: "doc.on.doc")
                    .labelStyle(.iconOnly)
                    .frame(width: 32, height: 32)
            }
            .accessibilityIdentifier("tool.lasso.copy")
        }

        if let onConvertToText {
            Button(action: onConvertToText) {
                Label("转换为文本", systemImage: "textformat")
                    .labelStyle(.iconOnly)
                    .frame(width: 32, height: 32)
            }
            .accessibilityIdentifier("tool.lasso.toText")
        }

        if let onCropImage {
            Button(action: onCropImage) {
                Label("裁剪", systemImage: "crop")
                    .labelStyle(.iconOnly)
                    .frame(width: 32, height: 32)
            }
            .accessibilityIdentifier("editor.image.crop")
        }

        if let onDeleteImage {
            Button(role: .destructive, action: onDeleteImage) {
                Label("删除图片", systemImage: "trash")
                    .labelStyle(.iconOnly)
                    .frame(width: 32, height: 32)
            }
            .accessibilityIdentifier("editor.image.delete")
        }

        if let textFormatting {
            textFormatButtons(textFormatting)
        }
    }

    @ViewBuilder
    private func textFormatButtons(_ formatting: TextFormattingController) -> some View {
        smallDivider

        Menu {
            ForEach(TextFont.allCases) { font in
                Button(font.title) { formatting.apply(.font(font)) }
            }
        } label: {
            Label("字体", systemImage: "textformat")
        }
        .labelStyle(.iconOnly)
        .accessibilityIdentifier("tool.text.font")

        Menu {
            ForEach([12, 18, 24, 32, 48], id: \.self) { size in
                Button("\(size) pt") { formatting.apply(.size(CGFloat(size))) }
            }
        } label: {
            Label("字号", systemImage: "textformat.size")
        }
        .labelStyle(.iconOnly)
        .accessibilityIdentifier("tool.text.size")

        Menu {
            ForEach(InkPalette.presets, id: \.name) { preset in
                Button(preset.name) { formatting.apply(.color(preset.color)) }
            }
        } label: {
            Label("文字颜色", systemImage: "paintpalette")
        }
        .labelStyle(.iconOnly)
        .accessibilityIdentifier("tool.text.color")

        toolButton(title: "粗体", systemImage: "bold", isSelected: false,
                   identifier: "tool.text.bold") { formatting.apply(.toggle(.traitBold)) }
        toolButton(title: "斜体", systemImage: "italic", isSelected: false,
                   identifier: "tool.text.italic") { formatting.apply(.toggle(.traitItalic)) }

        Menu {
            Button("左对齐") { formatting.apply(.alignment(.left)) }
            Button("居中") { formatting.apply(.alignment(.center)) }
            Button("右对齐") { formatting.apply(.alignment(.right)) }
        } label: {
            Label("段落对齐", systemImage: "text.alignleft")
        }
        .labelStyle(.iconOnly)
        .accessibilityIdentifier("tool.text.align")
    }

    // MARK: - 通用按钮

    @ViewBuilder
    private func toolButton(
        title: String,
        systemImage: String,
        isSelected: Bool,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .medium))
                .frame(width: 32, height: 32)
                .foregroundStyle(isSelected ? .primary : .secondary)
                .background {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(isSelected ? Color.accentColor.opacity(0.20) : Color.clear)
                }
                .overlay {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color.accentColor.opacity(0.35), lineWidth: 0.8)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }
}
