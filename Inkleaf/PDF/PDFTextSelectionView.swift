import PDFKit
import SwiftUI
import UIKit

/// PDF 文字选择层的交互模式。
enum PDFTextSelectionInteractionMode: Equatable {
    /// 显式 `A|`（tool.pdfText）模式：手指和 Apple Pencil 均可直接拖动划选或单击选词。
    case directDrag
    /// 画笔/阅读模式下默认常驻的被动模式：仅响应手指长按（不拦截 Apple Pencil 落笔、不拦截普通单指滚动翻页、不拦截 PDF 内链单击）。
    case longPressToSelect
}

/// 选区起止手柄种类。
enum PDFSelectionHandleKind: Equatable {
    case start
    case end
}

// MARK: - 纯函数布局与几何

/// 悬浮操作条与起止手柄的纯布局计算，便于单元测试覆盖高倍率缩放与视口钳制。
enum PDFSelectionOverlayLayout {
    /// 操作条与可见视口/页面边缘保持的屏幕空间安全距离（确保柔和多层阴影不被裁切）。
    static let actionBarMargin: CGFloat = 16
    /// 操作条与手柄包络之间的最小屏幕空间间距。
    static let actionBarGap: CGFloat = 10
    /// 选区与操作条之间的基础垂直安全距离（避让首尾手柄圆点与竖杆，约 20–24pt）。
    static let handleClearance: CGFloat = 22
    static let handleDiameter: CGFloat = 12
    static let handleStemHeight: CGFloat = 22
    /// 手柄在屏幕上的最小可点击直径（页面坐标中会按 1/zoom 反算）。
    static let handleTouchDiameter: CGFloat = 44
    /// 复制轻提示的屏幕空间参考尺寸与底部安全留白。
    static let copiedToastSize = CGSize(width: 98, height: 34)
    static let copiedToastBottomInset: CGFloat = 28

    /// 高倍率缩放时对悬浮 UI 反缩放，保证屏幕上始终是自然尺寸。
    static func actionBarScale(for zoom: CGFloat) -> CGFloat {
        guard zoom.isFinite, zoom > 1 else { return 1 }
        return 1 / zoom
    }

    static func actionBarVisualSize(barSize: CGSize, zoom: CGFloat) -> CGSize {
        let scale = actionBarScale(for: zoom)
        return CGSize(width: barSize.width * scale, height: barSize.height * scale)
    }

    /// 规范化可见视口：存在有效 `visibleRegion` 时优先使用并与页面边界求交，否则回退整页。
    private static func resolvedVisibleRegion(pageSize: CGSize, visibleRegion: CGRect?) -> CGRect {
        let pageBounds = CGRect(origin: .zero, size: pageSize)
        guard let visibleRegion, !visibleRegion.isNull, !visibleRegion.isEmpty,
              visibleRegion.width > 0, visibleRegion.height > 0 else {
            return pageBounds
        }
        let standardized = visibleRegion.standardized
        let clipped = standardized.intersection(pageBounds)
        if !clipped.isNull, !clipped.isEmpty, clipped.width > 0, clipped.height > 0 {
            return clipped
        }
        return standardized
    }

    /// 起止手柄圆点与竖杆在页面坐标中的实际视觉包络（已按 `1/zoom` 反缩放）。
    static func handleVisualEnvelope(for lineRects: [CGRect], zoom: CGFloat, extraRotation: Int = 0) -> CGRect? {
        guard let centers = handleCenters(for: lineRects, extraRotation: extraRotation) else { return nil }
        let scale = actionBarScale(for: zoom)
        let rot = ((extraRotation % 360) + 360) % 360
        let isSideways = rot == 90 || rot == 270
        let visualWidth = (isSideways ? (handleDiameter + handleStemHeight) : (handleDiameter + 2)) * scale
        let visualHeight = (isSideways ? (handleDiameter + 2) : (handleDiameter + handleStemHeight)) * scale
        let startRect = CGRect(
            x: centers.start.x - visualWidth / 2,
            y: centers.start.y - visualHeight / 2,
            width: visualWidth,
            height: visualHeight
        )
        let endRect = CGRect(
            x: centers.end.x - visualWidth / 2,
            y: centers.end.y - visualHeight / 2,
            width: visualWidth,
            height: visualHeight
        )
        return startRect.union(endRect)
    }

    /// 计算操作条中心点：精确避让首尾手柄圆点与竖杆占位包络，优先放在选区上方安全距离外，
    /// 顶部放不下时翻到下方安全距离外；选区跨满视口时退到可见区域中央，并始终钳制在
    /// `visibleRegion` 内且留足阴影安全边距。
    static func actionBarPosition(selectionRect: CGRect, pageSize: CGSize,
                                  visibleRegion: CGRect?, zoom: CGFloat,
                                  barSize: CGSize,
                                  lineRects: [CGRect] = [],
                                  extraRotation: Int = 0) -> CGPoint {
        let region = resolvedVisibleRegion(pageSize: pageSize, visibleRegion: visibleRegion)
        let scale = actionBarScale(for: zoom)
        let size = actionBarVisualSize(barSize: barSize, zoom: zoom)
        let margin = actionBarMargin * scale
        let verticalClearance = handleClearance * scale
        let minHandleGap = actionBarGap * scale

        let selection = selectionRect.standardized
        let visibleSelection = selection.intersection(region)
        let anchor = visibleSelection.isNull || visibleSelection.isEmpty ? selection : visibleSelection

        var topAvoidY = anchor.minY - verticalClearance
        var bottomAvoidY = anchor.maxY + verticalClearance
        if let envelope = handleVisualEnvelope(for: lineRects, zoom: zoom, extraRotation: extraRotation) {
            let visibleEnvelope = envelope.intersection(region)
            let handleBox = (visibleEnvelope.isNull || visibleEnvelope.isEmpty) ? envelope : visibleEnvelope
            topAvoidY = min(topAvoidY, handleBox.minY - minHandleGap)
            bottomAvoidY = max(bottomAvoidY, handleBox.maxY + minHandleGap)
        }

        let topLimit = region.minY + margin + size.height / 2
        let bottomLimit = region.maxY - margin - size.height / 2
        let above = topAvoidY - size.height / 2
        let below = bottomAvoidY + size.height / 2

        var centerY: CGFloat
        if above >= topLimit {
            centerY = above
        } else if below <= bottomLimit {
            centerY = below
        } else {
            centerY = region.midY
        }
        if topLimit <= bottomLimit {
            centerY = min(max(centerY, topLimit), bottomLimit)
        } else {
            centerY = region.midY
        }

        let leftLimit = region.minX + margin + size.width / 2
        let rightLimit = region.maxX - margin - size.width / 2
        let centerX = leftLimit <= rightLimit
            ? min(max(anchor.midX, leftLimit), rightLimit)
            : region.midX
        return CGPoint(x: centerX, y: centerY)
    }

