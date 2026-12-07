import PDFKit
import SwiftUI
import UIKit

/// PDF 文字选择层：覆盖在活跃 PDF 页上方，支持拖动选字、单击选词、复制。
///
/// 坐标转换与 `PDFPageRenderer.draw` 完全一致：两者都使用
/// `CGPDFPage.getDrawingTransform(.cropBox, ...)` 把 PDF 页面映射到页面矩形，
/// 再把 PDF 的 Y 轴向上坐标系翻转为 SwiftUI / UIKit 的 Y 轴向下坐标系。
struct PDFTextSelectionView: View {
    let page: PDFPage
    let pageSize: CGSize
    /// 页面旋转角度（0/90/180/270），与 PDF 渲染保持一致。
    var extraRotation: Int = 0
    /// 划词翻译 / 解释 / 问 AI 快捷动作；为 nil 时保持旧版仅复制行为。
    var onAIAction: ((AIQuickAction, String) -> Void)? = nil

    @State private var selection: PDFSelection?
    @State private var showingCopied = false
    @State private var hideToastTask: Task<Void, Never>?

    private static let dragThreshold: CGFloat = 4

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard isDragging(value) else { return }
                            selection = page.selection(
                                from: Self.viewPointToPDFPoint(value.startLocation, page: page,
                                                               pageSize: pageSize,
                                                               extraRotation: extraRotation),
                                to: Self.viewPointToPDFPoint(value.location, page: page,
                                                             pageSize: pageSize,
                                                             extraRotation: extraRotation)
                            )
                        }
                        .onEnded { value in
                            let end = Self.viewPointToPDFPoint(value.location, page: page,
                                                               pageSize: pageSize,
                                                               extraRotation: extraRotation)
                            if isDragging(value) {
                                selection = page.selection(
                                    from: Self.viewPointToPDFPoint(value.startLocation, page: page,
                                                                   pageSize: pageSize,
                                                                   extraRotation: extraRotation),
                                    to: end
                                )
                            } else {
                                // 单击直接选中该位置所在的单词。
                                selection = page.selectionForWord(at: end)
                            }
                        }
                )

            ForEach(highlightRects.indices, id: \.self) { index in
                let rect = highlightRects[index]
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color.accentColor.opacity(0.28))
                    .frame(width: rect.width, height: rect.height)
                    .offset(x: rect.minX, y: rect.minY)
                    .allowsHitTesting(false)
            }

            if let rect = visibleSelectionRect {
                actionBar
                    .offset(x: actionBarX(for: rect), y: actionBarY(for: rect))
            }

            if showingCopied {
                Text("已复制")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.black.opacity(0.75), in: Capsule())
                    .offset(x: max(8, pageSize.width / 2 - 34),
                            y: max(8, pageSize.height - 74))
                    .accessibilityIdentifier("pdfText.copiedToast")
                    .accessibilityLabel("已复制")
                    // UI 测试无法跨进程读取剪贴板；这里由应用进程回读，供测试断言。
                    .accessibilityValue(UIPasteboard.general.string ?? "")
                    .allowsHitTesting(false)
            }
        }
        .frame(width: pageSize.width, height: pageSize.height, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pdfText.layer")
        .onDisappear {
            hideToastTask?.cancel()
        }
    }

    // MARK: 操作条

    private var actionBar: some View {
        HStack(spacing: 4) {
            if let onAIAction {
                aiActionButton(.translate, title: "翻译", systemImage: "character.book.closed",
                               identifier: "pdfText.translate", handler: onAIAction)
                aiActionButton(.explain, title: "解释", systemImage: "lightbulb",
                               identifier: "pdfText.explain", handler: onAIAction)
                aiActionButton(.ask, title: "问 AI", systemImage: "bubble.left.and.text.bubble.right",
                               identifier: "pdfText.ask", handler: onAIAction)

                Divider().frame(height: 18)
            }

            Button {
                copySelection()
            } label: {
                Label("复制", systemImage: "doc.on.doc")
                    .labelStyle(.titleAndIcon)
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("pdfText.copy")

            Divider().frame(height: 18)

            Button {
                clearSelection()
            } label: {
                Label("清除", systemImage: "xmark")
                    .labelStyle(.titleAndIcon)
                    .font(.footnote)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("pdfText.clear")
        }
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.secondary.opacity(0.25)))
        .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
    }

    private func aiActionButton(
        _ action: AIQuickAction,
        title: String,
        systemImage: String,
        identifier: String,
        handler: @escaping (AIQuickAction, String) -> Void
    ) -> some View {
        Button {
            guard let text = selectedText else { return }
            handler(action, text)
        } label: {
            Label(title, systemImage: systemImage)
                .labelStyle(.titleAndIcon)
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }

    private func actionBarX(for rect: CGRect) -> CGFloat {
        let estimatedWidth: CGFloat = onAIAction != nil ? 330 : 150
        return min(max(8, rect.midX - estimatedWidth / 2), max(8, pageSize.width - estimatedWidth - 8))
    }

    private func actionBarY(for rect: CGRect) -> CGFloat {
        rect.minY > 58 ? rect.minY - 48 : min(pageSize.height - 44, rect.maxY + 8)
    }

    // MARK: 选择状态

    private var selectedText: String? {
        guard let text = selection?.string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else { return nil }
        return text
    }

    private var highlightRects: [CGRect] {
        guard let selection else { return [] }
        return selection.selectionsByLine().compactMap { line in
            let rect = Self.pdfRectToViewRect(line.bounds(for: page), page: page,
                                              pageSize: pageSize, extraRotation: extraRotation)
            guard rect.width > 0.5, rect.height > 0.5 else { return nil }
            return rect
        }
    }

    private var selectionViewRect: CGRect {
        highlightRects.reduce(CGRect.null) { $0.union($1) }
    }

    /// 选中文本且至少有一行可见高亮时，才显示复制操作条。
    private var visibleSelectionRect: CGRect? {
        guard selectedText != nil else { return nil }
        let rect = selectionViewRect
        return rect.isNull || rect.isEmpty ? nil : rect
    }

    private func isDragging(_ value: DragGesture.Value) -> Bool {
        hypot(value.translation.width, value.translation.height) > Self.dragThreshold
    }

    private func copySelection() {
        guard let text = selectedText else { return }
        UIPasteboard.general.string = text
        hideToastTask?.cancel()
        withAnimation { showingCopied = true }
        hideToastTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            guard !Task.isCancelled else { return }
            withAnimation { showingCopied = false }
        }
    }

    private func clearSelection() {
        selection = nil
        hideToastTask?.cancel()
        showingCopied = false
    }

    // MARK: 坐标转换

    /// 与 `PDFPageRenderer.draw` 相同：把裁剪框等比映射到页面矩形。
    static func drawingTransform(for page: PDFPage, pageSize: CGSize,
                                 extraRotation: Int = 0) -> CGAffineTransform? {
        guard pageSize.width > 0, pageSize.height > 0, let cgPage = page.pageRef else { return nil }
        return cgPage.getDrawingTransform(
            .cropBox,
            rect: CGRect(origin: .zero, size: pageSize),
            rotate: Int32(Page.normalizedRotation(extraRotation)),
            preserveAspectRatio: true
        )
    }

    /// SwiftUI 视图坐标（左上原点、Y 向下）→ PDF 页面坐标（左下原点、Y 向上）。
    static func viewPointToPDFPoint(_ point: CGPoint, page: PDFPage, pageSize: CGSize,
                                    extraRotation: Int = 0) -> CGPoint {
        guard pageSize.width > 0, pageSize.height > 0 else { return .zero }
        let flipped = CGPoint(x: point.x, y: pageSize.height - point.y)
        guard let transform = drawingTransform(for: page, pageSize: pageSize,
                                               extraRotation: extraRotation) else {
            return flipped
        }
        return flipped.applying(transform.inverted())
    }

    /// PDF 页面坐标 → SwiftUI 视图坐标（左上原点、Y 向下）。
    static func pdfRectToViewRect(_ rect: CGRect, page: PDFPage, pageSize: CGSize,
                                  extraRotation: Int = 0) -> CGRect {
        guard pageSize.width > 0, pageSize.height > 0 else { return .zero }
        guard let transform = drawingTransform(for: page, pageSize: pageSize,
                                               extraRotation: extraRotation) else {
            let converted = CGRect(x: rect.minX, y: pageSize.height - rect.maxY,
                                   width: rect.width, height: rect.height)
            return converted
        }
        let flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: pageSize.height)
        let pdfToView = transform.concatenating(flip)
        let converted = rect.applying(pdfToView)
        return CGRect(x: converted.minX, y: converted.minY,
                      width: abs(converted.width), height: abs(converted.height))
    }
}
