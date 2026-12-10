import SwiftUI

extension FolderColor {
    var swiftUIColor: Color {
        switch self {
        case .sky: return Color(red: 0.22, green: 0.56, blue: 0.97)
        case .indigo: return Color(red: 0.35, green: 0.39, blue: 0.90)
        case .teal: return Color(red: 0.13, green: 0.64, blue: 0.66)
        case .emerald: return Color(red: 0.19, green: 0.69, blue: 0.45)
        case .amber: return Color(red: 0.95, green: 0.60, blue: 0.15)
        case .coral: return Color(red: 0.93, green: 0.38, blue: 0.33)
        case .rose: return Color(red: 0.89, green: 0.35, blue: 0.58)
        case .purple: return Color(red: 0.58, green: 0.35, blue: 0.88)
        case .brown: return Color(red: 0.58, green: 0.43, blue: 0.30)
        case .slate: return Color(red: 0.43, green: 0.48, blue: 0.56)
        }
    }

    var frontTopColor: Color {
        switch self {
        case .sky: return Color(red: 0.36, green: 0.68, blue: 1.00)
        case .indigo: return Color(red: 0.48, green: 0.52, blue: 0.96)
        case .teal: return Color(red: 0.25, green: 0.75, blue: 0.77)
        case .emerald: return Color(red: 0.31, green: 0.79, blue: 0.56)
        case .amber: return Color(red: 0.99, green: 0.71, blue: 0.27)
        case .coral: return Color(red: 0.98, green: 0.50, blue: 0.44)
        case .rose: return Color(red: 0.95, green: 0.48, blue: 0.68)
        case .purple: return Color(red: 0.70, green: 0.48, blue: 0.95)
        case .brown: return Color(red: 0.69, green: 0.54, blue: 0.40)
        case .slate: return Color(red: 0.55, green: 0.60, blue: 0.68)
        }
    }

    var frontBottomColor: Color {
        switch self {
        case .sky: return Color(red: 0.16, green: 0.47, blue: 0.89)
        case .indigo: return Color(red: 0.28, green: 0.31, blue: 0.80)
        case .teal: return Color(red: 0.09, green: 0.53, blue: 0.56)
        case .emerald: return Color(red: 0.14, green: 0.58, blue: 0.37)
        case .amber: return Color(red: 0.86, green: 0.49, blue: 0.09)
        case .coral: return Color(red: 0.83, green: 0.29, blue: 0.25)
        case .rose: return Color(red: 0.78, green: 0.26, blue: 0.48)
        case .purple: return Color(red: 0.48, green: 0.26, blue: 0.78)
        case .brown: return Color(red: 0.47, green: 0.33, blue: 0.22)
        case .slate: return Color(red: 0.34, green: 0.39, blue: 0.46)
        }
    }

    var backPlateColor: Color {
        switch self {
        case .sky: return Color(red: 0.13, green: 0.41, blue: 0.80)
        case .indigo: return Color(red: 0.23, green: 0.26, blue: 0.70)
        case .teal: return Color(red: 0.07, green: 0.45, blue: 0.48)
        case .emerald: return Color(red: 0.11, green: 0.50, blue: 0.31)
        case .amber: return Color(red: 0.76, green: 0.42, blue: 0.07)
        case .coral: return Color(red: 0.74, green: 0.24, blue: 0.21)
        case .rose: return Color(red: 0.69, green: 0.21, blue: 0.41)
        case .purple: return Color(red: 0.41, green: 0.21, blue: 0.68)
        case .brown: return Color(red: 0.40, green: 0.28, blue: 0.18)
        case .slate: return Color(red: 0.29, green: 0.33, blue: 0.40)
        }
    }
}

/// 现代立体分层文件夹背板轮廓（左上圆润标签 + 平滑过渡折肩）。
private struct FolderBackPlateShape: Shape {
    var cornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        let r = min(cornerRadius, min(w, h) * 0.2)
        let tabHeight = h * 0.145
        let tabEndX = w * 0.39
        let slopeEndX = w * 0.485