    /// 操作条在页面坐标中的实际（已反缩放）矩形。
    static func actionBarVisualFrame(selectionRect: CGRect, pageSize: CGSize,
                                     visibleRegion: CGRect?, zoom: CGFloat,
                                     barSize: CGSize,
                                     lineRects: [CGRect] = [],
                                     extraRotation: Int = 0) -> CGRect {
        let center = actionBarPosition(selectionRect: selectionRect, pageSize: pageSize,
                                       visibleRegion: visibleRegion, zoom: zoom,
                                       barSize: barSize, lineRects: lineRects,
                                       extraRotation: extraRotation)
        let size = actionBarVisualSize(barSize: barSize, zoom: zoom)
        return CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2,
                      width: size.width, height: size.height)
    }

    /// 计算「已复制」轻提示的页面坐标中心点：锚定在当前 `visibleRegion` 底部居中，
    /// 确保 2x–4x 高缩放查看页面上半部时轻提示依然清晰可见且不被边缘裁切。
    static func copiedToastPosition(pageSize: CGSize, visibleRegion: CGRect?,
                                    zoom: CGFloat,
                                    toastSize: CGSize = copiedToastSize) -> CGPoint {
        let region = resolvedVisibleRegion(pageSize: pageSize, visibleRegion: visibleRegion)
        let scale = actionBarScale(for: zoom)
        let size = actionBarVisualSize(barSize: toastSize, zoom: zoom)
        let margin = actionBarMargin * scale
        let bottomInset = copiedToastBottomInset * scale

        let topLimit = region.minY + margin + size.height / 2
        let bottomLimit = region.maxY - margin - size.height / 2
        let desiredY = region.maxY - bottomInset - size.height / 2
        let centerY = topLimit <= bottomLimit
            ? min(max(desiredY, topLimit), bottomLimit)
            : region.midY

        let leftLimit = region.minX + margin + size.width / 2
        let rightLimit = region.maxX - margin - size.width / 2
        let centerX = leftLimit <= rightLimit
            ? min(max(region.midX, leftLimit), rightLimit)
            : region.midX
        return CGPoint(x: centerX, y: centerY)
    }

    /// 首行左端与末行右端的手柄中心点（页面坐标）。
    static func handleCenters(for lineRects: [CGRect]) -> (start: CGPoint, end: CGPoint)? {
        handleCenters(for: lineRects, extraRotation: 0)
    }

    /// 结合页面额外旋转角度计算首尾手柄中心点（页面坐标）。
    /// - Note: PDF 自带 `/Rotate` 在 `pdfRectToViewRect` 后已处于视觉正向（`extraRotation == 0`），
    ///   仅当用户叠加 `extraRotation`（90/180/270）时文字主轴方向随页面一起旋转。
    static func handleCenters(for lineRects: [CGRect], extraRotation: Int) -> (start: CGPoint, end: CGPoint)? {
        guard let first = lineRects.first, let last = lineRects.last,
              !first.isEmpty, !last.isEmpty else { return nil }
        let rot = ((extraRotation % 360) + 360) % 360
        switch rot {
        case 90:
            return (CGPoint(x: first.midX, y: first.minY), CGPoint(x: last.midX, y: last.maxY))
        case 180:
            return (CGPoint(x: first.maxX, y: first.midY), CGPoint(x: last.minX, y: last.midY))
        case 270:
            return (CGPoint(x: first.midX, y: first.maxY), CGPoint(x: last.midX, y: last.minY))
        default:
            return (CGPoint(x: first.minX, y: first.midY), CGPoint(x: last.maxX, y: last.midY))
        }
    }

    /// 手柄在页面坐标中的布局尺寸（按 1/zoom 反缩放，屏幕上保持 44pt 触控直径）。
    static func handleTouchSize(for zoom: CGFloat) -> CGFloat {
        handleTouchDiameter * actionBarScale(for: zoom)
    }
}

/// PDF 页面坐标与视觉视图坐标中的阅读顺序比较。
enum PDFSelectionOrder {
    /// 同一行的 Y 容差（PDF 点）。
    static let sameLineTolerance: CGFloat = 2
    /// 视图坐标中同一行的容差（点）。
    static let viewSameLineTolerance: CGFloat = 6

    /// 无旋转假设的 PDF 坐标比较（保留以兼容既有调用方与单测）。
    static func isBefore(_ lhs: CGPoint, _ rhs: CGPoint) -> Bool {
        if abs(lhs.y - rhs.y) > sameLineTolerance {
            return lhs.y > rhs.y
        }
        return lhs.x <= rhs.x
    }

    static func ordered(_ a: CGPoint, _ b: CGPoint) -> (start: CGPoint, end: CGPoint) {
        isBefore(a, b) ? (a, b) : (b, a)
    }

    /// 视觉视图坐标（左上原点、Y 向下）中的阅读顺序比较，正确处理 `extraRotation`（0/90/180/270）。
    static func isBeforeInView(
        _ lhs: CGPoint,
        _ rhs: CGPoint,
        extraRotation: Int = 0,
        lineTolerance: CGFloat = viewSameLineTolerance
    ) -> Bool {
        let rot = ((extraRotation % 360) + 360) % 360
        switch rot {
        case 90:
            // 顺时针 90°：原顶部行位于右侧，行内从上到下阅读
            if abs(lhs.x - rhs.x) > lineTolerance {
                return lhs.x > rhs.x
            }
            return lhs.y <= rhs.y
        case 180:
            // 180°：原顶部行位于底部，行内从右到左阅读
            if abs(lhs.y - rhs.y) > lineTolerance {
                return lhs.y > rhs.y
            }
            return lhs.x >= rhs.x
        case 270:
            // 270°：原顶部行位于左侧，行内从下到上阅读
            if abs(lhs.x - rhs.x) > lineTolerance {
                return lhs.x < rhs.x
            }
            return lhs.y >= rhs.y
        default:
            // 0°：视觉从上到下、从左到右（同时覆盖 PDF 自带 /Rotate 已摆正的页面）
            if abs(lhs.y - rhs.y) > lineTolerance {
                return lhs.y < rhs.y
            }
            return lhs.x <= rhs.x
        }
    }

    /// 将 PDF 坐标投影到视觉视图坐标后再比较阅读顺序，兼容 PDF 自带 `/Rotate` 与 `extraRotation`。
    static func isBefore(
        _ lhs: CGPoint,
        _ rhs: CGPoint,
        page: PDFPage,
        pageSize: CGSize,
        extraRotation: Int = 0
    ) -> Bool {
        let lhsView = PDFTextSelectionView.pdfPointToViewPoint(
            lhs, page: page, pageSize: pageSize, extraRotation: extraRotation
        )
        let rhsView = PDFTextSelectionView.pdfPointToViewPoint(
            rhs, page: page, pageSize: pageSize, extraRotation: extraRotation
        )
        return isBeforeInView(lhsView, rhsView, extraRotation: extraRotation)
    }

    static func ordered(
        _ a: CGPoint,
        _ b: CGPoint,
        page: PDFPage,
        pageSize: CGSize,
        extraRotation: Int = 0
    ) -> (start: CGPoint, end: CGPoint) {
        isBefore(a, b, page: page, pageSize: pageSize, extraRotation: extraRotation) ? (a, b) : (b, a)
    }
}

/// 选区手柄拖动：实时更新起止点，头拖过尾时自动交换起止点并切换当前手柄。
enum PDFSelectionHandleLogic {
    struct Result: Equatable {
        var start: CGPoint
        var end: CGPoint
        var activeHandle: PDFSelectionHandleKind
    }

    static func updatedAnchors(start: CGPoint, end: CGPoint,
                               dragging handle: PDFSelectionHandleKind,
                               to point: CGPoint) -> Result {
        switch handle {
        case .start:
            if PDFSelectionOrder.isBefore(point, end) {
                return Result(start: point, end: end, activeHandle: .start)
            }
            return Result(start: end, end: point, activeHandle: .end)
        case .end:
            if PDFSelectionOrder.isBefore(start, point) {
                return Result(start: start, end: point, activeHandle: .end)
            }
            return Result(start: point, end: start, activeHandle: .start)
        }
    }

