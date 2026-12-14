#!/usr/bin/env python3
"""Deterministic codebase index generator for Inkleaf.

Produces:
  - docs/CODEBASE_INDEX.md   (lightweight human/agent index for fast localization)
  - docs/codebase-index.json (machine-readable symbol & test map)

Usage:
  python3 scripts/generate_codebase_index.py          # generate / refresh index
  python3 scripts/generate_codebase_index.py --check  # exit 0 if fresh, 1 if stale
"""

from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
import time
from dataclasses import dataclass
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MD_OUT = ROOT / "docs" / "CODEBASE_INDEX.md"
JSON_OUT = ROOT / "docs" / "codebase-index.json"
INDEXED_PATHS = ["Inkleaf", "InkleafTests", "InkleafUITests", "project.yml"]

MODULE_DESCRIPTIONS: dict[str, str] = {
    "App": "应用入口、根视图、多标签管理与性能测试夹具",
    "Library": "书架、文件夹、排序、收藏、最近删除与 PDF 真实封面",
    "Editor": "编辑器主视图、双层视口滚动缩放、数据模型、三层顶栏与侧栏/更多菜单",
    "Canvas": "PencilKit 画布封装、工具状态、手写/悬停预览策略、纸张模板与套索变换",
    "Elements": "文本框、图片裁剪变换、形状拟合、混合选区与剪贴板",
    "PDF": "PDF 导入、满幅渲染变换、高清页位图 LRU 缓存/预渲染、目录链接与划词选择",
    "Search": "全文搜索（PDF/文本/手写）、Vision 手写 OCR 与增量索引协调器",
    "AI": "原生 AI 侧边栏、OpenAI/Anthropic SSE 流式客户端、Keychain、Markdown/LaTeX 与回写桥接",
    "Export": "PDF / PNG / 原生 .inkleaf 导出与系统分享",
    "Storage": "NotebookStore 磁盘持久化、Page/PaperFormat 模型与 iCloud 镜像",
    "Settings": "书写、翻页与 AI 偏好设置视图",
}

