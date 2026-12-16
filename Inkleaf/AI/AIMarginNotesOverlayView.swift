import PDFKit
import SwiftUI

/// 视口级 Rime 风格纸外页边 AI 问答覆盖层：
/// - 挂接在编辑器视口顶层（不被 `pageScroll.clipsToBounds` 裁切），让细点线与无框答案自由跨出白纸右侧边界；
/// - 非交互底景画布（`.allowsHitTesting(false)`）负责原文淡蓝高亮与跨纸边水平细点线，完全不拦截书写、选字、缩放与翻页；
/// - 横屏有纸外空间（`.externalMargin`）时直接以无框通透排版呈现答案，收起后在白纸外缘仅留轻巧微锚点；
/// - 竖屏 / 分屏 / 高缩放（`.bottomSheet`）时平滑滑出带顶部抓手条的轻透磨砂底卡，绝不硬盖正文正中间。
struct AIMarginExternalOverlayView: View {
    let notes: [AIMarginNote]
    let activeLiveSession: AIMarginLiveSession?
    let pendingAskQuote: AIQuoteContext?
    let expandedNoteID: UUID?
    let pdfPage: PDFPage?
    let pageSize: CGSize
    let paperFrameInViewport: CGRect
    let viewportSize: CGSize
    var extraRotation: Int = 0
    var viewportZoom: CGFloat = 1

    let onOpenSavedNote: (AIMarginNote) -> Void
    let onToggleSaveSession: (AIMarginLiveSession) -> Void
    let onUpdateNote: (AIMarginNote) -> Void
    let onDeleteNote: (UUID) -> Void
    let onContinueInSidebar: (AIMarginLiveSession) -> Void
    let onDismissSession: () -> Void
    let onRetrySession: (AIMarginLiveSession) -> Void
    let onSubmitInlineAsk: (AIQuoteContext, String) -> Void
    let onOpenSidebarForAsk: (AIQuoteContext) -> Void
    let onDismissInlineAsk: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    private static let askPlaceholderSessionID = UUID(uuidString: "00000000-0000-0000-0000-00000000A5F1")!

    private var effectiveLiveSessionForLayout: AIMarginLiveSession? {
        if let activeLiveSession { return activeLiveSession }
        guard let ask = pendingAskQuote, let anchor = ask.anchor else { return nil }
        return AIMarginLiveSession(
            id: Self.askPlaceholderSessionID,
            pageID: anchor.pageID,
            action: .ask,
            questionTitle: "问 AI",
            quotedText: ask.text,
            anchor: anchor
        )
    }

    private var notesByID: [UUID: AIMarginNote] {
        Dictionary(uniqueKeysWithValues: notes.map { ($0.id, $0) })
    }

