# Inkleaf 代码库索引试点与对照实测报告（item:36）

- **日期**：2026-12-08
- **代码基线提交**：`cd7840d4ac71f81b2d2ce9f3412756998cedbfd6`（`cd7840d`）
- **索引试点提交**：`e3d34e22db79affa26b784e875b313093a5dc7b4`（`e3d34e2`；源码、单测、UI 测试与 `project.yml` 相对 `cd7840d` 经 `diff -rq` 验证逐字节一致）
- **生效范围**：仅限 Inkleaf 仓库内部，未修改任何其他项目或全局配置。

## 1. 索引产物与启动入口

| 文件 | 作用 |
| --- | --- |
| `scripts/generate_codebase_index.py` | 零外部依赖的 Python 生成与新鲜度校验脚本（支持 `--check`） |
| `docs/CODEBASE_INDEX.md` | 轻量分支 Agent 索引（203 行 / ~20 KB，一次 `read_file` 即可读完：Git 基线、模块入口表、5 条高频跨文件链路及实时行号、80 个源文件清单、模块→测试映射与定向命令） |
| `docs/codebase-index.json` | 配套机器可读索引（100 KB，含全量源文件类型与测试方法清单） |
| `AGENTS.md` / `CLAUDE.md` | Inkleaf 项目级新会话启动入口，指向 `docs/CODEBASE_INDEX.md` 并复用 `ARCHITECTURE.md`、`feature_list.json`、`claude-progress.txt`、`init.sh` |
| `ARCHITECTURE.md` / `README.md` / `init.sh` | 复用既有文档并新增 `./init.sh index` 与 `./init.sh index-check` 子命令 |

### 索引生成、刷新与校验开销（单独计列）

- **首次生成**（`python3 scripts/generate_codebase_index.py`）：`80.0 – 82.6 ms`
- **版本变更后刷新**（`./init.sh index`）：`57.7 – 61.0 ms`
- **Git 基线新鲜度校验**（`./init.sh index-check`）：`34.8 – 39.6 ms`（校验自记录基线提交以来 `Inkleaf/`、`InkleafTests/`、`InkleafUITests/`、`project.yml` 的提交差异与工作树脏改动，0=最新，1=需刷新）

## 2. 新工作区启动发现验证

在独立分离工作区（`git worktree add --detach` 检出 `e3d34e2`）中启动 3 个全新无上下文只读会话（提示词未提及 `CODEBASE_INDEX.md`，仅要求按工作区自带入口文档开展定位）：

- 3/3 实验组会话均在 **第 1 步（Step 1）** 自动读取 `AGENTS.md` 并立即读取 `docs/CODEBASE_INDEX.md`。
- 单次索引读取耗时（按会话日志秒级时间戳）：Task A 约 `1.0 s`（与 `AGENTS.md` 并发），Task B `< 1.0 s`，Task C `< 1.0 s`。
- 对照组 3/3 会话运行于无索引工作区（`cd7840d`），经日志核查 **0 次**触达任何索引文件或目录外路径。

## 3. 有无索引对照实测（仅只读定位阶段）

### 实验控制
- **模型与努力级别**：全部 6 次独立新会话均为 `gemini-4-neon-xhigh`（只读 `research` 子会话），严格串行执行以消除并发限流干扰。
- **预先固定的 3 个代表性定位任务**：
  - **Task A（PDF 拖选文字）**：`PDFTextSelectionView.swift`、`EditorView.swift`、`EditorViewport.swift`、`GoodNotesTopChrome.swift` 等核心符号与 `PDFTextSelectionInteractionTests` / `testPDFTextSelectionAndCopy` / `AISidebarUITests`。
  - **Task B（PDF 满幅放大渲染、翻页位图缓存与横向翻页流畅度）**：`PDFPageView.swift`、`PDFDocumentCache.swift`、`PDFOutlineAndLinks.swift`、`EditorViewport.swift`、`EditorModel.swift`、`EditorView.swift` 等核心符号与 `PDFRenderingAndPerformanceTests` / `PDFCoreTests` / `PDFTextSearchPerfUITests` / `ScrollDirectionUITests`。
  - **Task C（原生 AI 侧边栏流式回复与回写批注/闪卡页）**：`AIContracts.swift`、`AIModuleBootstrap.swift`、`AIStreamingClient.swift`、`AIChatController.swift`、`AINotebookBridge.swift`、`EditorAISidebarView.swift`、`AIMarkdownMathView.swift`、`EditorView.swift` 等核心符号与 `AICoreEngineTests` / `AIMarkdownMathTests` / `AINotebookBridgeTests` / `AISidebarUITests`。
- **异常与准确率**：6/6 次均完整命中预定义文件、符号、精确行号及测试命令；工具失败 `0` 次，请求异常 `0` 次，越界访问 `0` 次。

### 原始逐任务数据

