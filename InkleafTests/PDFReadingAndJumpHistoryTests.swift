import XCTest
import SwiftUI
import PencilKit
import UIKit
@testable import Inkleaf

/// #131 标签阅读位置恢复与 #132 PDF 跳转返回历史单元测试。
final class PDFReadingAndJumpHistoryTests: XCTestCase {
    // MARK: - 轻量阅读位置模型

    func testReadingPositionClampsZoomAndNormalizedCenter() {
        let pageID = UUID()

        let tooSmall = NotebookReadingPosition(
            pageID: pageID,
            zoomScale: 0.4,
            normalizedCenter: CGPoint(x: -0.3, y: -2.0)
        )
        XCTAssertEqual(tooSmall.zoomScale, 1.0, accuracy: 0.0001)
        XCTAssertEqual(tooSmall.normalizedCenter.x, 0.0, accuracy: 0.0001)
        XCTAssertEqual(tooSmall.normalizedCenter.y, 0.0, accuracy: 0.0001)

        let zoomedOut = NotebookReadingPosition(pageID: pageID, zoomScale: 0.6, minimum: 0.42)
        XCTAssertEqual(zoomedOut.zoomScale, 0.6, accuracy: 0.0001)
        XCTAssertEqual(NotebookReadingPosition.clampedZoom(0.1, minimum: 0.1), 0.25, accuracy: 0.0001)
        XCTAssertEqual(NotebookReadingPosition.freeZoomMinimum(fitPageScale: 1), 0.5)
        XCTAssertEqual(NotebookReadingPosition.freeZoomMinimum(fitPageScale: 0.4), 0.4)
        XCTAssertEqual(NotebookReadingPosition.freeZoomMinimum(fitPageScale: 0.2), 0.25)
        XCTAssertFalse(PDFJumpHistory.shouldRecordOrigin(
            zoomedOut, targetPageID: pageID, samePageWillScroll: false
        ))

        let tooLarge = NotebookReadingPosition(
            pageID: pageID,
            zoomScale: 9.5,
            normalizedCenter: CGPoint(x: 1.7, y: 4.2)
        )
        XCTAssertEqual(tooLarge.zoomScale, 4.0, accuracy: 0.0001)
        XCTAssertEqual(tooLarge.normalizedCenter.x, 1.0, accuracy: 0.0001)
        XCTAssertEqual(tooLarge.normalizedCenter.y, 1.0, accuracy: 0.0001)

        let nonFinite = NotebookReadingPosition(
            pageID: pageID,
            zoomScale: .nan,
            normalizedCenter: CGPoint(x: .infinity, y: -.infinity)
        )
        XCTAssertEqual(nonFinite.zoomScale, 1.0, accuracy: 0.0001)
        XCTAssertEqual(nonFinite.normalizedCenter.x, 0.5, accuracy: 0.0001)
        XCTAssertEqual(nonFinite.normalizedCenter.y, 0.5, accuracy: 0.0001)
    }

    // MARK: - 横向 / 纵向坐标换算与边界裁剪

    func testHorizontalPositionMathRoundTripAndBoundaryClamping() {
        let paperSize = CGSize(width: 680, height: 960)
        let boundsSize = CGSize(width: 820, height: 1020)

        // 100% 适配居中。
        let fitInset = UIEdgeInsets(
            top: (boundsSize.height - paperSize.height) / 2,
            left: (boundsSize.width - paperSize.width) / 2,
            bottom: (boundsSize.height - paperSize.height) / 2,
            right: (boundsSize.width - paperSize.width) / 2
        )
        let fitOffset = ViewportPositionMath.horizontalContentOffset(
            for: CGPoint(x: 0.8, y: 0.8),
            paperSize: paperSize,
            zoomScale: 1.0,
            boundsSize: boundsSize,
            contentSize: paperSize,
            contentInset: fitInset
        )
        XCTAssertEqual(fitOffset.x, -fitInset.left, accuracy: 0.5)
        XCTAssertEqual(fitOffset.y, -fitInset.top, accuracy: 0.5)

        // 300% 放大到右下角公式 (0.78, 0.80) 后，反向提取应完全还原。
        let scale: CGFloat = 3.0
        let contentSize = CGSize(width: paperSize.width * scale, height: paperSize.height * scale)
        let target = CGPoint(x: 0.78, y: 0.80)
        let zoomedOffset = ViewportPositionMath.horizontalContentOffset(
            for: target,
            paperSize: paperSize,
            zoomScale: scale,
            boundsSize: boundsSize,
            contentSize: contentSize,
            contentInset: .zero
        )
        let visibleCenterInPaper = CGPoint(
            x: (zoomedOffset.x + boundsSize.width / 2) / scale,
            y: (zoomedOffset.y + boundsSize.height / 2) / scale
        )
        let recovered = ViewportPositionMath.normalizedCenter(
            centerInPaper: visibleCenterInPaper,
            paperRect: CGRect(origin: .zero, size: paperSize)
        )
        XCTAssertEqual(recovered.x, target.x, accuracy: 0.002)
        XCTAssertEqual(recovered.y, target.y, accuracy: 0.002)

        // 旋转成横屏或收起侧栏后，极端角落 (0.99, 0.99) 必须落在有效页内滚动区间。
        let landscapeBounds = CGSize(width: 1180, height: 680)
        let landscapePaper = CGSize(width: 454, height: 640)
        let landscapeContent = CGSize(width: landscapePaper.width * scale,
                                      height: landscapePaper.height * scale)
        let clamped = ViewportPositionMath.horizontalContentOffset(
            for: CGPoint(x: 0.99, y: 0.99),
            paperSize: landscapePaper,
            zoomScale: scale,
            boundsSize: landscapeBounds,
            contentSize: landscapeContent,
            contentInset: .zero
        )
        XCTAssertGreaterThanOrEqual(clamped.x, 0)
        XCTAssertLessThanOrEqual(clamped.x, landscapeContent.width - landscapeBounds.width + 0.5)
        XCTAssertGreaterThanOrEqual(clamped.y, 0)
        XCTAssertLessThanOrEqual(clamped.y, landscapeContent.height - landscapeBounds.height + 0.5)
    }

