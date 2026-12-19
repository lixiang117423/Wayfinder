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