# Curated high-frequency localization workflows: (title, [(rel_path, [symbol_regex_label, regex])])
HOT_PATHS: list[tuple[str, list[tuple[str, list[tuple[str, str]]]]]] = [
    (
        "PDF 拖选文字（高缩放 / 阅读模式 / 长按 / AI 浮条）",
        [
            (
                "Inkleaf/PDF/PDFTextSelectionView.swift",
                [
                    ("PDFTextSelectionInteractionMode", r"\benum\s+PDFTextSelectionInteractionMode\b"),
                    ("PDFSelectionOverlayLayout", r"\benum\s+PDFSelectionOverlayLayout\b"),
                    ("PDFSelectionHandleLogic", r"\benum\s+PDFSelectionHandleLogic\b"),
                    ("PDFSelectionDragLogic", r"\benum\s+PDFSelectionDragLogic\b"),
                    ("PDFTextSelectionView", r"\bstruct\s+PDFTextSelectionView\b"),
                    ("PDFTextSelectionGestureView", r"\bclass\s+PDFTextSelectionGestureView\b"),
                    ("hitTest(_:with:)", r"\boverride\s+func\s+hitTest\("),
                    ("detachSecondaryRecognizers", r"\bfunc\s+detachSecondaryRecognizers\("),
                    ("PDFTextSelectionDragRecognizer", r"\bclass\s+PDFTextSelectionDragRecognizer\b"),
                ],
            ),
            (
                "Inkleaf/Editor/EditorView.swift",
                [
                    ("PDFTextPointerPolicy.requiresTwoFingerPan", r"\bstatic\s+func\s+requiresTwoFingerPan\("),
                    ("pdfTextSelectionLayer", r"\bfunc\s+pdfTextSelectionLayer\("),
                    ("pdfPassiveTextSelectionEnabled", r"\bfunc\s+pdfPassiveTextSelectionEnabled\("),
                    ("handlePDFTextAIAction", r"\bfunc\s+handlePDFTextAIAction\("),
                ],
            ),
            (
                "Inkleaf/Editor/GoodNotesTopChrome.swift",
                [
                    ("primaryToolGroup (tool.pdfText)", r"\"tool\.pdfText\""),
                ],
            ),
        ],
    ),
    (
        "PDF 满幅放大渲染、翻页缓存预渲染与 120Hz 横向翻页",
        [
            (
                "Inkleaf/PDF/PDFPageView.swift",
                [
                    ("PDFPageRenderer.drawingTransform", r"\bstatic\s+func\s+drawingTransform\("),
                    ("PDFPageRenderer.draw", r"\bstatic\s+func\s+draw\("),
                    ("PDFPageView / TiledPDFView", r"\bclass\s+TiledPDFView\b"),
                    ("PDFTiledLayer", r"\bclass\s+PDFTiledLayer\b"),
                    ("PDFThumbnailView", r"\bstruct\s+PDFThumbnailView\b"),
                ],
            ),
            (
                "Inkleaf/PDF/PDFDocumentCache.swift",
                [
                    ("PDFDocumentCache", r"\bclass\s+PDFDocumentCache\b"),
                    ("effectivePageRenderScale", r"\bstatic\s+func\s+effectivePageRenderScale\("),
                    ("cachedPageImage / loadPageImage", r"\bfunc\s+loadPageImage\("),
                    ("prefetchPages", r"\bfunc\s+prefetchPages\("),
                ],
            ),
            (
                "Inkleaf/PDF/PDFOutlineAndLinks.swift",
                [
                    ("PDFLinkExtractor.links", r"\bstatic\s+func\s+links\("),
                    ("PDFLinkExtractor.annotationRect", r"\bstatic\s+func\s+annotationRect\("),
                ],
            ),
            (
                "Inkleaf/Editor/EditorViewport.swift",
                [
                    ("HorizontalPageZoomContainer", r"\bstruct\s+HorizontalPageZoomContainer\b"),
                    ("EditorViewport.Controller", r"LAST:\bclass\s+Controller:.*ReadingPositionReadable"),
                    ("handleHorizontalUserScroll", r"\bfunc\s+handleHorizontalUserScroll\("),
                    ("scrollViewDidEndDecelerating", r"LAST:\bfunc\s+scrollViewDidEndDecelerating\("),
                    ("reportVisiblePage", r"\bfunc\s+reportVisiblePage\("),
                ],
            ),
            (
                "Inkleaf/Editor/EditorModel.swift",
                [
                    ("ensureDrawingLoadedAsync", r"\bfunc\s+ensureDrawingLoadedAsync\("),
                    ("capturePreviewAsync", r"\bfunc\s+capturePreviewAsync\("),
                    ("setCurrentPage", r"\bfunc\s+setCurrentPage\("),
                    ("saveNow", r"\bfunc\s+saveNow\("),
                ],
            ),
            (
                "Inkleaf/Editor/EditorView.swift",
                [
                    ("horizontalPageWidth", r"\bstatic\s+func\s+horizontalPageWidth\("),
                    ("prefetchNeighborPDFPages", r"\bfunc\s+prefetchNeighborPDFPages\("),
                ],
            ),
            (
                "Inkleaf/Storage/NotebookStore.swift",
                [
                    ("hasDrawingFile / loadDrawingWithByteCount", r"\bfunc\s+hasDrawingFile\("),
                ],
            ),
        ],
    ),
    (
        "原生 AI 侧边栏、流式对话引擎与笔记/闪卡回写",
        [
            (
                "Inkleaf/AI/AIContracts.swift",
                [
                    ("AIQuickAction / AIQuoteContext", r"\benum\s+AIQuickAction\b"),
                    ("AIModuleHooks", r"\benum\s+AIModuleHooks\b"),
                ],
            ),
            (
                "Inkleaf/AI/AIModuleBootstrap.swift",
                [
                    ("AIModuleBootstrap.install", r"\bstatic\s+func\s+install\("),
                ],
            ),
            (
                "Inkleaf/AI/AIStreamingClient.swift",
                [
                    ("AISSEParser", r"\bstruct\s+AISSEParser\b"),
                    ("AIStreamingClient", r"\bstruct\s+AIStreamingClient\b"),
                    ("streamChat", r"\bfunc\s+streamChat\("),
                ],
            ),
            (
                "Inkleaf/AI/AIChatController.swift",
                [
                    ("AIChatController", r"\bclass\s+AIChatController\b"),
                    ("triggerQuickAction", r"\bfunc\s+triggerQuickAction\("),
                    ("send", r"\bfunc\s+send\("),
                ],
            ),
            (
                "Inkleaf/AI/AINotebookBridge.swift",
                [
                    ("extractPageContext", r"\bstatic\s+func\s+extractPageContext\("),
                    ("insertTextNote", r"\bstatic\s+func\s+insertTextNote\("),
                    ("insertFlashcardPage", r"\bstatic\s+func\s+insertFlashcardPage\("),
                ],
            ),
            (
                "Inkleaf/AI/EditorAISidebarView.swift",
                [
                    ("EditorAISidebarView", r"\bstruct\s+EditorAISidebarView\b"),
                ],
            ),
            (
                "Inkleaf/AI/AIMarkdownMathView.swift",
                [
                    ("AIMarkdownMathView", r"\bstruct\s+AIMarkdownMathView\b"),
                ],
            ),
            (
                "Inkleaf/Editor/EditorView.swift",
                [
                    ("aiNotebookCallbacks", r"\bvar\s+aiNotebookCallbacks\b"),
                    ("insertAINote / insertAIFlashcard", r"\bfunc\s+insertAINote\("),
                    ("requestAIPageContext", r"\bfunc\s+requestAIPageContext\("),
                ],
            ),
        ],
    ),
    (
        "Apple Pencil 双击、书写、悬停/落笔预览与三层工具栏/更多菜单",
        [
            (
                "Inkleaf/Editor/EditorViewport.swift",
                [
                    ("UIPencilInteraction", r"\bUIPencilInteraction\(\)"),
                    ("didReceiveTap", r"\bdidReceiveTap\b\s+tap:"),
                ],
            ),
            ("Inkleaf/Editor/EditorView.swift", [("handlePencilTap", r"\bfunc\s+handlePencilTap\(")]),
            ("Inkleaf/Canvas/CanvasController.swift", [("PencilDoubleTapAction", r"\benum\s+PencilDoubleTapAction\b")]),
            (
                "Inkleaf/Canvas/DrawingCanvas.swift",
                [
                    ("DrawingToolState", r"\bclass\s+DrawingToolState\b"),
                    ("selectPreviousTool", r"\bfunc\s+selectPreviousTool\("),
                    ("PencilHoverPreviewPolicy", r"\benum\s+PencilHoverPreviewPolicy\b"),
                    ("DrawingCanvas", r"\bstruct\s+DrawingCanvas\b"),
                ],
            ),
            (
                "Inkleaf/Editor/GoodNotesTopChrome.swift",
                [
                    ("GoodNotesChromeMetrics", r"\benum\s+GoodNotesChromeMetrics\b"),
                    ("GoodNotesTopChrome", r"\bstruct\s+GoodNotesTopChrome\b"),
                ],
            ),
            (
                "Inkleaf/Editor/FloatingToolBar.swift",
                [
                    ("FloatingToolBar", r"\bstruct\s+FloatingToolBar\b"),
                ],
            ),
            (
                "Inkleaf/Editor/EditorMoreMenuView.swift",
                [
                    ("EditorMoreMenuView", r"\bstruct\s+EditorMoreMenuView\b"),
                ],
            ),
        ],
    ),
    (
        "全文查找、手写 OCR 增量索引与书架持久化",
        [
            (
                "Inkleaf/Search/FindIndexer.swift",
                [
                    ("FindIndexer", r"\benum\s+FindIndexer\b"),
                ],
            ),
            (
                "Inkleaf/Search/NotebookSearchIndexCoordinator.swift",
                [
                    ("NotebookSearchIndexCoordinator", r"\bclass\s+NotebookSearchIndexCoordinator\b"),
                ],
            ),
            (
                "Inkleaf/Search/NotebookTextIndex.swift",
                [
                    ("NotebookTextIndexStore", r"\benum\s+NotebookTextIndexStore\b"),
                ],
            ),
            (
                "Inkleaf/Library/LibraryModel.swift",
                [
                    ("LibraryModel", r"\bclass\s+LibraryModel\b"),
                ],
            ),
        ],
    ),
]