    func testVerticalPositionMathMultiPageRoundTripAndRotationClamping() {
        let boundsSize = CGSize(width: 820, height: 1020)
        let page2Frame = CGRect(x: 0, y: 1134, width: 820, height: 1100)
        let paperRect = ViewportPositionMath.verticalPaperRect(for: page2Frame)
        let margin = EditorCanvasMetrics.verticalHorizontalMargin
        XCTAssertEqual(paperRect, CGRect(x: margin, y: 1134, width: 820 - margin * 2, height: 1100))

        let scale: CGFloat = 3.0
        let totalContent = CGSize(width: 820 * scale, height: 4600 * scale)
        let target = CGPoint(x: 0.76, y: 0.82)

        let offset = ViewportPositionMath.clampedContentOffset(
            for: target,
            paperRect: paperRect,
            zoomScale: scale,
            boundsSize: boundsSize,
            contentSize: totalContent,
            contentInset: .zero
        )
        let centerInHost = CGPoint(
            x: (offset.x + boundsSize.width / 2) / scale,
            y: (offset.y + boundsSize.height / 2) / scale
        )
        let recovered = ViewportPositionMath.normalizedCenter(
            centerInPaper: centerInHost,
            paperRect: paperRect
        )
        XCTAssertEqual(recovered.x, target.x, accuracy: 0.002)
        XCTAssertEqual(recovered.y, target.y, accuracy: 0.002)

        // 收起侧栏（视口变宽）后，恢复偏移仍落在合法可滚范围且视口中心落在第 2 页纸内。
        let expandedBounds = CGSize(width: 1180, height: 700)
        let expandedFrame = CGRect(x: 0, y: 1640, width: 1180, height: 1600)
        let expandedPaper = ViewportPositionMath.verticalPaperRect(for: expandedFrame)
        let expandedContent = CGSize(width: 1180 * scale, height: 6600 * scale)
        let expandedOffset = ViewportPositionMath.clampedContentOffset(
            for: CGPoint(x: 0.98, y: 0.98),
            paperRect: expandedPaper,
            zoomScale: scale,
            boundsSize: expandedBounds,
            contentSize: expandedContent,
            contentInset: .zero
        )
        XCTAssertGreaterThanOrEqual(expandedOffset.x, 0)
        XCTAssertLessThanOrEqual(expandedOffset.x, expandedContent.width - expandedBounds.width + 0.5)
        let centerAfterResize = CGPoint(
            x: (expandedOffset.x + expandedBounds.width / 2) / scale,
            y: (expandedOffset.y + expandedBounds.height / 2) / scale
        )
        XCTAssertTrue(expandedFrame.contains(centerAfterResize),
                      "布局变化后恢复视口中心应仍在目标页内，实际 \(centerAfterResize)，页框 \(expandedFrame)")
    }

    // MARK: - OpenNotebookTabs 状态隔离与生命周期

    func testOpenNotebookTabsStoresIndependentReadingPositionsAndCleansUpOnCloseAndSync() {
        let tabs = OpenNotebookTabs()
        let pdfNotebook = Notebook(name: "教材 PDF")
        let scratchNotebook = Notebook(name: "演算本")
        let pdfPage = UUID()
        let scratchPage = UUID()

        tabs.open(pdfNotebook)
        tabs.open(scratchNotebook)

        let pdfPos = NotebookReadingPosition(
            pageID: pdfPage,
            zoomScale: 3.0,
            normalizedCenter: CGPoint(x: 0.82, y: 0.75)
        )
        let scratchPos = NotebookReadingPosition(
            pageID: scratchPage,
            zoomScale: 1.5,
            normalizedCenter: CGPoint(x: 0.30, y: 0.40)
        )
        tabs.saveReadingPosition(pdfPos, for: pdfNotebook.id)
        tabs.saveReadingPosition(scratchPos, for: scratchNotebook.id)

        tabs.select(pdfNotebook.id)
        XCTAssertEqual(tabs.readingPosition(for: pdfNotebook.id), pdfPos)
        XCTAssertEqual(tabs.readingPosition(for: scratchNotebook.id), scratchPos)

        // 关闭演算本标签应清理其阅读状态与跳转历史，但不影响教材标签。
        tabs.pushJumpOrigin(scratchPos, for: scratchNotebook.id)
        tabs.pushJumpOrigin(pdfPos, for: pdfNotebook.id)
        tabs.close(scratchNotebook.id)
        XCTAssertNil(tabs.readingPosition(for: scratchNotebook.id))
        XCTAssertFalse(tabs.canJumpBack(for: scratchNotebook.id, validPageIDs: [scratchPage]))
        XCTAssertEqual(tabs.readingPosition(for: pdfNotebook.id), pdfPos)
        XCTAssertTrue(tabs.canJumpBack(for: pdfNotebook.id, validPageIDs: [pdfPage]))

        // 书架删除笔记本后 sync 应一并清理其缓存状态。
        tabs.sync(with: [])
        XCTAssertNil(tabs.readingPosition(for: pdfNotebook.id))
        XCTAssertFalse(tabs.canJumpBack(for: pdfNotebook.id, validPageIDs: [pdfPage]))
    }

    func testEditorRouteExplicitTargetAppliesOnlyBeforeFirstTabSwitch() {
        let pdfNotebook = Notebook(name: "教材 PDF")
        let scratchNotebook = Notebook(name: "演算本")
        let targetPage = UUID()

        let searchRoute = EditorRoute(
            notebook: pdfNotebook,
            initialPageID: targetPage,
            initialSearchQuery: "Theorem"
        )
        XCTAssertTrue(searchRoute.hasExplicitTarget)
        XCTAssertTrue(searchRoute.shouldApplyExplicitTarget(for: pdfNotebook.id, hasSwitchedTab: false),
                      "从书架搜索显式指定目标进入时应按路由目标打开")
        XCTAssertFalse(searchRoute.shouldApplyExplicitTarget(for: pdfNotebook.id, hasSwitchedTab: true),
                       "切到别的标签再切回时属于普通标签切换，应恢复阅读进度而非重跑旧路由")
        XCTAssertFalse(searchRoute.shouldApplyExplicitTarget(for: scratchNotebook.id, hasSwitchedTab: false))

        let plainRoute = EditorRoute(notebook: pdfNotebook)
        XCTAssertFalse(plainRoute.hasExplicitTarget)
        XCTAssertFalse(plainRoute.shouldApplyExplicitTarget(for: pdfNotebook.id, hasSwitchedTab: false),
                       "普通打开笔记本应恢复已保存阅读进度")
    }

    // MARK: - PDF 跳转返回历史

    func testPDFJumpHistoryMultiLevelLIFOAndPerTabIsolation() {
        let tabs = OpenNotebookTabs()
        let pdfA = Notebook(name: "教材 A")
        let pdfB = Notebook(name: "教材 B")
        tabs.open(pdfA)
        tabs.open(pdfB)

        let p1 = UUID(), p2 = UUID(), p3 = UUID()
        let validA: Set<UUID> = [p1, p2, p3]
        let pos1 = NotebookReadingPosition(pageID: p1, zoomScale: 3.0, normalizedCenter: CGPoint(x: 0.8, y: 0.8))
        let pos2 = NotebookReadingPosition(pageID: p2, zoomScale: 2.2, normalizedCenter: CGPoint(x: 0.3, y: 0.6))

        tabs.pushJumpOrigin(pos1, for: pdfA.id)
        tabs.pushJumpOrigin(pos2, for: pdfA.id)

        XCTAssertEqual(tabs.jumpBackCount(for: pdfA.id, validPageIDs: validA), 2)
        XCTAssertFalse(tabs.canJumpBack(for: pdfB.id, validPageIDs: validA),
                       "不同标签的 PDF 跳转历史必须互相独立")

        // 切到 B 再切回 A，A 的多级历史仍完整保留且按相反顺序返回。
        tabs.select(pdfB.id)
        tabs.select(pdfA.id)
        XCTAssertEqual(tabs.popJumpOrigin(for: pdfA.id, validPageIDs: validA), pos2)
        XCTAssertEqual(tabs.jumpBackCount(for: pdfA.id, validPageIDs: validA), 1)
        XCTAssertEqual(tabs.popJumpOrigin(for: pdfA.id, validPageIDs: validA), pos1)
        XCTAssertFalse(tabs.canJumpBack(for: pdfA.id, validPageIDs: validA))
        XCTAssertNil(tabs.popJumpOrigin(for: pdfA.id, validPageIDs: validA))
    }

