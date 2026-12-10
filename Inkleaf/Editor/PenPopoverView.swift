import SwiftUI
import Observation

// MARK: - #148 Backend Binding Hook

/// 轻量本地 UI 适配层（`UserDefaults` 持久化），在 #148 后端 `PenParameters.swift` 与
/// `AppSettings.pencilWidthSlots` / `pencilColorSlots` 合并前独立承载 5 种笔具 Popover 的
/// 滑块参数、铅笔独立槽位与「画笔」书写笔族记忆状态。
///
/// 后续合入 #148 时，仅需将下列属性读写桥接到 `AppSettings` / `PenParameters` 即可，
/// 无需改动 `PenPopoverView` 与 `FloatingToolBar` 的 UI 层结构。
@Observable
final class PenPopoverUIState {
    static let shared = PenPopoverUIState()

    private let defaults = UserDefaults.standard
    private static var didHandleResetArg = false

    private enum Keys {
        static let activeWritingPen = "inkleaf.penUI.activeWritingPen"
        static let fountainTipSharpness = "inkleaf.penUI.fountain.tipSharpness"
        static let fountainPressure = "inkleaf.penUI.fountain.pressure"
        static let fountainFlatness = "inkleaf.penUI.fountain.flatness"
        static let fountainStabilization = "inkleaf.penUI.fountain.stabilization"
        static let ballpointStabilization = "inkleaf.penUI.ballpoint.stabilization"
        static let ballpointHoverShortcut = "inkleaf.penUI.ballpoint.hoverShortcut"
        static let brushPressure = "inkleaf.penUI.brush.pressure"
        static let brushStabilization = "inkleaf.penUI.brush.stabilization"
        static let pencilReduceLatency = "inkleaf.penUI.pencil.reduceLatency"
        static let pencilDrawAndHold = "inkleaf.penUI.pencil.drawAndHold"
        static let pencilWidthSlots = "inkleaf.penUI.pencil.widthSlots"
        static let pencilColorSlots = "inkleaf.penUI.pencil.colorSlots"
        static let markerStabilization = "inkleaf.penUI.marker.stabilization"
        static let markerReduceLatency = "inkleaf.penUI.marker.reduceLatency"
        static let writingAidsSpellCheck = "inkleaf.penUI.aids.spellCheck"
        static let mathAssistEnabled = "inkleaf.penUI.aids.mathAssist"
        static let scribbleToErase = "inkleaf.penUI.penSettings.scribbleToErase"
        static let holdToShape = "inkleaf.penUI.penSettings.holdToShape"
    }

    static let writingFamilyKinds: [PenKind] = [.pen, .ballpoint, .brush]

    /// 铅笔专属灰黑 / 暖黄 5 色板（黑、深灰、中灰、浅灰、暖黄）
    static let defaultPencilColors: [RecentInkColor] = [
        Color(red: 0.11, green: 0.11, blue: 0.12),
        Color(red: 0.29, green: 0.29, blue: 0.31),
        Color(red: 0.49, green: 0.49, blue: 0.51),
        Color(red: 0.68, green: 0.68, blue: 0.70),
        Color(red: 0.92, green: 0.70, blue: 0.03)
    ].compactMap { RecentInkColor(color: $0) }

    static let defaultPencilWidths: [CGFloat] = [2.0, 4.5, 8.0]

    var activeWritingPenKind: PenKind {
        didSet { defaults.set(activeWritingPenKind.rawValue, forKey: Keys.activeWritingPen) }
    }

    // MARK: - #148 Backend Binding Hook: Fountain Pen Parameters
    var fountainTipSharpness: Double {
        didSet { defaults.set(fountainTipSharpness, forKey: Keys.fountainTipSharpness) }
    }
    var fountainPressureSensitivity: Double {
        didSet { defaults.set(fountainPressureSensitivity, forKey: Keys.fountainPressure) }
    }
    var fountainTipFlatness: Double {
        didSet { defaults.set(fountainTipFlatness, forKey: Keys.fountainFlatness) }
    }
    var fountainStabilization: Double {
        didSet { defaults.set(fountainStabilization, forKey: Keys.fountainStabilization) }
    }

