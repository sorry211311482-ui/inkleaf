import PDFKit
import SwiftUI
import UIKit

// MARK: - 纸面同坐标系蓝色虚线下划线与轻点命中层

/// 挂载在 `EditorView.pageView` 内的同坐标系 AI 批注层：
/// - 视觉层（`Canvas`, `.allowsHitTesting(false)`）复用 `AIMarginNoteLayoutEngine.projectPageHighlights`，
///   为已保留与当前活跃 AI 批注在原文每行底部绘制精致蓝色虚线下划线（展开态叠加柔和淡蓝底色），
///   在 50%–400% 任意缩放、滚动与 0°/90°/180°/270° 旋转下保持 0 像素漂移；
/// - 交互命中层（UIKit `UIViewRepresentable`）仅在阅读模式或非手指绘图的画笔模式下启用，
///   Apple Pencil 触摸直接返回 `nil` 100% 透传给画布，空白区域返回 `nil` 不干扰滚动/缩放/翻页/内链。
struct AIMarginPageUnderlineOverlayView: View {
    let notes: [AIMarginNote]
    let activeLiveSession: AIMarginLiveSession?
    let pendingAskQuote: AIQuoteContext?
    let expandedNoteID: UUID?
    let pdfPage: PDFPage?
    let pageSize: CGSize
    var extraRotation: Int = 0
    var renderingZoom: CGFloat = 1
    var isTapEnabled: Bool = true
    let onTapNote: (AIMarginNote) -> Void

    private var activeNoteID: UUID? {
        activeLiveSession?.savedNoteID ?? activeLiveSession?.id ?? expandedNoteID
    }

    private var unsavedActiveRects: [CGRect] {
        if let session = activeLiveSession {
            if let savedID = session.savedNoteID, notes.contains(where: { $0.id == savedID }) {
                return []
            }
            return AIMarginNoteLayoutEngine.projectPageHighlights(
                linePDFRects: session.anchor.linePDFRects,
                fallback: session.anchor.normalizedFallbackRect,
                pdfPage: pdfPage,
                pageSize: pageSize,
                extraRotation: extraRotation
            )
        }
        if let ask = pendingAskQuote, let anchor = ask.anchor {
            return AIMarginNoteLayoutEngine.projectPageHighlights(
                linePDFRects: anchor.linePDFRects,
                fallback: anchor.normalizedFallbackRect,
                pdfPage: pdfPage,
                pageSize: pageSize,
                extraRotation: extraRotation
            )
        }
        return []
    }

    var body: some View {
        let projectedNotes: [(note: AIMarginNote, rects: [CGRect])] = notes.map { note in
            let rects = AIMarginNoteLayoutEngine.projectPageHighlights(
                linePDFRects: note.linePDFRects,
                fallback: note.normalizedFallbackRect,
                pdfPage: pdfPage,
                pageSize: pageSize,
                extraRotation: extraRotation
            )
            return (note, rects)
        }
        let activeID = activeNoteID
        let unsavedRects = unsavedActiveRects
        let lineWidth = max(1.2, 1.8 / sqrt(max(1, renderingZoom)))

        ZStack(alignment: .topLeading) {
            // 1. 视觉层：同坐标系蓝色虚线下划线 + 展开态淡蓝柔光底色
            Canvas { context, size in
                for item in projectedNotes {
                    let isActive = activeID == item.note.id
                    let accent = item.note.tint.accentColor(for: .light)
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
            ForEach(projectedNotes, id: \.note.id) { item in
                if let anchorRect = item.rects.max(by: { $0.width * $0.height < $1.width * $1.height }) {
                    let hitFrame = anchorRect.insetBy(dx: -2, dy: -4)
                    Color.clear
                        .frame(width: max(8, hitFrame.width), height: max(12, hitFrame.height))
                        .position(x: anchorRect.midX, y: anchorRect.midY)
                        .allowsHitTesting(false)
                        .accessibilityElement(children: .ignore)
                        .accessibilityIdentifier("marginNote.underline.\(item.note.id.uuidString)")
                        .accessibilityLabel("展开页边批注")
                        .accessibilityValue(activeID == item.note.id ? "已展开" : "已折叠")
                }
            }

            // 3. UIKit 精准轻点命中层（阅读模式 / 非手指绘图画笔模式启用；Pencil 与空白区域 100% 透传）
            if isTapEnabled, !notes.isEmpty {
                AIMarginPageUnderlineTapSurface(
                    isTapEnabled: isTapEnabled,
                    notes: notes,
                    pdfPage: pdfPage,
                    pageSize: pageSize,
                    extraRotation: extraRotation,
                    viewportZoom: renderingZoom,
                    onTapNote: onTapNote
                )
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
    let isTapEnabled: Bool
    let notes: [AIMarginNote]
    let pdfPage: PDFPage?
    let pageSize: CGSize
    let extraRotation: Int
    let viewportZoom: CGFloat
    let onTapNote: (AIMarginNote) -> Void

    func makeUIView(context: Context) -> AIMarginPageUnderlineTapView {
        let view = AIMarginPageUnderlineTapView()
        update(view)
        return view
    }

    func updateUIView(_ uiView: AIMarginPageUnderlineTapView, context: Context) {
        update(uiView)
    }

    private func update(_ view: AIMarginPageUnderlineTapView) {
        view.isTapEnabled = isTapEnabled
        view.notes = notes
        view.pdfPage = pdfPage
        view.pageSize = pageSize
        view.extraRotation = extraRotation
        view.viewportZoom = viewportZoom
        view.onTapNote = onTapNote
    }
}

private final class AIMarginPageUnderlineTapView: UIView {
    var isTapEnabled = true
    var notes: [AIMarginNote] = []
    weak var pdfPage: PDFPage?
    var pageSize: CGSize = .zero
    var extraRotation: Int = 0
    var viewportZoom: CGFloat = 1
    var onTapNote: ((AIMarginNote) -> Void)?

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
        guard isTapEnabled, !notes.isEmpty, isUserInteractionEnabled, !isHidden, alpha > 0.01,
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
        guard AIMarginNoteLayoutEngine.hitTestMarginNote(
            at: point,
            notes: notes,
            pdfPage: pdfPage,
            pageSize: pageSize,
            extraRotation: extraRotation,
            viewportZoom: viewportZoom
        ) != nil else {
            return nil
        }
        return self
    }

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended, isTapEnabled else { return }
        let point = gesture.location(in: self)
        if let hit = AIMarginNoteLayoutEngine.hitTestMarginNote(
            at: point,
            notes: notes,
            pdfPage: pdfPage,
            pageSize: pageSize,
            extraRotation: extraRotation,
            viewportZoom: viewportZoom
        ) {
            onTapNote?(hit)
        }
    }
}

// MARK: - 视口级页边 AI 解析展示层（仅展开态挂载）

/// 视口级 Rime 风格纸外页边 AI 问答覆盖层：
/// - 仅在有活跃 AI 回答（`activeLiveSession != nil`）或内联提问（`pendingAskQuote != nil`）时挂载；
/// - 横屏有纸外空间（`.externalMargin`）时直接以无框通透排版呈现答案；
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

        ZStack(alignment: .topLeading) {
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