    /// 旋转感知版本：基于视觉阅读顺序判断是否头尾交叉。
    static func updatedAnchors(start: CGPoint, end: CGPoint,
                               dragging handle: PDFSelectionHandleKind,
                               to point: CGPoint,
                               page: PDFPage,
                               pageSize: CGSize,
                               extraRotation: Int) -> Result {
        switch handle {
        case .start:
            if PDFSelectionOrder.isBefore(point, end, page: page, pageSize: pageSize, extraRotation: extraRotation) {
                return Result(start: point, end: end, activeHandle: .start)
            }
            return Result(start: end, end: point, activeHandle: .end)
        case .end:
            if PDFSelectionOrder.isBefore(start, point, page: page, pageSize: pageSize, extraRotation: extraRotation) {
                return Result(start: start, end: point, activeHandle: .end)
            }
            return Result(start: point, end: start, activeHandle: .start)
        }
    }

}

/// 选区拖拽几何：把视图坐标转成 PDF 选区，并维护长按扩选时的单词锚点。
enum PDFSelectionDragLogic {
    /// 一个单词在 PDF 页面坐标中的起止锚点。
    static func wordRange(in wordBounds: CGRect) -> (start: CGPoint, end: CGPoint) {
        let start = CGPoint(x: wordBounds.minX + 0.5, y: wordBounds.midY)
        let end = CGPoint(x: wordBounds.maxX - 0.5, y: wordBounds.midY)
        return PDFSelectionOrder.ordered(start, end)
    }

    static func wordRange(in wordBounds: CGRect, page: PDFPage, pageSize: CGSize,
                          extraRotation: Int) -> (start: CGPoint, end: CGPoint) {
        let rect = PDFTextSelectionView.pdfRectToViewRect(
            wordBounds, page: page, pageSize: pageSize, extraRotation: extraRotation
        )
        guard let ends = PDFSelectionOverlayLayout.handleCenters(for: [rect], extraRotation: extraRotation) else {
            return wordRange(in: wordBounds)
        }
        func insetAnchor(_ edge: CGPoint) -> CGPoint {
            let p = PDFTextSelectionView.viewPointToPDFPoint(
                edge, page: page, pageSize: pageSize, extraRotation: extraRotation
            )
            // 略微缩入字符框，避免 PDFKit 选到相邻空格。
            return CGPoint(x: p.x + (wordBounds.midX - p.x) * 0.01,
                           y: p.y + (wordBounds.midY - p.y) * 0.01)
        }
        return (insetAnchor(ends.start), insetAnchor(ends.end))
    }

    /// 长按后继续拖动：从单词出发向两侧扩选，同时保留最初的整词高亮。
    static func extensionRange(wordBounds: CGRect, to current: CGPoint) -> (start: CGPoint, end: CGPoint) {
        let word = wordRange(in: wordBounds)
        if PDFSelectionOrder.isBefore(current, word.start) {
            return (current, word.end)
        }
        if PDFSelectionOrder.isBefore(word.end, current) {
            return (word.start, current)
        }
        return word
    }

    static func extensionRange(
        wordBounds: CGRect,
        to current: CGPoint,
        page: PDFPage,
        pageSize: CGSize,
        extraRotation: Int
    ) -> (start: CGPoint, end: CGPoint) {
        let word = wordRange(in: wordBounds, page: page, pageSize: pageSize, extraRotation: extraRotation)
        if PDFSelectionOrder.isBefore(current, word.start, page: page, pageSize: pageSize, extraRotation: extraRotation) {
            return (current, word.end)
        }
        if PDFSelectionOrder.isBefore(word.end, current, page: page, pageSize: pageSize, extraRotation: extraRotation) {
            return (word.start, current)
        }
        return word
    }

    static func selection(page: PDFPage, pageSize: CGSize, extraRotation: Int,
                          from start: CGPoint, to end: CGPoint) -> PDFSelection? {
        guard pageSize.width > 0, pageSize.height > 0 else { return nil }
        let pdfStart = PDFTextSelectionView.viewPointToPDFPoint(
            start, page: page, pageSize: pageSize, extraRotation: extraRotation
        )
        let pdfEnd = PDFTextSelectionView.viewPointToPDFPoint(
            end, page: page, pageSize: pageSize, extraRotation: extraRotation
        )
        let ordered = PDFSelectionOrder.ordered(
            pdfStart, pdfEnd, page: page, pageSize: pageSize, extraRotation: extraRotation
        )
        return page.selection(from: ordered.start, to: ordered.end)
    }

    static func wordSelection(page: PDFPage, pageSize: CGSize, extraRotation: Int,
                              at point: CGPoint) -> PDFSelection? {
        guard pageSize.width > 0, pageSize.height > 0 else { return nil }
        let pdfPoint = PDFTextSelectionView.viewPointToPDFPoint(
            point, page: page, pageSize: pageSize, extraRotation: extraRotation
        )
        return page.selectionForWord(at: pdfPoint)
    }
}

/// 手势层只处理手柄交换和 PDFKit 回退。文字已就绪时，三种定位都交给同一选区引擎。
struct PDFSelectionInteraction {
    let pageSize: CGSize
    let extraRotation: Int
    var engine: any PDFUnifiedSelectionEngine = DefaultPDFUnifiedSelectionEngine()

    func wordSelection(
        in document: PDFPageTextDocument?,
        page: PDFPage,
        at pdfPoint: CGPoint
    ) -> PDFUnifiedTextSelection? {
        if let document, !document.tokens.isEmpty {
            return engine.wordSelection(in: document, page: page, atPDFPoint: pdfPoint)
        }
        guard let word = page.selectionForWord(at: pdfPoint) else { return nil }
        return makeNativeSelection(word, on: page)
    }

    func dragSelection(
        in document: PDFPageTextDocument?,
        page: PDFPage,
        from startPDFPoint: CGPoint,
        to endPDFPoint: CGPoint
    ) -> PDFUnifiedTextSelection? {
        if let document, !document.tokens.isEmpty {
            return engine.dragSelection(in: document, page: page, fromPDFPoint: startPDFPoint, toPDFPoint: endPDFPoint)
        }

        let ordered = PDFSelectionOrder.ordered(
            startPDFPoint, endPDFPoint, page: page, pageSize: pageSize, extraRotation: extraRotation
        )
        guard let native = page.selection(from: ordered.start, to: ordered.end) else { return nil }
        return makeNativeSelection(native, on: page, startOverride: ordered.start, endOverride: ordered.end)
    }

    func handleSelection(
        in document: PDFPageTextDocument?,
        page: PDFPage,
        current: PDFUnifiedTextSelection,
        dragging handle: PDFSelectionHandleKind,
        to pdfPoint: CGPoint
    ) -> (selection: PDFUnifiedTextSelection, activeHandle: PDFSelectionHandleKind)? {
        if let document, !document.tokens.isEmpty, let currentRange = current.tokenRange {
            let start = handle == .start ? pdfPoint : current.startPDFPoint
            let end = handle == .end ? pdfPoint : current.endPDFPoint
            guard let selection = engine.handleSelection(
                in: document, page: page, startPDFPoint: start, endPDFPoint: end
            ), let range = selection.tokenRange else { return nil }
            // 起点越过原终点时交换手柄；相邻字的共享边界由引擎决定归属。
            let crossed = handle == .start ? range.upperBound > currentRange.upperBound
                                            : range.lowerBound < currentRange.lowerBound
            return (selection, crossed ? (handle == .start ? .end : .start) : handle)
        }

        let updated = PDFSelectionHandleLogic.updatedAnchors(
            start: current.startPDFPoint,
            end: current.endPDFPoint,
            dragging: handle,
            to: pdfPoint,
            page: page,
            pageSize: pageSize,
            extraRotation: extraRotation
        )
        guard let native = page.selection(from: updated.start, to: updated.end),
              let unified = makeNativeSelection(
                native, on: page, startOverride: updated.start, endOverride: updated.end
              ) else {
            return nil
        }
        return (unified, updated.activeHandle)
    }