    func testPDFJumpHistorySkipsDeletedPagesSafelyAndCapsSize() {
        var history = PDFJumpHistory()
        let p1 = UUID(), p2 = UUID(), p3 = UUID()
        let pos1 = NotebookReadingPosition(pageID: p1, zoomScale: 2.8, normalizedCenter: CGPoint(x: 0.7, y: 0.2))
        let pos2 = NotebookReadingPosition(pageID: p2, zoomScale: 1.5, normalizedCenter: CGPoint(x: 0.4, y: 0.5))
        let pos3 = NotebookReadingPosition(pageID: p3, zoomScale: 1.0, normalizedCenter: CGPoint(x: 0.5, y: 0.5))

        history.push(pos1)
        history.push(pos2)
        history.push(pos3)

        // 删除 p3 与 p2，仅保留 p1：返回应安全跳过已删页，直接回到 p1。
        let remainingAfterDelete: Set<UUID> = [p1]
        XCTAssertTrue(history.canGoBack(validPageIDs: remainingAfterDelete))
        XCTAssertEqual(history.validCount(validPageIDs: remainingAfterDelete), 1)
        XCTAssertEqual(history.popValid(validPageIDs: remainingAfterDelete), pos1)
        XCTAssertFalse(history.canGoBack(validPageIDs: remainingAfterDelete))

        // 历史中的原页全部已删除时，返回按钮不可用且弹出返回 nil。
        history.push(pos2)
        history.push(pos3)
        XCTAssertFalse(history.canGoBack(validPageIDs: [p1]))
        XCTAssertNil(history.popValid(validPageIDs: [p1]))
        XCTAssertTrue(history.isEmpty)

        // 上限保护：连续压入超过 maxEntries 时截断最旧记录。
        for _ in 0..<(PDFJumpHistory.maxEntries + 10) {
            history.push(NotebookReadingPosition(pageID: UUID()))
        }
        XCTAssertEqual(history.count, PDFJumpHistory.maxEntries)
    }

    // MARK: - 视口桥接器

    private final class MockPositionReader: ReadingPositionReadable {
        var position: NotebookReadingPosition?
        func currentReadingPosition() -> NotebookReadingPosition? { position }
    }

    func testViewportPositionBridgePrefersPendingRestoreAndSurvivesDetachedTeardown() {
        let bridge = EditorViewportPositionBridge()
        let pageID = UUID()
        let otherPageID = UUID()
        let reader = MockPositionReader()
        let zoomed = NotebookReadingPosition(pageID: pageID, zoomScale: 3.1, normalizedCenter: CGPoint(x: 0.85, y: 0.72))
        reader.position = zoomed
        bridge.registerHorizontal(reader, for: pageID)

        // 存在未完成的恢复请求时，绝不用未就绪的 100% 视图覆盖目标位置。
        let pending = ViewportRestoreRequest(position: NotebookReadingPosition(
            pageID: pageID,
            zoomScale: 2.5,
            normalizedCenter: CGPoint(x: 0.2, y: 0.8)
        ))
        XCTAssertEqual(
            bridge.captureReadingPosition(scrollDirection: .horizontal, currentPageID: pageID, pendingRestore: pending),
            pending.position
        )

        // 视图在线时同步读取实时位置并缓存。
        XCTAssertEqual(
            bridge.captureReadingPosition(scrollDirection: .horizontal, currentPageID: pageID, pendingRestore: nil),
            zoomed
        )

        // 模拟 onDisappear 时视图已拆离（reader 返回 nil），仍保留最近稳定快照而不退回 100%。
        reader.position = nil
        XCTAssertEqual(
            bridge.captureReadingPosition(scrollDirection: .horizontal, currentPageID: pageID, pendingRestore: nil),
            zoomed
        )

        // 若当前页已切到另一页且无对应快照，则回退到当前页默认位置。
        XCTAssertEqual(
            bridge.captureReadingPosition(scrollDirection: .horizontal, currentPageID: otherPageID, pendingRestore: nil),
            NotebookReadingPosition(pageID: otherPageID)
        )
    }

    @MainActor
    func testHorizontalZoomedPageHitTestFindsPKCanvasViewAfterPanAndRestore() {
        let pageID = UUID()
        let viewport = CanvasViewport()
        let controller = CanvasController()
        let bridge = EditorViewportPositionBridge()
        let paperSize = CGSize(width: 705, height: 940)
        let windowSize = CGSize(width: 820, height: 1000)

        let makeContent: (CGFloat, Bool) -> AnyView = { zoom, finger in
            AnyView(
                ZStack(alignment: .topLeading) {
                    Color.white
                    DrawingCanvas(
                        pageID: pageID,
                        initialDrawing: PKDrawing(),
                        drawingLoaded: true,
                        tool: PKInkingTool(.pen, color: .black, width: 3),
                        adjustsSelection: false,
                        viewportZoom: zoom,
                        viewport: viewport,
                        isRoll: false,
                        fingerDrawingEnabled: finger,
                        controller: controller
                    ) { _ in }
                    PDFLinkOverlayView(
                        links: [
                            PDFLinkTarget(
                                id: "link-1",
                                rect: CGRect(x: 420, y: 610, width: 180, height: 90),
                                destination: .page(UUID())
                            )
                        ],
                        pageSize: paperSize,
                        isEnabled: true,
                        onJumpToPage: { _ in }
                    )
                }
                .frame(width: paperSize.width, height: paperSize.height)
            )
        }

        let hostController = HorizontalPageZoomContainer<AnyView>.Controller(
            pageID: pageID,
            content: makeContent(1.0, false)
        )
        hostController.canvasViewport = viewport
        hostController.positionBridge = bridge

        let window = UIWindow(frame: CGRect(origin: .zero, size: windowSize))
        window.rootViewController = hostController
        window.makeKeyAndVisible()
        hostController.view.frame = window.bounds
        hostController.view.layoutIfNeeded()

        let restore = ViewportRestoreRequest(position: NotebookReadingPosition(
            pageID: pageID,
            zoomScale: 2.5,
            normalizedCenter: CGPoint(x: 0.78, y: 0.80)
        ))
        hostController.update(
            pageID: pageID,
            content: makeContent(2.5, true),
            isCurrentPage: true,
            paperSize: paperSize,
            requiresTwoFingerPan: false,
            fingerDrawingEnabled: true,
            restoreRequest: restore
        )
        hostController.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        hostController.view.layoutIfNeeded()

        let scroll = hostController.view as! UIScrollView
        XCTAssertEqual(scroll.zoomScale, 2.5, accuracy: 0.05)

        // 检查在视口内避开链接的空白公式区 (paper ~ 380, 550) hitTest 是否命中 PKCanvasView。
        let testPointInScroll = CGPoint(
            x: 380 * scroll.zoomScale,
            y: 550 * scroll.zoomScale
        )
        var target = scroll.hitTest(testPointInScroll, with: nil)
        var chain: [String] = []
        var foundCanvas = false
        while let view = target, view !== scroll {
            chain.append(String(describing: type(of: view)))
            if view is PKCanvasView { foundCanvas = true }
            target = view.superview
        }
        XCTAssertTrue(
            foundCanvas,
            "放大平移后在空白公式区 hitTest 必须命中 PKCanvasView，实际链：\(chain), point=\(testPointInScroll), scrollBounds=\(scroll.bounds), canvasFrame=\(String(describing: viewport.canvas(for: pageID)?.frame)), pageFrame=\(String(describing: viewport.page(for: pageID)?.frame))"
        )
    }

