import SwiftUI
import UIKit

/// Drawing, accessibility, UIKit and direct PDF selection share the same page-space snapshot.
struct AIMarginPageUnderlineOverlayView: View {
    let snapshot: AIMarginNoteLayoutEngine.PageSnapshot
    let openNoteIDs: Set<UUID>
    let pageSize: CGSize
    let renderingZoom: CGFloat
    let isTapEnabled: Bool
    let onTapNote: (UUID) -> Void

    var body: some View {
        let unsavedRects = snapshot.unsavedRects
        let lineWidth = max(1.2, 1.8 / sqrt(max(1, renderingZoom)))

        ZStack(alignment: .topLeading) {
            // 1. 视觉层：同坐标系蓝色虚线下划线 + 展开态淡蓝柔光底色
            Canvas { context, size in
                for item in snapshot.items {
                    let isActive = openNoteIDs.contains(item.id)
                    let accent = item.tint.accentColor(for: .light)
                    drawUnderlineAnnotation(
                        rects: item.rects,
                        accent: accent,
                        isActive: isActive,
                        lineWidth: lineWidth,
                        pageSize: size,
                        in: &context
                    )
                }

                if !unsavedRects.isEmpty {
                    let accent = AIMarginNoteTint.indigo.accentColor(for: .light)
                    drawUnderlineAnnotation(
                        rects: unsavedRects,
                        accent: accent,
                        isActive: true,
                        lineWidth: lineWidth,
                        pageSize: size,
                        in: &context
                    )
                }
            }
            .frame(width: pageSize.width, height: pageSize.height)
            .allowsHitTesting(false)

            // 2. 无障碍测试锚点（不拦截真实手势；定位在每条批注最宽有效行中心，确保自动化轻点必中）
            ForEach(snapshot.items) { item in
                if let anchorRect = item.accessibilityRect {
                    let hitFrame = anchorRect.insetBy(dx: -2, dy: -4)
                    Color.clear
                        .frame(width: max(8, hitFrame.width), height: max(12, hitFrame.height))
                        .position(x: anchorRect.midX, y: anchorRect.midY)
                        .allowsHitTesting(false)
                        .accessibilityElement(children: .ignore)
                        .accessibilityIdentifier("marginNote.underline.\(item.id.uuidString)")
                        .accessibilityLabel("展开页边批注")
                        .accessibilityValue(openNoteIDs.contains(item.id) ? "已展开" : "已折叠")
                }
            }

            // 3. UIKit 精准轻点命中层（阅读模式 / 非手指绘图画笔模式启用；Pencil 与空白区域 100% 透传）
            if isTapEnabled, !snapshot.items.isEmpty {
                AIMarginPageUnderlineTapSurface(snapshot: snapshot, viewportZoom: renderingZoom, onTapNote: onTapNote)
                .frame(width: pageSize.width, height: pageSize.height)
            }
        }
        .frame(width: pageSize.width, height: pageSize.height, alignment: .topLeading)
    }

    private func drawUnderlineAnnotation(
        rects: [CGRect],
        accent: Color,
        isActive: Bool,
        lineWidth: CGFloat,
        pageSize: CGSize,
        in context: inout GraphicsContext
    ) {
        let strokeStyle = StrokeStyle(
            lineWidth: lineWidth,
            lineCap: .round,
            dash: [4, 3]
        )
        let underlineColor = accent.opacity(isActive ? 0.90 : 0.65)
        let fillColor = accent.opacity(0.14)

        for raw in rects where raw.width > 1 && raw.height > 1 {
            if isActive {
                let bgRect = raw.insetBy(dx: -1.5, dy: -1)
                let bgPath = Path(roundedRect: bgRect, cornerRadius: 3, style: .continuous)
                context.fill(bgPath, with: .color(fillColor))
            }

            let y = min(max(0.5, raw.maxY + 1), max(0.5, pageSize.height - 0.5))
            var line = Path()
            line.move(to: CGPoint(x: raw.minX, y: y))
            line.addLine(to: CGPoint(x: raw.maxX, y: y))
            context.stroke(line, with: .color(underlineColor), style: strokeStyle)
        }
    }
}

private struct AIMarginPageUnderlineTapSurface: UIViewRepresentable {
    let snapshot: AIMarginNoteLayoutEngine.PageSnapshot
    let viewportZoom: CGFloat
    let onTapNote: (UUID) -> Void

    func makeUIView(context: Context) -> AIMarginPageUnderlineTapView {
        let view = AIMarginPageUnderlineTapView()
        update(view)
        return view
    }

    func updateUIView(_ uiView: AIMarginPageUnderlineTapView, context: Context) {
        update(uiView)
    }

    private func update(_ view: AIMarginPageUnderlineTapView) {
        view.snapshot = snapshot
        view.viewportZoom = viewportZoom
        view.onTapNote = onTapNote
    }
}

private final class AIMarginPageUnderlineTapView: UIView {
    var snapshot: AIMarginNoteLayoutEngine.PageSnapshot?
    var viewportZoom: CGFloat = 1
    var onTapNote: ((UUID) -> Void)?

    private static let tapTouchTypes: [NSNumber] = [
        NSNumber(value: UITouch.TouchType.direct.rawValue),
        NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)
    ]

    private lazy var tapRecognizer: UITapGestureRecognizer = {
        let recognizer = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        recognizer.allowedTouchTypes = Self.tapTouchTypes
        recognizer.cancelsTouchesInView = false
        return recognizer
    }()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = true
        isAccessibilityElement = false
        addGestureRecognizer(tapRecognizer)
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard isUserInteractionEnabled, !isHidden, alpha > 0.01,
              self.point(inside: point, with: event) else {
            return nil
        }
        // Apple Pencil 100% 透传给下层 DrawingCanvas，绝不拦截落笔书写。
        if let touch = event?.allTouches?.first {
            switch touch.type {
            case .direct, .indirectPointer:
                break
            default:
                return nil
            }
        }
        // 仅在命中蓝色虚线批注热区时参与响应，空白区域一律返回 nil，不干扰滚动、缩放、翻页与内链。
        return snapshot?.hitTest(at: point, viewportZoom: viewportZoom) == nil ? nil : self
    }

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended,
              let hit = snapshot?.hitTest(at: gesture.location(in: self), viewportZoom: viewportZoom) else { return }
        onTapNote?(hit)
    }
}