        var path = Path()
        // 从左上角圆角下方开始
        path.move(to: CGPoint(x: 0, y: r))
        path.addQuadCurve(to: CGPoint(x: r, y: 0), control: CGPoint(x: 0, y: 0))
        // 顶部标签直线与平滑斜肩
        path.addLine(to: CGPoint(x: tabEndX - r * 0.5, y: 0))
        path.addCurve(
            to: CGPoint(x: slopeEndX, y: tabHeight),
            control1: CGPoint(x: tabEndX + r * 0.45, y: 0),
            control2: CGPoint(x: slopeEndX - r * 0.65, y: tabHeight)
        )
        // 右上角圆角
        path.addLine(to: CGPoint(x: w - r, y: tabHeight))
        path.addQuadCurve(
            to: CGPoint(x: w, y: tabHeight + r),
            control: CGPoint(x: w, y: tabHeight)
        )
        // 右下角圆角
        path.addLine(to: CGPoint(x: w, y: h - r))
        path.addQuadCurve(
            to: CGPoint(x: w - r, y: h),
            control: CGPoint(x: w, y: h)
        )
        // 左下角圆角
        path.addLine(to: CGPoint(x: r, y: h))
        path.addQuadCurve(
            to: CGPoint(x: 0, y: h - r),
            control: CGPoint(x: 0, y: h)
        )
        path.closeSubpath()
        return path
    }
}

/// 现代立体分层文件夹图形组件（柔和暗色背板 + 微妙纸页边露 + 渐变高光前盖 + 居中学科徽标）。
///
/// 传入 `size` 时按固定宽度渲染（用于弹窗预览、列表图标等）；
/// 省略 `size`（为 `nil`）时自动按 `1.18 : 1` 比例自适应父容器宽度（用于书架大号文件夹卡片）。
struct FolderGlyphView: View {
    let color: FolderColor
    let icon: FolderIcon
    var size: CGFloat? = nil

    static let aspectRatio: CGFloat = 1.18

    var body: some View {
        Group {
            if let size {
                folderArtwork
                    .frame(width: size, height: size / Self.aspectRatio)
            } else {
                folderArtwork
                    .aspectRatio(Self.aspectRatio, contentMode: .fit)
            }
        }
        .accessibilityHidden(true)
    }

    private var folderArtwork: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            let h = max(1, geo.size.height)
            let cornerR = max(5, w * 0.095)
            let frontHeight = h * 0.775
            let paperPeekInset = w * 0.06
            let paperPeekTop = h - frontHeight - h * 0.045

