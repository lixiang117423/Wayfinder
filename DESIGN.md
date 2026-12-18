# Wayfinder 架构与里程碑落地总账（对照 WinFinder 设计清单）

> 最后更新：`2026-12-18`

## 核心交互硬约束（已固化为默认行为）
- **`Space`**：原生 macOS Quick Look 预览（`QLPreviewPanel`），方向键实时切换。
- **`Return` / `Enter`**：直接重命名选中项（保留 macOS 访达习惯，自动预选主文件名；多选时进入批量重命名；可在 `Cmd+,` 偏好设置切换）。
- **双击空白处**：返回上一层目录（自动选中刚退出的子目录；支持列表、网格与空文件夹视图）。
- **`Cmd+X` / `Cmd+C` / `Cmd+V`**：真实 Explorer 语义剪切/复制/粘贴（半透明剪刀视觉标记 + 冲突交互弹窗 + 全局 `Cmd+Z` 撤销）。

## 已完成能力对照

| 里程碑模块 | 已落地实现 | 对应文件 |
|---|---|---|
| **Core & Diff** | 稳定 `FileID` (`dev + inode`)、`DirectoryOrganizer.diff`、`GroupKey` 五维分组、快捷分类筛选 | `Models.swift`、`DirectoryDiff.swift`、`FileSystemService.swift` |
| **导航与地址栏** | 多标签 + 关闭恢复 (`Cmd+Shift+T`)、会话持久化、每目录视图记忆、面包屑各级 `›` 子目录菜单、面包屑拖放移动、编辑模式 `Tab` 补全、路径历史下拉、后退/前进历史右键菜单、键入定位 | `PathBarView.swift`、`WorkspaceStore.swift`、`AppKitBridge.swift` |
| **侧边栏** | Quick Access 收藏、最近访问目录、磁盘卷（含安全推出）、Finder 标签过滤、懒加载完整目录树 | `SidebarView.swift` |
| **文件操作与安全** | APFS `copyfile(COPYFILE_CLONE)` 秒级复制、跨卷复制校验后移动、同名冲突弹窗（替换/跳过/保留两者/应用到全部）、`UndoStack` (`Cmd+Z`/`Cmd+Shift+Z`)、批量重命名（正则/前后缀/序号/大小写+实时预览）、模板新建文件、符号链接、ZIP/tar.gz 压缩与安全解压、任务进度面板 | `SystemIntegrationService.swift`、`UndoStack.swift`、`BatchRenameEngine.swift`、`DialogsAndMenus.swift` |
| **搜索与预览** | 当前目录过滤 / 子目录递归 / Spotlight (`mdfind`) 三模式搜索 + 快捷分类筛选芯片；原生 Quick Look + 右侧检视器（图片/PDF/代码文本、权限、符号链接目标、Finder 标签读写、MD5/SHA-256 双哈希） | `PaneView.swift`、`InspectorView.swift` |
| **系统集成与设置** | 自动识别已安装终端（Terminal/iTerm/Ghostty/Warp）与编辑器（VS Code/Cursor/Zed/Positron/Xcode）、3 种路径复制格式、Full Disk Access 状态检测与系统设置直达、原生 `Settings` 窗口 (`Cmd+,`) | `DialogsAndMenus.swift`、`SystemIntegrationService.swift` |

## 后续可选演进项（M4/M5 深化）
- 10 万+ 文件目录改为 AppKit `NSTableView` 虚拟化视图 + FSEvents 增量 diff 行动画
- 磁盘空间分析（树图）、重复文件查找、目录对比同步
- SMB/NAS 图形化挂载对话框与命令行 `wf open <path>`
- 设为默认文件管理器 (`public.folder`) 与自定义右键外部命令配置