    @MainActor
    func testLandscapeFitWidthPinchSettlesAndRestoresWithoutPencilKitZoomGestures() throws {
        let pageID = UUID()
        let viewport = CanvasViewport()
        let canvasController = CanvasController()
        let paperSize = CGSize(width: 1182, height: 1673)
        let boundsSize = CGSize(width: 1194, height: 760)
        let topInset = EditorCanvasMetrics.floatingToolbarInset
        var reportedZoom: CGFloat = 1

        func content(size: CGSize, zoom: CGFloat) -> AnyView {
            AnyView(DrawingCanvas(
                pageID: pageID,
                initialDrawing: PKDrawing(),
                drawingLoaded: true,
                tool: PKInkingTool(.pen, color: .black, width: 3),
                adjustsSelection: false,
                viewportZoom: zoom,
                viewport: viewport,
                isRoll: false,
                fingerDrawingEnabled: true,
                controller: canvasController
            ) { _ in }
                .frame(width: size.width, height: size.height))
        }

        let host = HorizontalPageZoomContainer<AnyView>.Controller(
            pageID: pageID, content: content(size: paperSize, zoom: 1)
        )
        host.canvasViewport = viewport
        host.onZoomChanged = { reportedZoom = $0 }
        let window = UIWindow(frame: CGRect(origin: .zero, size: boundsSize))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        func update(size: CGSize, zoom: CGFloat, restore: ViewportRestoreRequest? = nil) {
            host.update(
                pageID: pageID, content: content(size: size, zoom: zoom), isCurrentPage: true,
                paperSize: size, topFloatingInset: topInset, requiresTwoFingerPan: false,
                fingerDrawingEnabled: true, restoreRequest: restore
            )
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            host.view.layoutIfNeeded()
        }

        host.view.frame = window.bounds
        update(size: paperSize, zoom: 1)
        let scroll = try XCTUnwrap(host.view as? UIScrollView)
        let canvas = try XCTUnwrap(viewport.canvas(for: pageID))
        let zoomView = host.viewForZooming(in: scroll)
        let expectedFloor = (boundsSize.height - topInset - 2 * EditorCanvasMetrics.horizontalFitPageMargin) / paperSize.height
        XCTAssertEqual(scroll.minimumZoomScale, expectedFloor, accuracy: 0.0001)
        XCTAssertEqual(scroll.zoomScale, 1, accuracy: 0.0001)
        XCTAssertFalse(canvas.bouncesZoom)
        XCTAssertNotEqual(canvas.pinchGestureRecognizer?.isEnabled, true)

        host.scrollViewWillBeginZooming(scroll, with: zoomView)
        scroll.setZoomScale(2.4, animated: false)
        host.scrollViewDidEndZooming(scroll, with: zoomView, atScale: 2.4)
        update(size: paperSize, zoom: 2.4)
        XCTAssertEqual(scroll.zoomScale, 2.4, accuracy: 0.001)
        XCTAssertEqual(reportedZoom, 2.4, accuracy: 0.001)
        XCTAssertEqual(canvas.zoomScale, 2.4, accuracy: 0.001, "实际切换了 PencilKit 背板分辨率")
        XCTAssertFalse(canvas.bouncesZoom)
        XCTAssertNotEqual(canvas.pinchGestureRecognizer?.isEnabled, true)

        host.scrollViewWillBeginZooming(scroll, with: zoomView)
        XCTAssertEqual(canvas.zoomScale, 2.4, accuracy: 0.001,
                       "A new pinch must not drop the already visible PencilKit backing to 1x")
        scroll.setZoomScale(2.3, animated: false)
        XCTAssertEqual(canvas.zoomScale, 2.4, accuracy: 0.001,
                       "Only the outer transform should scale the existing backing during the pinch")
        host.scrollViewDidEndZooming(scroll, with: zoomView, atScale: 2.3)

        // 在基准比例轻捏后，纵向还有可滚区域，不能跳回页顶。
        scroll.setZoomScale(1, animated: false)
        scroll.contentOffset.y = 250
        host.scrollViewDidEndZooming(scroll, with: zoomView, atScale: 1)
        XCTAssertEqual(scroll.contentOffset.y, 250, accuracy: 0.5)

        host.scrollViewWillBeginZooming(scroll, with: zoomView)
        scroll.setZoomScale(0.6, animated: false)
        scroll.contentOffset.y = 175
        host.scrollViewDidEndZooming(scroll, with: zoomView, atScale: 0.6)
        update(size: paperSize, zoom: 0.6)
        XCTAssertEqual(scroll.zoomScale, 0.6, accuracy: 0.001)
        XCTAssertEqual(reportedZoom, 0.6, accuracy: 0.001)
        XCTAssertEqual(scroll.contentOffset.x, -scroll.contentInset.left, accuracy: 0.5)
        XCTAssertEqual(scroll.contentOffset.y, 175, accuracy: 0.5)
        let captured = try XCTUnwrap(host.currentReadingPosition())
        XCTAssertEqual(captured.zoomScale, 0.6, accuracy: 0.001)
        XCTAssertEqual(captured.normalizedCenter.y, (175 + boundsSize.height / 2) / (paperSize.height * 0.6), accuracy: 0.002)

        window.frame.size.width = 1050
        host.view.frame = window.bounds
        let resizedPaper = CGSize(width: 1038, height: paperSize.height * 1038 / paperSize.width)
        update(size: resizedPaper, zoom: 0.6)
        XCTAssertEqual(scroll.zoomScale, 0.6, accuracy: 0.001)
        let resized = try XCTUnwrap(host.currentReadingPosition())
        XCTAssertEqual(resized.normalizedCenter.y, captured.normalizedCenter.y, accuracy: 0.004)

        scroll.setZoomScale(1, animated: false)
        update(size: resizedPaper, zoom: 0.6, restore: ViewportRestoreRequest(position: captured))
        let restored = try XCTUnwrap(host.currentReadingPosition())
        XCTAssertEqual(restored.zoomScale, 0.6, accuracy: 0.001)
        XCTAssertEqual(restored.normalizedCenter.y, captured.normalizedCenter.y, accuracy: 0.004)

        scroll.setZoomScale(0.2, animated: false)
        host.scrollViewDidEndZooming(scroll, with: zoomView, atScale: 0.2)
        RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        XCTAssertEqual(scroll.zoomScale, scroll.minimumZoomScale, accuracy: 0.001)
        XCTAssertEqual(reportedZoom, scroll.minimumZoomScale, accuracy: 0.001)
        XCTAssertEqual(scroll.contentOffset.y, -scroll.contentInset.top, accuracy: 0.5)
        XCTAssertFalse(canvas.bouncesZoom)
        XCTAssertNotEqual(canvas.pinchGestureRecognizer?.isEnabled, true)
    }