    /// 长按选词后直接拖动扩选：保留初始单词并向目标点方向延伸。
    func extendedSelection(
        in document: PDFPageTextDocument?,
        page: PDFPage,
        from initialWord: PDFUnifiedTextSelection,
        to currentPDFPoint: CGPoint
    ) -> PDFUnifiedTextSelection? {
        if let document, let range = initialWord.tokenRange, document.tokens.indices.contains(range.lowerBound) {
            let rect = document.tokens[range.lowerBound].pdfRect
            return engine.dragSelection(
                in: document, page: page, fromPDFPoint: CGPoint(x: rect.midX, y: rect.midY),
                toPDFPoint: currentPDFPoint
            ) ?? initialWord
        }

        let wordBounds = initialWord.linePDFRects.reduce(CGRect.null) { $0.union($1) }
        guard !wordBounds.isNull, !wordBounds.isEmpty else { return initialWord }
        let range = PDFSelectionDragLogic.extensionRange(
            wordBounds: wordBounds,
            to: currentPDFPoint,
            page: page,
            pageSize: pageSize,
            extraRotation: extraRotation
        )
        guard let native = page.selection(from: range.start, to: range.end) else { return initialWord }
        return makeNativeSelection(native, on: page, startOverride: range.start, endOverride: range.end) ?? initialWord
    }

    private func makeNativeSelection(
        _ selection: PDFSelection,
        on page: PDFPage,
        startOverride: CGPoint? = nil,
        endOverride: CGPoint? = nil
    ) -> PDFUnifiedTextSelection? {
        guard let rawText = selection.string,
              !rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        let lineRects = selection.selectionsByLine().compactMap { line -> CGRect? in
            let rect = line.bounds(for: page)
            return rect.width > 0.2 && rect.height > 0.2 ? rect : nil
        }
        guard let firstRect = lineRects.first, let lastRect = lineRects.last else { return nil }
        let start = startOverride ?? PDFSelectionDragLogic.wordRange(
            in: firstRect, page: page, pageSize: pageSize, extraRotation: extraRotation
        ).start
        let end = endOverride ?? PDFSelectionDragLogic.wordRange(
            in: lastRect, page: page, pageSize: pageSize, extraRotation: extraRotation
        ).end
        return PDFUnifiedTextSelection(
            text: rawText,
            linePDFRects: lineRects,
            startPDFPoint: start,
            endPDFPoint: end,
            tokenRange: nil,
            source: .native
        )
    }
}

// MARK: - 选择层

/// PDF 文字选择层：覆盖在活跃 PDF 页上方，支持拖动选字、单击选词、长按划选、起止手柄与快捷 AI 操作。
///
/// 坐标转换与 `PDFPageRenderer.draw` 完全一致：两者都使用
/// `CGPDFPage.getDrawingTransform(.cropBox, ...)` 把 PDF 页面映射到页面矩形，
/// 再把 PDF 的 Y 轴向上坐标系翻转为 SwiftUI / UIKit 的 Y 轴向下坐标系。
struct PDFTextSelectionView: View {
    let page: PDFPage
    let pageSize: CGSize
    /// 页面旋转角度（0/90/180/270），与 PDF 渲染保持一致。
    var extraRotation: Int = 0
    /// 直接拖选（`A|`）或手指长按划选（画笔/阅读模式常驻）。
    var interactionMode: PDFTextSelectionInteractionMode = .directDrag
    /// 当前视口缩放倍率，用于对悬浮操作条 / 手柄做反缩放。
    var viewportZoom: CGFloat = 1
    /// 页面坐标中的可见视口，用于钳制悬浮操作条，避免高倍率下飞出屏幕。
    var visibleRegion: CGRect? = nil
    /// 长按模式下需要避让的交互区域（如 PDF 内链），页面坐标。
    var interactiveExclusionRects: [CGRect] = []
    /// 选区激活状态变化回调：`EditorView` 据此让 `UIScrollView` 礼让单指手势。
    var onSelectionActiveChanged: ((Bool) -> Void)? = nil
    /// `A|` 模式下轻点已有蓝色虚线批注时的优先分流回调；返回 `true` 表示已命中并消费该轻点。
    var onTapMarginAnnotation: ((CGPoint) -> Bool)? = nil
    /// 划词翻译 / 解释 / 问 AI 快捷动作；为 nil 时保持旧版仅复制行为。
    var onAIAction: ((AIQuickAction, String) -> Void)? = nil
    /// 富选区回调：触发 AI 动作时在清除选区前回传 `linePDFRects` 与文本来源，供 #177/#178 绑定页边锚点。
    var onAIActionWithPayload: ((AIQuickAction, PDFTextSelectionPayload) -> Void)? = nil
    /// 可选：已解析好的统一页面文本模型（原生 / OCR / 混合页）。
    var pageTextDocument: PDFPageTextDocument? = nil
    var selectionEngine: any PDFUnifiedSelectionEngine = DefaultPDFUnifiedSelectionEngine()

    @Environment(\.colorScheme) private var colorScheme
    @State private var unifiedSelection: PDFUnifiedTextSelection?
    @State private var longPressWordSelection: PDFUnifiedTextSelection?
    @State private var draggingHandle: PDFSelectionHandleKind?
    @State private var directDragStart: CGPoint?
    @State private var measuredActionBarSize: CGSize?
    @State private var showingCopied = false
    @State private var hideToastTask: Task<Void, Never>?

    private static let dragThreshold: CGFloat = 4
    private static let selectionSpace = "pdfTextSelectionSpace"

