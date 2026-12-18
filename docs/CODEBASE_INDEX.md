# Inkleaf 代码库轻量索引（Codebase Index）

> 供新会话与分支 Agent 快速定位模块入口、常查文件、关键符号与对应测试；修改前请直接读取对应文件核实实现细节。

## 1. Git 基线与刷新方式

- **代码基线提交**：`00acb920e84813eefafaf82d6bf5278b8d58033d`（短哈希 `00acb92`，分支 `sorry211311482-ui/指挥分支`）
- **覆盖范围**：`Inkleaf/`（106 文件 / 48639 行）、`InkleafTests/`（41 文件 / 449 用例）、`InkleafUITests/`（28 文件 / 151 用例）
- **关联既有文档**：架构约定见 `ARCHITECTURE.md`，功能验收清单见 `feature_list.json`，会话进度见 `claude-progress.txt`，构建脚本见 `init.sh`。
- **版本变化时如何检查与刷新**：
  ```bash
  ./init.sh index-check   # 校验自基线提交以来源码/测试/project.yml 是否有变动（0=最新，1=需刷新）
  ./init.sh index         # 重新扫描源码与测试，刷新 docs/CODEBASE_INDEX.md 与 docs/codebase-index.json
  ```
  若 `index-check` 报过期或新增/重命名了 Swift 文件，先执行 `./init.sh index` 再开新分支任务；刷新耗时 < 0.2s。

## 2. 模块入口总览（`Inkleaf/`）

| 模块 | 职责 | 文件数 | 代表入口与核心符号 |
| --- | --- | ---: | --- |
| `Inkleaf/App/` | 应用入口、根视图、多标签管理与性能测试夹具 | 4 | `PerformanceFixture.swift` (PerformanceProbe, PerformanceFixture)；`OpenNotebookTabs.swift` (OpenNotebookTabs, EditorRoute, EditorHostView)；`RootView.swift` (RootView) |
| `Inkleaf/Library/` | 书架、文件夹、排序、收藏、最近删除与 PDF 真实封面 | 11 | `LibraryModel.swift` (PaperTemplateCategory, PaperTemplate, CoverCategory)；`LibraryView.swift` (LibraryView, LibraryDateFormatter, Coordinator)；`NewNotebookSheet.swift` (NotebookCreationRequest, NewNotebookSheet, GalleryFocus) |
| `Inkleaf/Editor/` | 编辑器主视图、双层视口滚动缩放、数据模型、三层顶栏与侧栏/更多菜单 | 24 | `EditorView.swift` (FindMatch, Kind, PDFTextPointerPolicy)；`EditorViewport.swift` (PullToAddPageMetrics, HorizontalPageZoomContainer, Controller)；`FloatingToolBar.swift` (FloatingToolBar) |
| `Inkleaf/Canvas/` | PencilKit 画布封装、工具状态、手写/悬停预览策略、纸张模板与套索变换 | 7 | `DrawingCanvas.swift` (PenKind, PenSettings, FavoritePen)；`CanvasController.swift` (CanvasController, PencilDoubleTapAction, Effect)；`PaperBackground.swift` (PaperPatternRenderer, PaperBackground, SurfaceView) |
| `Inkleaf/Elements/` | 文本框、图片裁剪变换、形状拟合、混合选区与剪贴板 | 12 | `PageLassoSelection.swift` (PageLassoSelection, LassoTransformPreview, PageLassoMoveSurface)；`PageElementsView.swift` (PageElementsView, TapeElementsView, ShapeDrawingSurface)；`TextBoxEditor.swift` (TextBoxLabel, TextBoxSelection, TextBoxEditor) |
| `Inkleaf/PDF/` | PDF 导入、满幅渲染变换、高清页位图 LRU 缓存/预渲染、目录链接与划词选择 | 11 | `PDFTextSelectionView.swift` (PDFTextSelectionInteractionMode, PDFSelectionHandleKind, PDFSelectionOverlayLayout)；`PDFDocumentCache.swift` (PDFPageRenderRequest, PDFDocumentCache)；`PDFPageOCRService.swift` (PDFPageOCRService, ResolutionError, Piece) |
| `Inkleaf/Search/` | 全文搜索（PDF/文本/手写）、Vision 手写 OCR 与增量索引协调器 | 4 | `NotebookTextIndex.swift` (NotebookTextIndex, Entry, PDFTextSnapshot)；`FindIndexer.swift` (FindIndexer)；`NotebookSearchIndexCoordinator.swift` (NotebookSearchIndexCoordinator) |
| `Inkleaf/AI/` | 原生 AI 侧边栏、OpenAI/Anthropic SSE 流式客户端、Keychain、Markdown/LaTeX 与回写桥接 | 19 | `AIMarkdownMathView.swift` (AIParseCache, AITableAlignment, AIMarkdownListItem)；`EditorAISidebarView.swift` (EditorAISidebarView, AIPageActionFailurePresentation, ActionKind)；`AISettingsSheet.swift` (AISettingsSheet) |
| `Inkleaf/Export/` | PDF / PNG / 原生 .inkleaf 导出与系统分享 | 2 | `PageExporter.swift` (PageExporter)；`ShareSheet.swift` (ExportedFile, ShareSheet) |
| `Inkleaf/Storage/` | NotebookStore 磁盘持久化、Page/PaperFormat 模型与 iCloud 镜像 | 3 | `NotebookStore.swift` (Page, NotebookDocument, NotebookStore)；`PaperFormat.swift` (PaperSize, PaperColor, PaperFormat)；`CloudSync.swift` (CloudSync) |
| `Inkleaf/Settings/` | 书写、翻页与 AI 偏好设置视图 | 1 | `SettingsView.swift` (SettingsView) |
| `Inkleaf/WebImport/` |  | 8 | `WebImportSheetView.swift` (WebImportSourceURLHook, WebImportCoordinatorFactory, StubWebImportCoordinator)；`WebPDFGenerator.swift` (WebPDFGenerator)；`WebContentExtractor.swift` (WebContentExtractor) |

