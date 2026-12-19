# Wayfinder

原生 macOS 文件管理器（SwiftUI + AppKit），融合 macOS 访达的系统集成（空格 Quick Look 预览、回车重命名、Finder 标签、Spotlight）与 Windows 资源管理器的高效体验（双栏多标签、完整目录树、双击空白返回上一层、真实剪切粘贴、面包屑子目录与 Tab 补全、撤销栈、批量重命名）。

## 核心特性

- **保留你最顺手的肌肉记忆**：
  - `Space`：macOS 原生 Quick Look 预览（方向键实时切换）
  - `Return` / `Enter`：直接重命名（自动高亮主文件名不含扩展名；多选触发批量重命名；可在 `Cmd+,` 偏好设置切换）
  - **双击空白处**：返回上一层目录并自动选中刚退出的子文件夹
  - **键入定位**：在列表中直接输入字母即时跳到匹配文件名
- **双栏并排 + 多标签 + 会话恢复**：单/双栏切换（`Cmd+\`）、左右窗格独立多标签（`Cmd+T` / `Cmd+W`）、关闭标签恢复（`Cmd+Shift+T`）、重启自动恢复标签与布局、每目录独立视图设置记忆、`F5` / `F6` 跨栏复制/移动。
- **增强面包屑地址栏**：各级右侧 `›` 弹出同级子目录菜单、拖放文件到面包屑直接移动、编辑模式（`Cmd+L`）支持 `Tab` 自动补全 + `~` / `$HOME` / `file://` 解析 + 路径历史下拉。
- **安全高效的文件引擎**：基于 `dev + inode` 的稳定 `FileID`、APFS `copyfile` 秒级克隆复制、跨卷复制校验后安全移动、同名冲突对比弹窗（替换/跳过/保留两者/应用到全部，替换前旧文件安全移入废纸篓）、全局撤销/重做栈（`Cmd+Z` / `Cmd+Shift+Z`）、批量重命名（正则/前后缀/序号/大小写+实时预览）、模板新建文件、ZIP/tar.gz 压缩与解压。
- **三模式搜索 + 五维分组 + 预览检视器**：支持当前目录过滤 / 子目录递归 / Spotlight (`mdfind`) 搜索 + 快捷分类筛选 + 5 种折叠分组；右侧检视器（`Cmd+I`）提供图片/PDF/文本代码预览、权限/软链接目标、Finder 标签读写与按需 MD5 / SHA-256 双哈希校验。

## 常用快捷键速查

| 快捷键 | 功能 |
| :--- | :--- |
| `Space` | 原生 Quick Look 预览 |
| `Return` / `F2` | 重命名选中项（多选触发批量重命名） |
| `Cmd+O` / `Cmd+Down` / 双击项 | 打开文件夹或文件 |
| 双击空白处 / `Cmd+Up` | 返回上一层目录 |
| 直接键入字母 | 键入快速定位匹配文件名 |
| `Cmd+X` / `Cmd+C` / `Cmd+V` | 真实剪切 / 复制 / 粘贴（带冲突弹窗） |
| `Cmd+Z` / `Cmd+Shift+Z` | 撤销 / 重做文件操作 |
| `Cmd+Shift+R` | 批量重命名（支持正则/序号/前后缀） |
| `F5` / `F6` | 双栏复制到对侧 / 移动到对侧 |
| `Tab` | 在左右窗格间切换焦点 |
| `Cmd+\` | 切换单栏 / 双栏模式 |
| `Cmd+T` / `Cmd+W` / `Cmd+Shift+T` | 新建标签 / 关闭标签 / 恢复已关闭标签 |
| `Cmd+L` | 聚焦编辑地址栏（支持 `Tab` 补全） |
| `Cmd+F` | 聚焦搜索 / 模糊筛选框 |
| `Cmd+Opt+F` | 全盘类 Raycast 聚焦搜索（整个 Mac） |
| `Cmd+Shift+F` | 一键转交 Raycast 文件搜索窗口 |
| `Cmd+Shift+.` | 显示 / 隐藏隐藏文件 |
| `Cmd+I` | 显示 / 隐藏右侧检视预览面板 |
| `Cmd+Opt+S` | 显示 / 隐藏左侧边栏 |
| `Cmd+Shift+N` | 新建文件夹 |
| `Cmd+Shift+C` | 复制选中项完整路径 |
| `Cmd+Opt+T` / `Cmd+Shift+E` | 在终端打开 / 在编辑器打开 |
| `Cmd+Backspace` | 安全移入系统废纸篓（支持 `Cmd+Z` 还原） |
| `Cmd+,` | 打开偏好设置窗口 |

## 编译、测试与打包

```bash
git clone https://github.com/lixiang117423/Wayfinder.git
cd Wayfinder
swift test
./scripts/build_dmg.sh
open ./build/Wayfinder-0.1.0-arm64.dmg
```
