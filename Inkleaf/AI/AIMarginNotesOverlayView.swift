import PDFKit
import SwiftUI

/// 单页 AI 页边锚点批注覆盖层：
/// - 底景画布（`.allowsHitTesting(false)`）：仅在某条批注展开/选中时渲染原文柔和主题色高亮与圆头细虚线连线；
/// - 折叠态页边胶囊锚点：按 `1 / max(1, viewportZoom)` 反缩放，纵向防重叠排布，轻巧不遮挡正文；
/// - 展开态浮卡：内嵌 `AIMarginNoteCardView`，按 `1 / max(1, viewportZoom)` 反缩放并钳制在可见视口内；
/// - 实时对外上报活跃胶囊与展开卡片的页面矩形集合，供 `pdfTextSelectionLayer` 排除手势命中。
struct AIMarginNotesOverlayView: View {
    let notes: [AIMarginNote]
    let expandedNoteID: UUID?
    let pdfPage: PDFPage?
    let pageSize: CGSize
    var extraRotation: Int = 0
    var viewportZoom: CGFloat = 1
    var visibleRegion: CGRect? = nil

    let onToggleExpand: (UUID?) -> Void
    let onUpdateNote: (AIMarginNote) -> Void
    let onDeleteNote: (UUID) -> Void
    var onLocateInSidebar: ((UUID?, UUID) -> Void)? = nil
    var onInteractiveRectsChanged: (([CGRect]) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme

    static let pillVisualSize = CGSize(width: 88, height: 28)
    static let cardVisualSize = CGSize(width: 304, height: 268)

    private var scale: CGFloat {
        guard viewportZoom.isFinite, viewportZoom > 1 else { return 1 }
        return 1 / viewportZoom
    }

    private var layouts: [AIMarginNoteVisualLayout] {
        AIMarginNoteLayoutEngine.computeLayouts(
            notes: notes,
            expandedNoteID: expandedNoteID,
            pdfPage: pdfPage,
            pageSize: pageSize,
            extraRotation: extraRotation,
            viewportZoom: viewportZoom,
            visibleRegion: visibleRegion,
            pillVisualSize: Self.pillVisualSize,
            cardVisualSize: Self.cardVisualSize
        )
    }

    private var notesByID: [UUID: AIMarginNote] {
        Dictionary(uniqueKeysWithValues: notes.map { ($0.id, $0) })
    }

    private var interactiveRects: [CGRect] {
        let padding = 4 * scale
        var rects: [CGRect] = []
        rects.reserveCapacity(layouts.count + 1)
        for layout in layouts {
            rects.append(layout.pillFrame.insetBy(dx: -padding, dy: -padding))
            if expandedNoteID == layout.noteID {
                rects.append(layout.expandedCardFrame.insetBy(dx: -padding, dy: -padding))
            }
        }
        return rects
    }

    var body: some View {
        let currentLayouts = layouts
        let lookup = notesByID
        let currentInteractiveRects = interactiveRects

        ZStack(alignment: .topLeading) {
            // 1. 底景高亮与细虚线连线层（完全不拦截手势）
            if let expandedNoteID,
               let activeLayout = currentLayouts.first(where: { $0.noteID == expandedNoteID }),
               let activeNote = lookup[expandedNoteID] {
                highlightAndConnectorCanvas(layout: activeLayout, note: activeNote)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }

            // 2. 折叠态页边胶囊锚点
            ForEach(currentLayouts) { layout in
                if let note = lookup[layout.noteID] {
                    let isExpanded = expandedNoteID == note.id
                    marginPill(note: note, layout: layout, isExpanded: isExpanded)
                        .zIndex(isExpanded ? 12 : 8)
                }
            }

            // 3. 展开态批注卡片
            if let expandedNoteID,
               let activeLayout = currentLayouts.first(where: { $0.noteID == expandedNoteID }),
               let activeNote = lookup[expandedNoteID] {
                expandedCard(note: activeNote, layout: activeLayout)
                    .zIndex(24)
            }
        }
        .frame(width: pageSize.width, height: pageSize.height, alignment: .topLeading)
        .animation(.spring(response: 0.28, dampingFraction: 0.84), value: expandedNoteID)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("marginNote.overlay")
        .onAppear {
            onInteractiveRectsChanged?(currentInteractiveRects)
        }
        .onChange(of: currentInteractiveRects) { _, updated in
            onInteractiveRectsChanged?(updated)
        }
        .onDisappear {
            onInteractiveRectsChanged?([])
        }
    }

    // MARK: 底景原文高亮与三次贝塞尔细虚线连线

    private func highlightAndConnectorCanvas(
        layout: AIMarginNoteVisualLayout,
        note: AIMarginNote
    ) -> some View {
        let tint = note.tint
        let fillColor = tint.highlightFill(for: colorScheme)
        let strokeColor = tint.highlightStroke(for: colorScheme)
        let lineColor = tint.accentColor(for: colorScheme).opacity(colorScheme == .dark ? 0.78 : 0.72)
        let currentScale = scale

        return Canvas { context, _ in
            // 逐行柔和主题色高亮带
            for rawRect in layout.highlightViewRects {
                let rect = rawRect.insetBy(dx: -1.5 * currentScale, dy: -1.5 * currentScale)
                let corner = min(4.5 * currentScale, max(2 * currentScale, rect.height * 0.22))
                let path = Path(roundedRect: rect, cornerRadius: corner, style: .continuous)
                context.fill(path, with: .color(fillColor))
                context.stroke(
                    path,
                    with: .color(strokeColor),
                    style: StrokeStyle(lineWidth: max(0.5, 0.75 * currentScale))
                )
            }

            // 优雅圆头细虚线三次贝塞尔连线
            let start = layout.connectorStart
            let end = layout.connectorEnd
            let distance = hypot(end.x - start.x, end.y - start.y)
            guard distance > 2 * currentScale else { return }

            let connectorPath = Self.connectorPath(from: start, to: end, scale: currentScale)
            context.stroke(
                connectorPath,
                with: .color(lineColor),
                style: StrokeStyle(
                    lineWidth: max(0.9, 1.4 * currentScale),
                    lineCap: .round,
                    lineJoin: .round,
                    dash: [3.6 * currentScale, 3.6 * currentScale]
                )
            )

            // 起止微光锚点
            let startRadius = max(1.6, 2.6 * currentScale)
            let startDot = Path(ellipseIn: CGRect(
                x: start.x - startRadius,
                y: start.y - startRadius,
                width: startRadius * 2,
                height: startRadius * 2
            ))
            context.fill(startDot, with: .color(lineColor))

            let endRadius = max(1.4, 2.2 * currentScale)
            let endDot = Path(ellipseIn: CGRect(
                x: end.x - endRadius,
                y: end.y - endRadius,
                width: endRadius * 2,
                height: endRadius * 2
            ))
            context.fill(endDot, with: .color(lineColor))
        }
        .frame(width: pageSize.width, height: pageSize.height)
    }

    static func connectorPath(from start: CGPoint, to end: CGPoint, scale: CGFloat) -> Path {
        var path = Path()
        path.move(to: start)
        let dx = end.x - start.x
        let dy = end.y - start.y
        if abs(dx) >= abs(dy) * 0.35 {
            let pull = max(16 * scale, abs(dx) * 0.45) * (dx >= 0 ? 1 : -1)
            let c1 = CGPoint(x: start.x + pull, y: start.y)
            let c2 = CGPoint(x: end.x - pull, y: end.y)
            path.addCurve(to: end, control1: c1, control2: c2)
        } else {
            let pull = max(14 * scale, abs(dy) * 0.42) * (dy >= 0 ? 1 : -1)
            let c1 = CGPoint(x: start.x, y: start.y + pull)
            let c2 = CGPoint(x: end.x, y: end.y - pull)
            path.addCurve(to: end, control1: c1, control2: c2)
        }
        return path
    }

    // MARK: 折叠态页边胶囊锚点

    private func marginPill(
        note: AIMarginNote,
        layout: AIMarginNoteVisualLayout,
        isExpanded: Bool
    ) -> some View {
        let isDark = colorScheme == .dark
        let tintColor = note.tint.accentColor(for: colorScheme)
        let unscaledWidth = max(44, layout.pillFrame.width / scale)
        let unscaledHeight = max(22, layout.pillFrame.height / scale)
        let preview = pillPreviewText(for: note)

        return Button {
            onToggleExpand(isExpanded ? nil : note.id)
        } label: {
            HStack(spacing: 4.5) {
                Circle()
                    .fill(tintColor)
                    .frame(width: 6.5, height: 6.5)
                    .shadow(color: tintColor.opacity(0.55), radius: 2.5)
                Image(systemName: "sparkles")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(tintColor)
                Text(preview)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isDark ? Color.white.opacity(0.92) : Color(red: 0.15, green: 0.17, blue: 0.22))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .padding(.horizontal, 8)
            .frame(width: unscaledWidth, height: unscaledHeight)
            .background {
                Capsule()
                    .fill(.ultraThinMaterial)
                    .overlay(
                        Capsule()
                            .fill(
                                isExpanded
                                    ? tintColor.opacity(isDark ? 0.26 : 0.16)
                                    : (isDark ? Color(red: 0.14, green: 0.15, blue: 0.19).opacity(0.84) : Color.white.opacity(0.86))
                            )
                    )
            }
            .overlay {
                Capsule()
                    .strokeBorder(
                        isExpanded ? tintColor.opacity(0.68) : (isDark ? Color.white.opacity(0.16) : Color.black.opacity(0.10)),
                        lineWidth: isExpanded ? 1 : 0.5
                    )
            }
            .shadow(
                color: .black.opacity(isDark ? 0.34 : 0.11),
                radius: isExpanded ? 8 : 5,
                x: 0,
                y: 2
            )
            .contentShape(Capsule())
        }
        .buttonStyle(MarginNotePillButtonStyle())
        .scaleEffect(scale)
        .position(x: layout.pillCenter.x, y: layout.pillCenter.y)
        .accessibilityIdentifier("marginNote.pill.\(note.id.uuidString)")
        .accessibilityLabel("页边批注 \(preview)")
        .accessibilityValue(isExpanded ? "已展开" : "已折叠")
    }

    private func pillPreviewText(for note: AIMarginNote) -> String {
        let source = note.quotedText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !source.isEmpty {
            let compact = source.replacingOccurrences(of: "\n", with: " ")
            return String(compact.prefix(6))
        }
        let content = note.contentMarkdown.trimmingCharacters(in: .whitespacesAndNewlines)
        if !content.isEmpty {
            return String(content.prefix(6))
        }
        return "批注"
    }

    // MARK: 展开态卡片

    private func expandedCard(
        note: AIMarginNote,
        layout: AIMarginNoteVisualLayout
    ) -> some View {
        let frame = layout.expandedCardFrame
        let unscaledWidth = max(180, frame.width / scale)
        let unscaledHeight = max(140, frame.height / scale)

        return AIMarginNoteCardView(
            note: note,
            onSave: { updated in
                onUpdateNote(updated)
            },
            onDelete: {
                onToggleExpand(nil)
                onDeleteNote(note.id)
            },
            onCollapse: {
                onToggleExpand(nil)
            },
            onLocateInSidebar: {
                if let messageID = note.assistantMessageID {
                    onLocateInSidebar?(note.conversationID, messageID)
                }
            }
        )
        .frame(width: unscaledWidth, height: unscaledHeight)
        .scaleEffect(scale)
        .position(x: frame.midX, y: frame.midY)
        .transition(.asymmetric(
            insertion: .scale(scale: 0.92).combined(with: .opacity),
            removal: .scale(scale: 0.94).combined(with: .opacity)
        ))
    }
}

private struct MarginNotePillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.93 : 1.0)
            .animation(.spring(response: 0.18, dampingFraction: 0.74), value: configuration.isPressed)
    }
}