TEST_MODULE_MAP: list[tuple[str, list[str], list[str]]] = [
    (
        "PDF 拖选文字（#141）",
        ["PDFTextSelectionInteractionTests"],
        ["PDFTextSearchPerfUITests/testPDFTextSelectionAndCopy", "AISidebarUITests/testReadOnlyPDFSelectionTranslateInsertNoteAndFlashcard"],
    ),
    (
        "PDF 满幅放大 / 翻页性能（#144 #145）",
        ["PDFRenderingAndPerformanceTests", "PDFCoreTests", "PDFInsertAndLinksTests", "PDFReadingAndJumpHistoryTests"],
        ["PDFTextSearchPerfUITests", "ScrollDirectionUITests", "PDFCoreUITests", "PDFReadingPositionAndJumpBackUITests"],
    ),
    (
        "原生 AI 侧边栏与桥接（#134–#139）",
        ["AICoreEngineTests", "AIMarkdownMathTests", "AINotebookBridgeTests"],
        ["AISidebarUITests"],
    ),
    (
        "三层工具栏 / 顶栏净化 / 更多菜单（#142 #143）",
        ["EditorMoreMenuTests", "PenSlotsAndEraserTests", "ChromeLaserTapeTests"],
        ["GoodNotesThreeTierBarUITests", "EditorMoreMenuUITests", "FloatingToolBarUITests", "MoreAndSharePopoverUITests"],
    ),
    (
        "Apple Pencil 双击与工具历史（#47）",
        ["PencilDoubleTapTests", "HardwareAndIntegrationTests"],
        ["PDFTextSearchPerfUITests/testPencilDoubleTapRestoresMarkerAndPDFSelectionAcrossPages"],
    ),
    (
        "Apple Pencil 悬停/落笔/捏压 & 套索",
        ["PencilHoverAndTouchTests", "PencilSqueezeTests", "HighlighterEraserTests", "SmartShapeAndLassoTests"],
        ["PencilSqueezeUITests", "PenSlotsAndEraserUITests", "SmartShapeAndLassoUITests"],
    ),
    (
        "编辑器模型 / 拉动加页 / 旋转 / 导出",
        ["EditorModelTests", "PullToAddPageTests", "GhostPullAndPDFSizeTests", "PageRotationTests", "ExportTests", "ScrollDirectionTests"],
        ["PullToAddPageUITests", "GhostPullAndNewPageUITests", "PageRotationUITests", "EditorSidebarUITests"],
    ),
    (
        "搜索 / 手写 OCR / 书架 / 标签 / 同步",
        ["SearchTests", "SearchSidebarTests", "HandwritingSearchIndexTests", "PDFTextAndSearchTests", "LibraryModelTests", "OpenNotebookTabsTests", "CloudSyncTests"],
        ["HandwritingSearchUITests", "SearchSidebarUITests", "GoodNotesLibraryUITests", "NotebookTabsUITests", "CreationSuiteUITests"],
    ),
]