    // MARK: - #148 Backend Binding Hook: Ballpoint Parameters
    var ballpointStabilization: Double {
        didSet { defaults.set(ballpointStabilization, forKey: Keys.ballpointStabilization) }
    }
    var ballpointHoverShortcut: Bool {
        didSet { defaults.set(ballpointHoverShortcut, forKey: Keys.ballpointHoverShortcut) }
    }

    // MARK: - #148 Backend Binding Hook: Brush Parameters
    var brushPressureSensitivity: Double {
        didSet { defaults.set(brushPressureSensitivity, forKey: Keys.brushPressure) }
    }
    var brushStabilization: Double {
        didSet { defaults.set(brushStabilization, forKey: Keys.brushStabilization) }
    }

    // MARK: - #148 Backend Binding Hook: Standard Pencil Parameters & Slots
    var pencilReduceLatency: Bool {
        didSet { defaults.set(pencilReduceLatency, forKey: Keys.pencilReduceLatency) }
    }
    var pencilDrawAndHold: Bool {
        didSet { defaults.set(pencilDrawAndHold, forKey: Keys.pencilDrawAndHold) }
    }
    var pencilWidthSlots: [CGFloat] {
        didSet { saveCodable(pencilWidthSlots, key: Keys.pencilWidthSlots) }
    }
    var pencilColorSlots: [RecentInkColor] {
        didSet { saveCodable(pencilColorSlots, key: Keys.pencilColorSlots) }
    }

    // MARK: - #148 Backend Binding Hook: Highlighter Parameters
    var markerStabilization: Double {
        didSet { defaults.set(markerStabilization, forKey: Keys.markerStabilization) }
    }
    var markerReduceLatency: Bool {
        didSet { defaults.set(markerReduceLatency, forKey: Keys.markerReduceLatency) }
    }

    // 二级子页本地开关
    var writingAidsSpellCheck: Bool {
        didSet { defaults.set(writingAidsSpellCheck, forKey: Keys.writingAidsSpellCheck) }
    }
    var mathAssistEnabled: Bool {
        didSet { defaults.set(mathAssistEnabled, forKey: Keys.mathAssistEnabled) }
    }
    var scribbleToErase: Bool {
        didSet { defaults.set(scribbleToErase, forKey: Keys.scribbleToErase) }
    }
    var holdToShape: Bool {
        didSet { defaults.set(holdToShape, forKey: Keys.holdToShape) }
    }

    var isApplePencilDisconnected: Bool = false