## 3. 高频跨文件链路与关键符号（含实时行号）

### 3.1 PDF 拖选文字（高缩放 / 阅读模式 / 长按 / AI 浮条）
- `Inkleaf/PDF/PDFTextSelectionView.swift` — `PDFTextSelectionInteractionMode`:L6, `PDFSelectionOverlayLayout`:L22, `PDFSelectionHandleLogic`:L296, `PDFSelectionDragLogic`:L344, `PDFTextSelectionView`:L564, `PDFTextSelectionGestureView`:L1195, `hitTest(_:with:)`:L1317, `detachSecondaryRecognizers`:L1373, `PDFTextSelectionDragRecognizer`:L1396
- `Inkleaf/Editor/EditorView.swift` — `PDFTextPointerPolicy.requiresTwoFingerPan`:L32, `pdfTextSelectionLayer`:L2349, `pdfPassiveTextSelectionEnabled`:L2401, `handlePDFTextAIAction`:L1539
- `Inkleaf/Editor/GoodNotesTopChrome.swift` — `primaryToolGroup (tool.pdfText)`:L467

### 3.2 PDF 满幅放大渲染、翻页缓存预渲染与 120Hz 横向翻页
- `Inkleaf/PDF/PDFPageView.swift` — `PDFPageRenderer.drawingTransform`:L39, `PDFPageRenderer.draw`:L90, `PDFPageView / TiledPDFView`:L161, `PDFTiledLayer`:L396, `PDFThumbnailView`:L435
- `Inkleaf/PDF/PDFDocumentCache.swift` — `PDFDocumentCache`:L23, `effectivePageRenderScale`:L140, `cachedPageImage / loadPageImage`:L288, `prefetchPages`:L372
- `Inkleaf/PDF/PDFOutlineAndLinks.swift` — `PDFLinkExtractor.links`:L166, `PDFLinkExtractor.annotationRect`:L300
- `Inkleaf/Editor/EditorViewport.swift` — `HorizontalPageZoomContainer`:L93, `EditorViewport.Controller`:L646, `handleHorizontalUserScroll`:L1242, `scrollViewDidEndDecelerating`:L1331, `reportVisiblePage`:L1682
- `Inkleaf/Editor/EditorModel.swift` — `ensureDrawingLoadedAsync`:L123, `capturePreviewAsync`:L200, `setCurrentPage`:L426, `saveNow`:L766
- `Inkleaf/Editor/EditorView.swift` — `horizontalPageWidth`:L1958, `prefetchNeighborPDFPages`:L1862
- `Inkleaf/Storage/NotebookStore.swift` — `hasDrawingFile / loadDrawingWithByteCount`:L242