    @MainActor
    func testHorizontalFitPageAndLandscapeKeepReleasedZoomAndAnchorAfterHostUpdate() throws {
        let bounds = CGSize(width: 1194, height: 760)
        for paper in [CGSize(width: 520, height: 720), CGSize(width: 1182, height: 420)] {
            let id = UUID()
            func content(_ enlarged: Bool) -> AnyView {
                AnyView((enlarged ? Color.gray : Color.white).frame(width: paper.width, height: paper.height))
            }
            let host = HorizontalPageZoomContainer<AnyView>.Controller(pageID: id, content: content(false))
            let window = UIWindow(frame: CGRect(origin: .zero, size: bounds))
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer { window.isHidden = true }
            host.view.frame = window.bounds

            var reports: [CGFloat] = []
            host.onZoomChanged = { reports.append($0) }
            func update(_ enlarged: Bool) {
                host.update(pageID: id, content: content(enlarged), isCurrentPage: true, paperSize: paper,
                            requiresTwoFingerPan: false, fingerDrawingEnabled: false, restoreRequest: nil)
                host.view.layoutIfNeeded()
            }
            update(false)
            RunLoop.main.run(until: Date().addingTimeInterval(0.03))

            let scroll = try XCTUnwrap(host.view as? UIScrollView)
            let zoomView = try XCTUnwrap(host.viewForZooming(in: scroll))
            XCTAssertEqual(scroll.minimumZoomScale, 0.5, accuracy: 0.001)
            for scale: CGFloat in [0.65, 2.2] {
                let reportCount = reports.count
                host.scrollViewWillBeginZooming(scroll, with: zoomView)
                scroll.setZoomScale(scale, animated: false)
                if scale > 1 { scroll.contentOffset = CGPoint(x: 120, y: 120) }
                host.scrollViewDidZoom(scroll)
                let pinchEndOffset = scroll.contentOffset
                let pinchEndInset = scroll.contentInset
                host.scrollViewDidEndZooming(scroll, with: zoomView, atScale: scale + 0.002)
                XCTAssertEqual(reports.count, reportCount, "SwiftUI writeback must be deferred")
                XCTAssertEqual(scroll.contentInset, pinchEndInset, "There is no new inset when the pinch ends")
                XCTAssertEqual(scroll.contentOffset.x, pinchEndOffset.x, accuracy: 0.5)
                XCTAssertEqual(scroll.contentOffset.y, pinchEndOffset.y, accuracy: 0.5)
                let position = try XCTUnwrap(host.currentReadingPosition())
                update(scale > 1)
                RunLoop.main.run(until: Date().addingTimeInterval(0.03))
                host.view.layoutIfNeeded()

                XCTAssertEqual(scroll.zoomScale, scale, accuracy: 0.001)
                XCTAssertEqual(try XCTUnwrap(reports.last), scale, accuracy: 0.001)
                host.scrollViewDidEndZooming(scroll, with: zoomView, atScale: scale)
                RunLoop.main.run(until: Date().addingTimeInterval(0.03))
                XCTAssertEqual(reports.count, reportCount + 1, "An identical final scale is not published again")
                XCTAssertEqual(scroll.contentOffset.x, pinchEndOffset.x, accuracy: 0.5)
                XCTAssertEqual(scroll.contentOffset.y, pinchEndOffset.y, accuracy: 0.5)
                XCTAssertEqual(host.currentReadingPosition(), position)
                if scale < 1 {
                    XCTAssertEqual(zoomView.frame.midX, scroll.bounds.midX, accuracy: 0.5)
                    XCTAssertEqual(zoomView.frame.midY, scroll.bounds.midY, accuracy: 0.5)
                }
            }
        }
    }

    @MainActor
    func testLandscapeVerticalViewportRetainsSubHundredPercentAndCentersDocument() throws {
        let pageID = UUID()
        let size = CGSize(width: 1194, height: 760)
        let pageHeight: CGFloat = 1673
        let content = AnyView(Color.white.frame(width: size.width, height: pageHeight).reportEditorPageFrame(pageID))
        let host = EditorViewport<AnyView>.Controller(content: content, scrollDirection: .vertical)
        var reportedZoom: CGFloat = 1
        host.onZoomChanged = { reportedZoom = $0 }
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        host.view.frame = window.bounds
        host.update(
            content: content, pageID: pageID, scrollDirection: .vertical,
            requiresTwoFingerPan: false, fingerDrawingEnabled: false,
            lastPagePaperSize: nil, pageCount: 1, currentPageNumber: 1,
            expectedPageFrames: [pageID: CGRect(x: 0, y: 0, width: size.width, height: pageHeight)],
            restoreRequest: nil, pullToAddEnabled: false, floatingPageNumberEnabled: false,
            onThreeFingerSwipeDown: nil
        )
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        host.view.layoutIfNeeded()

        let scroll = try XCTUnwrap(host.view as? UIScrollView)
        let expectedFloor = (size.height - 2 * EditorCanvasMetrics.verticalOuterPadding) / pageHeight
        XCTAssertEqual(scroll.minimumZoomScale, expectedFloor, accuracy: 0.001)
        let zoomView = host.viewForZooming(in: scroll)
        host.scrollViewWillBeginZooming(scroll, with: zoomView)
        scroll.setZoomScale(0.6, animated: false)
        host.scrollViewDidEndZooming(scroll, with: zoomView, atScale: 0.6)
        RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        XCTAssertEqual(scroll.zoomScale, 0.6, accuracy: 0.001)
        XCTAssertEqual(reportedZoom, 0.6, accuracy: 0.001)
        XCTAssertEqual(scroll.contentSize.width, size.width * 0.6, accuracy: 0.5)
        XCTAssertEqual(scroll.contentOffset.x, -scroll.contentInset.left, accuracy: 0.5)
        let position = try XCTUnwrap(host.currentReadingPosition())
        XCTAssertEqual(position.zoomScale, 0.6, accuracy: 0.001)
    }

    @MainActor
    func testVerticalShortPageZoomSurvivesRootViewUpdate() throws {
        let pageID = UUID()
        let size = CGSize(width: 1194, height: 760)
        let pageHeight: CGFloat = 420
        func content(_ emphasized: Bool) -> AnyView {
            AnyView((emphasized ? Color.gray : Color.white)
                .frame(width: size.width, height: pageHeight).reportEditorPageFrame(pageID))
        }
        let host = EditorViewport<AnyView>.Controller(content: content(false), scrollDirection: .vertical)
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        host.view.frame = window.bounds
        var reportedZoom: CGFloat = 1
        func update(_ emphasized: Bool) {
            host.update(
                content: content(emphasized), pageID: pageID, scrollDirection: .vertical,
                requiresTwoFingerPan: false, fingerDrawingEnabled: false,
                lastPagePaperSize: nil, pageCount: 1, currentPageNumber: 1,
                expectedPageFrames: [pageID: CGRect(x: 0, y: 0, width: size.width, height: pageHeight)],
                restoreRequest: nil, pullToAddEnabled: false, floatingPageNumberEnabled: false,
                onThreeFingerSwipeDown: nil
            )
            host.view.layoutIfNeeded()
        }
        host.onZoomChanged = { scale in
            reportedZoom = scale
            update(scale > 1)
        }
        update(false)
        RunLoop.main.run(until: Date().addingTimeInterval(0.03))

        let scroll = try XCTUnwrap(host.view as? UIScrollView)
        let zoomView = try XCTUnwrap(host.viewForZooming(in: scroll))
        XCTAssertTrue(host.children.first?.view.superview === zoomView, "UIKit must transform a separate wrapper")
        XCTAssertEqual(scroll.minimumZoomScale, 0.5, accuracy: 0.001)
        for scale: CGFloat in [0.65, 2.2] {
            let previousReport = reportedZoom
            host.scrollViewWillBeginZooming(scroll, with: zoomView)
            scroll.setZoomScale(scale, animated: false)
            if scale > 1 { scroll.contentOffset = CGPoint(x: 340, y: 120) }
            host.scrollViewDidZoom(scroll)
            let offset = scroll.contentOffset
            let inset = scroll.contentInset
            host.scrollViewDidEndZooming(scroll, with: zoomView, atScale: scale + 0.002)
            XCTAssertEqual(reportedZoom, previousReport, accuracy: 0.001)
            XCTAssertEqual(scroll.contentInset, inset)
            let position = try XCTUnwrap(host.currentReadingPosition())
            RunLoop.main.run(until: Date().addingTimeInterval(0.03))
            host.view.layoutIfNeeded()

            XCTAssertEqual(scroll.zoomScale, scale, accuracy: 0.001)
            XCTAssertEqual(reportedZoom, scale, accuracy: 0.001)
            XCTAssertEqual(scroll.contentSize.width, size.width * scale, accuracy: 0.5)
            XCTAssertEqual(scroll.contentSize.height, pageHeight * scale, accuracy: 0.5)
            XCTAssertEqual(scroll.contentOffset.x, offset.x, accuracy: 0.5)
            XCTAssertEqual(scroll.contentOffset.y, offset.y, accuracy: 0.5)
            XCTAssertEqual(host.currentReadingPosition(), position)
            if scale < 1 {
                XCTAssertEqual(zoomView.frame.midX, scroll.bounds.midX, accuracy: 0.5)
                XCTAssertEqual(zoomView.frame.midY, scroll.bounds.midY, accuracy: 0.5)
            }
        }
    }