    private init() {
        let store = UserDefaults.standard
        if !Self.didHandleResetArg && ProcessInfo.processInfo.arguments.contains("-resetSettings") {
            Self.didHandleResetArg = true
            let allKeys = [
                Keys.activeWritingPen,
                Keys.fountainTipSharpness, Keys.fountainPressure, Keys.fountainFlatness, Keys.fountainStabilization,
                Keys.ballpointStabilization, Keys.ballpointHoverShortcut,
                Keys.brushPressure, Keys.brushStabilization,
                Keys.pencilReduceLatency, Keys.pencilDrawAndHold, Keys.pencilWidthSlots, Keys.pencilColorSlots,
                Keys.markerStabilization, Keys.markerReduceLatency,
                Keys.writingAidsSpellCheck, Keys.mathAssistEnabled, Keys.scribbleToErase, Keys.holdToShape
            ]
            for key in allKeys {
                store.removeObject(forKey: key)
            }
        }

        if let raw = store.string(forKey: Keys.activeWritingPen),
           let kind = PenKind(rawValue: raw),
           Self.writingFamilyKinds.contains(kind) {
            activeWritingPenKind = kind
        } else {
            activeWritingPenKind = .pen
        }

        fountainTipSharpness = store.object(forKey: Keys.fountainTipSharpness) as? Double ?? 0.50
        fountainPressureSensitivity = store.object(forKey: Keys.fountainPressure) as? Double ?? 0.50
        fountainTipFlatness = store.object(forKey: Keys.fountainFlatness) as? Double ?? 0.0
        fountainStabilization = store.object(forKey: Keys.fountainStabilization) as? Double ?? 0.0

        ballpointStabilization = store.object(forKey: Keys.ballpointStabilization) as? Double ?? 0.0
        ballpointHoverShortcut = store.object(forKey: Keys.ballpointHoverShortcut) as? Bool ?? false

        brushPressureSensitivity = store.object(forKey: Keys.brushPressure) as? Double ?? 0.50
        brushStabilization = store.object(forKey: Keys.brushStabilization) as? Double ?? 0.0

        pencilReduceLatency = store.object(forKey: Keys.pencilReduceLatency) as? Bool ?? true
        pencilDrawAndHold = store.object(forKey: Keys.pencilDrawAndHold) as? Bool ?? true
        pencilWidthSlots = Self.loadCodable([CGFloat].self, key: Keys.pencilWidthSlots, from: store)
            ?? Self.defaultPencilWidths
        pencilColorSlots = Self.loadCodable([RecentInkColor].self, key: Keys.pencilColorSlots, from: store)
            ?? Self.defaultPencilColors

        markerStabilization = store.object(forKey: Keys.markerStabilization) as? Double ?? 0.0
        markerReduceLatency = store.object(forKey: Keys.markerReduceLatency) as? Bool ?? true

        writingAidsSpellCheck = store.object(forKey: Keys.writingAidsSpellCheck) as? Bool ?? true
        mathAssistEnabled = store.object(forKey: Keys.mathAssistEnabled) as? Bool ?? false
        scribbleToErase = store.object(forKey: Keys.scribbleToErase) as? Bool ?? true
        holdToShape = store.object(forKey: Keys.holdToShape) as? Bool ?? true
    }

    func recordSelectedPen(_ kind: PenKind) {
        if Self.writingFamilyKinds.contains(kind) {
            activeWritingPenKind = kind
        }
    }

    private func saveCodable<T: Encodable>(_ value: T, key: String) {
        if let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: key)
        }
    }

    private static func loadCodable<T: Decodable>(_ type: T.Type, key: String, from defaults: UserDefaults) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}

// MARK: - #150 5 种 GoodNotes 风格暗色圆角笔具 Popover

struct PenPopoverView: View {
    let kind: PenKind
    @Bindable var uiState: PenPopoverUIState
    @Binding var markerStraightLine: Bool
    let choosePen: (PenKind) -> Void
    let dismiss: () -> Void

    private enum SubPage: Equatable {
        case penSettings
        case writingAids
        case mathAssist
        case drawAndHold
        case hoverShortcut

        var title: String {
            switch self {
            case .penSettings: return "笔设置"
            case .writingAids: return "写作辅助"
            case .mathAssist: return "数学助手"
            case .drawAndHold: return "绘制并对齐"
            case .hoverShortcut: return "工具盘捷径"
            }
        }
    }

    @State private var subPage: SubPage?

    // GoodNotes 暗色弹窗视觉色板（深浅色模式下统一高对比暗色）
    private static let outerBg = Color(red: 0.110, green: 0.110, blue: 0.118)   // #1C1C1E
    private static let groupBg = Color(red: 0.141, green: 0.141, blue: 0.149)   // #242426
    private static let selectedTileBg = Color.white.opacity(0.14)
    private static let goodNotesBlue = Color(red: 0.24, green: 0.62, blue: 1.0) // #3D9EFF
    private static let switchGreen = Color(red: 0.20, green: 0.78, blue: 0.35)  // iOS 系统绿