### 3.3 原生 AI 侧边栏、流式对话引擎与笔记/闪卡回写
- `Inkleaf/AI/AIContracts.swift` — `AIQuickAction / AIQuoteContext`:L288, `AIModuleHooks`:L730
- `Inkleaf/AI/AIModuleBootstrap.swift` — `AIModuleBootstrap.install`:L14
- `Inkleaf/AI/AIStreamingClient.swift` — `AISSEParser`:L4, `AIStreamingClient`:L90, `streamChat`:L228
- `Inkleaf/AI/AIChatController.swift` — `AIChatController`:L15, `triggerQuickAction`:L375, `send`:L796
- `Inkleaf/AI/AINotebookBridge.swift` — `extractPageContext`:L22, `insertTextNote`:L156, `insertFlashcardPage`:L203
- `Inkleaf/AI/EditorAISidebarView.swift` — `EditorAISidebarView`:L5
- `Inkleaf/AI/AIMarkdownMathView.swift` — `AIMarkdownMathView`:L2825
- `Inkleaf/Editor/EditorView.swift` — `aiNotebookCallbacks`:L1334, `insertAINote / insertAIFlashcard`:L1448, `requestAIPageContext`:L1495

### 3.4 Apple Pencil 双击、书写、悬停/落笔预览与三层工具栏/更多菜单
- `Inkleaf/Editor/EditorViewport.swift` — `UIPencilInteraction`:L743, `didReceiveTap`:L837
- `Inkleaf/Editor/EditorView.swift` — `handlePencilTap`:L1092
- `Inkleaf/Canvas/CanvasController.swift` — `PencilDoubleTapAction`:L71
- `Inkleaf/Canvas/DrawingCanvas.swift` — `DrawingToolState`:L171, `selectPreviousTool`:L436, `PencilHoverPreviewPolicy`:L684, `DrawingCanvas`:L908
- `Inkleaf/Editor/GoodNotesTopChrome.swift` — `GoodNotesChromeMetrics`:L3, `GoodNotesTopChrome`:L22
- `Inkleaf/Editor/FloatingToolBar.swift` — `FloatingToolBar`:L8
- `Inkleaf/Editor/EditorMoreMenuView.swift` — `EditorMoreMenuView`:L6

### 3.5 全文查找、手写 OCR 增量索引与书架持久化
- `Inkleaf/Search/FindIndexer.swift` — `FindIndexer`:L7
- `Inkleaf/Search/NotebookSearchIndexCoordinator.swift` — `NotebookSearchIndexCoordinator`:L11
- `Inkleaf/Search/NotebookTextIndex.swift` — `NotebookTextIndexStore`:L74
- `Inkleaf/Library/LibraryModel.swift` — `LibraryModel`:L569

## 4. 全量源文件清单（`Inkleaf/`）

- **`Inkleaf/App/`**：
  - `Inkleaf/App/InkleafApp.swift` (37L) — `InkleafApp`:L5
  - `Inkleaf/App/OpenNotebookTabs.swift` (180L) — `OpenNotebookTabs`:L6, `EditorRoute`:L114, `EditorHostView`:L138
  - `Inkleaf/App/PerformanceFixture.swift` (302L) — `PerformanceProbe`:L9, `PerformanceFixture`:L80
  - `Inkleaf/App/RootView.swift` (73L) — `RootView`:L15
