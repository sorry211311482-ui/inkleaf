import SwiftUI

/// GoodNotes 风格第三层：画布上方悬浮的双胶囊二级属性条。
///
/// 左侧独立胶囊只保留撤销 / 重做；中间居中胶囊按当前 `tools.mode` 展示二级属性。
/// 一级主工具（画笔 / 橡皮擦 / 套索 / 形状 / 文本 / 图片 / PDF 选字）已全部搬到
/// Row 2 的 `GoodNotesTopChrome`，这里不再重复任何主工具按钮，底部完全留给纸张。
struct FloatingToolBar: View {
    @Bindable var tools: DrawingToolState
    let controller: CanvasController
    @Bindable var settings: AppSettings
    var showPaletteRequest: Int = 0
    var showPenPopoverRequest: Int = 0
    var onShapeFill: ((ElementColor?) -> Void)?
    var onCopyMixedSelection: (() -> Void)?
    var onConvertToText: (() -> Void)?
    var textFormatting: TextFormattingController?
    var onCropImage: (() -> Void)?
    var onDeleteImage: (() -> Void)?
    var onInsertPhoto: (() -> Void)?
    var onInsertCamera: (() -> Void)?
    var onClearPage: (() -> Void)? = nil
    @Environment(\.self) private var environment
    @State private var showingColors = false
    private var layoutSettings = EditorLayoutSettings.shared

    private var current: PenSettings { tools.settings(for: tools.kind) }
    private var showsLassoControls: Bool { tools.mode == .lasso || tools.mode == .transform }
    private var lassoHint: String {
        if tools.mode == .transform { return "圈住要调整的笔迹。拖动手柄缩放或旋转，轻点“颜色”改色。" }
        if onCopyMixedSelection != nil { return "拖动选区可一起移动笔迹和页面元素，也可以复制选区。" }
        return "圈住内容后可移动、缩放或旋转，轻点选区查看更多操作。"
    }

    private enum SlotEditor: Equatable {
        case pen, width(Int), color(Int)
    }
    @State private var editor: SlotEditor?
    @State private var lastWidthSlot: Int?
    @State private var lastColorSlot: Int?
    private var isMarker: Bool { tools.mode == .ink && tools.kind == .marker }
    private var widths: [CGFloat] { isMarker ? settings.markerWidthSlots : settings.penWidthSlots }
    private var colors: [RecentInkColor] { isMarker ? settings.markerColorSlots : settings.penColorSlots }
    private let widthIDs = ["thin", "medium", "thick"]
    private let colorIDs = ["black", "blue", "red", "green", "orange"]
    private var widthRange: ClosedRange<CGFloat> { isMarker ? 8...40 : 0.5...16 }

    private func widthBinding(slot: Int?) -> Binding<CGFloat> {
        Binding(get: { current.width }, set: { value in
            if let slot {
                if isMarker { settings.markerWidthSlots[slot] = value }
                else { settings.penWidthSlots[slot] = value }
            }
            tools.update(width: value, for: tools.kind)
        })
    }

    private func colorBinding(slot: Int) -> Binding<Color> {
        Binding(get: { colors[slot].color }, set: { color in
            guard let entry = RecentInkColor(color: color) else { return }
            if isMarker { settings.markerColorSlots[slot] = entry }
            else { settings.penColorSlots[slot] = entry }
            tools.update(color: entry.color, for: tools.kind)
            editor = nil
        })
    }

    @ViewBuilder private var slotPopover: some View {
        if let editor {
            switch editor {
            case .pen:
                ToolSlotPopoverView(
                    title: tools.kind.title,
                    detail: tools.kind.tip,
                    content: .width(widthBinding(slot: nil), widthRange, current.color),
                    selectedPen: tools.kind,
                    penColorForKind: { tools.settings(for: $0).color },
                    choosePen: { tools.select($0) },
                    markerStraightLine: $settings.highlighterStraightLine,
                    dismiss: { self.editor = nil }
                )
            case .width(let index):
                ToolSlotPopoverView(title: "快捷笔粗", detail: nil,
                                    content: .width(widthBinding(slot: index), widthRange, current.color), dismiss: { self.editor = nil })
            case .color(let index):
                ToolSlotPopoverView(title: "快捷颜色", detail: nil,
                                    content: .color(colorBinding(slot: index)), dismiss: { self.editor = nil })
            }
        }
    }