    private var interaction: PDFSelectionInteraction {
        PDFSelectionInteraction(pageSize: pageSize, extraRotation: extraRotation, engine: selectionEngine)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            PDFTextSelectionGestureSurface(
                interactionMode: interactionMode,
                hasActiveSelection: unifiedSelection != nil,
                exclusionRects: gestureExclusionRects,
                onLongPressBegan: { point in handleLongPressBegan(at: point) },
                onLongPressMoved: { point in handleLongPressMoved(to: point) },
                onDirectDragBegan: { point in directDragStart = point },
                onDirectDragMoved: { start, point in handleDirectDragMoved(from: start, to: point) },
                onDirectDragEnded: { start, point, moved in
                    handleDirectDragEnded(from: start, to: point, moved: moved)
                },
                onTap: { point in handleTap(at: point) },
                onTapOutsideSelection: { point in clearSelectionIfTapOutside(at: point) }
            )
            .frame(width: pageSize.width, height: pageSize.height)

            ForEach(highlightRects.indices, id: \.self) { index in
                let rect = paddedHighlightRect(highlightRects[index])
                let cornerRadius = min(5, max(3, rect.height * 0.22))
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color.accentColor.opacity(colorScheme == .dark ? 0.30 : 0.20))
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(
                                Color.accentColor.opacity(colorScheme == .dark ? 0.22 : 0.14),
                                lineWidth: 0.5
                            )
                    )
                    .frame(width: rect.width, height: rect.height)
                    .offset(x: rect.minX, y: rect.minY)
                    .allowsHitTesting(false)
            }
            .animation(.easeOut(duration: 0.14), value: highlightRects)

            if let centers = selectionHandleCenters {
                selectionHandle(centers.start, kind: .start)
                    .zIndex(5)
                selectionHandle(centers.end, kind: .end)
                    .zIndex(5)
            }

            if showingCopied {
                let toastCenter = PDFSelectionOverlayLayout.copiedToastPosition(
                    pageSize: pageSize,
                    visibleRegion: visibleRegion,
                    zoom: viewportZoom
                )
                Text("\(Image(systemName: "checkmark")) 已复制")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(
                        Capsule()
                            .fill(Color.black.opacity(colorScheme == .dark ? 0.84 : 0.78))
                            .overlay(Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 0.5))
                    )
                    .shadow(color: .black.opacity(0.22), radius: 8, y: 3)
                    .scaleEffect(PDFSelectionOverlayLayout.actionBarScale(for: viewportZoom))
                    .position(x: toastCenter.x, y: toastCenter.y)
                    .transition(.scale(scale: 0.92).combined(with: .opacity))
                    .accessibilityIdentifier("pdfText.copiedToast")
                    .accessibilityLabel("已复制")
                    // UI 测试无法跨进程读取剪贴板；这里由应用进程回读，供测试断言。
                    .accessibilityValue(UIPasteboard.general.string ?? "")
                    .allowsHitTesting(false)
                    .zIndex(25)
            }
        }
        .coordinateSpace(name: Self.selectionSpace)
        .frame(width: pageSize.width, height: pageSize.height, alignment: .topLeading)
        .overlay(alignment: .topLeading) {
            if let center = actionBarCenter {
                actionBar
                    .fixedSize()
                    .background(
                        GeometryReader { proxy in
                            Color.clear
                                .onAppear { updateMeasuredActionBarSize(proxy.size) }
                                .onChange(of: proxy.size) { _, newSize in
                                    updateMeasuredActionBarSize(newSize)
                                }
                        }
                    )
                    .scaleEffect(PDFSelectionOverlayLayout.actionBarScale(for: viewportZoom))
                    .position(x: center.x, y: center.y)
                    .transition(.asymmetric(
                        insertion: .scale(scale: 0.92).combined(with: .opacity),
                        removal: .scale(scale: 0.94).combined(with: .opacity)
                    ))
                    .zIndex(20)
            }
        }
        .animation(.spring(response: 0.26, dampingFraction: 0.82), value: actionBarCenter != nil)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pdfText.layer")
        .onChange(of: interactionMode) { _, _ in clearSelection() }
        .onDisappear {
            hideToastTask?.cancel()
            if unifiedSelection != nil {
                onSelectionActiveChanged?(false)
            }
        }
    }

    // MARK: 操作条

    private var hasAIActionHandler: Bool {
        onAIActionWithPayload != nil || onAIAction != nil
    }

    private var estimatedActionBarSize: CGSize {
        CGSize(width: hasAIActionHandler ? 336 : 132, height: 40)
    }

    private var resolvedActionBarSize: CGSize {
        if let measured = measuredActionBarSize, measured.width > 10, measured.height > 10 {
            return measured
        }
        return estimatedActionBarSize
    }

    private func updateMeasuredActionBarSize(_ size: CGSize) {
        guard size.width > 10, size.height > 10 else { return }
        if let current = measuredActionBarSize,
           abs(current.width - size.width) < 0.5,
           abs(current.height - size.height) < 0.5 {
            return
        }
        measuredActionBarSize = size
    }

    private var actionBarCenter: CGPoint? {
        guard let rect = visibleSelectionRect else { return nil }
        return PDFSelectionOverlayLayout.actionBarPosition(
            selectionRect: rect,
            pageSize: pageSize,
            visibleRegion: visibleRegion,
            zoom: viewportZoom,
            barSize: resolvedActionBarSize,
            lineRects: highlightRects,
            extraRotation: extraRotation
        )
    }

    private var actionBar: some View {
        PDFSelectionFloatingBarView(
            showsAIActions: hasAIActionHandler,
            isCopied: showingCopied,
            onAIAction: { action in
                triggerAIAction(action)
            },
            onCopy: {
                copySelection()
            },
            onClear: {
                clearSelection()
            }
        )
    }

    private func triggerAIAction(_ action: AIQuickAction) {
        guard let unifiedSelection,
              let payload = Self.makeSelectionPayload(from: unifiedSelection) else { return }
        // 立即交还命中区域，避免退场中的操作条挡住紧接着轻点的批注虚线。
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) { clearSelection() }
        if let onAIActionWithPayload {
            onAIActionWithPayload(action, payload)
        } else if let onAIAction {
            onAIAction(action, payload.text)
        }
    }

    /// 从统一选区模型（原生 / OCR / 混合）构造富选区负载。
    static func makeSelectionPayload(from unified: PDFUnifiedTextSelection) -> PDFTextSelectionPayload? {
        let text = unified.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let validRects = unified.linePDFRects.filter {
            !$0.isNull && !$0.isEmpty && $0.width > 0.1 && $0.height > 0.1
        }
        return PDFTextSelectionPayload(text: text, linePDFRects: validRects, source: unified.source)
    }

    /// 从 `PDFSelection` 构造携带原始未旋转 PDF 行矩形与文本来源的富选区负载。
    static func makeSelectionPayload(
        selection: PDFSelection,
        page: PDFPage,
        source: PDFPageTextSource = .native
    ) -> PDFTextSelectionPayload? {
        guard let text = selection.string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else {
            return nil
        }
        var lineRects = selection.selectionsByLine().compactMap { line -> CGRect? in
            let rect = line.bounds(for: page)
            guard !rect.isNull, !rect.isEmpty, rect.width > 0.1, rect.height > 0.1 else {
                return nil
            }
            return rect
        }
        if lineRects.isEmpty {
            let fallback = selection.bounds(for: page)
            if !fallback.isNull, !fallback.isEmpty, fallback.width > 0.1, fallback.height > 0.1 {
                lineRects = [fallback]
            }
        }
        return PDFTextSelectionPayload(text: text, linePDFRects: lineRects, source: source)
    }

    /// 分发划词 AI 动作：优先走富选区回调 `onAIActionWithPayload`，为空时兼容回退旧版 `onAIAction`。
    @discardableResult
    static func dispatchAIAction(
        _ action: AIQuickAction,
        selection: PDFSelection,
        page: PDFPage,
        source: PDFPageTextSource = .native,
        onAIActionWithPayload: ((AIQuickAction, PDFTextSelectionPayload) -> Void)?,
        onAIAction: ((AIQuickAction, String) -> Void)?
    ) -> Bool {
        guard let payload = makeSelectionPayload(selection: selection, page: page, source: source) else {
            return false
        }
        if let onAIActionWithPayload {
            onAIActionWithPayload(action, payload)
            return true
        }
        if let onAIAction {
            onAIAction(action, payload.text)
            return true
        }
        return false
    }

    private func paddedHighlightRect(_ rect: CGRect) -> CGRect {
        let scale = PDFSelectionOverlayLayout.actionBarScale(for: viewportZoom)
        let expanded = rect.insetBy(dx: -1.0 * scale, dy: -1.5 * scale)
        let pageBounds = CGRect(origin: .zero, size: pageSize)
        let clamped = expanded.intersection(pageBounds)
        return clamped.isNull || clamped.isEmpty ? rect : clamped
    }

    // MARK: 起止手柄

    private var selectionHandleCenters: (start: CGPoint, end: CGPoint)? {
        guard selectedText != nil else { return nil }
        return PDFSelectionOverlayLayout.handleCenters(for: highlightRects, extraRotation: extraRotation)
    }

    private func selectionHandle(_ center: CGPoint, kind: PDFSelectionHandleKind) -> some View {
        let scale = PDFSelectionOverlayLayout.actionBarScale(for: viewportZoom)
        let diameter = PDFSelectionOverlayLayout.handleDiameter * scale
        let stemWidth = max(1.0, 2.2 * scale)
        let stemHeight = PDFSelectionOverlayLayout.handleStemHeight * scale
        let strokeWidth = max(1.0, 1.75 * scale)
        return VStack(spacing: 0) {
            if kind == .end {
                handleStem(width: stemWidth, height: stemHeight)
            }
            Circle()
                .fill(Color.accentColor)
                .overlay(
                    Circle()
                        .strokeBorder(Color.white.opacity(0.95), lineWidth: strokeWidth)
                )
                .frame(width: diameter, height: diameter)
                .shadow(color: .black.opacity(0.28), radius: max(1.0, 2.5 * scale), y: max(0.5, 1.0 * scale))
            if kind == .start {
                handleStem(width: stemWidth, height: stemHeight)
            }
        }
        .rotationEffect(.degrees(Double(((extraRotation % 360) + 360) % 360)))
        .frame(width: PDFSelectionOverlayLayout.handleTouchSize(for: viewportZoom),
               height: PDFSelectionOverlayLayout.handleTouchSize(for: viewportZoom))
        .contentShape(Rectangle())
        .position(x: center.x, y: center.y)
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.selectionSpace))
                .onChanged { value in
                    updateSelectionHandle(kind, to: value.location)
                }
                .onEnded { _ in
                    draggingHandle = nil
                }
        )
        .accessibilityIdentifier(kind == .start ? "pdfText.handle.start" : "pdfText.handle.end")
        .accessibilityLabel(kind == .start ? "选区起始手柄" : "选区结束手柄")
    }

    private func handleStem(width: CGFloat, height: CGFloat) -> some View {
        Capsule()
            .fill(Color.accentColor)
            .frame(width: width, height: height)
    }

    // MARK: 选择状态

    private var selectedText: String? {
        guard let raw = unifiedSelection?.text,
              !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var highlightRects: [CGRect] {
        guard let unifiedSelection else { return [] }
        return unifiedSelection.linePDFRects.compactMap { pdfRect in
            let rect = Self.pdfRectToViewRect(pdfRect, page: page,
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

    /// 长按识别器需要避让的区域：PDF 内链、悬浮操作条和手柄自身。
    private var gestureExclusionRects: [CGRect] {
        var rects = interactiveExclusionRects
        if let center = actionBarCenter {
            let size = PDFSelectionOverlayLayout.actionBarVisualSize(
                barSize: resolvedActionBarSize, zoom: viewportZoom
            )
            rects.append(CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2,
                                width: size.width, height: size.height).insetBy(dx: -12, dy: -8))
        }
        if let centers = selectionHandleCenters {
            let radius = PDFSelectionOverlayLayout.handleTouchSize(for: viewportZoom) / 2 + 4
            for center in [centers.start, centers.end] {
                rects.append(CGRect(x: center.x - radius, y: center.y - radius,
                                    width: radius * 2, height: radius * 2))
            }
        }
        return rects
    }

    // MARK: 手势处理

    /// 长按命中文字时激活选区并返回 true；空白处返回 false，让滚动/链接继续响应。
    private func handleLongPressBegan(at viewPoint: CGPoint) -> Bool {
        let pdfPoint = Self.viewPointToPDFPoint(viewPoint, page: page, pageSize: pageSize,
                                                extraRotation: extraRotation)
        guard let word = interaction.wordSelection(
            in: pageTextDocument, page: page, at: pdfPoint
        ),
              !word.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }
        unifiedSelection = word
        longPressWordSelection = word
        draggingHandle = nil
        directDragStart = nil
        notifySelectionActive(true)
        return true
    }

    /// 长按激活后不松手继续拖动，实时把选区扩选到手指位置，同时保留最初选中的整词。
    private func handleLongPressMoved(to viewPoint: CGPoint) {
        guard let initialWord = longPressWordSelection else { return }
        let current = Self.viewPointToPDFPoint(viewPoint, page: page, pageSize: pageSize,
                                               extraRotation: extraRotation)
        unifiedSelection = interaction.extendedSelection(
            in: pageTextDocument, page: page, from: initialWord, to: current
        )
        notifySelectionActive(unifiedSelection != nil)
    }

    private func handleDirectDragMoved(from start: CGPoint, to point: CGPoint) {
        guard hypot(point.x - start.x, point.y - start.y) > Self.dragThreshold else { return }
        let fromPDF = Self.viewPointToPDFPoint(start, page: page, pageSize: pageSize,
                                               extraRotation: extraRotation)
        let toPDF = Self.viewPointToPDFPoint(point, page: page, pageSize: pageSize,
                                             extraRotation: extraRotation)
        longPressWordSelection = nil
        unifiedSelection = interaction.dragSelection(
            in: pageTextDocument, page: page, from: fromPDF, to: toPDF
        )
        notifySelectionActive(unifiedSelection != nil)
    }

    private func handleDirectDragEnded(from start: CGPoint, to point: CGPoint, moved: Bool) {
        defer { directDragStart = nil }
        if moved {
            handleDirectDragMoved(from: start, to: point)
        } else {
            handleTap(at: point)
        }
    }

    private func handleTap(at viewPoint: CGPoint) {
        let hitActiveSelection = unifiedSelection != nil
            && highlightRects.contains { $0.insetBy(dx: -10, dy: -10).contains(viewPoint) }
        if !hitActiveSelection, let onTapMarginAnnotation, onTapMarginAnnotation(viewPoint) {
            clearSelection()
            return
        }
        selectWord(at: viewPoint)
    }

    private func selectWord(at viewPoint: CGPoint) {
        let pdfPoint = Self.viewPointToPDFPoint(viewPoint, page: page, pageSize: pageSize,
                                                extraRotation: extraRotation)
        guard let word = interaction.wordSelection(
            in: pageTextDocument, page: page, at: pdfPoint
        ),
              !word.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            clearSelection()
            return
        }
        unifiedSelection = word
        longPressWordSelection = nil
        draggingHandle = nil
        notifySelectionActive(true)
    }

    private func updateSelectionHandle(_ kind: PDFSelectionHandleKind, to viewPoint: CGPoint) {
        guard let current = unifiedSelection else { return }
        let pdfPoint = Self.viewPointToPDFPoint(viewPoint, page: page, pageSize: pageSize,
                                                extraRotation: extraRotation)
        let active = draggingHandle ?? kind
        if let updated = interaction.handleSelection(
            in: pageTextDocument, page: page, current: current, dragging: active, to: pdfPoint
        ) {
            unifiedSelection = updated.selection
            draggingHandle = updated.activeHandle
            longPressWordSelection = nil
            notifySelectionActive(true)
        }
    }

    private func clearSelectionIfTapOutside(at viewPoint: CGPoint) {
        guard unifiedSelection != nil else { return }
        let hitText = highlightRects.contains { $0.insetBy(dx: -10, dy: -10).contains(viewPoint) }
        guard !hitText else { return }
        clearSelection()
    }

    private func notifySelectionActive(_ active: Bool) {
        onSelectionActiveChanged?(active)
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
        let hadSelection = unifiedSelection != nil
        unifiedSelection = nil
        longPressWordSelection = nil
        draggingHandle = nil
        directDragStart = nil
        hideToastTask?.cancel()
        showingCopied = false
        if hadSelection {
            onSelectionActiveChanged?(false)
        }
    }

    // MARK: 坐标转换

    /// 与 `PDFPageRenderer.draw` 共用满幅等比映射，支持大于原始 PDF 点尺寸时无损放大。
    static func drawingTransform(for page: PDFPage, pageSize: CGSize,
                                 extraRotation: Int = 0) -> CGAffineTransform? {
        PDFPageRenderer.drawingTransform(
            for: page,
            in: CGRect(origin: .zero, size: pageSize),
            extraRotation: extraRotation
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

    /// PDF 页面坐标（左下原点、Y 向上）→ SwiftUI 视图坐标（左上原点、Y 向下）。
    static func pdfPointToViewPoint(_ point: CGPoint, page: PDFPage, pageSize: CGSize,
                                    extraRotation: Int = 0) -> CGPoint {
        guard pageSize.width > 0, pageSize.height > 0 else { return .zero }
        guard let transform = drawingTransform(for: page, pageSize: pageSize,
                                               extraRotation: extraRotation) else {
            return CGPoint(x: point.x, y: pageSize.height - point.y)
        }
        let flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: pageSize.height)
        return point.applying(transform.concatenating(flip))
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

// MARK: - UIKit 手势层

/// 用 UIKit 手势取代 SwiftUI `DragGesture`：在 `UIScrollView` 缩放容器内也不会被
/// `panGestureRecognizer` 抢占或取消。
///
/// - `.directDrag`：自定义拖拽识别器（手指 / Pencil / 指示器）记录真实落点后
///   跨行拖选，轻点选词；覆盖层自身参与命中测试，`A|` 模式下页面手势由它接管。
/// - `.longPressToSelect`：覆盖层 `hitTest` 永远返回 nil（Apple Pencil、链接、滚动
///   始终透传），仅在宿主的视图上挂载只接受手指的长按识别器；0.30s 长按命中文字后
///   才激活选区，并随后续拖动实时扩选。
private struct PDFTextSelectionGestureSurface: UIViewRepresentable {
    let interactionMode: PDFTextSelectionInteractionMode
    let hasActiveSelection: Bool
    let exclusionRects: [CGRect]
    let onLongPressBegan: (CGPoint) -> Bool
    let onLongPressMoved: (CGPoint) -> Void
    let onDirectDragBegan: (CGPoint) -> Void
    let onDirectDragMoved: (CGPoint, CGPoint) -> Void
    let onDirectDragEnded: (CGPoint, CGPoint, Bool) -> Void
    let onTap: (CGPoint) -> Void
    let onTapOutsideSelection: (CGPoint) -> Void

    func makeUIView(context: Context) -> PDFTextSelectionGestureView {
        let view = PDFTextSelectionGestureView()
        apply(to: view)
        return view
    }

    func updateUIView(_ view: PDFTextSelectionGestureView, context: Context) {
        apply(to: view)
    }

    private func apply(to view: PDFTextSelectionGestureView) {
        view.interactionMode = interactionMode
        view.hasActiveSelection = hasActiveSelection
        view.exclusionRects = exclusionRects
        view.onLongPressBegan = onLongPressBegan
        view.onLongPressMoved = onLongPressMoved
        view.onDirectDragBegan = onDirectDragBegan
        view.onDirectDragMoved = onDirectDragMoved
        view.onDirectDragEnded = onDirectDragEnded
        view.onTap = onTap
        view.onTapOutsideSelection = onTapOutsideSelection
        view.refreshRecognizers()
    }
}

@MainActor
enum PDFPassiveSelectionPolicy {
    static func acceptsTouch(in view: UIView?) -> Bool {
        var candidate = view
        while let current = candidate {
            if current is FloatingMarginInteractionHost { return false }
            candidate = current.superview
        }
        return true
    }
}

private final class PDFTextSelectionGestureView: UIView, UIGestureRecognizerDelegate {
    var interactionMode: PDFTextSelectionInteractionMode = .directDrag {
        didSet {
            if interactionMode != oldValue { refreshRecognizers() }
        }
    }
    var hasActiveSelection = false {
        didSet {
            if hasActiveSelection != oldValue { refreshRecognizers() }
        }
    }
    var exclusionRects: [CGRect] = []
    var onLongPressBegan: ((CGPoint) -> Bool)?
    var onLongPressMoved: ((CGPoint) -> Void)?
    var onDirectDragBegan: ((CGPoint) -> Void)?
    var onDirectDragMoved: ((CGPoint, CGPoint) -> Void)?
    var onDirectDragEnded: ((CGPoint, CGPoint, Bool) -> Void)?
    var onTap: ((CGPoint) -> Void)?
    var onTapOutsideSelection: ((CGPoint) -> Void)?

    private static let pointerTouchTypes: [NSNumber] = [
        NSNumber(value: UITouch.TouchType.direct.rawValue),
        NSNumber(value: UITouch.TouchType.pencil.rawValue),
        NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)
    ]
    private static let fingerTouchTypes: [NSNumber] = [
        NSNumber(value: UITouch.TouchType.direct.rawValue)
    ]

    private lazy var dragRecognizer = PDFTextSelectionDragRecognizer(target: nil, action: nil)
    private lazy var outsideTapRecognizer = UITapGestureRecognizer(
        target: self, action: #selector(handleOutsideTap(_:))
    )

    private weak var secondaryGestureHost: UIView?
    private var directDragStart: CGPoint?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = true
        isAccessibilityElement = false

        dragRecognizer.coordinateView = self
        dragRecognizer.onDirectDragBegan = { [weak self] point in
            guard let self else { return }
            self.directDragStart = point
            self.onDirectDragBegan?(point)
        }
        dragRecognizer.onMoved = { [weak self] point in
            guard let self else { return }
            if let start = self.directDragStart {
                self.onDirectDragMoved?(start, point)
            } else {
                self.onLongPressMoved?(point)
            }
        }
        dragRecognizer.onEnded = { [weak self] point, moved in
            guard let self else { return }
            if let start = self.directDragStart {
                self.directDragStart = nil
                self.onDirectDragEnded?(start, point, moved)
            } else if !moved, self.interactionMode == .directDrag {
                self.onTap?(point)
            }
        }
        dragRecognizer.onCancelled = { [weak self] in
            self?.directDragStart = nil
        }
        dragRecognizer.shouldReceiveAt = { [weak self] point in
            guard let self, self.window != nil, !self.isHidden, self.alpha > 0.01 else { return false }
            return self.bounds.contains(point)
                && self.isPointVisibleInClippedAncestors(point)
                && !self.exclusionRects.contains { $0.contains(point) }
        }
        dragRecognizer.shouldStartLongPress = { [weak self] point in
            self?.onLongPressBegan?(point) ?? false
        }

        dragRecognizer.delegate = self
        outsideTapRecognizer.delegate = self
        outsideTapRecognizer.allowedTouchTypes = Self.fingerTouchTypes
        outsideTapRecognizer.cancelsTouchesInView = false
    }

    required init?(coder: NSCoder) { nil }

    // Reject before touchesBegan arms the 300 ms timer, even if the finger later leaves the card.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        interactionMode == .directDrag || PDFPassiveSelectionPolicy.acceptsTouch(in: touch.view)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        refreshRecognizers()
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        if newWindow == nil {
            detachSecondaryRecognizers(clearingDirectDrag: true)
            if dragRecognizer.view === self {
                removeGestureRecognizer(dragRecognizer)
            }
        }
        super.willMove(toWindow: newWindow)
    }

    private func isPointVisibleInClippedAncestors(_ localPoint: CGPoint) -> Bool {
        var ancestor = superview
        while let container = ancestor {
            if container.clipsToBounds {
                let pointInContainer = convert(localPoint, to: container)
                if !container.bounds.contains(pointInContainer) { return false }
            }
            ancestor = container.superview
        }
        return true
    }

    /// 被动长按模式下永不让透明覆盖层参与命中测试：Pencil / 链接 / 滚动全部透传；
    /// 直接拖选模式下也必须对悬浮操作条与起止手柄区域透传，避免遮挡「翻译 / 解释 / 问 AI / 复制」按钮与手柄拖动。
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard interactionMode == .directDrag,
              isUserInteractionEnabled, !isHidden, alpha > 0.01,
              self.point(inside: point, with: event) else {
            return nil
        }
        if exclusionRects.contains(where: { $0.contains(point) }) {
            return nil
        }
        if let touch = event?.allTouches?.first {
            switch touch.type {
            case .direct, .pencil, .indirectPointer:
                return self
            default:
                return nil
            }
        }
        return self
    }

    func refreshRecognizers() {
        switch interactionMode {
        case .directDrag:
            detachSecondaryRecognizers(clearingDirectDrag: false)
            dragRecognizer.mode = .directDrag
            dragRecognizer.allowedTouchTypes = Self.pointerTouchTypes
            dragRecognizer.cancelsTouchesInView = true
            if dragRecognizer.view == nil { addGestureRecognizer(dragRecognizer) }
        case .longPressToSelect:
            if dragRecognizer.view === self {
                removeGestureRecognizer(dragRecognizer)
                directDragStart = nil
            }
            dragRecognizer.mode = .longPressToSelect
            dragRecognizer.allowedTouchTypes = Self.fingerTouchTypes
            dragRecognizer.cancelsTouchesInView = false
            attachSecondaryRecognizers()
        }
    }

    private func attachSecondaryRecognizers() {
        guard let host = window ?? superview else { return }
        if secondaryGestureHost !== host {
            detachSecondaryRecognizers(clearingDirectDrag: true)
            secondaryGestureHost = host
        }
        if dragRecognizer.view == nil {
            host.addGestureRecognizer(dragRecognizer)
        }
        dragRecognizer.isEnabled = true
        if outsideTapRecognizer.view == nil {
            host.addGestureRecognizer(outsideTapRecognizer)
        }
        outsideTapRecognizer.isEnabled = hasActiveSelection
    }

    private func detachSecondaryRecognizers(clearingDirectDrag: Bool) {
        // 直接拖选时识别器挂在自身视图上，不能因为 SwiftUI 状态刷新而移除进行中的手势或清空起点。
        if dragRecognizer.view !== self {
            dragRecognizer.view?.removeGestureRecognizer(dragRecognizer)
        }
        outsideTapRecognizer.view?.removeGestureRecognizer(outsideTapRecognizer)
        secondaryGestureHost = nil
        if clearingDirectDrag {
            directDragStart = nil
        }
    }

    @objc private func handleOutsideTap(_ gesture: UITapGestureRecognizer) {
        guard hasActiveSelection else { return }
        onTapOutsideSelection?(gesture.location(in: self))
    }
}