- **`Inkleaf/Library/`**：
  - `Inkleaf/Library/CoverArtworkView.swift` (441L) — `CoverArtworkRenderer`:L5, `CoverView`:L386
  - `Inkleaf/Library/LibraryModel.swift` (1333L) — `PaperTemplateCategory`:L8, `PaperTemplate`:L27, `CoverCategory`:L97, `CoverStyle`:L116, `NotebookKind`:L186
  - `Inkleaf/Library/LibraryNewMenuPopover.swift` (277L) — `LibraryNewMenuPopover`:L7
  - `Inkleaf/Library/LibrarySidebarView.swift` (197L) — `LibrarySidebarSection`:L4, `LibrarySidebarView`:L49
  - `Inkleaf/Library/LibraryView.swift` (1302L) — `LibraryView`:L7, `LibraryDateFormatter`:L1036, `Coordinator`:L1202, `FavoriteStarButton`:L1218, `NotebookCell`:L1254
  - `Inkleaf/Library/NewFolderSheet.swift` (497L) — `FolderGlyphView`:L115, `NewFolderSheet`:L237
  - `Inkleaf/Library/NewNotebookSheet.swift` (627L) — `NotebookCreationRequest`:L5, `NewNotebookSheet`:L15, `GalleryFocus`:L16
  - `Inkleaf/Library/NotebookMenu.swift` (361L) — `NotebookMenuStyle`:L5, `NotebookMenuActionItems`:L11, `NotebookActionPresentationModifier`:L67, `NotebookMenu`:L109, `MoveDestinationSheet`:L204
  - `Inkleaf/Library/PDFCoverThumbnailView.swift` (279L) — `LibraryCoverSnapshot`:L6, `LibraryCoverSnapshotCache`:L15, `LibraryCoverRenderer`:L71, `PDFCoverThumbnailView`:L181
  - `Inkleaf/Library/QuickCreateSheets.swift` (459L) — `NewWhiteboardSheet`:L8, `NewStudySetSheet`:L150, `DocumentScannerSheet`:L296, `Coordinator`:L433
  - `Inkleaf/Library/TrashView.swift` (184L) — `TrashView`:L4
- **`Inkleaf/Editor/`**：
  - `Inkleaf/Editor/BookmarksPanel.swift` (67L) — `BookmarksPanel`:L4
  - `Inkleaf/Editor/EditorLayoutSettings.swift` (50L) — `EditorLayoutSettings`:L6
  - `Inkleaf/Editor/EditorModel.swift` (776L) — `EditorModel`:L10
  - `Inkleaf/Editor/EditorMoreMenuView.swift` (580L) — `EditorMoreMenuView`:L6, `GotoPageSheet`:L530
  - `Inkleaf/Editor/EditorSearchSidebarView.swift` (627L) — `EditorSearchSidebarTab`:L5, `EditorSearchResult`:L20, `EditorSearchOutlineResult`:L30, `Source`:L31, `SearchSnippet`:L47
  - `Inkleaf/Editor/EditorSharePopoverView.swift` (183L) — `EditorSharePopoverView`:L8
  - `Inkleaf/Editor/EditorSidebarView.swift` (969L) — `EditorSidebarTab`:L4, `SidebarPageFilter`:L26, `SidebarBatchActions`:L42, `EditorSidebarView`:L65
  - `Inkleaf/Editor/EditorView.swift` (3517L) — `FindMatch`:L6, `Kind`:L7, `PDFTextPointerPolicy`:L31, `EditorView`:L53, `ToolBar`:L3015
  - `Inkleaf/Editor/EditorViewport.swift` (1955L) — `PullToAddPageMetrics`:L60, `HorizontalPageZoomContainer`:L93, `Controller`:L132, `EditorViewport`:L581, `Controller`:L646
  - `Inkleaf/Editor/FlashcardStudySheet.swift` (266L) — `FlashcardStudySheet`:L5, `Rating`:L6
  - `Inkleaf/Editor/FloatingToolBar.swift` (1229L) — `FloatingToolBar`:L8
  - `Inkleaf/Editor/GoodNotesTopChrome.swift` (592L) — `GoodNotesChromeMetrics`:L3, `GoodNotesTopChrome`:L22
  - `Inkleaf/Editor/LaserAndTapeOverlayView.swift` (410L) — `PageOverlayTool`:L3, `LaserStyle`:L7, `LaserHue`:L13, `TapeHue`:L33, `PageToolCapsules`:L54
  - `Inkleaf/Editor/NewPagePopoverView.swift` (216L) — `NewPagePopoverView`:L4
  - `Inkleaf/Editor/OutlinePanel.swift` (149L) — `OutlinePanel`:L4, `OutlineTitleSheet`:L109
  - `Inkleaf/Editor/PagesPanel.swift` (151L) — `PagesPanel`:L4
  - `Inkleaf/Editor/PenPopoverView.swift` (549L) — `PenPopoverView`:L6
  - `Inkleaf/Editor/PenPreviewCurveView.swift` (449L) — `PenPreviewCurveView`:L12
  - `Inkleaf/Editor/PenSettingsSubsheets.swift` (343L) — `PenPopoverSubPage`:L5, `PenSettingsSubsheetView`:L24
  - `Inkleaf/Editor/PenStrokeGlyphs.swift` (463L) — `PenWidthSlotGlyph`:L7, `PencilGraphiteStrokeGlyph`:L75, `WritingPenVectorRenderer`:L150, `Palette`:L151, `PenPopoverTypeIcon`:L423
  - `Inkleaf/Editor/PencilSqueezePalette.swift` (203L) — `PencilSqueezePaletteView`:L6, `PencilActionHUD`:L181
  - `Inkleaf/Editor/ReadingNavigationState.swift` (411L) — `NotebookReadingPosition`:L9, `ViewportRestoreRequest`:L53, `PDFJumpHistory`:L74, `EditorCanvasMetrics`:L130, `ViewportPositionMath`:L145
  - `Inkleaf/Editor/TextPresetBarView.swift` (258L) — `TextStylePreset`:L4, `Alignment`:L12, `TextPresetBarView`:L69, `PresetTextDraftEditor`:L195, `TextGuideCapsule`:L218
  - `Inkleaf/Editor/ToolSlotPopoverView.swift` (432L) — `PenNibIllustration`:L4, `ToolSlotPopoverView`:L127, `Content`:L128, `StrokeStylePreviewGlyph`:L372
