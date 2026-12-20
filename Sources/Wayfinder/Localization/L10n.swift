// Wayfinder 中英文双语本地化工具（默认简体中文，支持实时无重启切换）

import Foundation
import WayfinderCore

public enum L10n {
    public static func text(_ zh: String, _ en: String, lang: AppLanguage) -> String {
        lang == .zhHans ? zh : en
    }

    public static func sortTitle(_ field: SortField, lang: AppLanguage) -> String {
        switch field {
        case .name: return text("名称", "Name", lang: lang)
        case .dateModified: return text("修改日期", "Date Modified", lang: lang)
        case .size: return text("大小", "Size", lang: lang)
        case .kind: return text("种类", "Kind", lang: lang)
        case .fileExtension: return text("扩展名", "Extension", lang: lang)
        }
    }

    public static func groupTitle(_ key: GroupKey, lang: AppLanguage) -> String {
        switch key {
        case .none: return text("不分组", "None", lang: lang)
        case .kind: return text("按种类", "Kind", lang: lang)
        case .dateModified: return text("按修改日期", "Date Modified", lang: lang)
        case .size: return text("按大小", "Size", lang: lang)
        case .firstLetter: return text("按首字母", "Name Initial", lang: lang)
        }
    }

    public static func searchScopeTitle(_ scope: SearchScope, lang: AppLanguage) -> String {
        switch scope {
        case .currentFolder: return text("当前目录模糊筛选", "Fuzzy Filter Here", lang: lang)
        case .subfolders: return text("子目录极速搜索 (fd)", "Subfolders (fd)", lang: lang)
        case .spotlightLocal: return text("当前目录聚焦 (Spotlight)", "Spotlight Here", lang: lang)
        case .spotlightGlobal: return text("全盘聚焦 (类 Raycast)", "Whole Mac (Raycast-like)", lang: lang)
        }
    }

    public static func searchScopeBadge(_ scope: SearchScope, lang: AppLanguage) -> String {
        switch scope {
        case .currentFolder: return text("当前", "Dir", lang: lang)
        case .subfolders: return text("子级", "fd", lang: lang)
        case .spotlightLocal: return text("目录", "Spot", lang: lang)
        case .spotlightGlobal: return text("全盘", "Mac", lang: lang)
        }
    }

    public static func searchPlaceholder(_ scope: SearchScope, lang: AppLanguage) -> String {
        switch scope {
        case .currentFolder: return text("模糊筛选当前目录...", "Fuzzy filter folder...", lang: lang)
        case .subfolders: return text("极速搜索子目录 (支持多词/缩写)...", "Fast subfolder search...", lang: lang)
        case .spotlightLocal: return text("当前目录聚焦搜索...", "Spotlight in folder...", lang: lang)
        case .spotlightGlobal: return text("全盘搜索整个 Mac (类 Raycast)...", "Search entire Mac...", lang: lang)
        }
    }

    public static func quickFilterTitle(_ kind: QuickFilterKind, lang: AppLanguage) -> String {
        switch kind {
        case .all: return text("全部", "All", lang: lang)
        case .folders: return text("文件夹", "Folders", lang: lang)
        case .images: return text("图片", "Images", lang: lang)
        case .documents: return text("文档", "Docs", lang: lang)
        case .code: return text("代码", "Code", lang: lang)
        case .archives: return text("压缩包", "Archives", lang: lang)
        }
    }

    public static func templateTitle(_ template: NewFileTemplate, lang: AppLanguage) -> String {
        switch template {
        case .plainText: return text("纯文本文档 (.txt)", "Text File (.txt)", lang: lang)
        case .markdown: return text("Markdown 文档 (.md)", "Markdown (.md)", lang: lang)
        case .shellScript: return text("Shell 脚本 (.sh)", "Shell Script (.sh)", lang: lang)
        case .pythonScript: return text("Python 脚本 (.py)", "Python Script (.py)", lang: lang)
        case .rScript: return text("R 脚本 (.R)", "R Script (.R)", lang: lang)
        }
    }

    public static func returnBehaviorTitle(_ behavior: ReturnKeyBehavior, lang: AppLanguage) -> String {
        switch behavior {
        case .rename: return text("重命名（保留 macOS 访达习惯）", "Rename (macOS Finder style)", lang: lang)
        case .open: return text("打开（Windows 资源管理器习惯）", "Open (Windows Explorer style)", lang: lang)
        }
    }

    public static func caseTransformTitle(_ transform: RenameCaseTransform, lang: AppLanguage) -> String {
        switch transform {
        case .unchanged: return text("保持不变", "Unchanged", lang: lang)
        case .lowercase: return text("全部小写", "lowercase", lang: lang)
        case .uppercase: return text("全部大写", "UPPERCASE", lang: lang)
        case .capitalized: return text("首字母大写", "Title Case", lang: lang)
        }
    }

    public static func tagDisplayName(_ tagName: String, lang: AppLanguage) -> String {
        guard lang == .zhHans else { return tagName }
        switch tagName {
        case "Red": return "红色"
        case "Orange": return "橙色"
        case "Yellow": return "黄色"
        case "Green": return "绿色"
        case "Blue": return "蓝色"
        case "Purple": return "紫色"
        case "Gray": return "灰色"
        default: return tagName
        }
    }