            ZStack(alignment: .bottom) {
                // 1. 柔和深色背板 + 顶部标签
                FolderBackPlateShape(cornerRadius: cornerR)
                    .fill(
                        LinearGradient(
                            colors: [color.backPlateColor.opacity(0.95), color.backPlateColor],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .overlay {
                        FolderBackPlateShape(cornerRadius: cornerR)
                            .stroke(Color.white.opacity(0.16), lineWidth: max(0.5, w * 0.006))
                    }

                // 2. 夹在背板与前盖之间的细腻纸页露边
                RoundedRectangle(cornerRadius: max(3, cornerR * 0.55), style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.white.opacity(0.92), Color.white.opacity(0.72)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(
                        width: max(0, w - paperPeekInset * 2),
                        height: max(0, h - paperPeekTop - h * 0.06)
                    )
                    .padding(.bottom, h * 0.06)
                    .shadow(color: .black.opacity(0.08), radius: max(1, w * 0.015), y: -1)

                // 3. 微妙渐变 + 顶部细高光前盖 + 居中学科徽标
                RoundedRectangle(cornerRadius: cornerR, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [color.frontTopColor, color.swiftUIColor, color.frontBottomColor],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(height: frontHeight)
                    .overlay {
                        RoundedRectangle(cornerRadius: cornerR, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(0.38),
                                        Color.white.opacity(0.10),
                                        Color.clear
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: max(0.75, w * 0.009)
                            )
                    }
                    .overlay {
                        if let symbol = icon.systemImage {
                            Image(systemName: symbol)
                                .font(.system(size: max(12, w * 0.25), weight: .semibold))
                                .foregroundStyle(.white.opacity(0.94))
                                .shadow(
                                    color: color.backPlateColor.opacity(0.42),
                                    radius: max(1, w * 0.02),
                                    y: max(0.5, w * 0.012)
                                )
                        }
                    }
                    .shadow(
                        color: .black.opacity(0.14),
                        radius: max(1.5, w * 0.025),
                        x: 0,
                        y: -max(0.5, w * 0.008)
                    )
            }
            .shadow(
                color: color.swiftUIColor.opacity(0.24),
                radius: max(4, w * 0.065),
                x: 0,
                y: max(2, w * 0.038)
            )
            .shadow(
                color: .black.opacity(0.10),
                radius: max(2, w * 0.025),
                x: 0,
                y: max(1, w * 0.015)
            )
        }
    }
}

/// 现代简洁 GoodNotes 6 / iPadOS 18+ 风格新建/编辑文件夹弹窗：
/// 通透分层表面、立体文件夹实时预览、严格 2×5 对称色板与 6 列清爽图标选择器。
struct NewFolderSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    let titleText: String
    let confirmTitle: String
    @State private var name: String
    @State private var color: FolderColor
    @State private var icon: FolderIcon

    let onConfirm: (String, FolderColor, FolderIcon) -> Void

    init(
        existing: Folder? = nil,
        onConfirm: @escaping (String, FolderColor, FolderIcon) -> Void
    ) {
        self.titleText = existing == nil ? "新建文件夹" : "编辑文件夹"
        self.confirmTitle = existing == nil ? "创建" : "保存"
        _name = State(initialValue: existing?.name ?? "")
        _color = State(initialValue: existing?.color ?? .sky)
        _icon = State(initialValue: existing?.icon ?? .mathSum)
        self.onConfirm = onConfirm
    }

    private var canSubmit: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var surfaceFill: Color {
        colorScheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.032)
    }

