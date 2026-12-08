# Inkleaf

一款原创的 iPad 手写笔记应用：书架与文件夹、多页笔记本、Apple Pencil 书写、PDF 批注、文字/图片/形状、搜索与导出。

- 平台：iPadOS 17+，仅 iPad
- 技术：SwiftUI + PencilKit（书写）+ PDFKit（PDF）+ Vision（手写识别）
- 工程：用 [XcodeGen](https://github.com/yonaskolb/XcodeGen) 从 `project.yml` 生成，`.xcodeproj` 不进 git

## 快速开始（Mac）

```bash
./init.sh              # 生成工程、编译，并在 iPad 模拟器中启动
./init.sh test         # 运行单元测试和 UI 测试
./init.sh open         # 用 Xcode 打开；真机运行前在 Signing & Capabilities 里选择你的 Team
./init.sh index        # 生成/刷新轻量代码库索引（docs/CODEBASE_INDEX.md）
./init.sh index-check  # 检查索引是否相对当前 Git 代码基线过期
```

没装 XcodeGen 时，脚本会通过 Homebrew 自动安装。

## 开发方式

本项目按「初始化 + 增量编码」方式长期开发：

| 文件 | 作用 |
| --- | --- |
| `feature_list.json` | 全部功能，按优先级排序。只有在端到端验证通过后，才能把 `passes` 改为 `true`；不得删除或放宽条目 |
| `claude-progress.txt` | 每次会话的进度日志与交接说明 |
| `init.sh` | 一键生成、编译、测试、运行 |
| `ARCHITECTURE.md` | 架构与数据格式约定 |
| `AGENTS.md` / `CLAUDE.md` | 新会话与分支 Agent 启动入口（指向代码库索引与刷新命令） |
| `docs/CODEBASE_INDEX.md` | 轻量代码库索引（模块入口、关键符号实时行号、测试映射与定向命令） |

每次会话只做一个功能，做完就提交。

### 验证分工

编写代码的环境是 Linux，没有 Xcode，**不能编译或运行 iOS 代码**。所以：

1. 助手实现一个功能后，提交代码，并在进度文件里写清待验证的步骤；
2. 你在 Mac 上 `git pull`，然后运行 `./init.sh test`，或者在 iPad / 模拟器上按 `feature_list.json` 中的 `steps` 操作；
3. 把结果反馈给助手：编译错误贴原文，失败的步骤描述现象。全部步骤通过后，`passes` 才会改为 `true`。