    func testCenteringInsetsAreContinuousAcrossToolbarAndFitBoundaries() {
        let bounds = CGSize(width: 900, height: 700)
        let top: CGFloat = 46
        for freeHeight in [0, top - 6, top, 2 * top] {
            func insets(delta: CGFloat) -> UIEdgeInsets {
                ViewportPositionMath.centeringInsets(bounds: bounds,
                    content: CGSize(width: bounds.width + delta, height: bounds.height - freeHeight + delta),
                    topPadding: top, bottomPadding: 6)
            }
            let before = insets(delta: -0.05)
            let after = insets(delta: 0.05)
            XCTAssertEqual(before.top, after.top, accuracy: 0.1)
            XCTAssertEqual(before.bottom, after.bottom, accuracy: 0.1)
            XCTAssertEqual(before.left, after.left, accuracy: 0.1)
        }
    }

    func testHorizontalPagingOnlyTakesOutwardSwipesAtZoomedPaperEdges() {
        func canPage(_ x: CGFloat, _ y: CGFloat = 0, at offset: CGFloat) -> Bool {
            ViewportPositionMath.canPageHorizontally(motion: CGPoint(x: x, y: y), offset: offset,
                                                     boundsWidth: 600, contentWidth: 960, inset: .zero)
        }
        XCTAssertFalse(canPage(100, at: 180))
        XCTAssertFalse(canPage(-100, at: 180))
        XCTAssertFalse(canPage(-100, at: 0))
        XCTAssertFalse(canPage(100, at: 360))
        XCTAssertFalse(canPage(20, 100, at: 0))
        XCTAssertTrue(canPage(100, at: 0))
        XCTAssertTrue(canPage(-100, at: 360))
    }

    @MainActor
    func testHorizontalPagerYieldsToActiveInnerZoomAndResumesAtFit() throws {
        let pageID = UUID()
        let size = CGSize(width: 820, height: 900)
        let content = AnyView(Color.white.frame(width: size.width, height: size.height))
        let viewport = CanvasViewport()
        let outer = EditorViewport<AnyView>.Controller(content: AnyView(EmptyView()), scrollDirection: .horizontal)
        outer.canvasViewport = viewport
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.rootViewController = outer
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let pager = try XCTUnwrap(outer.view as? UIScrollView)
        pager.frame = window.bounds
        let inner = HorizontalPageZoomContainer<AnyView>.Controller(pageID: pageID, content: content)
        inner.canvasViewport = viewport
        outer.addChild(inner)
        pager.addSubview(inner.view)
        inner.didMove(toParent: outer)
        inner.view.frame = window.bounds
        inner.update(pageID: pageID, content: content, isCurrentPage: true, paperSize: size,
                     requiresTwoFingerPan: false, fingerDrawingEnabled: false, restoreRequest: nil)
        let pageScroll = try XCTUnwrap(inner.view as? UIScrollView)
        let zoomView = try XCTUnwrap(inner.viewForZooming(in: pageScroll))

        XCTAssertTrue(pager.gestureRecognizerShouldBegin(pager.panGestureRecognizer))
        inner.scrollViewWillBeginZooming(pageScroll, with: zoomView)
        XCTAssertFalse(pager.gestureRecognizerShouldBegin(pager.panGestureRecognizer),
                       "The outer pan must yield while pinching even before the scale changes")
        pageScroll.setZoomScale(2.2, animated: false)
        inner.scrollViewDidEndZooming(pageScroll, with: zoomView, atScale: 2.2)
        XCTAssertFalse(pager.gestureRecognizerShouldBegin(pager.panGestureRecognizer),
                       "A one-finger pan on a zoomed-in page belongs to that page, not the pager")
        inner.scrollViewWillBeginZooming(pageScroll, with: zoomView)
        pageScroll.setZoomScale(1, animated: false)
        inner.scrollViewDidEndZooming(pageScroll, with: zoomView, atScale: 1)
        XCTAssertTrue(pager.gestureRecognizerShouldBegin(pager.panGestureRecognizer))
    }

    @MainActor
    func testHorizontalPageActivationInheritsSettledZoomInEitherUpdateOrder() throws {
        let bounds = CGSize(width: 900, height: 700)
        let papers = [CGSize(width: 880, height: 1800), CGSize(width: 700, height: 500)]
        let ids = [UUID(), UUID()]
        let bridge = EditorViewportPositionBridge()
        let root = UIViewController()
        let window = UIWindow(frame: CGRect(origin: .zero, size: bounds))
        window.rootViewController = root
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        func content(_ i: Int) -> AnyView {
            AnyView(Color.white.frame(width: papers[i].width, height: papers[i].height))
        }
        let hosts = ids.indices.map { i in
            let host = HorizontalPageZoomContainer<AnyView>.Controller(pageID: ids[i], content: content(i))
            host.positionBridge = bridge
            root.addChild(host)
            root.view.addSubview(host.view)
            host.view.frame = window.bounds
            host.didMove(toParent: root)
            return host
        }
        func update(_ i: Int, current: Bool) {
            hosts[i].update(pageID: ids[i], content: content(i), isCurrentPage: current, paperSize: papers[i],
                            requiresTwoFingerPan: false, fingerDrawingEnabled: false, restoreRequest: nil)
            hosts[i].view.layoutIfNeeded()
        }
        let scrolls = try hosts.map { try XCTUnwrap($0.view as? UIScrollView) }
        func pinch(_ i: Int, to scale: CGFloat) {
            let scroll = scrolls[i]
            let view = hosts[i].viewForZooming(in: scroll)
            hosts[i].scrollViewWillBeginZooming(scroll, with: view)
            scroll.setZoomScale(scale, animated: false)
            hosts[i].scrollViewDidEndZooming(scroll, with: view, atScale: scale)
        }

        update(0, current: true)
        update(1, current: false)
        for scale: CGFloat in [1.6, 0.75, 0.39] {
            pinch(0, to: scale)
            update(1, current: false)
            let expected = max(scale, scrolls[1].minimumZoomScale)
            XCTAssertEqual(scrolls[1].zoomScale, expected, accuracy: 0.001, "Incoming swipe preview inherits zoom")
            update(0, current: false)
            update(1, current: true)
            XCTAssertEqual(scrolls[1].zoomScale, expected, accuracy: 0.001)
            XCTAssertEqual(scrolls[1].contentOffset.y, -scrolls[1].contentInset.top, accuracy: 0.5)
            update(0, current: true)
            update(1, current: false)
            XCTAssertEqual(scrolls[0].zoomScale, expected, accuracy: 0.001, "Return inherits the active page's legal zoom")
        }
    }