- **`Inkleaf/Canvas/`**：
  - `Inkleaf/Canvas/CanvasController.swift` (598L) — `CanvasController`:L9, `PencilDoubleTapAction`:L71, `Effect`:L90, `PencilSqueezeAction`:L121, `AppAppearance`:L145
  - `Inkleaf/Canvas/CanvasTouchObserver.swift` (212L) — `CanvasTouchObserver`:L5
  - `Inkleaf/Canvas/DrawingCanvas.swift` (1687L) — `PenKind`:L8, `PenSettings`:L69, `FavoritePen`:L107, `InkPalette`:L149, `RuntimeEnvironment`:L159
  - `Inkleaf/Canvas/LassoTransformOverlay.swift` (343L) — `LassoTransformOverlay`:L5
  - `Inkleaf/Canvas/PaperBackground.swift` (506L) — `PaperPatternRenderer`:L27, `PaperBackground`:L384, `SurfaceView`:L404, `PaperTemplateThumbnailView`:L473
  - `Inkleaf/Canvas/PenParameters.swift` (137L) — `PenWidthSpec`:L4, `PenParameters`:L42
  - `Inkleaf/Canvas/StrokePostProcessor.swift` (221L) — `StrokePostProcessor`:L13
- **`Inkleaf/Elements/`**：
  - `Inkleaf/Elements/CameraPhotoPicker.swift` (39L) — `CameraPhotoPicker`:L4, `Coordinator`:L21
  - `Inkleaf/Elements/DroppedImageData.swift` (36L) — `DroppedImageData`:L5
  - `Inkleaf/Elements/ImageCropView.swift` (114L) — `ImageCropView`:L3
  - `Inkleaf/Elements/ImageElement.swift` (107L) — `ImageElement`:L4, `ImageCorner`:L50, `PageImageView`:L66, `ImageAssetView`:L86
  - `Inkleaf/Elements/ImageSelectionView.swift` (139L) — `ImageTransformPreview`:L3, `ImageSelectionView`:L8
  - `Inkleaf/Elements/PageElement.swift` (146L) — `PageElement`:L3, `TapeElement`:L19, `TextElement`:L37, `ElementColor`:L48, `ShapeKind`:L66
  - `Inkleaf/Elements/PageElementsView.swift` (230L) — `PageElementsView`:L3, `TapeElementsView`:L49, `ShapeDrawingSurface`:L93
  - `Inkleaf/Elements/PageLassoSelection.swift` (249L) — `PageLassoSelection`:L4, `LassoTransformPreview`:L134, `PageLassoMoveSurface`:L139
  - `Inkleaf/Elements/PageSelectionClipboard.swift` (36L) — `PageSelectionClipboard`:L4
  - `Inkleaf/Elements/ShapeFitter.swift` (88L) — `ShapeFitter`:L4
  - `Inkleaf/Elements/TextBoxEditor.swift` (185L) — `TextBoxLabel`:L22, `TextBoxSelection`:L62, `TextBoxEditor`:L122, `Coordinator`:L157, `FocusedTextView`:L177
  - `Inkleaf/Elements/TextFormattingController.swift` (93L) — `TextFont`:L4, `TextFormat`:L26, `TextFormattingController`:L35