    private var popoverTitle: String {
        if let subPage { return subPage.title }
        switch kind {
        case .pen: return "钢笔"
        case .ballpoint: return "圆珠笔"
        case .brush: return "画笔"
        case .pencil: return "标准型铅笔"
        case .marker: return "荧光笔"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            PenPopoverArrowTriangle()
                .fill(Self.outerBg)
                .frame(width: 18, height: 9)

            VStack(spacing: 12) {
                headerBar

                if let subPage {
                    subPageContent(subPage)
                } else {
                    mainContent
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 16)
            .frame(width: 312)
            .fixedSize(horizontal: false, vertical: true)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Self.outerBg)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.8)
            )
            .shadow(color: .black.opacity(0.45), radius: 22, y: 10)
        }
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("penPopover.container.\(kind.rawValue)")
        .onChange(of: kind) { _, _ in
            subPage = nil
        }
    }

    // MARK: - 顶部标题栏

    private var headerBar: some View {
        ZStack {
            Text(popoverTitle)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .accessibilityIdentifier("penPopover.title")

            HStack {
                if subPage != nil {
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) { subPage = nil }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 13, weight: .semibold))
                            Text("返回")
                                .font(.system(size: 13, weight: .medium))
                        }
                        .foregroundStyle(Self.goodNotesBlue)
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("penPopover.back")
                }

                Spacer()

                Button(action: dismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white.opacity(0.65))
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(Color.white.opacity(0.10)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("完成")
                .accessibilityIdentifier("penPopover.close")
            }
        }
        .frame(height: 28)
    }

    // MARK: - 5 种笔具主内容

    @ViewBuilder
    private var mainContent: some View {
        switch kind {
        case .pen:
            // 图 1 钢笔 Popover
            PenPreviewCurveView(
                kind: .pen,
                tipSharpness: uiState.fountainTipSharpness,
                pressureSensitivity: uiState.fountainPressureSensitivity,
                tipFlatness: uiState.fountainTipFlatness,
                stabilization: uiState.fountainStabilization
            )
            writingPenTypeSelector
            groupedCard {
                sliderRow(
                    title: "笔尖",
                    valueText: percentText(uiState.fountainTipSharpness),
                    value: $uiState.fountainTipSharpness,
                    identifier: "penPopover.slider.tipSharpness"
                )
                rowDivider
                sliderRow(
                    title: "压力灵敏度",
                    valueText: percentText(uiState.fountainPressureSensitivity),
                    value: $uiState.fountainPressureSensitivity,
                    identifier: "penPopover.slider.pressureSensitivity"
                )
                rowDivider
                flatnessSliderRow(
                    value: $uiState.fountainTipFlatness,
                    identifier: "penPopover.slider.tipFlatness"
                )
                rowDivider
                sliderRow(
                    title: "画笔稳定性",
                    valueText: percentText(uiState.fountainStabilization),
                    value: $uiState.fountainStabilization,
                    identifier: "penPopover.slider.stabilization"
                )
            }
            writingSettingsSection

        case .ballpoint:
            // 图 2 圆珠笔 Popover
            PenPreviewCurveView(
                kind: .ballpoint,
                stabilization: uiState.ballpointStabilization
            )
            writingPenTypeSelector
            groupedCard {
                sliderRow(
                    title: "画笔稳定性",
                    valueText: percentText(uiState.ballpointStabilization),
                    value: $uiState.ballpointStabilization,
                    identifier: "penPopover.slider.stabilization"
                )
            }
            writingSettingsSection
            groupedCard {
                disclosureRow(
                    title: "工具盘捷径（实验功能）",
                    trailingText: uiState.ballpointHoverShortcut ? "已开启" : nil,
                    identifier: "penPopover.row.hoverShortcut"
                ) {
                    withAnimation(.easeInOut(duration: 0.18)) { subPage = .hoverShortcut }
                }
            }

        case .brush:
            // 图 3 画笔 Popover
            PenPreviewCurveView(
                kind: .brush,
                pressureSensitivity: uiState.brushPressureSensitivity,
                stabilization: uiState.brushStabilization
            )
            writingPenTypeSelector
            groupedCard {
                sliderRow(
                    title: "压力灵敏度",
                    valueText: percentText(uiState.brushPressureSensitivity),
                    value: $uiState.brushPressureSensitivity,
                    identifier: "penPopover.slider.pressureSensitivity"
                )
                rowDivider
                sliderRow(
                    title: "画笔稳定性",
                    valueText: percentText(uiState.brushStabilization),
                    value: $uiState.brushStabilization,
                    identifier: "penPopover.slider.stabilization"
                )
            }
            writingSettingsSection

        case .pencil:
            // 图 4 标准型铅笔 Popover
            PenPreviewCurveView(kind: .pencil)
            settingsHeader
            groupedCard {
                switchRow(
                    title: "减少滞后",
                    isOn: $uiState.pencilReduceLatency,
                    identifier: "penPopover.toggle.reduceLatency"
                )
                rowDivider
                disclosureRow(
                    title: "绘制并对齐",
                    trailingText: uiState.pencilDrawAndHold ? "开" : "关",
                    identifier: "penPopover.row.drawAndHold"
                ) {
                    withAnimation(.easeInOut(duration: 0.18)) { subPage = .drawAndHold }
                }
                rowDivider
                disconnectApplePencilRow
            }

        case .marker:
            // 图 5 荧光笔 Popover
            groupedCard {
                sliderRow(
                    title: "画笔稳定性",
                    valueText: percentText(uiState.markerStabilization),
                    value: $uiState.markerStabilization,
                    identifier: "penPopover.slider.stabilization"
                )
            }
            settingsHeader
            groupedCard {
                switchRow(
                    title: "减少滞后",
                    isOn: $uiState.markerReduceLatency,
                    identifier: "penPopover.toggle.reduceLatency"
                )
                rowDivider
                switchRow(
                    title: "直线绘制",
                    isOn: $markerStraightLine,
                    identifier: "tool.highlighter.straightLine"
                )
                rowDivider
                disconnectApplePencilRow
            }
        }
    }

    // MARK: - 3 张书写笔型切换卡片（钢笔 / 圆珠笔 / 画笔）

    private var writingPenTypeSelector: some View {
        HStack(spacing: 8) {
            ForEach(PenPopoverUIState.writingFamilyKinds) { pen in
                let isSelected = kind == pen
                Button {
                    uiState.recordSelectedPen(pen)
                    choosePen(pen)
                } label: {
                    VStack(spacing: 6) {
                        PenPopoverTypeIcon(kind: pen, isSelected: isSelected)
                            .frame(width: 28, height: 28)
                        Text(pen.title)
                            .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? .white : .white.opacity(0.72))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(isSelected ? Self.selectedTileBg : Self.groupBg)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(isSelected ? Self.goodNotesBlue.opacity(0.65) : .clear, lineWidth: 1.1)
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(pen.title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityIdentifier("penPopover.type.\(pen.rawValue)")
            }
        }
    }

    // MARK: - 通用「设置」分组

    private var settingsHeader: some View {
        HStack {
            Text("设置")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.52))
            Spacer()
        }
        .padding(.horizontal, 4)
        .padding(.top, 2)
    }

    private var writingSettingsSection: some View {
        VStack(spacing: 6) {
            settingsHeader
            groupedCard {
                disclosureRow(title: "笔设置", identifier: "penPopover.row.penSettings") {
                    withAnimation(.easeInOut(duration: 0.18)) { subPage = .penSettings }
                }
                rowDivider
                disclosureRow(title: "写作辅助", identifier: "penPopover.row.writingAids") {
                    withAnimation(.easeInOut(duration: 0.18)) { subPage = .writingAids }
                }
                rowDivider
                disclosureRow(title: "数学助手", identifier: "penPopover.row.mathAssist") {
                    withAnimation(.easeInOut(duration: 0.18)) { subPage = .mathAssist }
                }
            }
        }
    }

    private var disconnectApplePencilRow: some View {
        Button {
            uiState.isApplePencilDisconnected.toggle()
        } label: {
            HStack {
                Text(uiState.isApplePencilDisconnected ? "重新连接 Apple Pencil" : "断开 Apple Pencil")
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(uiState.isApplePencilDisconnected ? Self.goodNotesBlue : .white.opacity(0.90))
                Spacer()
                if uiState.isApplePencilDisconnected {
                    Text("已断开")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.48))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("penPopover.row.disconnectPencil")
    }

    // MARK: - 子设置页（保证所有 > 行均可流畅交互）

    @ViewBuilder
    private func subPageContent(_ page: SubPage) -> some View {
        switch page {
        case .penSettings:
            groupedCard {
                switchRow(title: "涂抹擦除", isOn: $uiState.scribbleToErase, identifier: "penPopover.sub.scribble")
                rowDivider
                switchRow(title: "停留自动规整图形", isOn: $uiState.holdToShape, identifier: "penPopover.sub.holdShape")
            }
        case .writingAids:
            groupedCard {
                switchRow(title: "手写拼写检查", isOn: $uiState.writingAidsSpellCheck, identifier: "penPopover.sub.spellCheck")
            }
        case .mathAssist:
            groupedCard {
                switchRow(title: "手写公式识别", isOn: $uiState.mathAssistEnabled, identifier: "penPopover.sub.mathAssist")
            }
        case .drawAndHold:
            groupedCard {
                switchRow(title: "绘制并对齐直线与图形", isOn: $uiState.pencilDrawAndHold, identifier: "penPopover.sub.drawAndHold")
            }
        case .hoverShortcut:
            groupedCard {
                switchRow(title: "启用工具盘捷径", isOn: $uiState.ballpointHoverShortcut, identifier: "penPopover.sub.hoverShortcut")
            }
        }
    }

    // MARK: - 控件组件

    private func groupedCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) {
            content()
        }
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Self.groupBg)
        )
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.08))
            .frame(height: 0.6)
            .padding(.leading, 14)
    }

    private func sliderRow(
        title: String,
        valueText: String,
        value: Binding<Double>,
        identifier: String
    ) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text(title)
                    .font(.system(size: 13.5, weight: .regular))
                    .foregroundStyle(.white.opacity(0.92))
                Spacer()
                Text(valueText)
                    .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.55))
            }
            Slider(value: value, in: 0...1, step: 0.05)
                .tint(Self.goodNotesBlue)
                .accessibilityLabel(title)
                .accessibilityValue(valueText)
                .accessibilityIdentifier(identifier)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    private func flatnessSliderRow(value: Binding<Double>, identifier: String) -> some View {
        let label = value.wrappedValue < 0.35 ? "圆头" : (value.wrappedValue > 0.65 ? "扁头" : "微扁")
        return VStack(spacing: 4) {
            HStack {
                Text("笔尖扁平度")
                    .font(.system(size: 13.5, weight: .regular))
                    .foregroundStyle(.white.opacity(0.92))
                Spacer()
                Text(label)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
            }
            HStack(spacing: 8) {
                Text("圆头")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.48))
                Slider(value: value, in: 0...1, step: 0.05)
                    .tint(Self.goodNotesBlue)
                    .accessibilityLabel("笔尖扁平度")
                    .accessibilityValue(label)
                    .accessibilityIdentifier(identifier)
                Text("扁头")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.48))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    private func switchRow(title: String, isOn: Binding<Bool>, identifier: String) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 14, weight: .regular))
                .foregroundStyle(.white.opacity(0.92))
            Spacer()
            Toggle(title, isOn: isOn)
                .labelsHidden()
                .tint(Self.switchGreen)
                .accessibilityLabel(title)
                .accessibilityValue(isOn.wrappedValue ? "已开启" : "已关闭")
                .accessibilityIdentifier(identifier)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private func disclosureRow(
        title: String,
        trailingText: String? = nil,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(.white.opacity(0.92))
                Spacer()
                if let trailingText {
                    Text(trailingText)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.48))
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.36))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityIdentifier(identifier)
    }

    private func percentText(_ value: Double) -> String {
        "\(Int((value * 100).rounded()))%"
    }
}

private struct PenPopoverArrowTriangle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}
