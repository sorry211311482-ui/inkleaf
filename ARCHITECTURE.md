# Inkleaf 架构约定

本文件是后续各会话的共同约定；修改时同步更新。

> **快速定位入口**：新会话与分支 Agent 优先阅读 [`docs/CODEBASE_INDEX.md`](docs/CODEBASE_INDEX.md)（含模块入口、高频符号行号与测试命令）及 [`AGENTS.md`](AGENTS.md)；源码结构变化后运行 `./init.sh index` 刷新。

## 分层

```
Inkleaf/
  App/          应用入口、根视图、全局环境
  Library/      书架、文件夹、排序、最近删除（SwiftUI）
  Editor/       编辑器：页面列表、缩放、缩略图、大纲、书签
  Canvas/       PencilKit 封装（UIViewRepresentable）、工具状态、手势
  Elements/     文本框、图片、形状等非笔迹元素
  PDF/          PDF 导入、渲染、文字提取（PDFKit）
  Search/       索引与查找（含 Vision 手写识别）
  AI/           原生 AI 侧边栏、多模型流式客户端、Keychain 凭证、Markdown/LaTeX 渲染与笔记桥接
  Export/       PDF / 图片 / 原生格式导出、打印
  Storage/      文档模型、读写、自动保存、迁移
  Settings/     用户设置（@AppStorage）
  Resources/    资源目录、纸张模板、封面
```

## 关键技术决策

- **书写**：每页一个 `PKCanvasView`；使用自定义工具栏，不使用系统 `PKToolPicker`，这样才能实现收藏笔、按工具记忆颜色等功能。默认 `drawingPolicy = .pencilOnly`，手指只用于滚动，这样手掌也不会留下笔迹。
- **Pencil 交互**：通过 `UIPencilInteraction` 处理双击，以及 Pencil Pro 的捏压（squeeze）；悬停预览通过 `UIHoverGestureRecognizer` 实现。
- **纸张模板**：用 Core Graphics 矢量绘制，作为画布下方的背景层，不写进笔迹数据。
- **PDF**：PDF 页面作为背景层（`PDFPage` 渲染），批注是覆盖在上面的 PencilKit 笔迹；原 PDF 文件不修改。
- **元素层**：文本框、图片、形状保存为独立的 Codable 元素，在笔迹层下方的 SwiftUI/UIKit 层渲染；套索会同时选中笔迹和元素。

## 存储格式（Documents/Notebooks/）

每个笔记本是一个文件夹 `<UUID>.inkleaf/`：

```
notebook.json        元数据：id、名称、封面、默认纸张、页面顺序、书签、大纲、时间戳、formatVersion
pages/<pageID>.json  页面：纸张模板/颜色/尺寸、元素列表、可选的 PDF 来源（文件名 + 页码）
pages/<pageID>.drawing   PKDrawing.dataRepresentation()
assets/              插入的图片、导入的 PDF 原件
thumbs/              缩略图缓存（可随时重建）
ai_sessions.json     该笔记本独立的 AI 对话历史（可选，损坏笔记本只读时不写入）
```

- 文件夹与排序信息存放在 `Documents/library.json`；“最近删除”目录为 `Documents/.Trash/`。
- 自动保存：修改发生后 debounce 约 1 秒写盘，应用进入后台时立即写盘；写文件时采用原子写入。
- `formatVersion` 用于以后的数据迁移；读取失败时提示错误，不能导致闪退（见功能 #96）。
- iCloud 同步：后期把 Notebooks 目录迁移到 iCloud ubiquity container，用 `NSFileCoordinator` 协调读写。
