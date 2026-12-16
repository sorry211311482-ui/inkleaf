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
    var onDeleteMixedSelection: (() -> Void)? = nil
    var textFormatting: TextFormattingController?
    var onDeleteText: (() -> Void)? = nil
    var onCropImage: (() -> Void)?
    var onDeleteImage: (() -> Void)?
    var onInsertPhoto: (() -> Void)?
    var onInsertCamera: (() -> Void)?
    var onClearPage: (() -> Void)? = nil
    var onOpenAIWritingAssist: (() -> Void)? = nil
    @Environment(\.self) private var environment
    @Environment(\.colorScheme) private var colorScheme
    @Namespace private var capsuleSelectionNamespace
    @State private var showingColors = false
    private var layoutSettings = EditorLayoutSettings.shared

    private var isDark: Bool { colorScheme == .dark }
    private var capsuleAccent: Color {
        isDark ? Color(red: 0.30, green: 0.66, blue: 1.0) : Color(red: 0.08, green: 0.46, blue: 0.96)
    }
    private var primaryIconColor: Color {
        isDark ? Color.white.opacity(0.90) : Color(red: 0.16, green: 0.18, blue: 0.23)
    }
    private var mutedIconColor: Color {
        isDark ? Color.white.opacity(0.72) : Color(red: 0.34, green: 0.37, blue: 0.43)
    }
    private var disabledIconColor: Color {
        isDark ? Color.white.opacity(0.28) : Color.black.opacity(0.22)
    }
    private var favoriteAmberColor: Color {
        isDark ? Color(red: 1.0, green: 0.76, blue: 0.20) : Color(red: 0.94, green: 0.64, blue: 0.08)
    }
    private static let toolbarSpring: Animation = .spring(response: 0.28, dampingFraction: 0.84)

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
    private var isPencil: Bool { tools.mode == .ink && tools.kind == .pencil }
    private var isWritingFamily: Bool {
        tools.mode == .ink && tools.kind.isWritingFamily
    }
    private var widths: [CGFloat] {
        if isMarker { return settings.markerWidthSlots }
        if isPencil { return settings.pencilWidthSlots }
        return settings.penWidthSlots
    }
    private var colors: [RecentInkColor] {
        if isMarker { return settings.markerColorSlots }
        if isPencil { return settings.pencilColorSlots }
        return settings.penColorSlots
    }
    private let widthIDs = ["thin", "medium", "thick"]
    private let colorIDs = ["black", "blue", "red", "green", "orange"]
    private var widthRange: ClosedRange<CGFloat> {
        PenWidthSpec.range(for: tools.kind)
    }

    private func widthBinding(slot: Int?) -> Binding<CGFloat> {
        Binding(
            get: { PenWidthSpec.clamped(current.width, for: tools.kind) },
            set: { rawValue in
                let value = PenWidthSpec.clamped(rawValue, for: tools.kind)
                if let slot {
                    if isMarker { settings.markerWidthSlots[slot] = value }
                    else if isPencil { settings.pencilWidthSlots[slot] = value }
                    else { settings.penWidthSlots[slot] = value }
                }
                tools.update(width: value, for: tools.kind)
            }
        )
    }

    private func colorBinding(slot: Int) -> Binding<Color> {
        Binding(get: { colors[slot].color }, set: { color in
            guard let entry = RecentInkColor(color: color) else { return }
            if isMarker { settings.markerColorSlots[slot] = entry }
            else if isPencil { settings.pencilColorSlots[slot] = entry }
            else { settings.penColorSlots[slot] = entry }
            tools.update(color: entry.color, for: tools.kind)
            editor = nil
        })
    }

    private var supportsStrokeStyles: Bool {
        tools.mode == .ink && (tools.kind == .ballpoint || tools.kind == .pen || tools.kind == .brush)
    }

    private func styleBinding(slot: Int) -> Binding<InkStrokeStyle> {
        Binding(
            get: {
                guard settings.penStyleSlots.indices.contains(slot) else { return .solid }
                return settings.penStyleSlots[slot]
            },
            set: { value in
                guard settings.penStyleSlots.indices.contains(slot) else { return }
                settings.penStyleSlots[slot] = value
                settings.activePenWidthSlot = slot
            }
        )
    }

    @ViewBuilder private var slotPopover: some View {
        if let editor {
            switch editor {
            case .pen:
                PenPopoverView(
                    kind: tools.kind,
                    tools: tools,
                    settings: settings,
                    choosePen: { kind in
                        tools.select(kind)
                    },
                    onOpenAIWritingAssist: onOpenAIWritingAssist.map { action in
                        {
                            self.editor = nil
                            action()
                        }
                    },
                    dismiss: { self.editor = nil }
                )
            case .width(let index):
                ToolSlotPopoverView(
                    title: supportsStrokeStyles ? "笔画设置" : "笔头粗细度",
                    detail: nil,
                    content: .width(widthBinding(slot: index), widthRange, current.color),
                    selectedPen: tools.kind,
                    strokeStyle: supportsStrokeStyles ? styleBinding(slot: index) : nil,
                    markerStraightLine: $settings.highlighterStraightLine,
                    dismiss: { self.editor = nil }
                )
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
        .padding(.top, 4)
        .padding(.bottom, 2)
        .overlay(alignment: .bottom) {
            slotPopover.alignmentGuide(.bottom) { $0[.top] }
        }
        .onAppear {
            controller.toolState = tools
        }
        .onChange(of: tools.mode) { editor = nil }
        .onChange(of: tools.kind) { _, _ in
            if editor != .pen { editor = nil }
        }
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

    private static let capsuleHeight: CGFloat = 40
    private static let capsuleCornerRadius: CGFloat = 20
    private static let historyBalanceWidth: CGFloat = 86

    private var toolbarRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                if layoutSettings.undoRedoOnRight {
                    Color.clear.frame(width: Self.historyBalanceWidth, height: 1)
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
                    Color.clear.frame(width: Self.historyBalanceWidth, height: 1)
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
        HStack(spacing: 2) {
            undoButton
            redoButton
        }
        .padding(.horizontal, 6)
        .frame(height: Self.capsuleHeight)
        .background { capsuleBackground(cornerRadius: Self.capsuleCornerRadius) }
        .overlay { capsuleBorder(cornerRadius: Self.capsuleCornerRadius) }
        .shadow(color: .black.opacity(isDark ? 0.30 : 0.09), radius: 14, y: 5)
    }

    private var attributeCapsule: some View {
        HStack(spacing: 4) {
            attributeContent
        }
        .padding(.horizontal, 10)
        .frame(height: Self.capsuleHeight)
        .background { capsuleBackground(cornerRadius: Self.capsuleCornerRadius) }
        .overlay { capsuleBorder(cornerRadius: Self.capsuleCornerRadius) }
        .overlay(alignment: .trailing) {
            if tools.mode == .ink {
                compactWidthProxy
                    .padding(.trailing, 1)
            }
        }
        .shadow(color: .black.opacity(isDark ? 0.30 : 0.09), radius: 14, y: 5)
        .animation(Self.toolbarSpring, value: tools.mode)
    }

    @ViewBuilder
    private func capsuleBackground(cornerRadius: CGFloat) -> some View {
        ZStack {
            if isDark {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color(red: 0.125, green: 0.133, blue: 0.149).opacity(0.82))
            } else {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(.regularMaterial)
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color.white.opacity(0.78))
            }
        }
    }

    @ViewBuilder
    private func capsuleBorder(cornerRadius: CGFloat) -> some View {
        if isDark {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.18), Color.white.opacity(0.07)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.5
                )
        } else {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color.black.opacity(0.08), lineWidth: 0.5)
        }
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
            .fill(isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.10))
            .frame(width: 1, height: 18)
            .padding(.horizontal, 3)
            .accessibilityHidden(true)
    }

    // MARK: - 各模式二级属性

    @ViewBuilder
    private var attributeContent: some View {
        switch tools.mode {
        case .overlay:
            EmptyView() // 激光笔和胶带的属性由 PageToolCapsules 显示。
        case .ink:
            HStack(spacing: 4) {
                penKindButtons
                smallDivider
                quickWidthButtons
                smallDivider
                HStack(spacing: 3) {
                    quickColorButtons
                    colorButton()
                }
                favoriteControls
            }
            .transition(.opacity.combined(with: .scale(scale: 0.96)))
        case .eraser:
            HStack(spacing: 8) {
                goodNotesEraserDropdown
                eraserHighlighterOnlyButton
                eraserSizeButtons
            }
            .padding(.horizontal, 2)
            .transition(.opacity.combined(with: .scale(scale: 0.96)))
        case .shape:
            HStack(spacing: 4) {
                toolButton(title: "智能识形", systemImage: "wand.and.stars", isSelected: tools.isAutoShape,
                           identifier: "tool.shapeKind.auto", action: tools.selectAutoShape)
                shapeKindButtons
                toggleCapsule("自动填色", id: "tool.shape.autoFill", isOn: $settings.shapeAutoFill)
                smallDivider
                quickWidthButtons
                widthMenu
                smallDivider
                HStack(spacing: 3) {
                    quickColorButtons
                    colorButton()
                }
                if onShapeFill != nil {
                    shapeFillMenu
                }
            }
            .transition(.opacity.combined(with: .scale(scale: 0.96)))
        case .lasso, .transform:
            HStack(spacing: 4) {
                if tools.mode == .lasso {
                    toggleCapsule("手写", id: "tool.lassoFilter.handwriting", isOn: $settings.lassoFilterHandwriting)
                    toggleCapsule("文本", id: "tool.lassoFilter.text", isOn: $settings.lassoFilterText)
                    toggleCapsule("图片", id: "tool.lassoFilter.images", isOn: $settings.lassoFilterImages)
                }
                contextControls
            }
            .transition(.opacity.combined(with: .scale(scale: 0.96)))
        case .text:
            HStack(spacing: 4) {
                if let textFormatting {
                    textFormatButtons(textFormatting)
                } else {
                    hintText("轻点页面空白处插入文本框", identifier: "tool.text.hint")
                }
            }
            .transition(.opacity.combined(with: .scale(scale: 0.96)))
        case .image:
            HStack(spacing: 4) {
                imageControls
            }
            .transition(.opacity.combined(with: .scale(scale: 0.96)))
        case .pdfText:
            HStack(spacing: 4) {
                hintText("拖动或手指长按 PDF 文字即可翻译或问 AI", identifier: "tool.pdfText.hint")
                smallDivider
                toolButton(title: "返回画笔", systemImage: "pencil.tip", isSelected: false,
                           identifier: "tool.pdfText.done") {
                    tools.select(tools.kind)
                }
            }
            .transition(.opacity.combined(with: .scale(scale: 0.96)))
        }
    }

    // MARK: 画笔（#149：书写笔族入口 + 标准型铅笔 + 荧光笔）

    private var penKindButtons: some View {
        let writingKind = isWritingFamily ? tools.kind : tools.lastSelectedWritingPen
        return HStack(spacing: 3) {
            penCapsuleButton(
                displayKind: writingKind,
                isSelected: isWritingFamily,
                label: writingKind.title,
                identifier: "tool.pen"
            ) {
                if isWritingFamily {
                    editor = editor == .pen ? nil : .pen
                } else {
                    tools.select(tools.lastSelectedWritingPen)
                }
            }

            penCapsuleButton(
                displayKind: .pencil,
                isSelected: isPencil,
                label: "标准型铅笔",
                identifier: "tool.pencil"
            ) {
                if isPencil {
                    editor = editor == .pen ? nil : .pen
                } else {
                    tools.select(.pencil)
                }
            }

            penCapsuleButton(
                displayKind: .marker,
                isSelected: isMarker,
                label: "荧光笔",
                identifier: "tool.marker"
            ) {
                if isMarker {
                    editor = editor == .pen ? nil : .pen
                } else {
                    tools.select(.marker)
                }
            }
        }
        .padding(2)
        .background(
            Capsule()
                .fill(isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.045))
        )
        .animation(Self.toolbarSpring, value: tools.kind)
    }

    private func penCapsuleButton(
        displayKind: PenKind,
        isSelected: Bool,
        label: String,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        let penColor = tools.settings(for: displayKind).color
        return Button(action: action) {
            HStack(spacing: 3) {
                PenNibIllustration(kind: displayKind, inkColor: penColor, isSelected: isSelected)
                    .frame(width: 21, height: 21)
                if isSelected {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(isDark ? Color.white.opacity(0.92) : capsuleAccent)
                }
            }
            .padding(.horizontal, isSelected ? 7.5 : 5)
            .frame(height: 30)
            .background {
                if isSelected {
                    Capsule()
                        .fill(capsuleAccent.opacity(isDark ? 0.24 : 0.14))
                        .overlay {
                            Capsule()
                                .strokeBorder(capsuleAccent.opacity(isDark ? 0.52 : 0.30), lineWidth: 0.75)
                        }
                        .matchedGeometryEffect(id: "penKindSelection", in: capsuleSelectionNamespace)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }

    private var quickWidthButtons: some View {
        let effectiveWidths = widths.map { PenWidthSpec.clamped($0, for: tools.kind) }
        let selected = lastWidthSlot.flatMap {
            effectiveWidths.indices.contains($0) && effectiveWidths[$0] == current.width ? $0 : nil
        } ?? effectiveWidths.firstIndex(of: current.width)
        return HStack(spacing: 2) {
            ForEach(effectiveWidths.indices, id: \.self) { index in
                let width = effectiveWidths[index]
                let isSelected = selected == index
                let slotStyle = supportsStrokeStyles && settings.penStyleSlots.indices.contains(index)
                    ? settings.penStyleSlots[index]
                    : .solid
                Button {
                    lastWidthSlot = index
                    settings.activePenWidthSlot = index
                    editor = isSelected && editor != .width(index) ? .width(index) : nil
                    tools.update(width: width, for: tools.kind)
                } label: {
                    ZStack {
                        if isSelected {
                            Capsule()
                                .fill(isDark ? Color.white.opacity(0.16) : capsuleAccent.opacity(0.13))
                                .overlay {
                                    Capsule()
                                        .strokeBorder(
                                            isDark ? Color.white.opacity(0.36) : capsuleAccent.opacity(0.45),
                                            lineWidth: 0.9
                                        )
                                }
                                .frame(width: 28, height: 26)
                                .matchedGeometryEffect(id: "quickWidthSelection", in: capsuleSelectionNamespace)
                        }

                        PenWidthSlotGlyph(
                            penKind: tools.kind,
                            slotIndex: index,
                            strokeStyle: slotStyle,
                            isSelected: isSelected
                        )
                    }
                    .frame(width: 30, height: 30)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(["细笔粗", "中笔粗", "粗笔粗"][index])
                .accessibilityValue(isSelected ? "已选择，\(width.formatted()) pt" : "\(width.formatted()) pt")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityIdentifier("tool.quickWidth.\(widthIDs[index])")
            }
        }
        .padding(.horizontal, 3)
        .padding(.vertical, 1)
        .background(
            Capsule()
                .fill(isDark ? Color.white.opacity(0.055) : Color.black.opacity(0.04))
        )
        .animation(Self.toolbarSpring, value: selected)
        .animation(Self.toolbarSpring, value: tools.mode)
    }

    private func slotColorName(_ entry: RecentInkColor) -> String {
        let presets = InkPalette.presets + AppSettings.markerPalette + AppSettings.pencilPalette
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
                ZStack {
                    if isSelected {
                        Circle()
                            .strokeBorder(
                                isDark ? Color.white.opacity(0.92) : Color(red: 0.16, green: 0.18, blue: 0.23).opacity(0.80),
                                lineWidth: 1.8
                            )
                            .frame(width: 27, height: 27)
                    }

                    Circle()
                        .fill(color)
                        .frame(width: 22, height: 22)
                        .overlay(
                            Circle()
                                .strokeBorder(
                                    isDark ? Color.white.opacity(isSelected ? 0.34 : 0.22) : Color.black.opacity(isSelected ? 0.22 : 0.14),
                                    lineWidth: 0.7
                                )
                        )
                        .scaleEffect(isSelected ? 1.04 : 1.0)
                }
                .frame(width: 28, height: 28)
                .contentShape(Circle())
                .animation(.easeOut(duration: 0.14), value: isSelected)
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
            .foregroundStyle(isOn.wrappedValue ? (isDark ? Color.white : capsuleAccent) : mutedIconColor)
            .padding(.horizontal, 9)
            .frame(height: 27)
            .background(
                isOn.wrappedValue
                    ? capsuleAccent.opacity(isDark ? 0.24 : 0.14)
                    : (isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.05)),
                in: Capsule()
            )
            .overlay {
                if isOn.wrappedValue {
                    Capsule()
                        .strokeBorder(capsuleAccent.opacity(isDark ? 0.50 : 0.32), lineWidth: 0.75)
                }
            }
            .accessibilityValue(isOn.wrappedValue ? "已开启" : "已关闭")
            .accessibilityAddTraits(isOn.wrappedValue ? .isSelected : [])
            .accessibilityIdentifier(id)
    }

    private func colorButton(enabled: Bool = true) -> some View {
        Button {
            showingColors = true
        } label: {
            ZStack {
                Circle()
                    .strokeBorder(
                        isDark ? Color.white.opacity(0.50) : Color.black.opacity(0.32),
                        style: StrokeStyle(lineWidth: 1.15, dash: [2.6, 2.3])
                    )
                    .frame(width: 22, height: 22)
                Image(systemName: "plus")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(primaryIconColor)
            }
            .frame(width: 28, height: 28)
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

    private var compactWidthProxy: some View {
        widthMenu
            .frame(width: 6, height: 28)
            .opacity(0.015)
    }

    private var widthMenu: some View {
        Menu {
            if tools.mode == .eraser {
                ForEach(EraserSize.allCases) { size in
                    Button("\(size.title)（\(Int(size.width)) pt）") {
                        settings.eraserSize = size
                        tools.eraserWidth = size.width
                    }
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
                .foregroundStyle(primaryIconColor)
                .frame(width: 30, height: 30)
        }
        .buttonStyle(.plain)
        .tint(primaryIconColor)
        .accessibilityLabel("粗细")
        .accessibilityValue(tools.mode == .eraser
                            ? "\(Int(tools.eraserWidth)) pt"
                            : "\(current.width, specifier: "%g") pt")
        .accessibilityIdentifier("tool.width")
    }

    private var currentFavoriteCandidate: FavoritePen {
        FavoritePen(kind: tools.kind, width: current.width, color: current.color.resolve(in: environment))
    }

    @ViewBuilder
    private var favoriteControls: some View {
        let currentPen = currentFavoriteCandidate
        let favorited = settings.isFavoritePen(currentPen)
        Button {
            settings.toggleFavoritePen(currentPen)
        } label: {
            Image(systemName: favorited ? "star.fill" : "star")
                .font(.system(size: 13.5, weight: favorited ? .semibold : .medium))
                .foregroundStyle(favorited ? favoriteAmberColor : mutedIconColor)
                .frame(width: 28, height: 30)
                .background {
                    if favorited {
                        Circle()
                            .fill(favoriteAmberColor.opacity(isDark ? 0.20 : 0.16))
                            .frame(width: 26, height: 26)
                    }
                }
                .scaleEffect(favorited ? 1.06 : 1.0)
                .contentShape(Rectangle())
                .animation(.spring(response: 0.26, dampingFraction: 0.76), value: favorited)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(favorited ? "取消收藏当前笔" : "添加到收藏笔")
        .accessibilityValue(favorited ? "已收藏" : "未收藏")
        .accessibilityAddTraits(favorited ? .isSelected : [])
        .accessibilityIdentifier("tool.favorite.add")

        ForEach(settings.favoritePens) { favorite in
            Button {
                tools.select(favorite)
            } label: {
                PenNibIllustration(kind: favorite.kind, inkColor: favorite.color, isSelected: false)
                    .frame(width: 20, height: 20)
                    .frame(width: 28, height: 30)
                    .overlay(alignment: .bottomTrailing) {
                        Circle().fill(favorite.color)
                            .overlay(
                                Circle()
                                    .strokeBorder(
                                        isDark ? Color.white.opacity(0.45) : Color.black.opacity(0.20),
                                        lineWidth: 0.8
                                    )
                            )
                            .frame(width: 8, height: 8)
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

    // MARK: 橡皮擦（[橡皮 标准 ⌄] + 过滤图标 + 三档自适应圆点）

    private var goodNotesEraserDropdown: some View {
        Menu {
            Button {
                settings.eraserMode = .partial
                tools.eraserMode = .partial
            } label: {
                Label("标准橡皮擦（局部）", systemImage: settings.eraserMode == .partial ? "checkmark" : "eraser")
            }
            .accessibilityIdentifier("tool.eraserMode.partial")

            Button {
                settings.eraserMode = .whole
                tools.eraserMode = .whole
            } label: {
                Label("笔画橡皮擦（整笔）", systemImage: settings.eraserMode == .whole ? "checkmark" : "eraser.line.dashed")
            }
            .accessibilityIdentifier("tool.eraserMode.whole")

            Divider()

            Button {
                settings.eraseHighlighterOnly.toggle()
                tools.eraseHighlighterOnly = settings.eraseHighlighterOnly
            } label: {
                Label("仅擦除荧光笔", systemImage: settings.eraseHighlighterOnly ? "checkmark" : "highlighter")
            }

            Button {
                settings.eraserAutoDeselect.toggle()
            } label: {
                Label("自动取消选择（擦完回笔）", systemImage: settings.eraserAutoDeselect ? "checkmark" : "arrow.uturn.backward")
            }
            .accessibilityIdentifier("tool.eraserAutoDeselect")

            if let onClearPage {
                Divider()
                Button(role: .destructive, action: onClearPage) {
                    Label("清空此页", systemImage: "trash")
                }
                .accessibilityIdentifier("tool.eraserClearPage")
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "eraser")
                    .font(.system(size: 13, weight: .medium))
                Text(settings.eraserMode == .whole ? "笔画" : "标准")
                    .font(.system(size: 13, weight: .semibold))
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .opacity(0.75)
            }
            .foregroundStyle(primaryIconColor)
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(
                Capsule()
                    .fill(isDark ? Color.white.opacity(0.11) : Color.black.opacity(0.055))
            )
            .overlay(
                Capsule()
                    .strokeBorder(isDark ? Color.white.opacity(0.12) : Color.black.opacity(0.08), lineWidth: 0.6)
            )
        }
        .buttonStyle(.plain)
        .tint(primaryIconColor)
        .accessibilityLabel("橡皮擦选项")
        .accessibilityValue(settings.eraserMode == .whole ? "笔画" : "标准")
        .accessibilityIdentifier("tool.eraserOptionsMenu")
    }

    private var eraserSizeButtons: some View {
        HStack(spacing: 5) {
            ForEach(EraserSize.allCases) { size in
                let isSelected = settings.eraserSize == size
                let diameter = eraserDotDiameter(for: size)
                Button {
                    settings.eraserSize = size
                    tools.eraserWidth = size.width
                } label: {
                    ZStack {
                        Circle()
                            .fill(
                                isDark
                                    ? Color.white.opacity(isSelected ? 0.96 : 0.82)
                                    : Color(red: 0.20, green: 0.22, blue: 0.28).opacity(isSelected ? 0.94 : 0.72)
                            )
                            .frame(width: diameter, height: diameter)
                        if isSelected {
                            Circle()
                                .strokeBorder(capsuleAccent, lineWidth: 2.2)
                                .frame(width: diameter + 5.5, height: diameter + 5.5)
                                .matchedGeometryEffect(id: "eraserSizeSelection", in: capsuleSelectionNamespace)
                        }
                    }
                    .frame(width: 32, height: 32)
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(size.title)橡皮擦")
                .accessibilityValue(isSelected ? "已选择，\(Int(size.width)) pt" : "\(Int(size.width)) pt")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityIdentifier("tool.eraserSize.\(size.rawValue)")
            }
        }
        .animation(Self.toolbarSpring, value: settings.eraserSize)
    }

    private func eraserDotDiameter(for size: EraserSize) -> CGFloat {
        switch size {
        case .small: return 9
        case .medium: return 15.5
        case .large: return 23
        }
    }

    private var eraserHighlighterOnlyButton: some View {
        let isSelected = settings.eraseHighlighterOnly
        return Button {
            settings.eraseHighlighterOnly.toggle()
            tools.eraseHighlighterOnly = settings.eraseHighlighterOnly
        } label: {
            Image(systemName: "slider.horizontal.below.rectangle")
                .font(.system(size: 14.5, weight: .medium))
                .foregroundStyle(isSelected ? capsuleAccent : mutedIconColor)
                .frame(width: 32, height: 30)
                .background {
                    Capsule()
                        .fill(isSelected ? capsuleAccent.opacity(isDark ? 0.22 : 0.14) : Color.clear)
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
                .foregroundStyle(primaryIconColor)
                .frame(width: 30, height: 30)
        }
        .buttonStyle(.plain)
        .tint(primaryIconColor)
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

        if onShapeFill != nil || onCopyMixedSelection != nil || onConvertToText != nil || onDeleteMixedSelection != nil {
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

        if let onDeleteMixedSelection {
            Button(role: .destructive, action: onDeleteMixedSelection) {
                Image(systemName: "trash")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(isDark ? Color(red: 1.0, green: 0.42, blue: 0.40)
                                            : Color(red: 0.86, green: 0.22, blue: 0.20))
                    .frame(width: 30, height: 30)
                    .background(
                        Color.red.opacity(isDark ? 0.16 : 0.08),
                        in: Capsule()
                    )
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("删除选区")
            .accessibilityIdentifier("tool.lasso.delete")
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
                .foregroundStyle(primaryIconColor)
                .frame(width: 30, height: 30)
        }
        .buttonStyle(.plain)
        .tint(primaryIconColor)
        .accessibilityLabel("字体")
        .accessibilityIdentifier("tool.text.font")

        Menu {
            ForEach([12, 18, 24, 32, 48], id: \.self) { size in
                Button("\(size) pt") { formatting.apply(.size(CGFloat(size))) }
            }
        } label: {
            Label("字号", systemImage: "textformat.size")
                .labelStyle(.iconOnly)
                .foregroundStyle(primaryIconColor)
                .frame(width: 30, height: 30)
        }
        .buttonStyle(.plain)
        .tint(primaryIconColor)
        .accessibilityLabel("字号")
        .accessibilityIdentifier("tool.text.size")

        Menu {
            ForEach(InkPalette.presets, id: \.name) { preset in
                Button(preset.name) { formatting.apply(.color(preset.color)) }
            }
        } label: {
            Label("文字颜色", systemImage: "paintpalette")
                .labelStyle(.iconOnly)
                .foregroundStyle(primaryIconColor)
                .frame(width: 30, height: 30)
        }
        .buttonStyle(.plain)
        .tint(primaryIconColor)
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
                .foregroundStyle(primaryIconColor)
                .frame(width: 30, height: 30)
        }
        .buttonStyle(.plain)
        .tint(primaryIconColor)
        .accessibilityLabel("段落对齐")
        .accessibilityIdentifier("tool.text.align")

        if let onDeleteText {
            smallDivider
            Button(role: .destructive, action: onDeleteText) {
                Image(systemName: "trash")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(isDark ? Color(red: 1.0, green: 0.42, blue: 0.40)
                                            : Color(red: 0.86, green: 0.22, blue: 0.20))
                    .frame(width: 30, height: 30)
                    .background(
                        Color.red.opacity(isDark ? 0.16 : 0.08),
                        in: Capsule()
                    )
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("删除文本框")
            .accessibilityIdentifier("textBox.delete")
        }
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
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(mutedIconColor)
            .lineLimit(1)
            .padding(.horizontal, 6)
            .accessibilityIdentifier(identifier)
    }

    // MARK: - 撤销 / 重做

    private var undoButton: some View {
        let isDisabled = textFormatting != nil || !(controller.revision >= 0 && controller.canUndo)
        return Button {
            controller.undo()
        } label: {
            Image(systemName: "arrow.uturn.backward")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(isDisabled ? disabledIconColor : primaryIconColor)
                .frame(width: 36, height: 34)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .accessibilityLabel("撤销")
        .accessibilityIdentifier("tool.undo")
        .keyboardShortcut("z", modifiers: .command)
    }

    private var redoButton: some View {
        let isDisabled = textFormatting != nil || !(controller.revision >= 0 && controller.canRedo)
        return Button {
            controller.redo()
        } label: {
            Image(systemName: "arrow.uturn.forward")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(isDisabled ? disabledIconColor : primaryIconColor)
                .frame(width: 36, height: 34)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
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
                .font(.system(size: 15, weight: .medium))
                .frame(width: 30, height: 30)
                .foregroundStyle(isSelected ? (isDark ? Color.white : capsuleAccent) : mutedIconColor)
                .background {
                    Capsule()
                        .fill(isSelected ? capsuleAccent.opacity(isDark ? 0.24 : 0.14) : Color.clear)
                }
                .overlay {
                    if isSelected {
                        Capsule()
                            .strokeBorder(capsuleAccent.opacity(isDark ? 0.45 : 0.30), lineWidth: 0.75)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }
}
