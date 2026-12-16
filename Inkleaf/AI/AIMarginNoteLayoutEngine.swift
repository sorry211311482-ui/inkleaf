import PDFKit

/// 所有输出均在页面坐标系内。页面的滚动缩放由外层视口处理，高亮不再乘 zoom。
enum AIMarginNoteLayoutEngine {
    static func computeLayouts(
        notes: [AIMarginNote],
        expandedNoteID: UUID?,
        pdfPage: PDFPage?,
        pageSize: CGSize,
        extraRotation: Int,
        viewportZoom: CGFloat,
        visibleRegion: CGRect?,
        pillVisualSize: CGSize,
        cardVisualSize: CGSize
    ) -> [AIMarginNoteVisualLayout] {
        guard !notes.isEmpty, pageSize.width.isFinite, pageSize.height.isFinite,
              pageSize.width > 0, pageSize.height > 0 else { return [] }
        let page = CGRect(origin: .zero, size: pageSize)
        let region = visibleRegion.flatMap { clipped($0, to: page) } ?? page
        let scale = viewportZoom.isFinite ? 1 / max(1, viewportZoom) : 1
        let gap = 8 * scale
        let pdfToView = pdfPage.flatMap {
            PDFPageRenderer.drawingTransform(for: $0, in: page, extraRotation: extraRotation)
        }?.concatenating(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: page.height))

        let highlights = notes.map { note -> [CGRect] in
            if let pdfToView {
                let lines = note.linePDFRects.compactMap { clipped($0.cgRect.applying(pdfToView), to: page) }
                if !lines.isEmpty { return lines }
            }
            if let fallback = note.normalizedFallbackRect {
                let rect = fallback.cgRect.applying(CGAffineTransform(scaleX: page.width, y: page.height))
                if let rect = clipped(rect, to: page) { return [rect] }
            }
            return []
        }
        let anchors = highlights.map { lines in
            lines.isEmpty ? CGRect(x: page.midX, y: page.midY, width: 0, height: 0)
                : lines.reduce(CGRect.null) { $0.union($1) }
        }

        // 视口放不下全页胶囊时保留页面上的原文行位置，避免滚动时在视口边界堆叠。
        let count = CGFloat(notes.count)
        let height = max(0, pillVisualSize.height * scale)
        let column = height * count + gap * (count - 1) <= region.height ? region : page
        // 优先缩小间距。整页仍放不下时才压缩高度，给相邻胶囊保留可见间隙。
        let minimumGap = min(2 * scale, column.height / count / 4)
        let spacing = min(gap, max(minimumGap, (column.height - height * count) / max(1, count - 1)))
        let pill = CGSize(width: min(region.width, max(0, pillVisualSize.width * scale)),
                          height: min(height, (column.height - spacing * (count - 1)) / count))
        let card = CGSize(width: min(region.width, max(0, cardVisualSize.width * scale)),
                          height: min(region.height, max(0, cardVisualSize.height * scale)))
        let centers = pillCenters(anchors: anchors, column: column, height: pill.height, gap: spacing)