- **`Inkleaf/PDF/`**：
  - `Inkleaf/PDF/PDFDocumentCache.swift` (696L) — `PDFPageRenderRequest`:L6, `PDFDocumentCache`:L23
  - `Inkleaf/PDF/PDFImporter.swift` (109L) — `PDFImportError`:L6, `PDFImporter`:L25
  - `Inkleaf/PDF/PDFOutlineAndLinks.swift` (377L) — `PDFOutlineEntry`:L8, `PDFOutlineExtractor`:L24, `PDFLinkTarget`:L105, `Destination`:L106, `PDFLinkExtractor`:L122
  - `Inkleaf/PDF/PDFPageOCRService.swift` (651L) — `PDFPageOCRService`:L8, `ResolutionError`:L11, `Piece`:L175, `Row`:L184, `Raster`:L189
  - `Inkleaf/PDF/PDFPagePickerSheet.swift` (181L) — `PDFPagePickerSheet`:L7
  - `Inkleaf/PDF/PDFPageSource.swift` (29L) — `PDFPageSource`:L7
  - `Inkleaf/PDF/PDFPageTextContracts.swift` (71L) — `PDFSourceFingerprint`:L5, `PDFPageTextCacheKey`:L11, `PDFPageTextSource`:L16, `PDFTextToken`:L22, `PDFTextLine`:L32
  - `Inkleaf/PDF/PDFPageView.swift` (517L) — `PDFPageRenderer`:L8, `PDFPageView`:L134, `TiledPDFView`:L161, `PDFTiledLayer`:L396, `PDFThumbnailView`:L435
  - `Inkleaf/PDF/PDFSelectionFloatingBarView.swift` (234L) — `PDFSelectionFloatingBarView`:L8
  - `Inkleaf/PDF/PDFTextSelectionView.swift` (1544L) — `PDFTextSelectionInteractionMode`:L6, `PDFSelectionHandleKind`:L14, `PDFSelectionOverlayLayout`:L22, `PDFSelectionOrder`:L213, `PDFSelectionHandleLogic`:L296
  - `Inkleaf/PDF/PDFUnifiedSelectionEngine.swift` (109L) — `DefaultPDFUnifiedSelectionEngine`:L5
- **`Inkleaf/Search/`**：
  - `Inkleaf/Search/FindIndexer.swift` (204L) — `FindIndexer`:L7
  - `Inkleaf/Search/HandwritingRecognizer.swift` (29L) — `HandwritingRecognizer`:L5
  - `Inkleaf/Search/NotebookSearchIndexCoordinator.swift` (64L) — `NotebookSearchIndexCoordinator`:L11
  - `Inkleaf/Search/NotebookTextIndex.swift` (590L) — `NotebookTextIndex`:L13, `Entry`:L14, `PDFTextSnapshot`:L20, `PageState`:L27, `NotebookTextIndexStore`:L74