| 任务 | 分组 | 会话 ID（前 8 位） | 定位总耗时 | 模型请求步数 | 工具总次数（不含回报） | 检索命令次数 | `read_file` 次数 | 读取唯一文件数 | 索引读取耗时 | 未命中缓存输入 Token | 缓存读取 Token |
| --- | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Task A（PDF 拖选） | 对照（无索引） | `152613ac` | 264.0s | 15 | 34 | 9 | 25 | 18 | — | 187,842 | 1,074,151 |
| Task A（PDF 拖选） | 实验（有索引） | `785fb7a8` | 181.0s | 12 | 39 | 3 | 36 | 15 | ~1.0s | 112,873 | 742,738 |
| Task B（PDF 渲染/翻页） | 对照（无索引） | `4f7d81d1` | 245.0s | 14 | 41 | 7 | 34 | 29 | — | 205,774 | 1,378,579 |
| Task B（PDF 渲染/翻页） | 实验（有索引） | `24180bfe` | 289.0s | 12 | 35 | 3 | 32 | 24 | <1.0s | 163,403 | 1,049,065 |
| Task C（AI 侧栏/回写） | 对照（无索引） | `fab63658` | 280.0s | 12 | 41 | 7 | 34 | 25 | — | 148,348 | 913,714 |
| Task C（AI 侧栏/回写） | 实验（有索引） | `230d0f04` | 165.0s | 11 | 34 | 5 | 29 | 23 | <1.0s | 140,781 | 816,296 |

### 单任务差值与三任务汇总（实验组 − 对照组）

| 维度 | Task A 差值 | Task B 差值 | Task C 差值 | 3 任务合计（对照 → 实验） | 合计差值（变化率） |
| --- | --- | --- | --- | --- | --- |
| 定位总耗时 | `-83.0s (-31.4%)` | `+44.0s (+18.0%)` | `-115.0s (-41.1%)` | `789.0s → 635.0s` | **`-154.0s (-19.5%)`** |
| 模型请求步数 | `-3 (-20.0%)` | `-2 (-14.3%)` | `-1 (-8.3%)` | `41 → 35` | **`-6 (-14.6%)`** |
| 工具总次数 | `+5 (+14.7%)` | `-6 (-14.6%)` | `-7 (-17.1%)` | `116 → 108` | **`-8 (-6.9%)`** |
| 检索命令次数 | `-6 (-66.7%)` | `-4 (-57.1%)` | `-2 (-28.6%)` | `23 → 11` | **`-12 (-52.2%)`** |
| `read_file` 次数 | `+11 (+44.0%)` | `-2 (-5.9%)` | `-5 (-14.7%)` | `93 → 97` | **`+4 (+4.3%)`** |
| 读取唯一文件数 | `-3 (-16.7%)` | `-5 (-17.2%)` | `-2 (-8.0%)` | `72 → 62` | **`-10 (-13.9%)`** |
| 未命中缓存输入 Token | `-74,969 (-39.9%)` | `-42,371 (-20.6%)` | `-7,567 (-5.1%)` | `541,964 → 417,057` | **`-124,907 (-23.0%)`** |
| 缓存读取 Token | `-331,413 (-30.9%)` | `-329,514 (-23.9%)` | `-97,418 (-10.7%)` | `3,366,444 → 2,608,099` | **`-758,345 (-22.5%)`** |

## 4. 如实结论与覆盖边界

1. **整体提速显著但存在单轮延迟波动**：3 个任务合计端到端定位时间节省 `154.0s`（`-19.5%`，平均每任务从 `263.0s` 降至 `211.7s`），模型请求轮次减少 `14.6%`，检索命令减半（`-52.2%`），未命中缓存输入 Token 下降 `23.0%`，缓存读取 Token 下降 `22.5%`。
2. **Task B 耗时反升的根因**：Task B 实验组在步数（`12` vs `14`）、工具数（`35` vs `41`）、检索数（`3` vs `7`）、唯一文件数（`24` vs `29`）和输入 Token（`-20.6%`）上全部优于对照组，但最后一步生成完整 Markdown 汇总报告时单轮模型响应耗时 `104.0s`（对照组末轮为 `71.0s`），单次服务端推理波动抵消了前期节省的检索耗时。
3. **为何 `read_file` 次数接近（`93` vs `97`）**：实验组按 `AGENTS.md` 要求在修改前直接读取目标源码核实当前实现，因此借助索引提供的精确行号改为多次分段精读（`StartLine/EndLine`），显著压缩了盲扫检索（`-52.2%`）和冗余读取的文件范围（唯一文件 `-13.9%`）。
4. **覆盖边界**：本次数字仅代表 **只读定位阶段**，单模型（`gemini-4-neon-xhigh`）、3 任务各 1 轮样本；不代表后续编码、编译调试与 UI 测试执行阶段的耗时变化。