    public static func favoriteDisplayName(_ fav: FavoriteLocation, lang: AppLanguage) -> String {
        if fav.hasCustomName { return fav.name }
        guard lang == .zhHans && !fav.isCustom else { return fav.name }
        switch fav.name {
        case "Home": return "个人主目录"
        case "Desktop": return "桌面"
        case "Documents": return "文稿"
        case "Downloads": return "下载"
        case "Work": return "工作区 (Work)"
        case "Applications": return "应用程序"
        default: return fav.name
        }
    }

    public static func appearanceStyleTitle(_ style: AppAppearanceStyle, lang: AppLanguage) -> String {
        switch style {
        case .liquidGlass: return text("通透现代（Chrome + 玻璃侧边栏）", "Modern Chrome + Glass", lang: lang)
        case .classic: return text("经典简约", "Classic", lang: lang)
        }
    }

    public static func listRowDensityTitle(_ density: ListRowDensity, lang: AppLanguage) -> String {
        switch density {
        case .compact: return text("紧凑", "Compact", lang: lang)
        case .standard: return text("标准", "Standard", lang: lang)
        case .comfortable: return text("宽松", "Comfortable", lang: lang)
        }
    }

    /// 精简右键菜单项名称（不附加冗余快捷键括号文案）
    public static func contextMenuActionTitle(
        _ action: FileContextMenuAction,
        lang: AppLanguage,
        editorApp: String? = nil,
        terminalApp: String? = nil
    ) -> String {
        switch action {
        case .copyPath: return text("复制路径", "Copy Path", lang: lang)
        case .moveToTrash: return text("移到废纸篓", "Move to Trash", lang: lang)
        case .open: return text("打开", "Open", lang: lang)
        case .jumpToContainingFolder: return text("定位所在文件夹", "Jump to Containing Folder", lang: lang)
        case .toggleExpandFolder: return text("展开 / 收起子目录", "Expand / Collapse Folder", lang: lang)
        case .openInNewTab: return text("在新标签页中打开", "Open in New Tab", lang: lang)
        case .openInOppositePane: return text("在对侧窗格中打开", "Open in Opposite Pane", lang: lang)
        case .openInEditor:
            if let editorApp {
                return text("用 \(editorApp) 打开", "Open in \(editorApp)", lang: lang)
            }
            return text("在编辑器中打开", "Open in Editor", lang: lang)
        case .quickLook: return text("快速预览", "Quick Look", lang: lang)
        case .airDrop: return text("隔空投送", "AirDrop", lang: lang)
        case .cut: return text("剪切", "Cut", lang: lang)
        case .copy: return text("复制", "Copy", lang: lang)
        case .paste: return text("粘贴", "Paste", lang: lang)
        case .copyToOppositePane: return text("复制到对侧窗格", "Copy to Opposite Pane", lang: lang)
        case .moveToOppositePane: return text("移动到对侧窗格", "Move to Opposite Pane", lang: lang)
        case .rename: return text("重命名", "Rename", lang: lang)
        case .batchRename: return text("批量重命名", "Batch Rename", lang: lang)
        case .duplicate: return text("创建副本", "Duplicate", lang: lang)
        case .createSymlink: return text("创建符号链接", "Create Symlink", lang: lang)
        case .compress: return text("压缩", "Compress", lang: lang)
        case .extractArchive: return text("解压", "Extract", lang: lang)
        case .tags: return text("标签", "Tags", lang: lang)
        case .calculateFolderSize: return text("计算文件夹大小", "Calculate Folder Size", lang: lang)
        case .pinToQuickAccess: return text("固定到快速访问", "Pin to Quick Access", lang: lang)
        case .morePathFormats: return text("更多路径格式", "More Path Formats", lang: lang)
        case .openInTerminal:
            if let terminalApp {
                return text("在 \(terminalApp) 中打开", "Open in \(terminalApp)", lang: lang)
            }
            return text("在终端中打开", "Open in Terminal", lang: lang)
        case .revealInFinder: return text("在访达中显示", "Reveal in Finder", lang: lang)
        }
    }

    public static func contextMenuConditionHint(_ action: FileContextMenuAction, lang: AppLanguage) -> String? {
        switch action {
        case .jumpToContainingFolder: return text("仅搜索结果", "Search only", lang: lang)
        case .toggleExpandFolder, .openInNewTab, .openInOppositePane, .calculateFolderSize, .pinToQuickAccess:
            return text("仅文件夹", "Folders only", lang: lang)
        case .paste: return text("剪贴板非空时", "When clipboard ready", lang: lang)
        case .copyToOppositePane, .moveToOppositePane: return text("仅双栏模式", "Dual pane only", lang: lang)
        case .batchRename: return text("多选时", "Multi-select", lang: lang)
        case .extractArchive: return text("仅压缩包", "Archives only", lang: lang)
        default: return nil
        }
    }

    public static func groupSectionTitle(_ raw: String, lang: AppLanguage) -> String {
        guard lang == .zhHans else { return raw }
        switch raw {
        case "Folders": return "文件夹"
        case "Today": return "今天"
        case "Yesterday": return "昨天"
        case "Past 7 Days": return "过去 7 天"
        case "Past 30 Days": return "过去 30 天"
        case "Earlier This Year": return "今年早些时候"
        case "Older": return "更早"
        case "Unknown Date": return "未知日期"
        case "Empty (0 B)": return "空文件 (0 B)"
        case "Small (< 1 MB)": return "小文件 (< 1 MB)"
        case "Medium (1–100 MB)": return "中等文件 (1–100 MB)"
        case "Large (> 100 MB)": return "大文件 (> 100 MB)"
        case "0–9 / Symbols": return "数字与符号"
        default: return raw
        }
    }
}