    var body: some View {
        VStack(spacing: 6) {
            toolbarRow

            if showsLassoControls {
                hintCapsule(lassoHint, identifier: "tool.lasso.hint")
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 6)
        .overlay(alignment: .bottom) {
            slotPopover.alignmentGuide(.bottom) { $0[.top] }
        }
        .onAppear { controller.toolState = tools }
        .onChange(of: tools.mode) { editor = nil }
        .onChange(of: tools.kind) { if editor != .pen { editor = nil } }
        .onChange(of: controller.revision) { editor = nil }
        .onChange(of: showingColors) { editor = nil }
        .onChange(of: showPenPopoverRequest) { _, _ in
            if tools.mode == .ink {
                editor = editor == .pen ? nil : .pen
            }
        }
        .onChange(of: showPaletteRequest) { _, _ in
            if tools.mode == .ink || tools.mode == .shape || tools.mode == .transform {
                showingColors = true
            }
        }
    }

    // MARK: - 双胶囊行

    private var toolbarRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                if layoutSettings.undoRedoOnRight {
                    Color.clear.frame(width: 88, height: 1)
                    Spacer(minLength: 6)
                    attributeCapsule
                        .fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 6)
                    historyCapsule
                } else {
                    historyCapsule
                    Spacer(minLength: 6)
                    attributeCapsule
                        .fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 6)
                    Color.clear.frame(width: 88, height: 1)
                }
            }

            HStack(spacing: 10) {
                if layoutSettings.undoRedoOnRight {
                    ScrollView(.horizontal, showsIndicators: false) {
                        attributeCapsule
                    }
                    .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                    historyCapsule
                } else {
                    historyCapsule
                    ScrollView(.horizontal, showsIndicators: false) {
                        attributeCapsule
                    }
                    .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                }
            }
        }
    }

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

    private var attributeCapsule: some View {
        HStack(spacing: 4) {
            attributeContent
        }
        .padding(.horizontal, 9)
        .frame(height: 44)
        .background { capsuleBackground(cornerRadius: 22) }
        .overlay { capsuleBorder(cornerRadius: 22) }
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

    private func hintCapsule(_ text: String, identifier: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(.thinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8))
            .accessibilityIdentifier(identifier)
    }

    private var smallDivider: some View {
        Capsule()
            .fill(Color.primary.opacity(0.12))
            .frame(width: 1, height: 22)
            .padding(.horizontal, 2)
            .accessibilityHidden(true)
    }

    // MARK: - 各模式二级属性

    @ViewBuilder
    private var attributeContent: some View {
        switch tools.mode {
        case .ink:
            penKindButtons
            smallDivider
            quickWidthButtons
            widthMenu
            smallDivider
            quickColorButtons
            colorButton()
            smallDivider
            favoriteControls
            if isMarker {
                toggleCapsule("绘制直线", id: "tool.highlighter.straightLine", isOn: $settings.highlighterStraightLine)
            }
        case .eraser:
            eraserModeButtons
            smallDivider
            eraserSizeButtons
            widthMenu
            smallDivider
            eraserHighlighterOnlyButton
            toggleCapsule("自动回笔", id: "tool.eraserAutoDeselect", isOn: $settings.eraserAutoDeselect)
                .accessibilityLabel("自动切回画笔")
            if let onClearPage {
                Button("清空本页", action: onClearPage).font(.caption)
                    .accessibilityIdentifier("tool.eraserClearPage")
            }
        case .shape:
            toolButton(title: "智能识形", systemImage: "wand.and.stars", isSelected: tools.isAutoShape,
                       identifier: "tool.shapeKind.auto", action: tools.selectAutoShape)
            shapeKindButtons
            toggleCapsule("自动填色", id: "tool.shape.autoFill", isOn: $settings.shapeAutoFill)
            smallDivider
            quickWidthButtons
            widthMenu
            smallDivider
            quickColorButtons
            colorButton()
            if onShapeFill != nil {
                shapeFillMenu
            }
        case .lasso, .transform:
            if tools.mode == .lasso {
                toggleCapsule("手写", id: "tool.lassoFilter.handwriting", isOn: $settings.lassoFilterHandwriting)
                toggleCapsule("文本", id: "tool.lassoFilter.text", isOn: $settings.lassoFilterText)
                toggleCapsule("图片", id: "tool.lassoFilter.images", isOn: $settings.lassoFilterImages)
            }
            contextControls
        case .text:
            if let textFormatting {
                textFormatButtons(textFormatting)
            } else {
                hintText("轻点页面空白处插入文本框", identifier: "tool.text.hint")
            }
        case .image:
            imageControls
        case .pdfText:
            hintText("在 PDF 文字上拖动或轻点选取并复制", identifier: "tool.pdfText.hint")
            smallDivider
            toolButton(title: "返回画笔", systemImage: "pencil.tip", isSelected: false,
                       identifier: "tool.pdfText.done") {
                tools.select(tools.kind)
            }
        }
    }

    // MARK: 画笔

    private var penKindButtons: some View {
        HStack(spacing: 3) {
            ForEach(PenKind.toolbarCases) { kind in
                let isSelected = tools.kind == kind && tools.mode == .ink
                let penColor = tools.settings(for: kind).color
                Button {
                    if tools.kind == kind && tools.mode == .ink {
                        editor = editor == .pen ? nil : .pen
                    } else {
                        tools.select(kind)
                    }
                } label: {
                    VStack(spacing: 1) {
                        PenNibIllustration(kind: kind, inkColor: penColor, isSelected: isSelected)
                            .frame(width: 21, height: 21)
                        Text(kind.title)
                            .font(.system(size: 9.5, weight: isSelected ? .semibold : .medium))
                            .lineLimit(1)
                            .foregroundStyle(isSelected ? Color.accentColor : Color.primary.opacity(0.82))
                    }
                    .frame(width: 44, height: 36)
                    .background {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(isSelected ? Color.accentColor.opacity(0.18) : Color.clear)
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(isSelected ? Color.accentColor.opacity(0.55) : Color.clear, lineWidth: 1)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(kind.title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityIdentifier("tool.\(kind.rawValue)")
            }
        }
    }

    private var quickWidthButtons: some View {
        ForEach(widths.indices, id: \.self) { index in
            let width = widths[index]
            let selected = lastWidthSlot.flatMap { widths[$0] == current.width ? $0 : nil }
                ?? widths.firstIndex(of: current.width)
            let isSelected = selected == index
            Button {
                lastWidthSlot = index
                editor = isSelected && editor != .width(index) ? .width(index) : nil
                tools.update(width: width, for: tools.kind)
            } label: {
                ZStack {
                    Circle()
                        .fill(isSelected ? Color.accentColor.opacity(0.20) : Color.clear)
                        .frame(width: 28, height: 28)
                    Capsule()
                        .fill(isSelected ? Color.accentColor : Color.primary.opacity(0.75))
                        .frame(width: 18, height: max(1.5, min(12, width * 0.65)))
                }
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(["细笔粗", "中笔粗", "粗笔粗"][index])
            .accessibilityValue(isSelected ? "已选择，\(width.formatted()) pt" : "\(width.formatted()) pt")
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityIdentifier("tool.quickWidth.\(widthIDs[index])")
        }
    }

    private func slotColorName(_ entry: RecentInkColor) -> String {
        let presets = InkPalette.presets + AppSettings.markerPalette
        if let named = presets.first(where: { RecentInkColor(color: $0.color).map(entry.matches) == true }) {
            return named.name
        }
        return String(format: "#%02X%02X%02X", Int((entry.red * 255).rounded()),
                      Int((entry.green * 255).rounded()), Int((entry.blue * 255).rounded()))
    }

    private var quickColorButtons: some View {
        let ink = RecentInkColor(color: current.color)
        let matches = colors.indices.filter { index in ink.map(colors[index].matches) == true }
        let selected = lastColorSlot.flatMap { matches.contains($0) ? $0 : nil } ?? matches.first
        return ForEach(colors.indices, id: \.self) { index in
            let color = colors[index].color
            let isSelected = selected == index
            Button {
                lastColorSlot = index
                editor = isSelected && editor != .color(index) ? .color(index) : nil
                tools.update(color: color, for: tools.kind)
            } label: {
                Circle()
                    .fill(color)
                    .frame(width: 18, height: 18)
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
                    .frame(width: 28, height: 28)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("快捷颜色，\(slotColorName(colors[index]))")
            .accessibilityValue(isSelected ? "已选择" : "")
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityIdentifier("tool.quickColor.\(colorIDs[index])")
        }
    }

    private func toggleCapsule(_ title: String, id: String, isOn: Binding<Bool>) -> some View {
        Button(title) { isOn.wrappedValue.toggle() }
            .font(.caption.weight(.medium))
            .padding(.horizontal, 9)
            .frame(height: 26)
            .background(isOn.wrappedValue ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.08), in: Capsule())
            .accessibilityValue(isOn.wrappedValue ? "已开启" : "已关闭")
            .accessibilityAddTraits(isOn.wrappedValue ? .isSelected : [])
            .accessibilityIdentifier(id)
    }

    private func colorButton(enabled: Bool = true) -> some View {
        Button {
            showingColors = true
        } label: {
            Circle()
                .fill(current.color)
                .frame(width: 20, height: 20)
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.25), lineWidth: 1))
                .frame(width: 30, height: 30)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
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
                        editor = nil
                        tools.update(width: width, for: tools.kind)
                    }
                }
            }
        } label: {
            Image(systemName: "lineweight")
                .font(.system(size: 16, weight: .medium))
                .frame(width: 30, height: 30)
        }
        .accessibilityLabel("粗细")
        .accessibilityValue(tools.mode == .eraser
                            ? "\(Int(tools.eraserWidth)) pt"
                            : "\(current.width, specifier: "%g") pt")
        .accessibilityIdentifier("tool.width")
    }

    @ViewBuilder
    private var favoriteControls: some View {
        Button("添加到收藏笔", systemImage: "star") {
            settings.addFavoritePen(FavoritePen(kind: tools.kind, width: current.width,
                                                color: current.color.resolve(in: environment)))
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.plain)
        .frame(width: 30, height: 30)
        .accessibilityLabel("添加到收藏笔")
        .accessibilityIdentifier("tool.favorite.add")

        ForEach(settings.favoritePens) { favorite in
            Button {
                tools.select(favorite)
            } label: {
                PenNibIllustration(kind: favorite.kind, inkColor: favorite.color, isSelected: false)
                    .frame(width: 22, height: 22)
                    .frame(width: 30, height: 30)
                    .overlay(alignment: .bottomTrailing) {
                        Circle().fill(favorite.color)
                            .overlay(Circle().strokeBorder(.secondary, lineWidth: 1))
                            .frame(width: 9, height: 9)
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

    // MARK: 橡皮擦

    private var eraserModeButtons: some View {
        HStack(spacing: 2) {
            eraserModeButton(.whole)
            eraserModeButton(.partial)
        }
        .padding(2)
        .background(Capsule().fill(Color.primary.opacity(0.06)))
    }

    private func eraserModeButton(_ mode: EraserMode) -> some View {
        let isSelected = settings.eraserMode == mode
        return Button {
            settings.eraserMode = mode
            tools.eraserMode = mode
        } label: {
            Text(mode.title)
                .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? Color.accentColor : Color.primary.opacity(0.75))
                .padding(.horizontal, 9)
                .frame(height: 24)
                .background {
                    if isSelected {
                        Capsule().fill(Color.accentColor.opacity(0.18))
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(mode.title)擦除")
        .accessibilityValue(isSelected ? "已选择" : "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("tool.eraserMode.\(mode.rawValue)")
    }

    private var eraserSizeButtons: some View {
        ForEach(EraserSize.allCases) { size in
            let isSelected = settings.eraserSize == size
            Button {
                settings.eraserSize = size
                tools.eraserWidth = size.width
            } label: {
                ZStack {
                    Circle()
                        .fill(isSelected ? Color.accentColor.opacity(0.20) : Color.clear)
                        .frame(width: 30, height: 30)
                    Circle()
                        .fill(isSelected ? Color.accentColor : Color.primary.opacity(0.75))
                        .frame(width: eraserDotDiameter(for: size), height: eraserDotDiameter(for: size))
                }
                .frame(width: 30, height: 30)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(size.title)橡皮擦")
            .accessibilityValue(isSelected ? "已选择" : "")
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityIdentifier("tool.eraserSize.\(size.rawValue)")
        }
    }

    private func eraserDotDiameter(for size: EraserSize) -> CGFloat {
        switch size {
        case .small: return 7
        case .medium: return 11
        case .large: return 15
        }
    }

    private var eraserHighlighterOnlyButton: some View {
        let isSelected = settings.eraseHighlighterOnly
        return Button {
            settings.eraseHighlighterOnly.toggle()
            tools.eraseHighlighterOnly = settings.eraseHighlighterOnly
        } label: {
            Label("只擦荧光笔", systemImage: "highlighter")
                .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? Color.accentColor : Color.primary.opacity(0.75))
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background {
                    Capsule().fill(isSelected ? Color.accentColor.opacity(0.18) : Color.clear)
                }
                .overlay {
                    Capsule().strokeBorder(isSelected ? Color.accentColor.opacity(0.45)
                                            : Color.primary.opacity(0.12),
                                           lineWidth: 0.8)
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("只擦荧光笔")
        .accessibilityValue(isSelected ? "已开启" : "已关闭")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("tool.eraserHighlighterOnly")
    }

    // MARK: 形状

    private var shapeKindButtons: some View {
        ForEach(ShapeKind.allCases) { kind in
            toolButton(
                title: kind.title,
                systemImage: kind.systemImage,
                isSelected: !tools.isAutoShape && tools.mode == .shape && tools.shapeKind == kind,
                identifier: "tool.shapeKind.\(kind.rawValue)"
            ) {
                tools.selectShape(kind)
            }
        }
    }

    private var shapeFillMenu: some View {
        Menu {
            Button("浅蓝色") {
                let blue = Color(red: 0.63, green: 0.83, blue: 0.98)
                onShapeFill?(ElementColor(blue.resolve(in: environment)))
            }
            ForEach(InkPalette.presets, id: \.name) { preset in
                Button(preset.name) { onShapeFill?(ElementColor(preset.color.resolve(in: environment))) }
            }
            Button("无填充") { onShapeFill?(nil) }
        } label: {
            Label("填充", systemImage: "paintbrush.pointed.fill")
                .labelStyle(.iconOnly)
                .frame(width: 30, height: 30)
        }
        .accessibilityLabel("填充")
        .accessibilityIdentifier("tool.shape.fill")
    }

    // MARK: 套索 / 变换

    @ViewBuilder
    private var contextControls: some View {
        toolButton(
            title: "调整笔迹",
            systemImage: "arrow.up.left.and.arrow.down.right",
            isSelected: tools.mode == .transform,
            identifier: "tool.transform"
        ) {
            tools.select(tools.mode == .transform ? .lasso : .transform)
        }
        .accessibilityHint("缩放、旋转或更改所选笔迹的颜色")

        colorButton(enabled: tools.mode == .transform)

        if onShapeFill != nil || onCopyMixedSelection != nil || onConvertToText != nil {
            smallDivider
        }

        if let onCopyMixedSelection {
            Button(action: onCopyMixedSelection) {
                Label("复制", systemImage: "doc.on.doc")
                    .labelStyle(.iconOnly)
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("复制")
            .accessibilityIdentifier("tool.lasso.copy")
        }

        if let onConvertToText {
            Button(action: onConvertToText) {
                Label("转换为文本", systemImage: "textformat")
                    .labelStyle(.iconOnly)
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("转换为文本")
            .accessibilityIdentifier("tool.lasso.toText")
        }

        if let onShapeFill {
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
                    .frame(width: 30, height: 30)
            }
            .accessibilityLabel("填充")
            .accessibilityIdentifier("tool.shape.fill")
        }
    }

    // MARK: 文本

    @ViewBuilder
    private func textFormatButtons(_ formatting: TextFormattingController) -> some View {
        Menu {
            ForEach(TextFont.allCases) { font in
                Button(font.title) { formatting.apply(.font(font)) }
            }
        } label: {
            Label("字体", systemImage: "textformat")
                .labelStyle(.iconOnly)
                .frame(width: 30, height: 30)
        }
        .accessibilityLabel("字体")
        .accessibilityIdentifier("tool.text.font")

        Menu {
            ForEach([12, 18, 24, 32, 48], id: \.self) { size in
                Button("\(size) pt") { formatting.apply(.size(CGFloat(size))) }
            }
        } label: {
            Label("字号", systemImage: "textformat.size")
                .labelStyle(.iconOnly)
                .frame(width: 30, height: 30)
        }
        .accessibilityLabel("字号")
        .accessibilityIdentifier("tool.text.size")

        Menu {
            ForEach(InkPalette.presets, id: \.name) { preset in
                Button(preset.name) { formatting.apply(.color(preset.color)) }
            }
        } label: {
            Label("文字颜色", systemImage: "paintpalette")
                .labelStyle(.iconOnly)
                .frame(width: 30, height: 30)
        }
        .accessibilityLabel("文字颜色")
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
                .labelStyle(.iconOnly)
                .frame(width: 30, height: 30)
        }
        .accessibilityLabel("段落对齐")
        .accessibilityIdentifier("tool.text.align")
    }

    // MARK: 图片

    @ViewBuilder
    private var imageControls: some View {
        if onInsertPhoto != nil || onInsertCamera != nil {
            if let onInsertPhoto {
                Button(action: onInsertPhoto) {
                    Label("插入照片", systemImage: "photo")
                        .labelStyle(.iconOnly)
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("插入照片")
                .accessibilityIdentifier("tool.image.insertPhoto")
            }
            if let onInsertCamera {
                Button(action: onInsertCamera) {
                    Label("拍照", systemImage: "camera")
                        .labelStyle(.iconOnly)
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("拍照")
                .accessibilityIdentifier("tool.image.insertCamera")
            }
        }

        if let onCropImage {
            Button(action: onCropImage) {
                Label("裁剪", systemImage: "crop")
                    .labelStyle(.iconOnly)
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("裁剪")
            .accessibilityIdentifier("editor.image.crop")
        }

        if let onDeleteImage {
            Button(role: .destructive, action: onDeleteImage) {
                Label("删除图片", systemImage: "trash")
                    .labelStyle(.iconOnly)
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("删除图片")
            .accessibilityIdentifier("editor.image.delete")
        }

        if onCropImage == nil, onDeleteImage == nil {
            smallDivider
            hintText("轻点图片选中或右上角插入", identifier: "tool.image.hint")
        }
    }

    // MARK: 提示

    private func hintText(_ text: String, identifier: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .padding(.horizontal, 4)
            .accessibilityIdentifier(identifier)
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
                .font(.system(size: 16, weight: .medium))
                .frame(width: 30, height: 30)
                .foregroundStyle(isSelected ? .primary : .secondary)
                .background {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(isSelected ? Color.accentColor.opacity(0.20) : Color.clear)
                }
                .overlay {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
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
