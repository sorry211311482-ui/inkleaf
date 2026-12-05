import SwiftUI

/// Apple Pencil Pro 捏压呼出的快捷工具盘。
///
/// 以笔尖位置（窗口坐标）为锚点，自动夹紧在编辑器视口内；点外部蒙层关闭。
struct PencilSqueezePaletteView: View {
    @Bindable var tools: DrawingToolState
    let controller: CanvasController
    let settings: AppSettings
    /// 笔尖位置（窗口坐标）；nil 时显示在视口中上部。
    let anchor: CGPoint?

    var onDismiss: () -> Void
    /// 参数为 HUD 文案与图标。
    var onToolSelected: (String, String) -> Void
    var onShowMoreColors: () -> Void

    @State private var appeared = false

    private let cardWidth: CGFloat = 300
    private let estimatedHeight: CGFloat = 132

    private static let quickColors: [(id: String, title: String, color: Color)] = [
        ("black", "黑色", .black),
        ("blue", "蓝色", .blue),
        ("red", "红色", .red),
        ("green", "绿色", .green),
        ("orange", "橙色", .orange)
    ]

    var body: some View {
        GeometryReader { proxy in
            let origin = proxy.frame(in: .global).origin
            let localAnchor = anchor.map {
                CGPoint(x: $0.x - origin.x, y: $0.y - origin.y)
            }

            ZStack {
                Color.black.opacity(0.09)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { onDismiss() }

                card
                    .frame(width: cardWidth)
                    .position(cardCenter(in: proxy.size, anchor: localAnchor))
                    .scaleEffect(appeared ? 1 : 0.9)
                    .opacity(appeared ? 1 : 0)
            }
            .onAppear {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                    appeared = true
                }
            }
        }
    }

    private var card: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                toolButton(id: "pencilPalette.pen", title: "钢笔", icon: "pencil",
                           isSelected: tools.mode == .ink && tools.kind == .pen) {
                    tools.select(.pen)
                    onToolSelected("钢笔", "pencil")
                    onDismiss()
                }
                toolButton(id: "pencilPalette.marker", title: "荧光笔", icon: "highlighter",
                           isSelected: tools.mode == .ink && tools.kind == .marker) {
                    tools.select(.marker)
                    onToolSelected("荧光笔", "highlighter")
                    onDismiss()
                }
                toolButton(id: "pencilPalette.eraser", title: "橡皮擦", icon: "eraser",
                           isSelected: tools.mode == .eraser) {
                    tools.select(.eraser)
                    onToolSelected("橡皮擦", "eraser")
                    onDismiss()
                }
                toolButton(id: "pencilPalette.lasso", title: "套索", icon: "lasso",
                           isSelected: tools.mode == .lasso) {
                    tools.select(.lasso)
                    onToolSelected("套索", "lasso")
                    onDismiss()
                }
                toolButton(id: "pencilPalette.undo", title: "撤销", icon: "arrow.uturn.backward",
                           isSelected: false) {
                    controller.undo()
                    onToolSelected("已撤销", "arrow.uturn.backward")
                    onDismiss()
                }
            }

            Divider().opacity(0.5)

            HStack(spacing: 10) {
                ForEach(Self.quickColors, id: \.id) { entry in
                    Button {
                        selectColor(entry.color, title: entry.title)
                    } label: {
                        Circle()
                            .fill(entry.color)
                            .frame(width: 26, height: 26)
                            .overlay(Circle().strokeBorder(Color.primary.opacity(0.22), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(entry.title)
                    .accessibilityIdentifier("pencilPalette.color.\(entry.id)")
                }

                Divider().frame(height: 22)

                Button {
                    onShowMoreColors()
                    onDismiss()
                } label: {
                    Image(systemName: "paintpalette")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 34, height: 30)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("更多颜色")
                .accessibilityIdentifier("pencilPalette.moreColors")
            }
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22))
        .overlay {
            RoundedRectangle(cornerRadius: 22)
                .strokeBorder(Color.primary.opacity(0.10))
        }
        .shadow(color: .black.opacity(0.22), radius: 18, y: 8)
    }

    private func toolButton(id: String, title: String, icon: String,
                            isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .frame(width: 46, height: 44)
                .background {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(isSelected ? Color.accentColor.opacity(0.20) : Color.clear)
                }
                .foregroundStyle(isSelected ? .primary : .secondary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(id)
    }

    private func selectColor(_ color: Color, title: String) {
        if tools.mode != .ink {
            tools.select(.pen)
        }
        settings.addRecentColor(color)
        tools.update(color: color, for: tools.kind)
        onToolSelected(title, "paintpalette.fill")
        onDismiss()
    }

    private func cardCenter(in size: CGSize, anchor: CGPoint?) -> CGPoint {
        let halfWidth = cardWidth / 2
        let halfHeight = estimatedHeight / 2
        let minimumX = halfWidth + 12
        let maximumX = max(minimumX, size.width - halfWidth - 12)
        let minimumY = halfHeight + 12
        let maximumY = max(minimumY, size.height - halfHeight - 12)

        let targetX = anchor?.x ?? size.width / 2
        let targetY = anchor.map { $0.y + halfHeight + 24 } ?? min(240, size.height * 0.3)
        return CGPoint(
            x: min(max(targetX, minimumX), maximumX),
            y: min(max(targetY, minimumY), maximumY)
        )
    }
}

/// Apple Pencil 动作后的轻量顶部提示。
struct PencilActionHUD: View {
    let text: String
    let systemImage: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .semibold))
            Text(text)
                .font(.subheadline.weight(.semibold))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: Capsule())
        .overlay {
            Capsule().strokeBorder(Color.primary.opacity(0.08))
        }
        .shadow(color: .black.opacity(0.16), radius: 10, y: 4)
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("editor.pencilHUD")
        .accessibilityLabel(text)
    }
}
