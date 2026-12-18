import PDFKit

enum AIMarginNoteLayoutEngine {
    /// 根据自然纸框预判展开后的空间，避免在居中和左移两个状态之间反复切换。
    static func resolvePresentationMode(
        viewportSize: CGSize, paperFrameInViewport: CGRect, viewportZoom: CGFloat,
        minimumExternalMarginWidth: CGFloat = 236
    ) -> AIMarginPresentationMode {
        guard viewportSize.width > viewportSize.height,
              isValid(viewportSize), isValid(paperFrameInViewport),
              viewportZoom > 0, viewportZoom <= 1.35,
              minimumExternalMarginWidth.isFinite, minimumExternalMarginWidth > 0 else { return .bottomSheet }
        let shift = recommendedPaperHorizontalShift(
            viewportSize: viewportSize, naturalPaperFrame: paperFrameInViewport,
            hasActiveMarginAnswer: true, desiredMarginWidth: max(290, minimumExternalMarginWidth)
        )
        let trailing = viewportSize.width - (paperFrameInViewport.maxX + shift)
        return trailing >= minimumExternalMarginWidth ? .externalMargin(trailingWidth: trailing) : .bottomSheet
    }

    /// 仅在纸外模式展开时对自然纸框应用一次此偏移。动画期间布局始终使用实测纸框。
    static func recommendedPaperHorizontalShift(
        viewportSize: CGSize, naturalPaperFrame: CGRect, hasActiveMarginAnswer: Bool,
        desiredMarginWidth: CGFloat = 290, leadingMinPadding: CGFloat = 20
    ) -> CGFloat {
        guard hasActiveMarginAnswer, viewportSize.width > viewportSize.height,
              isValid(viewportSize), isValid(naturalPaperFrame),
              desiredMarginWidth.isFinite, desiredMarginWidth > 0, leadingMinPadding.isFinite else { return 0 }
        let available = max(0, naturalPaperFrame.minX - max(0, leadingMinPadding))
        let needed = max(0, desiredMarginWidth - (viewportSize.width - naturalPaperFrame.maxX))
        return -min(available, needed)
    }

    /// 将原始 PDF 行矩形（或归一化回退矩形）投影到 `pageView` 同坐标系。
    /// 直接复用内部 `PageProjection`（与 `PDFTextSelectionView.pdfRectToViewRect` 完全一致），
    /// 在 50%–400% 任意缩放、滚动与 0°/90°/180°/270° 旋转下保持 0 像素漂移。
    static func projectPageHighlights(
        linePDFRects: [AIMarginCodableRect],
        fallback: AIMarginCodableRect?,
        pdfPage: PDFPage?,
        pageSize: CGSize,
        extraRotation: Int
    ) -> [CGRect] {
        guard isValid(pageSize) else { return [] }
        let projection = PageProjection(pdfPage: pdfPage, size: pageSize, extraRotation: extraRotation)
        return projection.highlights(linePDFRects, fallback: fallback)
    }

    /// Anchor geometry only. Editing a body, raising a card or changing zoom does not change this key.
    private struct PaperAnchor: Equatable {
        let id: UUID
        let lines: [AIMarginCodableRect]
        let fallback: AIMarginCodableRect?
        let tint: AIMarginNoteTint
    }

    struct ProjectedNote: Identifiable {
        let id: UUID
        let tint: AIMarginNoteTint
        let rects: [CGRect]
        let accessibilityRect: CGRect?
        let totalArea: CGFloat
    }

    /// No PDFPage, document, card or answer is retained in the cached result.
    final class PageSnapshot {
        let items: [ProjectedNote]
        let unsavedRects: [CGRect]

        fileprivate init(items: [ProjectedNote], unsavedRects: [CGRect]) {
            self.items = items
            self.unsavedRects = unsavedRects
        }

        func hitTest(at point: CGPoint, viewportZoom: CGFloat) -> UUID? {
            AIMarginNoteLayoutEngine.hitTest(at: point, items: items, viewportZoom: viewportZoom)
        }
    }