    var body: some View {
        let layoutSession = effectiveLiveSessionForLayout
        let computed = AIMarginNoteLayoutEngine.computeExternalLayouts(
            notes: notes,
            activeLiveSession: layoutSession,
            expandedNoteID: expandedNoteID,
            pdfPage: pdfPage,
            pageSize: pageSize,
            paperFrameInViewport: paperFrameInViewport,
            viewportSize: viewportSize,
            extraRotation: extraRotation,
            viewportZoom: viewportZoom
        )
        let lookup = notesByID
        let activeNoteID = activeLiveSession?.savedNoteID ?? activeLiveSession?.id ?? expandedNoteID

        ZStack(alignment: .topLeading) {
            // 1. 非交互底景画布：原文淡蓝高亮（裁切在白纸内）+ 跨纸边水平细点线（自由跨出纸边）
            if !computed.layouts.isEmpty || computed.liveLayout != nil {
                highlightAndConnectorCanvas(
                    mode: computed.mode,
                    layouts: computed.layouts,
                    liveLayout: computed.liveLayout,
                    activeNoteID: activeNoteID,
                    notesByID: lookup
                )
                .allowsHitTesting(false)
            }

            // 2. 已保留批注收起后的纸外微锚点（正文 0 遮挡）
            ForEach(computed.layouts) { layout in
                if let note = lookup[layout.noteID], activeNoteID != note.id {
                    edgeAnchorPill(
                        note: note,
                        layout: layout,
                        mode: computed.mode
                    )
                    .zIndex(10)
                }
            }

            // 3. 活跃纸外回答 / 内联提问（横屏纸外无框态 vs 竖屏/放大底部磨砂浮卡态）
            if let activeLiveSession, let liveLayout = computed.liveLayout {
                let savedNote = activeLiveSession.savedNoteID.flatMap { lookup[$0] }
                activeAnswerLayer(
                    session: activeLiveSession,
                    savedNote: savedNote,
                    layout: liveLayout,
                    mode: computed.mode
                )
                .zIndex(20)
            } else if let pendingAskQuote, let liveLayout = computed.liveLayout {
                inlineAskLayer(
                    quote: pendingAskQuote,
                    layout: liveLayout,
                    mode: computed.mode
                )
                .zIndex(20)
            }
        }
        .frame(width: viewportSize.width, height: viewportSize.height, alignment: .topLeading)
        .animation(.spring(response: 0.30, dampingFraction: 0.86), value: activeLiveSession?.id)
        .animation(.spring(response: 0.30, dampingFraction: 0.86), value: pendingAskQuote?.text)
    }

    // MARK: 底景画布（原文高亮 + 跨纸边水平细点线）

    private func highlightAndConnectorCanvas(
        mode: AIMarginPresentationMode,
        layouts: [AIMarginExternalAnchorLayout],
        liveLayout: AIMarginExternalAnchorLayout?,
        activeNoteID: UUID?,
        notesByID: [UUID: AIMarginNote]
    ) -> some View {
        let paperClip = paperFrameInViewport

        return Canvas { context, _ in
            // 1a. 纸面原文高亮：严格裁切在白纸边界内，绝不溢出纸外背景
            if paperClip.width > 1, paperClip.height > 1 {
                context.drawLayer { layer in
                    layer.clip(to: Path(roundedRect: paperClip, cornerRadius: 6, style: .continuous))

                    // 收起态已保留批注的极轻柔高亮提示
                    for layout in layouts where layout.noteID != activeNoteID {
                        let tint = notesByID[layout.noteID]?.tint ?? .indigo
                        let base = tint.accentColor(for: .light)
                        drawQuoteHighlight(
                            rects: layout.highlightViewportRects,
                            fill: base.opacity(0.08),
                            underline: base.opacity(0.24),
                            in: &layer
                        )
                    }

                    // 当前活跃问答 / 展开批注的清晰淡蓝高亮 + 轻下划线
                    if let liveLayout {
                        let tint = activeNoteID.flatMap { notesByID[$0]?.tint } ?? .indigo
                        let base = tint.accentColor(for: .light)
                        drawQuoteHighlight(
                            rects: liveLayout.highlightViewportRects,
                            fill: base.opacity(0.16),
                            underline: base.opacity(0.45),
                            in: &layer
                        )
                    }
                }
            }

            // 1b. 横屏纸外态：跨出白纸右边缘的水平细点线 + 柔和发光圆点
            if case .externalMargin = mode, let liveLayout {
                let start = liveLayout.anchorOriginInViewport
                let end = liveLayout.connectorEndInViewport
                let distance = hypot(end.x - start.x, end.y - start.y)
                if distance > 4 {
                    let tint = activeNoteID.flatMap { notesByID[$0]?.tint } ?? .indigo
                    let dotColor = tint.accentColor(for: .dark)
                    let lineColor = dotColor.opacity(0.58)

                    var path = Path()
                    path.move(to: start)
                    path.addLine(to: end)
                    context.stroke(
                        path,
                        with: .color(lineColor),
                        style: StrokeStyle(
                            lineWidth: 1.5,
                            lineCap: .round,
                            dash: [2, 4]
                        )
                    )

                    // 末端发光小圆点 + 柔光晕圈
                    let haloRadius: CGFloat = 6
                    let halo = Path(ellipseIn: CGRect(
                        x: end.x - haloRadius,
                        y: end.y - haloRadius,
                        width: haloRadius * 2,
                        height: haloRadius * 2
                    ))
                    context.fill(halo, with: .color(dotColor.opacity(0.22)))

                    let dotRadius: CGFloat = 3
                    let dot = Path(ellipseIn: CGRect(
                        x: end.x - dotRadius,
                        y: end.y - dotRadius,
                        width: dotRadius * 2,
                        height: dotRadius * 2
                    ))
                    context.fill(dot, with: .color(dotColor))
                }
            }
        }
        .frame(width: viewportSize.width, height: viewportSize.height)
    }