TYPE_DECL_RE = re.compile(
    r"^\s*(?:(?:public|internal|fileprivate|private|open|final|indirect|nonisolated|@MainActor)\s+)*"
    r"(class|struct|enum|protocol|actor)\s+([A-Za-z_][A-Za-z0-9_]*)"
)
TEST_METHOD_RE = re.compile(r"^\s*func\s+(test[A-Za-z0-9_]+)\s*\(")


@dataclass
class FileEntry:
    rel_path: str
    module: str
    lines: int
    types: list[tuple[str, str, int]]  # (kind, name, line_no)
    test_methods: list[tuple[str, int]]  # (name, line_no)


def git_output(args: list[str]) -> str:
    res = subprocess.run(
        ["git", *args],
        cwd=ROOT,
        check=True,
        capture_output=True,
        text=True,
    )
    return res.stdout.strip()


def code_baseline_commit() -> tuple[str, str]:
    """Return (full_sha, short_sha) of the latest commit touching source/tests/project.yml."""
    full = git_output(["log", "-1", "--format=%H", "--", *INDEXED_PATHS])
    short = git_output(["rev-parse", "--short", full])
    return full, short


def current_branch() -> str:
    return git_output(["rev-parse", "--abbrev-ref", "HEAD"])


def parse_swift_file(path: Path, module: str) -> FileEntry:
    rel = path.relative_to(ROOT).as_posix()
    text = path.read_text(encoding="utf-8")
    lines = text.splitlines()
    types: list[tuple[str, str, int]] = []
    test_methods: list[tuple[str, int]] = []
    for idx, line in enumerate(lines, start=1):
        # Skip nested/indented private helper types beyond 4 spaces to keep index concise.
        indent = len(line) - len(line.lstrip(" "))
        if indent <= 4:
            m = TYPE_DECL_RE.match(line)
            if m and not line.lstrip().startswith("private "):
                types.append((m.group(1), m.group(2), idx))
        if module in ("InkleafTests", "InkleafUITests"):
            tm = TEST_METHOD_RE.match(line)
            if tm:
                test_methods.append((tm.group(1), idx))
    return FileEntry(rel_path=rel, module=module, lines=len(lines), types=types, test_methods=test_methods)