        return notes.indices.map { index in
            let note = notes[index]
            let anchor = anchors[index]
            let lines = highlights[index]
            let expanded = expandedNoteID.map { $0 == note.id } ?? !note.isCollapsed
            let side = dockingSide(preferred: note.preferredSide, anchor: anchor,
                                   width: expanded ? card.width : pill.width, region: region, gap: gap)
            let pillFrame = CGRect(x: dockX(side, width: pill.width, region: region, gap: gap),
                                   y: centers[index] - pill.height / 2, width: pill.width, height: pill.height)
            let expandedFrame = cardFrame(side: side, size: card, anchor: anchor, region: region, gap: gap)
            let target = expanded ? expandedFrame : pillFrame
            let start = connectorStart(lines: lines, anchor: anchor, side: side, target: target)
            return AIMarginNoteVisualLayout(
                noteID: note.id, highlightViewRects: lines, highlightUnionRect: lines.isEmpty ? .zero : anchor,
                pillCenter: CGPoint(x: pillFrame.midX, y: pillFrame.midY), pillFrame: pillFrame,
                expandedCardFrame: expandedFrame, connectorStart: start,
                connectorEnd: connectorEnd(from: start, to: target, side: side), resolvedSide: side
            )
        }
    }

    private static func clipped(_ rect: CGRect, to page: CGRect) -> CGRect? {
        guard rect.minX.isFinite, rect.minY.isFinite, rect.maxX.isFinite, rect.maxY.isFinite else { return nil }
        let result = rect.standardized.intersection(page)
        return result.isEmpty ? nil : result
    }

    /// 从每个目标 Y 扣除其序号所需的间距，合并逆序的相邻组并取均值，
    /// 使拥挤的胶囊在锚点两侧均匀错开。返回值仍按 notes 的输入顺序排列。
    private static func pillCenters(anchors: [CGRect], column: CGRect, height: CGFloat, gap: CGFloat) -> [CGFloat] {
        let order = anchors.indices.sorted { anchors[$0].midY < anchors[$1].midY }
        let step = height + gap
        var groups: [(mean: CGFloat, count: Int)] = []
        for (rank, index) in order.enumerated() {
            var mean = anchors[index].midY - CGFloat(rank) * step
            var count = 1
            while let last = groups.last, last.mean > mean {
                groups.removeLast()
                mean = (last.mean * CGFloat(last.count) + mean * CGFloat(count)) / CGFloat(last.count + count)
                count += last.count
            }
            groups.append((mean, count))
        }
        let lower = column.minY + height / 2
        let upper = column.maxY - height / 2 - CGFloat(order.count - 1) * step
        var centers = Array(repeating: CGFloat.zero, count: order.count)
        var rank = 0
        for group in groups {
            let base = max(lower, min(group.mean, upper))
            for _ in 0..<group.count {
                centers[order[rank]] = base + CGFloat(rank) * step
                rank += 1
            }
        }
        return centers
    }

    private static func dockingSide(preferred: AIMarginSide, anchor: CGRect, width: CGFloat,
                                    region: CGRect, gap: CGFloat) -> AIMarginSide {
        let left = anchor.minX - region.minX
        let right = region.maxX - anchor.maxX
        let required = width + 2 * gap
        if preferred == .trailing, right < required, left > right { return .leading }
        if preferred == .leading, left < required, right > left { return .trailing }
        return preferred
    }

    private static func dockX(_ side: AIMarginSide, width: CGFloat, region: CGRect, gap: CGFloat) -> CGFloat {
        let inset = min(gap, (region.width - width) / 2)
        return side == .leading ? region.minX + inset : region.maxX - inset - width
    }

    private static func cardFrame(side: AIMarginSide, size: CGSize, anchor: CGRect,
                                  region: CGRect, gap: CGFloat) -> CGRect {
        let x = dockX(side, width: size.width, region: region, gap: gap)
        func frame(at y: CGFloat) -> CGRect {
            let top = min(max(region.minY, y), region.maxY - size.height)
            return CGRect(origin: CGPoint(x: x, y: top), size: size)
        }
        let centered = frame(at: anchor.midY - size.height / 2)
        guard centered.intersects(anchor) else { return centered }
        // 两侧都窄时改用上方或下方，空间不足则选择遮挡最少、离原文最近的位置。
        let above = frame(at: anchor.minY - gap - size.height)
        let below = frame(at: anchor.maxY + gap)
        return [centered, above, below].min { a, b in
            let first = a.intersection(anchor).height
            let second = b.intersection(anchor).height
            if first != second { return first < second }
            return abs(a.midY - anchor.midY) < abs(b.midY - anchor.midY)
        } ?? centered
    }

    /// 从实际文字行出发，避免不等长的多行选区把连线起点落在包围盒的空白处。
    private static func connectorStart(lines: [CGRect], anchor: CGRect, side: AIMarginSide, target: CGRect) -> CGPoint {
        func edge(_ line: CGRect) -> CGFloat { side == .leading ? line.minX : line.maxX }
        let line = lines.min { a, b in
            if edge(a) == edge(b) { return abs(a.midY - target.midY) < abs(b.midY - target.midY) }
            return side == .leading ? edge(a) < edge(b) : edge(a) > edge(b)
        } ?? anchor
        return CGPoint(x: edge(line), y: line.midY)
    }

    private static func connectorEnd(from start: CGPoint, to target: CGRect, side: AIMarginSide) -> CGPoint {
        if start.x < target.minX { return CGPoint(x: target.minX, y: target.midY) }
        if start.x > target.maxX { return CGPoint(x: target.maxX, y: target.midY) }
        if start.y < target.minY { return CGPoint(x: start.x, y: target.minY) }
        if start.y > target.maxY { return CGPoint(x: start.x, y: target.maxY) }
        return CGPoint(x: side == .leading ? target.maxX : target.minX, y: target.midY)
    }
}
