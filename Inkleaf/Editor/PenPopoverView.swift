import SwiftUI
import UIKit

// MARK: - #150 & #151 5 种 GoodNotes 风格暗色圆角笔具 Popover（已直连 #148 后端模型）

struct PenPopoverView: View {
    let kind: PenKind
    @Bindable var tools: DrawingToolState
    @Bindable var settings: AppSettings
    let choosePen: (PenKind) -> Void
    var onOpenAIWritingAssist: (() -> Void)? = nil
    let dismiss: () -> Void

    @State private var subPage: PenPopoverSubPage?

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

    private func parameterBinding<Value>(
        for penKind: PenKind,
        _ keyPath: WritableKeyPath<PenParameters, Value>
    ) -> Binding<Value> {
        Binding(
            get: { tools.penParameters(for: penKind)[keyPath: keyPath] },
            set: { newValue in
                tools.updateParameters(for: penKind) { $0[keyPath: keyPath] = newValue }
            }
        )
    }

    private var markerStraightLineBinding: Binding<Bool> {
        Binding(
            get: { settings.highlighterStraightLine },
            set: { newValue in
                settings.highlighterStraightLine = newValue
                tools.updateParameters(for: .marker) { $0.straightLineEnabled = newValue }
            }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            PenPopoverArrowTriangle()
                .fill(Self.outerBg)
                .frame(width: 18, height: 9)

            VStack(spacing: 12) {
                headerBar

                if let subPage {
                    PenSettingsSubsheetView(
                        page: subPage,
                        kind: kind,
                        tools: tools,
                        settings: settings,
                        onOpenAIWritingAssist: onOpenAIWritingAssist
                    )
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
        let params = tools.penParameters(for: kind)
        switch kind {
        case .pen:
            // 图 1 钢笔 Popover
            PenPreviewCurveView(
                kind: .pen,
                tipSharpness: params.tipSharpness,
                pressureSensitivity: params.pressureSensitivity,
                tipFlatness: params.tipFlatness,
                stabilization: params.stabilization
            )
            writingPenTypeSelector
            groupedCard {
                sliderRow(
                    title: "笔尖",
                    valueText: percentText(params.tipSharpness),
                    value: parameterBinding(for: .pen, \.tipSharpness),
                    identifier: "penPopover.slider.tipSharpness"
                )
                rowDivider
                sliderRow(
                    title: "压力灵敏度",
                    valueText: percentText(params.pressureSensitivity),
                    value: parameterBinding(for: .pen, \.pressureSensitivity),
                    identifier: "penPopover.slider.pressureSensitivity"
                )
                rowDivider
                flatnessSliderRow(
                    value: parameterBinding(for: .pen, \.tipFlatness),
                    identifier: "penPopover.slider.tipFlatness"
                )
                rowDivider
                sliderRow(
                    title: "画笔稳定性",
                    valueText: percentText(params.stabilization),
                    value: parameterBinding(for: .pen, \.stabilization),
                    identifier: "penPopover.slider.stabilization"
                )
            }
            writingSettingsSection

        case .ballpoint:
            // 图 2 圆珠笔 Popover
            PenPreviewCurveView(
                kind: .ballpoint,
                stabilization: params.stabilization
            )
            writingPenTypeSelector
            groupedCard {
                sliderRow(
                    title: "画笔稳定性",
                    valueText: percentText(params.stabilization),
                    value: parameterBinding(for: .ballpoint, \.stabilization),
                    identifier: "penPopover.slider.stabilization"
                )
            }
            writingSettingsSection
            groupedCard {
                disclosureRow(
                    title: "工具盘捷径（实验功能）",
                    trailingText: settings.toolbarShortcutExperimentalEnabled ? "已开启" : nil,
                    identifier: "penPopover.row.hoverShortcut"
                ) {
                    withAnimation(.easeInOut(duration: 0.18)) { subPage = .hoverShortcut }
                }
            }

        case .brush:
            // 图 3 画笔 Popover
            PenPreviewCurveView(
                kind: .brush,
                pressureSensitivity: params.pressureSensitivity,
                stabilization: params.stabilization
            )
            writingPenTypeSelector
            groupedCard {
                sliderRow(
                    title: "压力灵敏度",
                    valueText: percentText(params.pressureSensitivity),
                    value: parameterBinding(for: .brush, \.pressureSensitivity),
                    identifier: "penPopover.slider.pressureSensitivity"
                )
                rowDivider
                sliderRow(
                    title: "画笔稳定性",
                    valueText: percentText(params.stabilization),
                    value: parameterBinding(for: .brush, \.stabilization),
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
                    isOn: parameterBinding(for: .pencil, \.reduceLag),
                    identifier: "penPopover.toggle.reduceLatency"
                )
                rowDivider
                disclosureRow(
                    title: "绘制并对齐",
                    trailingText: params.drawAndHoldEnabled ? "开" : "关",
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
                    valueText: percentText(params.stabilization),
                    value: parameterBinding(for: .marker, \.stabilization),
                    identifier: "penPopover.slider.stabilization"
                )
            }
            settingsHeader
            groupedCard {
                switchRow(
                    title: "减少滞后",
                    isOn: parameterBinding(for: .marker, \.reduceLag),
                    identifier: "penPopover.toggle.reduceLatency"
                )
                rowDivider
                switchRow(
                    title: "直线绘制",
                    isOn: markerStraightLineBinding,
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
            ForEach(PenKind.writingFamilyCases) { pen in
                let isSelected = kind == pen
                Button {
                    choosePen(pen)
                } label: {
                    VStack(spacing: 6) {
                        PenPopoverTypeIcon(kind: pen, isSelected: isSelected)
                            .frame(width: 30, height: 30)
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

    @ViewBuilder
    private var disconnectApplePencilRow: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.18)) {
                settings.toggleApplePencilConnection()
            }
        } label: {
            HStack {
                Text(settings.applePencilDisconnected ? "重新连接 Apple Pencil" : "断开 Apple Pencil")
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(settings.applePencilDisconnected ? Self.goodNotesBlue : .white.opacity(0.90))
                Spacer()
                if settings.applePencilDisconnected {
                    Text("手指书写中")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Self.switchGreen)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(settings.applePencilDisconnected ? "已断开，手指书写中" : "已连接")
        .accessibilityIdentifier("penPopover.row.disconnectPencil")

        if settings.applePencilDisconnected {
            rowDivider
            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.65))
                    Text("打开系统设置管理蓝牙")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.72))
                    Spacer()
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.42))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("penPopover.row.openBluetoothSettings")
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