    private func drawQuoteHighlight(
        rects: [CGRect],
        fill: Color,
        underline: Color,
        in context: inout GraphicsContext
    ) {
        for raw in rects where raw.width > 1 && raw.height > 1 {
            let rect = raw.insetBy(dx: -1.5, dy: -1)
            let corner = min(3.5, max(1.5, rect.height * 0.18))
            let bg = Path(roundedRect: rect, cornerRadius: corner, style: .continuous)
            context.fill(bg, with: .color(fill))

            var line = Path()
            let underlineY = rect.maxY - 0.5
            line.move(to: CGPoint(x: rect.minX + 1, y: underlineY))
            line.addLine(to: CGPoint(x: rect.maxX - 1, y: underlineY))
            context.stroke(
                line,
                with: .color(underline),
                style: StrokeStyle(lineWidth: 1.5, lineCap: .round)
            )
        }
    }

    // MARK: 纸外极简微锚点胶囊

    private func edgeAnchorPill(
        note: AIMarginNote,
        layout: AIMarginExternalAnchorLayout,
        mode: AIMarginPresentationMode
    ) -> some View {
        let dotColor = note.tint.accentColor(for: .dark)
        let preferredX = layout.edgeAnchorCenter.x + 8
        let anchorX: CGFloat = {
            if case .externalMargin = mode {
                return min(preferredX, viewportSize.width - 28)
            }
            return min(preferredX, viewportSize.width - 28)
        }()
        let anchorY = min(max(24, layout.edgeAnchorCenter.y), max(24, viewportSize.height - 24))

        return Button {
            onOpenSavedNote(note)
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 7, height: 7)
                    .shadow(color: dotColor.opacity(0.5), radius: 2.5)
                Image(systemName: "sparkles")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Color(red: 0.95, green: 0.96, blue: 0.98))
            }
            .padding(.horizontal, 9.5)
            .padding(.vertical, 6)
            .background {
                Capsule()
                    .fill(.ultraThinMaterial)
                    .overlay(
                        Capsule()
                            .fill(Color(red: 0.12, green: 0.14, blue: 0.18).opacity(0.76))
                    )
            }
            .overlay {
                Capsule()
                    .strokeBorder(Color.white.opacity(0.15), lineWidth: 0.5)
            }
            .shadow(color: .black.opacity(0.24), radius: 8, x: 0, y: 3)
            .contentShape(Capsule())
        }
        .buttonStyle(MarginEdgeAnchorButtonStyle())
        .position(x: anchorX, y: anchorY)
        .accessibilityIdentifier("marginNote.pill.\(note.id.uuidString)")
        .accessibilityLabel("展开页边批注")
        .accessibilityValue("已折叠")
    }

    // MARK: 活跃回答层（纸外无框 vs 底部磨砂浮卡）

    @ViewBuilder
    private func activeAnswerLayer(
        session: AIMarginLiveSession,
        savedNote: AIMarginNote?,
        layout: AIMarginExternalAnchorLayout,
        mode: AIMarginPresentationMode
    ) -> some View {
        switch mode {
        case .externalMargin:
            let frame = layout.marginAnswerFrame
            if frame.width >= 140, frame.height >= 80 {
                AIMarginAnswerView(
                    session: session,
                    savedNote: savedNote,
                    isBottomSheet: false,
                    onToggleSave: { onToggleSaveSession(session) },
                    onContinueInSidebar: { onContinueInSidebar(session) },
                    onDismiss: onDismissSession,
                    onRetry: { onRetrySession(session) },
                    onUpdateSavedNote: onUpdateNote,
                    onDeleteSavedNote: onDeleteNote
                )
                .frame(width: frame.width, height: frame.height, alignment: .topLeading)
                .position(x: frame.midX, y: frame.midY)
                .transition(.opacity.combined(with: .offset(x: 8)))
            }

        case .bottomSheet:
            bottomSheetContainer {
                AIMarginAnswerView(
                    session: session,
                    savedNote: savedNote,
                    isBottomSheet: true,
                    onToggleSave: { onToggleSaveSession(session) },
                    onContinueInSidebar: { onContinueInSidebar(session) },
                    onDismiss: onDismissSession,
                    onRetry: { onRetrySession(session) },
                    onUpdateSavedNote: onUpdateNote,
                    onDeleteSavedNote: onDeleteNote
                )
            }
            .accessibilityIdentifier("marginNote.bottomSheet")
        }
    }

    // MARK: 内联「问 AI」层

    @ViewBuilder
    private func inlineAskLayer(
        quote: AIQuoteContext,
        layout: AIMarginExternalAnchorLayout,
        mode: AIMarginPresentationMode
    ) -> some View {
        switch mode {
        case .externalMargin:
            let frame = layout.marginAnswerFrame
            if frame.width >= 140, frame.height >= 80 {
                AIMarginInlineAskView(
                    quote: quote,
                    isBottomSheet: false,
                    onSubmit: { prompt in onSubmitInlineAsk(quote, prompt) },
                    onOpenSidebar: { onOpenSidebarForAsk(quote) },
                    onDismiss: onDismissInlineAsk
                )
                .frame(width: frame.width, alignment: .topLeading)
                .position(x: frame.midX, y: min(max(110, frame.minY + 95), max(110, viewportSize.height - 120)))
                .transition(.opacity.combined(with: .offset(x: 8)))
            }

        case .bottomSheet:
            bottomSheetContainer {
                AIMarginInlineAskView(
                    quote: quote,
                    isBottomSheet: true,
                    onSubmit: { prompt in onSubmitInlineAsk(quote, prompt) },
                    onOpenSidebar: { onOpenSidebarForAsk(quote) },
                    onDismiss: onDismissInlineAsk
                )
            }
        }
    }

    // MARK: 竖屏 / 高缩放底部磨砂浮卡壳

    private func bottomSheetContainer<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let isDark = colorScheme == .dark
        let sheetHeight = min(310, max(200, viewportSize.height * 0.42))

        return VStack(spacing: 0) {
            Spacer(minLength: 0)
            VStack(spacing: 0) {
                Capsule()
                    .fill(isDark ? Color.white.opacity(0.28) : Color.black.opacity(0.22))
                    .frame(width: 34, height: 3.5)
                    .padding(.top, 9)
                    .padding(.bottom, 10)

                content()
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
            }
            .frame(maxWidth: min(640, max(280, viewportSize.width - 32)))
            .frame(maxHeight: sheetHeight)
            .background {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(
                                isDark
                                    ? Color(red: 0.09, green: 0.10, blue: 0.14).opacity(0.84)
                                    : Color(red: 0.98, green: 0.985, blue: 0.995).opacity(0.88)
                            )
                    )
            }
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(
                        isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.10),
                        lineWidth: 0.5
                    )
            }
            .shadow(color: .black.opacity(isDark ? 0.42 : 0.18), radius: 22, x: 0, y: 10)
            .padding(.horizontal, 16)
            .padding(.bottom, 14)
        }
        .frame(width: viewportSize.width, height: viewportSize.height)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

private struct MarginEdgeAnchorButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1.0)
            .animation(.spring(response: 0.18, dampingFraction: 0.74), value: configuration.isPressed)
    }
}
