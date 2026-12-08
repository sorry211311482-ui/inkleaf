# Inkleaf Agent Startup Guide

新会话或新工作区开始任务前，先按以下顺序快速定位，避免全仓盲扫：

1. **先读轻量代码库索引**：[`docs/CODEBASE_INDEX.md`](docs/CODEBASE_INDEX.md)（约 200 行，一次读取即可拿到全部模块入口、高频跨文件链路与实时行号、以及模块对应的单元/UI 测试命令）。
2. **需要机器解析时可读**：[`docs/codebase-index.json`](docs/codebase-index.json)。
3. **架构与既有项目文档**（直接复用，不重复造轮子）：
   - 架构与存储格式约定：[`ARCHITECTURE.md`](ARCHITECTURE.md)
   - 功能验收清单：[`feature_list.json`](feature_list.json)
   - 最近会话进度与已知边界：[`claude-progress.txt`](claude-progress.txt)
   - 构建、测试与索引刷新脚本：[`init.sh`](init.sh)

## 索引基线校验与刷新

```bash
./init.sh index-check   # 校验索引与当前 Git 基线是否一致（0=最新，1=需刷新）
./init.sh index         # 重新生成 docs/CODEBASE_INDEX.md 与 docs/codebase-index.json（约 60–90ms）
```

- 定位到目标文件与行号后，**修改前必须直接读取目标源码文件核对当前实现**。
- 新增或重命名 Swift 源文件、或完成重要合并后，请运行 `./init.sh index` 刷新索引，并在新增文件后执行 `xcodegen generate --quiet`。