    /// One entry per recently visible page. Pan and zoom are applied by the scroll container.
    @MainActor
    final class PageSnapshotCache {
        private struct Key: Equatable {
            let pdf: PDFPageTextCacheKey?
            let size: CGSize
            let rotation: Int
            let anchors: [PaperAnchor]
            let unsaved: [UUID: AIQuotedSelectionAnchor]
        }

        private var entries: [UUID: (key: Key, snapshot: PageSnapshot)] = [:]
        private var recent: [UUID] = []
        private(set) var projectionCount = 0

        func snapshot(pageID: UUID, pdfKey: PDFPageTextCacheKey?, pageSize: CGSize, extraRotation: Int,
                      notes: [AIMarginNote], unsavedAnchors: [UUID: AIQuotedSelectionAnchor],
                      pdfPage: () -> PDFPage?) -> PageSnapshot {
            let key = Key(pdf: pdfKey, size: pageSize, rotation: extraRotation,
                          anchors: paperAnchors(notes), unsaved: unsavedAnchors)
            if recent.last != pageID {
                recent.removeAll { $0 == pageID }
                recent.append(pageID)
                if recent.count > 12 { entries.removeValue(forKey: recent.removeFirst()) }
            }
            if let entry = entries[pageID], entry.key == key { return entry.snapshot }
            let page = pdfPage()
            let projection = PageProjection(pdfPage: page, size: pageSize, extraRotation: extraRotation)
            projectionCount += 1
            let snapshot = PageSnapshot(
                items: project(key.anchors, using: projection),
                unsavedRects: unsavedAnchors.values.flatMap {
                    projection.highlights($0.linePDFRects, fallback: $0.normalizedFallbackRect)
                }
            )
            // A missing file may become available after an iCloud download.
            if pdfKey == nil || page != nil { entries[pageID] = (key, snapshot) }
            return snapshot
        }
    }

    private static func paperAnchors(_ notes: [AIMarginNote]) -> [PaperAnchor] {
        notes.map { PaperAnchor(id: $0.id, lines: $0.linePDFRects, fallback: $0.normalizedFallbackRect, tint: $0.tint) }
    }

    private static func project(_ anchors: [PaperAnchor], using projection: PageProjection) -> [ProjectedNote] {
        anchors.map { item in
            let rects = projection.highlights(item.lines, fallback: item.fallback)
            return ProjectedNote(id: item.id, tint: item.tint, rects: rects,
                                 accessibilityRect: rects.max { $0.width * $0.height < $1.width * $1.height },
                                 totalArea: rects.reduce(0) { $0 + $1.width * $1.height })
        }
    }

    /// 在 `pageView` 同坐标系中命中检测某点是否落在某条 AI 批注的文本行或蓝色虚线下划线热区内。
    /// 多条批注重叠时优先最近行，其次优先总面积更小（更精确短句）的批注。
    static func hitTestMarginNote(
        at point: CGPoint,
        notes: [AIMarginNote],
        pdfPage: PDFPage?,
        pageSize: CGSize,
        extraRotation: Int,
        viewportZoom: CGFloat
    ) -> AIMarginNote? {
        guard !notes.isEmpty, isValid(pageSize) else { return nil }
        let projection = PageProjection(pdfPage: pdfPage, size: pageSize, extraRotation: extraRotation)
        let items = project(paperAnchors(notes), using: projection)
        guard let id = hitTest(at: point, items: items, viewportZoom: viewportZoom) else { return nil }
        return notes.first { $0.id == id }
    }