/// 同时服务「直接拖选」与「手指长按划选」的自定义识别器。
///
/// `UIPanGestureRecognizer` 在 `.began` 时 `translation` 可能为 0（真机 / 新版 iOS），
/// 会丢掉手势起点前面的字符；这里在 `touchesBegan` 记录真实落点，保证选区从用户
/// 真正按下的位置开始。
private final class PDFTextSelectionDragRecognizer: UIGestureRecognizer {
    enum Mode {
        case directDrag
        case longPressToSelect
    }

    weak var coordinateView: UIView?
    var mode: Mode = .directDrag
    var dragThreshold: CGFloat = 4
    var longPressDuration: TimeInterval = 0.30
    var allowableMovement: CGFloat = 12
    var shouldReceiveAt: ((CGPoint) -> Bool)?
    var shouldStartLongPress: ((CGPoint) -> Bool)?
    var onDirectDragBegan: ((CGPoint) -> Void)?
    var onMoved: ((CGPoint) -> Void)?
    var onEnded: ((CGPoint, Bool) -> Void)?
    var onCancelled: (() -> Void)?

    private var startPoint: CGPoint = .zero
    private var lastPoint: CGPoint = .zero
    private var trackedTouch: UITouch?
    private var isRecognizing = false
    private var longPressTimer: Timer?