- **`Inkleaf/AI/`**：
  - `Inkleaf/AI/AIChatController.swift` (971L) — `AIChatPublishedState`:L9, `AIChatController`:L15
  - `Inkleaf/AI/AIConfigurationStore.swift` (175L) — `AIConfigurationStore`:L3
  - `Inkleaf/AI/AIContracts.swift` (794L) — `AIAPIFormat`:L7, `AIProviderPreset`:L24, `AIAPIKeySource`:L176, `AIUsageSummary`:L183, `AIConfiguration`:L206
  - `Inkleaf/AI/AIConversationStore.swift` (32L) — `AIConversationStore`:L3
  - `Inkleaf/AI/AIKeychainStore.swift` (70L) — `KeychainAIKeyStore`:L4, `InMemoryAIKeychainStore`:L55
  - `Inkleaf/AI/AILocalSecrets.swift` (20L) — `AILocalSecrets`:L3
  - `Inkleaf/AI/AIMarginNoteCardView.swift` (616L) — `AIMarginAnswerView`:L45, `AIMarginInlineAskView`:L432
  - `Inkleaf/AI/AIMarginNoteContracts.swift` (167L) — `AIMarginSide`:L7, `AIMarginNoteTint`:L13, `AIMarginCodableRect`:L21, `AIQuotedSelectionAnchor`:L40, `AIMarginNote`:L53
  - `Inkleaf/AI/AIMarginNoteLayoutEngine.swift` (452L) — `AIMarginNoteLayoutEngine`:L3, `ProjectedNote`:L57, `PageSnapshot`:L66, `PageSnapshotCache`:L82
  - `Inkleaf/AI/AIMarginNotesOverlayView.swift` (177L) — `AIMarginPageUnderlineOverlayView`:L5
  - `Inkleaf/AI/AIMarkdownMathView.swift` (3588L) — `AIParseCache`:L6, `AITableAlignment`:L62, `AIMarkdownListItem`:L85, `AIMarkdownBlock`:L91, `AIMarkdownInline`:L108
  - `Inkleaf/AI/AIModuleBootstrap.swift` (245L) — `AIModuleBootstrap`:L5
  - `Inkleaf/AI/AINotebookBridge.swift` (336L) — `AINotebookBridge`:L10
  - `Inkleaf/AI/AISettingsSheet.swift` (1170L) — `AISettingsSheet`:L4
  - `Inkleaf/AI/AIStreamingClient.swift` (403L) — `AISSEParser`:L4, `Event`:L5, `AIStreamingClient`:L90
  - `Inkleaf/AI/AIUsageStore.swift` (116L) — `AIUsageStore`:L4
  - `Inkleaf/AI/EditorAISidebarView.swift` (2757L) — `EditorAISidebarView`:L5, `AIPageActionFailurePresentation`:L2352, `ActionKind`:L2353, `ActionOption`:L2361, `AIPageAttachmentConfirmationSheet`:L2559
  - `Inkleaf/AI/FloatingMarginCardState.swift` (430L) — `FloatingMarginScope`:L6, `FloatingMarginCardSource`:L12, `FloatingMarginInteractionHost`:L21, `FloatingMarginActions`:L26, `FloatingMarginCardState`:L43
  - `Inkleaf/AI/FloatingMarginCardsOverlay.swift` (547L) — `FloatingMarginCardsOverlay`:L6, `FloatingMarginCardMetrics`:L215, `FloatingMarginCardHost`:L502
- **`Inkleaf/Export/`**：
  - `Inkleaf/Export/PageExporter.swift` (226L) — `PageExporter`:L7
  - `Inkleaf/Export/ShareSheet.swift` (19L) — `ExportedFile`:L5, `ShareSheet`:L11
- **`Inkleaf/Storage/`**：
  - `Inkleaf/Storage/CloudSync.swift` (35L) — `CloudSync`:L6
  - `Inkleaf/Storage/NotebookStore.swift` (309L) — `Page`:L7, `NotebookDocument`:L111, `NotebookStore`:L159
  - `Inkleaf/Storage/PaperFormat.swift` (111L) — `PaperSize`:L4, `PaperColor`:L88, `PaperFormat`:L108
- **`Inkleaf/Settings/`**：
  - `Inkleaf/Settings/SettingsView.swift` (109L) — `SettingsView`:L4
- **`Inkleaf/WebImport/`**：
  - `Inkleaf/WebImport/ClipboardURLBannerView.swift` (141L) — `ClipboardURLDetector`:L9, `DetectionResult`:L22, `ClipboardURLBannerView`:L70
  - `Inkleaf/WebImport/WebArticleHTMLFormatter.swift` (204L) — `WebArticleHTMLFormatter`:L10
  - `Inkleaf/WebImport/WebContentExtractor.swift` (420L) — `WebContentExtractor`:L6
  - `Inkleaf/WebImport/WebImportContracts.swift` (346L) — `WebImportLayoutMode`:L7, `WebImportMarginPreset`:L46, `WebImportPaperTheme`:L75, `WebImportOptions`:L150, `WebExtractedHeading`:L174
  - `Inkleaf/WebImport/WebImportCoordinator.swift` (69L) — `WebImportCoordinator`:L5
  - `Inkleaf/WebImport/WebImportSheetView.swift` (1105L) — `WebImportSourceURLHook`:L9, `WebImportCoordinatorFactory`:L27, `StubWebImportCoordinator`:L40, `WebImportSheetView`:L407, `Coordinator`:L1068
  - `Inkleaf/WebImport/WebPDFGenerator.swift` (443L) — `WebPDFGenerator`:L15
  - `Inkleaf/WebImport/WebURLCleaner.swift` (71L) — `WebURLCleaner`:L4

