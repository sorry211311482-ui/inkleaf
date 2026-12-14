import SwiftUI
import UIKit

/// Feature #151：笔具 Popover 底部「设置」分组对应的二级子页面路由。
enum PenPopoverSubPage: Equatable {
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

/// Feature #151：笔具「设置」分组二级页面（暗色高对比卡片风格，与 `PenPopoverView` 统一）。
struct PenSettingsSubsheetView: View {
    let page: PenPopoverSubPage
    let kind: PenKind
    @Bindable var tools: DrawingToolState
    @Bindable var settings: AppSettings
    var onOpenAIWritingAssist: (() -> Void)? = nil

    private static let groupBg = Color(red: 0.141, green: 0.141, blue: 0.149)
    private static let goodNotesBlue = Color(red: 0.24, green: 0.62, blue: 1.0)
    private static let switchGreen = Color(red: 0.20, green: 0.78, blue: 0.35)

    var body: some View {
        VStack(spacing: 10) {
            switch page {
            case .penSettings:
                penSettingsContent
            case .writingAids:
                writingAidsContent
            case .mathAssist:
                mathAssistContent
            case .drawAndHold:
                drawAndHoldContent
            case .hoverShortcut:
                hoverShortcutContent
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("penPopover.subpage.\(subpageIdentifier)")
    }

    private var subpageIdentifier: String {
        switch page {
        case .penSettings: return "penSettings"
        case .writingAids: return "writingAids"
        case .mathAssist: return "mathAssist"
        case .drawAndHold: return "drawAndHold"
        case .hoverShortcut: return "hoverShortcut"
        }
    }

    // MARK: - 1. 笔设置

    private var penSettingsContent: some View {
        VStack(spacing: 10) {
            groupedCard {
                switchRow(
                    title: "允许手指书写",
                    isOn: $settings.fingerDrawingEnabled,
                    identifier: "penPopover.sub.fingerDrawing"
                )
                rowDivider
                menuPickerRow(
                    title: "Pencil 双击",
                    selectionTitle: settings.pencilDoubleTap.title,
                    identifier: "penPopover.sub.doubleTap"
                ) {
                    ForEach(PencilDoubleTapAction.allCases) { action in
                        Button {
                            settings.pencilDoubleTap = action
                        } label: {
                            if settings.pencilDoubleTap == action {
                                Label(action.title, systemImage: "checkmark")
                            } else {
                                Text(action.title)
                            }
                        }
                    }
                }
                rowDivider
                menuPickerRow(
                    title: "Pencil Pro 捏压",
                    selectionTitle: settings.pencilSqueeze.title,
                    identifier: "penPopover.sub.squeeze"
                ) {
                    ForEach(PencilSqueezeAction.allCases) { action in
                        Button {
                            settings.pencilSqueeze = action
                        } label: {
                            if settings.pencilSqueeze == action {
                                Label(action.title, systemImage: "checkmark")
                            } else {
                                Text(action.title)
                            }
                        }
                    }
                }
            }

            groupedCard {
                switchRow(
                    title: "画笔稳定性增强",
                    isOn: quickStabilizationBinding,
                    identifier: "penPopover.sub.quickStabilization"
                )
                if kind == .pen || kind == .brush {
                    rowDivider
                    switchRow(
                        title: "压感粗细变化",
                        isOn: quickPressureBinding,
                        identifier: "penPopover.sub.quickPressure"
                    )
                }
            }

            footerHint("与全局设置实时同步，支持第二代 Apple Pencil 双击与 Apple Pencil Pro 捏压动作。")
        }
    }

    private var quickStabilizationBinding: Binding<Bool> {
        Binding(
            get: { tools.penParameters(for: kind).stabilization > 0.01 },
            set: { enabled in
                tools.updateParameters(for: kind) { params in
                    params.stabilization = enabled ? max(params.stabilization, 0.35) : 0.0
                }
            }
        )
    }

    private var quickPressureBinding: Binding<Bool> {
        Binding(
            get: { tools.penParameters(for: kind).pressureSensitivity > 0.01 },
            set: { enabled in
                tools.updateParameters(for: kind) { params in
                    params.pressureSensitivity = enabled ? max(params.pressureSensitivity, 0.50) : 0.0
                }
            }
        )
    }

    // MARK: - 2. 写作辅助

    private var writingAidsContent: some View {
        VStack(spacing: 10) {
            groupedCard {
                switchRow(
                    title: "拼写与书写辅助",
                    isOn: $settings.writingAssistSpellCheckEnabled,
                    identifier: "penPopover.sub.spellCheck"
                )
                if let onOpenAIWritingAssist {
                    rowDivider
                    Button(action: onOpenAIWritingAssist) {
                        HStack(spacing: 8) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(Self.goodNotesBlue)
                            Text("打开 AI 写作助手")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(Self.goodNotesBlue)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.36))
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("penPopover.sub.openAIWriting")
                }
            }

            footerHint("开启后在手写转文本与 AI 润色/总结时优先校对拼写与语句连贯性。")
        }
    }

    // MARK: - 3. 数学助手

    private var mathAssistContent: some View {
        VStack(spacing: 10) {
            groupedCard {
                switchRow(
                    title: "手写数学识别与公式辅助",
                    isOn: $settings.mathAssistEnabled,
                    identifier: "penPopover.sub.mathAssist"
                )
                if let onOpenAIWritingAssist {
                    rowDivider
                    Button(action: onOpenAIWritingAssist) {
                        HStack(spacing: 8) {
                            Image(systemName: "function")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(Self.goodNotesBlue)
                            Text("在 AI 侧边栏解析公式")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(Self.goodNotesBlue)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.36))
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("penPopover.sub.openAIMath")
                }
            }

            footerHint("识别手写数学表达式并配合 AI 侧边栏提供 LaTeX 排版与分步解题。")
        }
    }

    // MARK: - 4. 绘制并对齐（标准型铅笔）

    private var drawAndHoldContent: some View {
        VStack(spacing: 10) {
            groupedCard {
                switchRow(
                    title: "绘制并对齐",
                    isOn: Binding(
                        get: { tools.penParameters(for: .pencil).drawAndHoldEnabled },
                        set: { enabled in
                            tools.updateParameters(for: .pencil) { $0.drawAndHoldEnabled = enabled }
                        }
                    ),
                    identifier: "penPopover.sub.drawAndHold"
                )
            }

            footerHint("使用标准型铅笔落笔后在终点停顿片刻，即可自动拉直为直线或对齐常见几何图形。")
        }
    }

    // MARK: - 5. 工具盘捷径（实验功能，圆珠笔）

    private var hoverShortcutContent: some View {
        VStack(spacing: 10) {
            groupedCard {
                switchRow(
                    title: "工具盘捷径（实验功能）",
                    isOn: $settings.toolbarShortcutExperimentalEnabled,
                    identifier: "penPopover.sub.hoverShortcut"
                )
            }

            footerHint("启用后可通过 Apple Pencil 捏压或快捷手势在笔尖附近快速呼出工具盘。")
        }
    }

    // MARK: - 共享样式组件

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

    private func menuPickerRow<MenuContent: View>(
        title: String,
        selectionTitle: String,
        identifier: String,
        @ViewBuilder menuContent: () -> MenuContent
    ) -> some View {
        Menu {
            menuContent()
        } label: {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(.white.opacity(0.92))
                Spacer()
                Text(selectionTitle)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Self.goodNotesBlue)
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.42))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(selectionTitle)
        .accessibilityIdentifier(identifier)
    }

    private func footerHint(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11.5))
            .foregroundStyle(.white.opacity(0.52))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
            .fixedSize(horizontal: false, vertical: true)
    }
}