    private func location(of touch: UITouch) -> CGPoint {
        touch.location(in: coordinateView ?? view)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if trackedTouch != nil {
            // 第二根手指落下：放弃识别，把双指缩放/滚动交还给 UIScrollView。
            if !isRecognizing { abandon() }
            return
        }
        guard state == .possible, let touch = touches.first else { return }
        let point = location(of: touch)
        if let shouldReceiveAt, !shouldReceiveAt(point) {
            state = .failed
            return
        }
        if let count = event.allTouches?.count, count > 1 {
            state = .failed
            return
        }
        trackedTouch = touch
        startPoint = point
        lastPoint = point
        isRecognizing = false
        if mode == .longPressToSelect { scheduleLongPressTimer() }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = trackedTouch, touches.contains(touch) else { return }
        let point = location(of: touch)
        lastPoint = point
        if isRecognizing {
            if state == .began { state = .changed }
            onMoved?(point)
            return
        }
        let distance = hypot(point.x - startPoint.x, point.y - startPoint.y)
        switch mode {
        case .directDrag:
            if distance > dragThreshold { activateDirectDrag() }
        case .longPressToSelect:
            if distance > allowableMovement { abandon() }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = trackedTouch, touches.contains(touch) else { return }
        lastPoint = location(of: touch)
        cancelLongPressTimer()
        if isRecognizing {
            let moved = hypot(lastPoint.x - startPoint.x, lastPoint.y - startPoint.y) > dragThreshold
            onEnded?(lastPoint, moved)
            state = .ended
        } else if mode == .directDrag {
            // 轻点：上报一次未移动的结束事件，由上层选中该位置的单词。
            state = .began
            isRecognizing = true
            onDirectDragBegan?(startPoint)
            onEnded?(startPoint, false)
            state = .ended
        } else {
            state = .failed
        }
        trackedTouch = nil
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        cancelLongPressTimer()
        if isRecognizing {
            onCancelled?()
            state = .cancelled
        } else {
            state = .failed
        }
        trackedTouch = nil
    }

    override func reset() {
        cancelLongPressTimer()
        trackedTouch = nil
        isRecognizing = false
        super.reset()
    }

    private func activateDirectDrag() {
        guard state == .possible else { return }
        cancelLongPressTimer()
        isRecognizing = true
        state = .began
        onDirectDragBegan?(startPoint)
        onMoved?(lastPoint)
    }

    private func scheduleLongPressTimer() {
        cancelLongPressTimer()
        let timer = Timer(timeInterval: longPressDuration, repeats: false) { [weak self] _ in
            self?.fireLongPress()
        }
        RunLoop.main.add(timer, forMode: .common)
        longPressTimer = timer
    }

    private func fireLongPress() {
        longPressTimer = nil
        guard state == .possible, mode == .longPressToSelect, trackedTouch != nil else { return }
        guard shouldStartLongPress?(startPoint) ?? false else {
            // 没有命中 PDF 文字：长按失效，滚动 / 链接继续响应。
            state = .failed
            return
        }
        isRecognizing = true
        state = .began
    }

    private func abandon() {
        cancelLongPressTimer()
        trackedTouch = nil
        state = .failed
    }

    private func cancelLongPressTimer() {
        longPressTimer?.invalidate()
        longPressTimer = nil
    }
}