## 5. 模块到测试映射与常用命令

| 功能域 | 单元测试（`InkleafTests/`） | UI 测试（`InkleafUITests/`） |
| --- | --- | --- |
| PDF 拖选文字（#141） | `PDFTextSelectionInteractionTests` | `PDFTextSearchPerfUITests/testPDFTextSelectionAndCopy`, `AISidebarUITests/testReadOnlyPDFSelectionTranslateInsertNoteAndFlashcard` |
| PDF 满幅放大 / 翻页性能（#144 #145） | `PDFRenderingAndPerformanceTests`, `PDFCoreTests`, `PDFInsertAndLinksTests`, `PDFReadingAndJumpHistoryTests` | `PDFTextSearchPerfUITests`, `ScrollDirectionUITests`, `PDFCoreUITests`, `PDFReadingPositionAndJumpBackUITests` |
| 原生 AI 侧边栏与桥接（#134–#139） | `AICoreEngineTests`, `AIMarkdownMathTests`, `AINotebookBridgeTests` | `AISidebarUITests` |
| 三层工具栏 / 顶栏净化 / 更多菜单（#142 #143） | `EditorMoreMenuTests`, `PenSlotsAndEraserTests`, `ChromeLaserTapeTests` | `GoodNotesThreeTierBarUITests`, `EditorMoreMenuUITests`, `FloatingToolBarUITests`, `MoreAndSharePopoverUITests` |
| Apple Pencil 双击与工具历史（#47） | `PencilDoubleTapTests`, `HardwareAndIntegrationTests` | `PDFTextSearchPerfUITests/testPencilDoubleTapRestoresMarkerAndPDFSelectionAcrossPages` |
| Apple Pencil 悬停/落笔/捏压 & 套索 | `PencilHoverAndTouchTests`, `PencilSqueezeTests`, `HighlighterEraserTests`, `SmartShapeAndLassoTests` | `PencilSqueezeUITests`, `PenSlotsAndEraserUITests`, `SmartShapeAndLassoUITests` |
| 编辑器模型 / 拉动加页 / 旋转 / 导出 | `EditorModelTests`, `PullToAddPageTests`, `GhostPullAndPDFSizeTests`, `PageRotationTests`, `ExportTests`, `ScrollDirectionTests` | `PullToAddPageUITests`, `GhostPullAndNewPageUITests`, `PageRotationUITests`, `EditorSidebarUITests` |
| 搜索 / 手写 OCR / 书架 / 标签 / 同步 | `SearchTests`, `SearchSidebarTests`, `HandwritingSearchIndexTests`, `PDFTextAndSearchTests`, `LibraryModelTests`, `OpenNotebookTabsTests`, `CloudSyncTests` | `HandwritingSearchUITests`, `SearchSidebarUITests`, `GoodNotesLibraryUITests`, `NotebookTabsUITests`, `CreationSuiteUITests` |

### 常用构建与定向测试命令

```bash
# 1. 增删 Swift 文件后先重新生成工程
xcodegen generate --quiet

# 2. 真机架构编译校验（无需签名）
xcodebuild -project Inkleaf.xcodeproj -scheme Inkleaf \
  -destination 'generic/platform=iOS' -derivedDataPath build/DerivedData \
  -quiet build CODE_SIGNING_ALLOWED=NO

# 3. 查询可用 iPad 模拟器 UDID
xcrun simctl list devices available | grep -E '^ +iPad'

# 4. 运行单个单元测试类 / 全量单元测试
xcodebuild -project Inkleaf.xcodeproj -scheme Inkleaf \
  -destination 'platform=iOS Simulator,id=<SIM_UDID>' -derivedDataPath build/DerivedData \
  -only-testing:InkleafTests/<TestClass> test CODE_SIGNING_ALLOWED=NO

# 5. 运行定向 UI 测试（如 PDF 拖选、AI 侧栏、三层顶栏、200 页性能）
xcodebuild -project Inkleaf.xcodeproj -scheme Inkleaf \
  -destination 'platform=iOS Simulator,id=<SIM_UDID>' -derivedDataPath build/DerivedData \
  -only-testing:InkleafUITests/<UITestClass>/<testMethod> test CODE_SIGNING_ALLOWED=NO

# 6. 一键脚本（自动选首个可用 iPad 模拟器）
./init.sh test
```