    private static func hitTest(at point: CGPoint, items: [ProjectedNote], viewportZoom: CGFloat) -> UUID? {
        guard point.x.isFinite, point.y.isFinite else { return nil }
        let safeZoom = (viewportZoom.isFinite && viewportZoom > 0) ? viewportZoom : 1
        let verticalExpand = max(4, 6 / max(1, safeZoom))
        let horizontalExpand = max(2, 4 / max(1, safeZoom))

        var bestMatch: (note: UUID, distance: CGFloat, totalArea: CGFloat, lineArea: CGFloat)?

        for item in items {
            let lines = item.rects
            guard !lines.isEmpty else { continue }
            var matchedDistance: CGFloat?
            var matchedLineArea: CGFloat = .infinity
            for line in lines where line.width > 0.5 && line.height > 0.5 {
                let hitRect = line.insetBy(dx: -horizontalExpand, dy: -verticalExpand)
                guard hitRect.contains(point) else { continue }
                let dx = max(line.minX - point.x, 0, point.x - line.maxX)
                let dy = max(line.minY - point.y, 0, point.y - line.maxY)
                let dist = hypot(dx, dy)
                let area = line.width * line.height
                if let current = matchedDistance {
                    if dist < current - 0.5 || (abs(dist - current) <= 0.5 && area < matchedLineArea) {
                        matchedDistance = dist
                        matchedLineArea = area
                    }
                } else {
                    matchedDistance = dist
                    matchedLineArea = area
                }
            }
            guard let dist = matchedDistance else { continue }
            let totalArea = item.totalArea
            if let current = bestMatch {
                let closer: Bool
                if abs(dist - current.distance) > 0.5 {
                    closer = dist < current.distance
                } else if abs(totalArea - current.totalArea) > 1 {
                    closer = totalArea < current.totalArea
                } else {
                    closer = matchedLineArea < current.lineArea
                }
                if closer {
                    bestMatch = (item.id, dist, totalArea, matchedLineArea)
                }
            } else {
                bestMatch = (item.id, dist, totalArea, matchedLineArea)
            }
        }
        return bestMatch?.note
    }

    /// paperFrameInViewport 已包含纸页的平移、滚动和缩放。zoom 只参与模式判定。
    static func computeExternalLayouts(
        notes: [AIMarginNote],
        activeLiveSession: AIMarginLiveSession?,
        expandedNoteID: UUID?,
        pdfPage: PDFPage?,
        pageSize: CGSize,
        paperFrameInViewport paper: CGRect,
        viewportSize: CGSize,
        extraRotation: Int,
        viewportZoom: CGFloat
    ) -> (mode: AIMarginPresentationMode, layouts: [AIMarginExternalAnchorLayout], liveLayout: AIMarginExternalAnchorLayout?) {
        let mode = resolvePresentationMode(viewportSize: viewportSize, paperFrameInViewport: paper,
                                           viewportZoom: viewportZoom)
        guard isValid(pageSize), isValid(viewportSize), isValid(paper),
              !notes.isEmpty || activeLiveSession != nil else { return (mode, [], nil) }
        let viewport = CGRect(origin: .zero, size: viewportSize)
        let projection = PageProjection(pdfPage: pdfPage, size: pageSize, extraRotation: extraRotation)
        let toViewport = CGAffineTransform(a: paper.width / pageSize.width, b: 0,
                                           c: 0, d: paper.height / pageSize.height,
                                           tx: paper.minX, ty: paper.minY)
        func highlights(_ rects: [AIMarginCodableRect], _ fallback: AIMarginCodableRect?) -> [CGRect] {
            projection.highlights(rects, fallback: fallback).map { $0.applying(toViewport) }
        }

        var selections = notes.map { (id: $0.id, lines: highlights($0.linePDFRects, $0.normalizedFallbackRect)) }
        // 保留或重新打开时复用同一个位置，防止重复参加防碰撞排布。
        let liveIndex = activeLiveSession.map { session -> Int in
            let id = session.savedNoteID ?? session.id
            if let index = selections.firstIndex(where: { $0.id == id }) { return index }
            selections.append((id, highlights(session.anchor.linePDFRects, session.anchor.normalizedFallbackRect)))
            return selections.count - 1
        }
        let origins = selections.map { selection -> CGPoint in
            let visible = selection.lines.compactMap { clipped($0, to: viewport) }
            let lines = visible.isEmpty ? selection.lines : visible
            let start = connectorStart(lines: lines, anchor: paper, side: .trailing, target: viewport)
            return CGPoint(x: start.x, y: min(viewport.maxY, max(0, start.y)))
        }
        let step = min(32, viewport.height / CGFloat(origins.count))
        let centers = pillCenters(targets: origins.map(\.y), column: viewport, height: step, gap: 0)
        let layouts = selections.indices.map { index -> AIMarginExternalAnchorLayout in
            let selection = selections[index]
            let origin = origins[index]
            let expanded = liveIndex.map { $0 == index } ?? (expandedNoteID == selection.id)
            let dotX = min(viewport.maxX, max(0, paper.maxX + (expanded ? 24 : 16)))
            return AIMarginExternalAnchorLayout(
                noteID: selection.id, highlightViewportRects: selection.lines,
                anchorOriginInViewport: origin, paperRightEdgeX: paper.maxX,
                connectorEndInViewport: CGPoint(x: dotX, y: origin.y),
                marginAnswerFrame: answerFrame(mode: mode, paper: paper, viewport: viewport, originY: origin.y),
                edgeAnchorCenter: CGPoint(x: paper.maxX + 16, y: centers[index])
            )
        }
        return (mode, Array(layouts.prefix(notes.count)), liveIndex.map { layouts[$0] })
    }