def find_first_line(rel_path: str, pattern: str) -> int | None:
    p = ROOT / rel_path
    if not p.exists():
        return None
    pick_last = pattern.startswith("LAST:")
    raw = pattern[5:] if pick_last else pattern
    rx = re.compile(raw)
    matched: int | None = None
    for idx, line in enumerate(p.read_text(encoding="utf-8").splitlines(), start=1):
        if rx.search(line):
            matched = idx
            if not pick_last:
                return matched
    return matched


def scan_repository() -> tuple[dict[str, list[FileEntry]], list[FileEntry], list[FileEntry]]:
    modules: dict[str, list[FileEntry]] = {}
    for p in sorted((ROOT / "Inkleaf").rglob("*.swift")):
        rel = p.relative_to(ROOT / "Inkleaf")
        mod = rel.parts[0] if len(rel.parts) > 1 else "Root"
        modules.setdefault(mod, []).append(parse_swift_file(p, mod))

    unit_tests = [
        parse_swift_file(p, "InkleafTests")
        for p in sorted((ROOT / "InkleafTests").glob("*.swift"))
    ]
    ui_tests = [
        parse_swift_file(p, "InkleafUITests")
        for p in sorted((ROOT / "InkleafUITests").glob("*.swift"))
    ]
    return modules, unit_tests, ui_tests