    @MainActor
    func testVerticalViewportSidebarResizeAndLastPageJumpKeepTargetPage() throws {
        let pageIDs = (0..<5).map { _ in UUID() }
        let lastPageID = pageIDs[4]
        let bridge = EditorViewportPositionBridge()
        let canvasViewport = CanvasViewport()
        var reportedPageIDs: [UUID] = []

        func makeContent(width: CGFloat) -> AnyView {
            AnyView(
                LazyVStack(spacing: 18) {
                    ForEach(pageIDs, id: \.self) { id in
                        let paperWidth = max(1, width - 40)
                        let paperHeight = paperWidth * 1.333
                        Color.white
                            .frame(width: paperWidth, height: paperHeight)
                            .frame(maxWidth: .infinity)
                            .reportEditorPageFrame(id)
                    }
                }
                .padding(.vertical, 16)
            )
        }

        let controller = EditorViewport<AnyView>.Controller(
            content: makeContent(width: 820),
            scrollDirection: .vertical
        )
        controller.canvasViewport = canvasViewport
        controller.positionBridge = bridge
        controller.onPageChanged = { reportedPageIDs.append($0) }

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 820, height: 960))
        window.rootViewController = controller
        window.makeKeyAndVisible()

        func expectedFrames(width: CGFloat) -> [UUID: CGRect] {
            var frames: [UUID: CGRect] = [:]
            let paperWidth = max(1, width - 40)
            let paperHeight = paperWidth * 1.333
            var y: CGFloat = 16
            for id in pageIDs {
                frames[id] = CGRect(x: 0, y: y, width: width, height: paperHeight)
                y += paperHeight + 18
            }
            return frames
        }

        func updateLayout(width: CGFloat, targetPageID: UUID, restore: ViewportRestoreRequest? = nil) {
            window.frame = CGRect(x: 0, y: 0, width: width, height: 960)
            controller.view.frame = window.bounds
            controller.update(
                content: makeContent(width: width),
                pageID: targetPageID,
                scrollDirection: .vertical,
                requiresTwoFingerPan: false,
                fingerDrawingEnabled: false,
                lastPagePaperSize: nil,
                pageCount: pageIDs.count,
                currentPageNumber: (pageIDs.firstIndex(of: targetPageID) ?? 0) + 1,
                expectedPageFrames: expectedFrames(width: width),
                restoreRequest: restore,
                pullToAddEnabled: false,
                floatingPageNumberEnabled: false,
                onThreeFingerSwipeDown: nil
            )
            controller.view.setNeedsLayout()
            controller.view.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.08))
            controller.view.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }

        // 1. 初始满宽停在第 1 页。
        updateLayout(width: 820, targetPageID: pageIDs[0])

        // 2. 打开侧栏（视口收窄至 530）并点击最后一个缩略图（第 5 页）。
        updateLayout(width: 530, targetPageID: lastPageID)
        XCTAssertEqual(bridge.captureReadingPosition(scrollDirection: .vertical, currentPageID: lastPageID, pendingRestore: nil)?.pageID, lastPageID)
        XCTAssertFalse(reportedPageIDs.contains(pageIDs[3]),
                       "打开侧栏跳到最后一页不得误落到前一页，实际回调：\(reportedPageIDs)")

        // 3. 收起侧栏（视口恢复 820），应保持在最后一页且视口中心确实落在第 5 页纸内，不回退到前一页。
        reportedPageIDs.removeAll()
        updateLayout(width: 820, targetPageID: lastPageID)
        let afterClose = bridge.captureReadingPosition(scrollDirection: .vertical, currentPageID: lastPageID, pendingRestore: nil)
        XCTAssertEqual(afterClose?.pageID, lastPageID)
        XCTAssertTrue(reportedPageIDs.isEmpty,
                      "收起侧栏重布局时不应改写当前页，实际回调：\(reportedPageIDs)")
        let scroll = try XCTUnwrap(controller.view as? UIScrollView)
        let paperHeight820: CGFloat = (820 - 40) * 1.333
        let page5MinY820: CGFloat = 16 + 4 * (paperHeight820 + 18)
        let page5MaxY820: CGFloat = page5MinY820 + paperHeight820
        let viewportMidY = scroll.contentOffset.y + scroll.bounds.height / 2
        XCTAssertGreaterThanOrEqual(
            viewportMidY, page5MinY820 - 20,
            "收起侧栏后视口中心应跟随第 5 页一起下移，实际 midY=\(viewportMidY)，第 5 页区间=\(page5MinY820)...\(page5MaxY820)，contentSize=\(scroll.contentSize)，bounds=\(scroll.bounds)，offset=\(scroll.contentOffset)"
        )
        XCTAssertLessThanOrEqual(viewportMidY, page5MaxY820 + 20)

        // Both a normal programmatic page change and a PDF outline jump retain the zoom.
        for scale: CGFloat in [1.6, 0.75] {
            let zoomView = controller.viewForZooming(in: scroll)
            controller.scrollViewWillBeginZooming(scroll, with: zoomView)
            scroll.setZoomScale(scale, animated: false)
            controller.scrollViewDidEndZooming(scroll, with: zoomView, atScale: scale)
            let first = pageIDs[0]
            updateLayout(width: 820, targetPageID: first)
            XCTAssertEqual(scroll.zoomScale, scale, accuracy: 0.001)
            XCTAssertEqual(controller.currentReadingPosition()?.pageID, first)
            let target = pageIDs[2]
            let request = ViewportRestoreRequest(position: NotebookReadingPosition(
                pageID: target, zoomScale: scale, minimum: NotebookReadingPosition.absoluteMinimumZoom
            ), alignToPageStart: true)
            updateLayout(width: 820, targetPageID: target, restore: request)
            XCTAssertEqual(scroll.zoomScale, scale, accuracy: 0.001)
            XCTAssertEqual(controller.currentReadingPosition()?.pageID, target)
            XCTAssertEqual(scroll.contentOffset.y, try XCTUnwrap(expectedFrames(width: 820)[target]).minY * scale, accuracy: 0.5)
        }
    }

    func testVerticalSamePagePDFJumpRecordsOriginWhenViewportWillScroll() {
        let p1 = UUID()
        let p2 = UUID()
        let pageFrame = CGRect(x: 0, y: 16, width: 820, height: 1400)

        // 已经在页顶附近且 100% 缩放：同页目录点击不会移动视口，不产生冗余记录。
        let atTopWillMove = ViewportPositionMath.verticalTopJumpMovesViewport(
            currentOffsetY: 18,
            pageFrame: pageFrame,
            boundsHeight: 800,
            contentHeight: 2800,
            contentInset: .zero
        )
        XCTAssertFalse(atTopWillMove)
        XCTAssertFalse(
            PDFJumpHistory.shouldRecordOrigin(
                NotebookReadingPosition(pageID: p1, zoomScale: 1.0, normalizedCenter: CGPoint(x: 0.5, y: 0.28)),
                targetPageID: p1,
                samePageWillScroll: atTopWillMove
            )
        )

        // 纵向 100% 已滚到同一页下方：点击同页目录或内链会回顶，必须记录原位以便一键返回。
        let scrolledDownWillMove = ViewportPositionMath.verticalTopJumpMovesViewport(
            currentOffsetY: 560,
            pageFrame: pageFrame,
            boundsHeight: 800,
            contentHeight: 2800,
            contentInset: .zero
        )
        XCTAssertTrue(scrolledDownWillMove)
        XCTAssertTrue(
            PDFJumpHistory.shouldRecordOrigin(
                NotebookReadingPosition(pageID: p1, zoomScale: 1.0, normalizedCenter: CGPoint(x: 0.5, y: 0.68)),
                targetPageID: p1,
                samePageWillScroll: scrolledDownWillMove
            )
        )

        // 跨页必记，已缩放但未移动的同页跳转不重复记。
        XCTAssertTrue(
            PDFJumpHistory.shouldRecordOrigin(
                NotebookReadingPosition(pageID: p1),
                targetPageID: p2,
                samePageWillScroll: false
            )
        )
        XCTAssertFalse(
            PDFJumpHistory.shouldRecordOrigin(
                NotebookReadingPosition(pageID: p1, zoomScale: 2.0),
                targetPageID: p1,
                samePageWillScroll: false
            )
        )
    }

    func testVisiblePagePrefersContainingTallPageOverCloserShortNeighborMidpoint() {
        let tallRollPage = UUID()
        let shortPage = UUID()
        let frames: [UUID: CGRect] = [
            tallRollPage: CGRect(x: 0, y: 16, width: 820, height: 4000),
            shortPage: CGRect(x: 0, y: 4034, width: 820, height: 900)
        ]

        // 视口中心在 y=3600（仍在长页内 416pt，但距短页中点 4484 比长页中点 2016 更近）：必须判为长页。
        XCTAssertEqual(
            ViewportPositionMath.visiblePageID(
                for: CGPoint(x: 410, y: 3600),
                in: frames,
                scrollDirection: .vertical
            ),
            tallRollPage
        )

        // 落在页间 18pt 间隙时按到页面边界的距离判最近页。
        XCTAssertEqual(
            ViewportPositionMath.visiblePageID(
                for: CGPoint(x: 410, y: 4020),
                in: frames,
                scrollDirection: .vertical
            ),
            tallRollPage
        )
        XCTAssertEqual(
            ViewportPositionMath.visiblePageID(
                for: CGPoint(x: 410, y: 4030),
                in: frames,
                scrollDirection: .vertical
            ),
            shortPage
        )
    }

    @MainActor
    func testClearedRestoreRequestIsNotAppliedAfterSwitchingTargetPage() throws {
        let p1 = UUID()
        let p2 = UUID()
        let p3 = UUID()
        let pageIDs = [p1, p2, p3]
        let width: CGFloat = 820
        let height: CGFloat = 960
        let expected: [UUID: CGRect] = [
            p1: CGRect(x: 0, y: 0, width: width, height: height),
            p2: CGRect(x: width, y: 0, width: width, height: height),
            p3: CGRect(x: width * 2, y: 0, width: width, height: height)
        ]

        let makeContent: () -> AnyView = {
            AnyView(
                LazyHStack(spacing: 0) {
                    ForEach(pageIDs, id: \.self) { id in
                        Color.white
                            .frame(width: width, height: height)
                            .reportEditorPageFrame(id)
                    }
                }
            )
        }

        // 先在未挂入 window（布局未就绪）时下发一个指向 p3 的恢复请求。
        let controller = EditorViewport<AnyView>.Controller(
            content: makeContent(),
            scrollDirection: .horizontal
        )
        let staleRestore = ViewportRestoreRequest(position: NotebookReadingPosition(
            pageID: p3,
            zoomScale: 2.5,
            normalizedCenter: CGPoint(x: 0.7, y: 0.7)
        ))
        controller.update(
            content: makeContent(),
            pageID: p3,
            scrollDirection: .horizontal,
            requiresTwoFingerPan: false,
            fingerDrawingEnabled: false,
            lastPagePaperSize: nil,
            pageCount: 3,
            currentPageNumber: 3,
            expectedPageFrames: expected,
            restoreRequest: staleRestore,
            pullToAddEnabled: false,
            floatingPageNumberEnabled: false,
            onThreeFingerSwipeDown: nil
        )

        // 在旧恢复请求真正应用前，SwiftUI 已切到 p2 并清空 restoreRequest。
        controller.update(
            content: makeContent(),
            pageID: p2,
            scrollDirection: .horizontal,
            requiresTwoFingerPan: false,
            fingerDrawingEnabled: false,
            lastPagePaperSize: nil,
            pageCount: 3,
            currentPageNumber: 2,
            expectedPageFrames: expected,
            restoreRequest: nil,
            pullToAddEnabled: false,
            floatingPageNumberEnabled: false,
            onThreeFingerSwipeDown: nil
        )

        // 挂载布局生效后，视口应落在 p2，绝不能再应用已清空的 p3 恢复请求。
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: height))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        controller.view.frame = window.bounds
        controller.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        controller.view.layoutIfNeeded()

        let scroll = try XCTUnwrap(controller.view as? UIScrollView)
        XCTAssertEqual(scroll.contentOffset.x, width, accuracy: 2.0,
                       "清空旧恢复请求并切到第 2 页后，视口应停在第 2 页而非旧的第 3 页，offset=\(scroll.contentOffset)")

        // 同时验证横向内层容器也会在 restoreRequest 变 nil 时撤销尚未应用的旧缩放请求。
        let inner = HorizontalPageZoomContainer<AnyView>.Controller(
            pageID: p2,
            content: AnyView(Color.white.frame(width: 680, height: 900))
        )
        let innerRestore = ViewportRestoreRequest(position: NotebookReadingPosition(
            pageID: p2,
            zoomScale: 3.0,
            normalizedCenter: CGPoint(x: 0.8, y: 0.8)
        ))
        inner.update(
            pageID: p2,
            content: AnyView(Color.white.frame(width: 680, height: 900)),
            isCurrentPage: true,
            paperSize: CGSize(width: 680, height: 900),
            requiresTwoFingerPan: false,
            fingerDrawingEnabled: false,
            restoreRequest: innerRestore
        )
        inner.update(
            pageID: p2,
            content: AnyView(Color.white.frame(width: 680, height: 900)),
            isCurrentPage: true,
            paperSize: CGSize(width: 680, height: 900),
            requiresTwoFingerPan: false,
            fingerDrawingEnabled: false,
            restoreRequest: nil
        )
        let innerWindow = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: height))
        innerWindow.rootViewController = inner
        innerWindow.makeKeyAndVisible()
        inner.view.frame = innerWindow.bounds
        inner.view.layoutIfNeeded()
        let innerScroll = try XCTUnwrap(inner.view as? UIScrollView)
        XCTAssertEqual(innerScroll.zoomScale, 1.0, accuracy: 0.01,
                       "横向内层在 restoreRequest 置空后不应继续应用废弃缩放请求")
    }
}