    private static func answerFrame(mode: AIMarginPresentationMode, paper: CGRect,
                                    viewport: CGRect, originY: CGFloat) -> CGRect {
        guard case .externalMargin = mode else { return .zero }
        // 给纸外圆点、右侧和上下边界留白，标题首行尽量与选区对齐。
        let x = max(0, paper.maxX) + 34
        let width = min(320, viewport.maxX - x - 12)
        let height = min(320, viewport.height - 32)
        guard width > 0, height > 0 else { return .zero }
        let y = max(16, min(originY - 16, viewport.maxY - 16 - height))
        return CGRect(x: x, y: y, width: width, height: height)
    }

    private static func isValid(_ size: CGSize) -> Bool {
        size.width.isFinite && size.height.isFinite && size.width > 0 && size.height > 0
    }

    private static func isValid(_ rect: CGRect) -> Bool {
        isValid(rect.size) && rect.minX.isFinite && rect.maxX.isFinite && rect.minY.isFinite && rect.maxY.isFinite
    }

    /// 原生 PDF 和 OCR 均保存原始 cropBox 坐标，与页面渲染共用裁剪、旋转及 Y 轴翻转。
    private struct PageProjection {
        let page: CGRect
        let pdfToView: CGAffineTransform?

        init(pdfPage: PDFPage?, size: CGSize, extraRotation: Int) {
            let bounds = CGRect(origin: .zero, size: size)
            page = bounds
            pdfToView = pdfPage.flatMap {
                PDFPageRenderer.drawingTransform(for: $0, in: bounds, extraRotation: extraRotation)
            }?.concatenating(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: size.height))
        }

        func highlights(_ rects: [AIMarginCodableRect], fallback: AIMarginCodableRect?) -> [CGRect] {
            if let pdfToView {
                let lines = rects.compactMap { clipped($0.cgRect.applying(pdfToView), to: page) }
                if !lines.isEmpty { return lines }
            }
            if let fallback {
                let rect = fallback.cgRect.applying(CGAffineTransform(scaleX: page.width, y: page.height))
                if let rect = clipped(rect, to: page) { return [rect] }
            }
            return []
        }
    }

    /// 兼容旧页面内覆盖层。所有输出均在页面坐标系内。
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
        let projection = PageProjection(pdfPage: pdfPage, size: pageSize, extraRotation: extraRotation)
        let page = projection.page
        let region = visibleRegion.flatMap { clipped($0, to: page) } ?? page
        let scale = viewportZoom.isFinite ? 1 / max(1, viewportZoom) : 1
        let gap = 8 * scale
        let highlights = notes.map { projection.highlights($0.linePDFRects, fallback: $0.normalizedFallbackRect) }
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
        let centers = pillCenters(targets: anchors.map(\.midY), column: column, height: pill.height, gap: spacing)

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
    private static func pillCenters(targets: [CGFloat], column: CGRect, height: CGFloat, gap: CGFloat) -> [CGFloat] {
        let order = targets.indices.sorted { targets[$0] < targets[$1] }
        let step = height + gap
        var groups: [(mean: CGFloat, count: Int)] = []
        for (rank, index) in order.enumerated() {
            var mean = targets[index] - CGFloat(rank) * step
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