def build_artifacts() -> tuple[str, dict]:
    full_sha, short_sha = code_baseline_commit()
    branch = current_branch()
    modules, unit_tests, ui_tests = scan_repository()

    src_files = [e for entries in modules.values() for e in entries]
    total_src_lines = sum(e.lines for e in src_files)
    total_unit_methods = sum(len(e.test_methods) for e in unit_tests)
    total_ui_methods = sum(len(e.test_methods) for e in ui_tests)

    resolved_hot_paths = []
    for title, items in HOT_PATHS:
        resolved_items = []
        for rel_path, symbols in items:
            sym_entries = []
            for label, rx in symbols:
                ln = find_first_line(rel_path, rx)
                sym_entries.append({"label": label, "line": ln})
            resolved_items.append({"file": rel_path, "symbols": sym_entries})
        resolved_hot_paths.append({"title": title, "files": resolved_items})

    # Render concise Markdown optimized for 1-read branch-agent onboarding.
    md: list[str] = []
    md.append("# Inkleaf 代码库轻量索引（Codebase Index）")
    md.append("")
    md.append("> 供新会话与分支 Agent 快速定位模块入口、常查文件、关键符号与对应测试；修改前请直接读取对应文件核实实现细节。")
    md.append("")
    md.append("## 1. Git 基线与刷新方式")
    md.append("")
    md.append(f"- **代码基线提交**：`{full_sha}`（短哈希 `{short_sha}`，分支 `{branch}`）")
    md.append(f"- **覆盖范围**：`Inkleaf/`（{len(src_files)} 文件 / {total_src_lines} 行）、`InkleafTests/`（{len(unit_tests)} 文件 / {total_unit_methods} 用例）、`InkleafUITests/`（{len(ui_tests)} 文件 / {total_ui_methods} 用例）")
    md.append("- **关联既有文档**：架构约定见 `ARCHITECTURE.md`，功能验收清单见 `feature_list.json`，会话进度见 `claude-progress.txt`，构建脚本见 `init.sh`。")
    md.append("- **版本变化时如何检查与刷新**：")
    md.append("  ```bash")
    md.append("  ./init.sh index-check   # 校验自基线提交以来源码/测试/project.yml 是否有变动（0=最新，1=需刷新）")
    md.append("  ./init.sh index         # 重新扫描源码与测试，刷新 docs/CODEBASE_INDEX.md 与 docs/codebase-index.json")
    md.append("  ```")
    md.append("  若 `index-check` 报过期或新增/重命名了 Swift 文件，先执行 `./init.sh index` 再开新分支任务；刷新耗时 < 0.2s。")
    md.append("")
    md.append("## 2. 模块入口总览（`Inkleaf/`）")
    md.append("")
    md.append("| 模块 | 职责 | 文件数 | 代表入口与核心符号 |")
    md.append("| --- | --- | ---: | --- |")
    ordered_mods = list(MODULE_DESCRIPTIONS.keys()) + [
        m for m in sorted(modules.keys()) if m not in MODULE_DESCRIPTIONS
    ]
    for mod in ordered_mods:
        entries = modules.get(mod)
        if not entries:
            continue
        desc = MODULE_DESCRIPTIONS.get(mod, "")
        top_files = sorted(entries, key=lambda e: -e.lines)[:3]
        highlights = []
        for f in top_files:
            fname = Path(f.rel_path).name
            top_types = ", ".join(name for _, name, _ in f.types[:3])
            highlights.append(f"`{fname}` ({top_types})" if top_types else f"`{fname}`")
        md.append(f"| `Inkleaf/{mod}/` | {desc} | {len(entries)} | {'；'.join(highlights)} |")
    md.append("")
    md.append("## 3. 高频跨文件链路与关键符号（含实时行号）")
    md.append("")
    for idx, hp in enumerate(resolved_hot_paths, start=1):
        md.append(f"### 3.{idx} {hp['title']}")
        for item in hp["files"]:
            syms = ", ".join(
                f"`{s['label']}`:L{s['line']}" if s["line"] else f"`{s['label']}`"
                for s in item["symbols"]
            )
            md.append(f"- `{item['file']}` — {syms}")
        md.append("")
    md.append("## 4. 全量源文件清单（`Inkleaf/`）")
    md.append("")
    for mod in ordered_mods:
        entries = modules.get(mod)
        if not entries:
            continue
        md.append(f"- **`Inkleaf/{mod}/`**：")
        for f in entries:
            sym_list = ", ".join(f"`{name}`:L{ln}" for _, name, ln in f.types[:5])
            suffix = f" — {sym_list}" if sym_list else ""
            md.append(f"  - `{f.rel_path}` ({f.lines}L){suffix}")
    md.append("")
    md.append("## 5. 模块到测试映射与常用命令")
    md.append("")
    md.append("| 功能域 | 单元测试（`InkleafTests/`） | UI 测试（`InkleafUITests/`） |")
    md.append("| --- | --- | --- |")
    for area, u_list, ui_list in TEST_MODULE_MAP:
        u_str = ", ".join(f"`{x}`" for x in u_list)
        ui_str = ", ".join(f"`{x}`" for x in ui_list)
        md.append(f"| {area} | {u_str} | {ui_str} |")
    md.append("")
    md.append("### 常用构建与定向测试命令")
    md.append("")
    md.append("```bash")
    md.append("# 1. 增删 Swift 文件后先重新生成工程")
    md.append("xcodegen generate --quiet")
    md.append("")
    md.append("# 2. 真机架构编译校验（无需签名）")
    md.append("xcodebuild -project Inkleaf.xcodeproj -scheme Inkleaf \\")
    md.append("  -destination 'generic/platform=iOS' -derivedDataPath build/DerivedData \\")
    md.append("  -quiet build CODE_SIGNING_ALLOWED=NO")
    md.append("")
    md.append("# 3. 查询可用 iPad 模拟器 UDID")
    md.append("xcrun simctl list devices available | grep -E '^ +iPad'")
    md.append("")
    md.append("# 4. 运行单个单元测试类 / 全量单元测试")
    md.append("xcodebuild -project Inkleaf.xcodeproj -scheme Inkleaf \\")
    md.append("  -destination 'platform=iOS Simulator,id=<SIM_UDID>' -derivedDataPath build/DerivedData \\")
    md.append("  -only-testing:InkleafTests/<TestClass> test CODE_SIGNING_ALLOWED=NO")
    md.append("")
    md.append("# 5. 运行定向 UI 测试（如 PDF 拖选、AI 侧栏、三层顶栏、200 页性能）")
    md.append("xcodebuild -project Inkleaf.xcodeproj -scheme Inkleaf \\")
    md.append("  -destination 'platform=iOS Simulator,id=<SIM_UDID>' -derivedDataPath build/DerivedData \\")
    md.append("  -only-testing:InkleafUITests/<UITestClass>/<testMethod> test CODE_SIGNING_ALLOWED=NO")
    md.append("")
    md.append("# 6. 一键脚本（自动选首个可用 iPad 模拟器）")
    md.append("./init.sh test")
    md.append("```")
    md.append("")

    json_payload = {
        "schemaVersion": 1,
        "codeBaselineCommit": full_sha,
        "codeBaselineShort": short_sha,
        "branch": branch,
        "indexedPaths": INDEXED_PATHS,
        "stats": {
            "sourceFiles": len(src_files),
            "sourceLines": total_src_lines,
            "unitTestFiles": len(unit_tests),
            "unitTestMethods": total_unit_methods,
            "uiTestFiles": len(ui_tests),
            "uiTestMethods": total_ui_methods,
        },
        "hotPaths": resolved_hot_paths,
        "modules": {
            mod: [
                {
                    "file": e.rel_path,
                    "lines": e.lines,
                    "types": [{"kind": k, "name": n, "line": ln} for k, n, ln in e.types],
                }
                for e in entries
            ]
            for mod, entries in modules.items()
        },
        "unitTests": [
            {
                "file": e.rel_path,
                "class": Path(e.rel_path).stem,
                "methods": [{"name": n, "line": ln} for n, ln in e.test_methods],
            }
            for e in unit_tests
        ],
        "uiTests": [
            {
                "file": e.rel_path,
                "class": Path(e.rel_path).stem,
                "methods": [{"name": n, "line": ln} for n, ln in e.test_methods],
            }
            for e in ui_tests
        ],
    }
    return "\n".join(md), json_payload