    private var hairlineColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.075)
    }

    private var sheetBackground: Color {
        colorScheme == .dark ? Color(uiColor: .systemBackground) : Color(uiColor: .systemBackground)
    }

    private var colorRows: [[FolderColor]] {
        let all = FolderColor.allCases
        return [Array(all.prefix(5)), Array(all.dropFirst(5))]
    }

    private var iconRows: [[FolderIcon]] {
        let all = FolderIcon.allCases
        return [Array(all.prefix(6)), Array(all.dropFirst(6))]
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    // 顶部：立体文件夹实时预览 + 自然衔接的名称输入框
                    VStack(spacing: 16) {
                        ZStack {
                            Circle()
                                .fill(
                                    RadialGradient(
                                        colors: [
                                            color.swiftUIColor.opacity(colorScheme == .dark ? 0.22 : 0.14),
                                            color.swiftUIColor.opacity(0)
                                        ],
                                        center: .center,
                                        startRadius: 10,
                                        endRadius: 68
                                    )
                                )
                                .frame(width: 136, height: 112)

                            FolderGlyphView(color: color, icon: icon, size: 112)
                                .animation(.spring(response: 0.28, dampingFraction: 0.8), value: color)
                                .animation(.spring(response: 0.24, dampingFraction: 0.82), value: icon)
                        }
                        .padding(.top, 4)

                        HStack(spacing: 8) {
                            TextField("输入文件夹名称", text: $name)
                                .font(.body.weight(.medium))
                                .multilineTextAlignment(.center)
                                .submitLabel(.done)
                                .accessibilityIdentifier("newFolderSheet.name")

                            if !name.isEmpty {
                                Button {
                                    name = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 16))
                                        .foregroundStyle(.tertiary)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("清除名称")
                            }
                        }
                        .padding(.horizontal, 14)
                        .frame(height: 44)
                        .background(surfaceFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(hairlineColor, lineWidth: 0.5)
                        }
                    }

                    dividerLine

                    // 严格对称 2 行 × 5 列色板
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("颜色")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            Spacer()
                            Text(color.title)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                        }

                        VStack(spacing: 14) {
                            ForEach(Array(colorRows.enumerated()), id: \.offset) { _, row in
                                HStack(spacing: 14) {
                                    ForEach(row) { item in
                                        let selected = color == item
                                        Button {
                                            withAnimation(.spring(response: 0.24, dampingFraction: 0.76)) {
                                                color = item
                                            }
                                        } label: {
                                            Circle()
                                                .fill(
                                                    LinearGradient(
                                                        colors: [item.frontTopColor, item.swiftUIColor],
                                                        startPoint: .topLeading,
                                                        endPoint: .bottomTrailing
                                                    )
                                                )
                                                .frame(width: 34, height: 34)
                                                .overlay {
                                                    Circle()
                                                        .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.5)
                                                }
                                                .overlay {
                                                    if selected {
                                                        Image(systemName: "checkmark")
                                                            .font(.system(size: 13, weight: .bold))
                                                            .foregroundStyle(.white)
                                                    }
                                                }
                                                .overlay {
                                                    if selected {
                                                        Circle()
                                                            .strokeBorder(item.swiftUIColor, lineWidth: 2.2)
                                                            .padding(-4.5)
                                                    }
                                                }
                                                .scaleEffect(selected ? 1.06 : 1.0)
                                                .frame(maxWidth: .infinity, minHeight: 42)
                                                .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel(item.title)
                                        .accessibilityAddTraits(selected ? .isSelected : [])
                                        .accessibilityIdentifier("newFolderSheet.color.\(item.rawValue)")
                                    }
                                }
                            }
                        }
                        .padding(.vertical, 12)
                        .padding(.horizontal, 10)
                        .background(surfaceFill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(hairlineColor, lineWidth: 0.5)
                        }
                    }

                    dividerLine

                    // 清爽现代 6 列 × 2 行图标选择器
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("图标")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            Spacer()
                            Text(icon.title)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(color.swiftUIColor)
                        }

                        VStack(spacing: 10) {
                            ForEach(Array(iconRows.enumerated()), id: \.offset) { _, row in
                                HStack(spacing: 10) {
                                    ForEach(row) { item in
                                        let selected = icon == item
                                        Button {
                                            withAnimation(.spring(response: 0.22, dampingFraction: 0.8)) {
                                                icon = item
                                            }
                                        } label: {
                                            Image(systemName: item.systemImage ?? "folder")
                                                .font(.system(size: 18, weight: selected ? .semibold : .medium))
                                                .foregroundStyle(selected ? color.swiftUIColor : .primary.opacity(0.75))
                                                .frame(maxWidth: .infinity)
                                                .frame(height: 44)
                                                .background(
                                                    selected
                                                        ? color.swiftUIColor.opacity(colorScheme == .dark ? 0.22 : 0.13)
                                                        : surfaceFill,
                                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                )
                                                .overlay {
                                                    if selected {
                                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                            .strokeBorder(color.swiftUIColor.opacity(0.85), lineWidth: 1.5)
                                                    }
                                                }
                                                .scaleEffect(selected ? 1.04 : 1.0)
                                                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel(item.title)
                                        .accessibilityAddTraits(selected ? .isSelected : [])
                                        .accessibilityIdentifier("newFolderSheet.icon.\(item.rawValue)")
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 16)
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(sheetBackground)
            .navigationTitle(titleText)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(confirmTitle) {
                        onConfirm(name, color, icon)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(!canSubmit)
                    .accessibilityIdentifier("newFolderSheet.confirm")
                }
            }
        }
    }

    private var dividerLine: some View {
        Rectangle()
            .fill(hairlineColor)
            .frame(height: 0.5)
    }
}