def check_freshness() -> int:
    if not JSON_OUT.exists() or not MD_OUT.exists():
        print("STALE: index files missing. Run `./init.sh index`.", file=sys.stderr)
        return 1
    data = json.loads(JSON_OUT.read_text(encoding="utf-8"))
    recorded = data.get("codeBaselineCommit", "")
    current_full, current_short = code_baseline_commit()
    dirty = git_output(["status", "--porcelain", "--", *INDEXED_PATHS])
    if recorded != current_full:
        changed = git_output(["diff", "--name-only", f"{recorded}..HEAD", "--", *INDEXED_PATHS])
        print(f"STALE: indexed={recorded[:7]} current={current_short}")
        if changed:
            print("Changed files since indexed commit:")
            print(changed)
        return 1
    if dirty:
        print(f"STALE: uncommitted changes in indexed paths (baseline {current_short}):")
        print(dirty)
        return 1
    print(f"FRESH: baseline={current_short} ({current_full})")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--check", action="store_true", help="Verify index freshness against git baseline")
    args = parser.parse_args()

    t0 = time.perf_counter()
    if args.check:
        rc = check_freshness()
        elapsed_ms = (time.perf_counter() - t0) * 1000
        print(f"check_ms={elapsed_ms:.1f}")
        return rc

    md_text, json_payload = build_artifacts()
    MD_OUT.parent.mkdir(parents=True, exist_ok=True)
    MD_OUT.write_text(md_text, encoding="utf-8")
    JSON_OUT.write_text(json.dumps(json_payload, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    elapsed_ms = (time.perf_counter() - t0) * 1000
    print(
        f"GENERATED docs/CODEBASE_INDEX.md ({len(md_text.splitlines())} lines) "
        f"& docs/codebase-index.json baseline={json_payload['codeBaselineShort']} "
        f"elapsed_ms={elapsed_ms:.1f}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
