// 弹窗、偏好设置（含中英文界面切换，默认简体中文）与完整中英文菜单栏命令

import AppKit
import SwiftUI
import WayfinderCore

/// 自动预选文件名主体（不含扩展名）的 NSTextField 包装
private struct SmartSelectTextField: NSViewRepresentable {
    @Binding var text: String
    let selectStemOnly: Bool
    let onCommit: () -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.stringValue = text
        field.font = .systemFont(ofSize: 13)
        field.bezelStyle = .roundedBezel
        field.delegate = context.coordinator

        DispatchQueue.main.async {
            field.window?.makeFirstResponder(field)
            if let editor = field.currentEditor() {
                let ns = text as NSString
                let ext = ns.pathExtension
                if selectStemOnly && !ext.isEmpty {
                    let stemLength = ns.deletingPathExtension.utf16.count
                    editor.selectedRange = NSRange(location: 0, length: stemLength)
                } else {
                    editor.selectAll(nil)
                }
            }
        }
        return field
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        if nsView.stringValue != text {
            nsView.stringValue = text
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        let parent: SmartSelectTextField
        init(_ parent: SmartSelectTextField) { self.parent = parent }

        func controlTextDidChange(_ obj: Notification) {
            if let field = obj.object as? NSTextField {
                parent.text = field.stringValue
            }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:))
                || commandSelector == #selector(NSResponder.insertLineBreak(_:))
                || commandSelector == #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)) {
                parent.onCommit()
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                parent.onCancel()
                return true
            }
            return false
        }
    }
}

/// 单项重命名弹窗
public struct RenameSheetView: View {
    let item: FileItem
    let lang: AppLanguage
    let onCommit: (String) -> Void
    let onCancel: () -> Void

    @State private var draftName: String

    public init(item: FileItem, lang: AppLanguage, onCommit: @escaping (String) -> Void, onCancel: @escaping () -> Void) {
        self.item = item
        self.lang = lang
        self.onCommit = onCommit
        self.onCancel = onCancel
        self._draftName = State(initialValue: item.name)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(nsImage: IconCache.shared.icon(for: item, size: 28))
                    .resizable()
                    .frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.text("重命名", "Rename Item", lang: lang))
                        .font(.system(size: 14, weight: .semibold))
                    Text(item.url.deletingLastPathComponent().path)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
            }

            SmartSelectTextField(
                text: $draftName,
                selectStemOnly: !item.isBrowsableFolder,
                onCommit: { onCommit(draftName) },
                onCancel: onCancel
            )
            .frame(height: 24)

            HStack {
                Spacer()
                Button(L10n.text("取消", "Cancel", lang: lang), action: onCancel).keyboardShortcut(.cancelAction)
                Button(L10n.text("确定", "Rename", lang: lang)) { onCommit(draftName) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(draftName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}

/// 快速访问快捷项自定义重命名、颜色与分组弹窗（仅改侧边栏别名、图标颜色与所属分组，不改动磁盘真实目录名）
public struct RenameFavoriteSheetView: View {
    let favorite: FavoriteLocation
    let groups: [FavoriteGroup]
    let lang: AppLanguage
    let onCommit: (String, FavoriteColor, String?) -> Void
    let onCancel: () -> Void

    @State private var draftName: String
    @State private var selectedColor: FavoriteColor
    @State private var selectedGroupID: String

    public init(
        favorite: FavoriteLocation,
        groups: [FavoriteGroup] = [],
        lang: AppLanguage,
        onCommit: @escaping (String, FavoriteColor, String?) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.favorite = favorite
        self.groups = groups
        self.lang = lang
        self.onCommit = onCommit
        self.onCancel = onCancel
        self._draftName = State(initialValue: L10n.favoriteDisplayName(favorite, lang: lang))
        self._selectedColor = State(initialValue: favorite.iconColor)
        self._selectedGroupID = State(initialValue: favorite.groupID ?? "")
    }

    private var resolvedGroupID: String? {
        selectedGroupID.isEmpty ? nil : selectedGroupID
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: selectedColor != .default && favorite.systemImage == "folder" ? "folder.fill" : favorite.systemImage)
                    .font(.system(size: 22))
                    .foregroundStyle(selectedColor.swiftUIColor ?? Color.accentColor)
                    .frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.text("自定义快速访问快捷项", "Customize Quick Access Shortcut", lang: lang))
                        .font(.system(size: 14, weight: .semibold))
                    Text(favorite.url.path)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
            }

            SmartSelectTextField(
                text: $draftName,
                selectStemOnly: false,
                onCommit: { onCommit(draftName, selectedColor, resolvedGroupID) },
                onCancel: onCancel
            )
            .frame(height: 24)

            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.text("文件夹图标颜色", "Folder Icon Color", lang: lang))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)

                HStack(spacing: 10) {
                    ForEach(FavoriteColor.allCases) { option in
                        let active = (selectedColor == option)
                        Button {
                            selectedColor = option
                        } label: {
                            ZStack {
                                if let c = option.swiftUIColor {
                                    Circle()
                                        .fill(c)
                                        .frame(width: 18, height: 18)
                                } else {
                                    Circle()
                                        .strokeBorder(Color.secondary.opacity(0.6), lineWidth: 1.5)
                                        .background(Circle().fill(Color.secondary.opacity(0.12)))
                                        .frame(width: 18, height: 18)
                                        .overlay(
                                            Image(systemName: "slash.circle")
                                                .font(.system(size: 10))
                                                .foregroundStyle(.secondary)
                                        )
                                }
                                if active {
                                    Circle()
                                        .stroke(Color.primary, lineWidth: 2)
                                        .frame(width: 24, height: 24)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .help(option.displayTitle(lang: lang))
                    }
                }
            }

            if !groups.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.text("所属分组", "Group", lang: lang))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Picker("", selection: $selectedGroupID) {
                        Text(L10n.text("未分组（顶层）", "Ungrouped (Top Level)", lang: lang)).tag("")
                        ForEach(groups) { group in
                            Text(group.name).tag(group.id)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                }
            }

            Text(L10n.text("仅修改侧边栏快速访问的显示名称、颜色与分组，不会重命名磁盘上的实际文件夹。", "Only changes the sidebar alias, color, and group; the real folder on disk is untouched.", lang: lang))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)

            HStack {
                Spacer()
                Button(L10n.text("取消", "Cancel", lang: lang), action: onCancel).keyboardShortcut(.cancelAction)
                Button(L10n.text("保存", "Save", lang: lang)) { onCommit(draftName, selectedColor, resolvedGroupID) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(draftName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 450)
    }
}

/// 快速访问分组新建 / 编辑弹窗
public struct FavoriteGroupSheetView: View {
    let editingGroup: FavoriteGroup?
    let lang: AppLanguage
    let onCommit: (String, FavoriteColor) -> Void
    let onCancel: () -> Void

    @State private var draftName: String
    @State private var selectedColor: FavoriteColor

    public init(
        editingGroup: FavoriteGroup?,
        lang: AppLanguage,
        onCommit: @escaping (String, FavoriteColor) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.editingGroup = editingGroup
        self.lang = lang
        self.onCommit = onCommit
        self.onCancel = onCancel
        self._draftName = State(initialValue: editingGroup?.name ?? "")
        self._selectedColor = State(initialValue: editingGroup?.color ?? .default)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "folder.badge.gearshape")
                    .font(.system(size: 20))
                    .foregroundStyle(selectedColor.swiftUIColor ?? Color.accentColor)
                    .frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(
                        editingGroup == nil
                            ? L10n.text("新建快速访问分组", "New Quick Access Group", lang: lang)
                            : L10n.text("编辑快速访问分组", "Edit Quick Access Group", lang: lang)
                    )
                    .font(.system(size: 14, weight: .semibold))
                    Text(L10n.text("用于折叠收纳侧边栏快捷文件夹，不会改动磁盘目录结构。", "Organize pinned sidebar folders into collapsible groups without changing disk paths.", lang: lang))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }

            SmartSelectTextField(
                text: $draftName,
                selectStemOnly: false,
                onCommit: { onCommit(draftName, selectedColor) },
                onCancel: onCancel
            )
            .frame(height: 24)

            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.text("分组标识颜色", "Group Accent Color", lang: lang))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)

                HStack(spacing: 10) {
                    ForEach(FavoriteColor.allCases) { option in
                        let active = (selectedColor == option)
                        Button {
                            selectedColor = option
                        } label: {
                            ZStack {
                                if let c = option.swiftUIColor {
                                    Circle()
                                        .fill(c)
                                        .frame(width: 18, height: 18)
                                } else {
                                    Circle()
                                        .strokeBorder(Color.secondary.opacity(0.6), lineWidth: 1.5)
                                        .background(Circle().fill(Color.secondary.opacity(0.12)))
                                        .frame(width: 18, height: 18)
                                        .overlay(
                                            Image(systemName: "slash.circle")
                                                .font(.system(size: 10))
                                                .foregroundStyle(.secondary)
                                        )
                                }
                                if active {
                                    Circle()
                                        .stroke(Color.primary, lineWidth: 2)
                                        .frame(width: 24, height: 24)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .help(option.displayTitle(lang: lang))
                    }
                }
            }

            HStack {
                Spacer()
                Button(L10n.text("取消", "Cancel", lang: lang), action: onCancel).keyboardShortcut(.cancelAction)
                Button(
                    editingGroup == nil
                        ? L10n.text("创建", "Create", lang: lang)
                        : L10n.text("保存", "Save", lang: lang)
                ) {
                    onCommit(draftName, selectedColor)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(draftName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 440)
    }
}

/// 新建文件夹弹窗
public struct NewFolderSheetView: View {
    let parentURL: URL
    let lang: AppLanguage
    let onCommit: (String) -> Void
    let onCancel: () -> Void

    @State private var folderName: String

    public init(parentURL: URL, lang: AppLanguage, onCommit: @escaping (String) -> Void, onCancel: @escaping () -> Void) {
        self.parentURL = parentURL
        self.lang = lang
        self.onCommit = onCommit
        self.onCancel = onCancel
        self._folderName = State(initialValue: L10n.text("未命名文件夹", "Untitled Folder", lang: lang))
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.text("新建文件夹", "New Folder", lang: lang))
                    .font(.system(size: 14, weight: .semibold))
                Text("\(L10n.text("位置", "Location", lang: lang)): \(parentURL.path)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }

            SmartSelectTextField(
                text: $folderName,
                selectStemOnly: false,
                onCommit: { onCommit(folderName) },
                onCancel: onCancel
            )
            .frame(height: 24)

            HStack {
                Spacer()
                Button(L10n.text("取消", "Cancel", lang: lang), action: onCancel).keyboardShortcut(.cancelAction)
                Button(L10n.text("创建", "Create", lang: lang)) { onCommit(folderName) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(folderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}

/// 批量重命名弹窗
public struct BatchRenameSheetView: View {
    let items: [FileItem]
    let lang: AppLanguage
    let onCommit: ([BatchRenamePreviewItem]) -> Void
    let onCancel: () -> Void

    @State private var rule = BatchRenameRule()

    public init(items: [FileItem], lang: AppLanguage, onCommit: @escaping ([BatchRenamePreviewItem]) -> Void, onCancel: @escaping () -> Void) {
        self.items = items
        self.lang = lang
        self.onCommit = onCommit
        self.onCancel = onCancel
    }

    private var previewItems: [BatchRenamePreviewItem] {
        BatchRenameEngine.preview(items: items, rule: rule)
    }

    private var hasAnyConflict: Bool {
        previewItems.contains(where: \.hasConflict)
    }

    private var changedCount: Int {
        previewItems.filter(\.isChanged).count
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.text("批量重命名（共 \(items.count) 项）", "Batch Rename (\(items.count) items)", lang: lang))
                .font(.system(size: 15, weight: .semibold))

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                GridRow {
                    Text(L10n.text("查找:", "Find:", lang: lang)).frame(width: 80, alignment: .trailing)
                    TextField(L10n.text("文本或正则表达式", "Text or regex pattern", lang: lang), text: $rule.findText)
                        .textFieldStyle(.roundedBorder)
                    Toggle(L10n.text("正则", "Regex", lang: lang), isOn: $rule.useRegex).toggleStyle(.checkbox)
                    Toggle(L10n.text("区分大小写", "Case", lang: lang), isOn: $rule.caseSensitive).toggleStyle(.checkbox)
                }
                GridRow {
                    Text(L10n.text("替换为:", "Replace:", lang: lang)).frame(width: 80, alignment: .trailing)
                    TextField(L10n.text("替换内容", "Replacement", lang: lang), text: $rule.replaceText)
                        .textFieldStyle(.roundedBorder)
                    Toggle(L10n.text("保留扩展名", "Keep Ext", lang: lang), isOn: $rule.preserveExtension).toggleStyle(.checkbox)
                    Color.clear.frame(width: 1, height: 1)
                }
                GridRow {
                    Text(L10n.text("前后缀:", "Prefix/Suffix:", lang: lang)).frame(width: 80, alignment: .trailing)
                    HStack(spacing: 8) {
                        TextField(L10n.text("前缀", "Prefix", lang: lang), text: $rule.prefix).textFieldStyle(.roundedBorder)
                        TextField(L10n.text("后缀", "Suffix", lang: lang), text: $rule.suffix).textFieldStyle(.roundedBorder)
                    }
                    Picker("", selection: $rule.caseTransform) {
                        ForEach(RenameCaseTransform.allCases, id: \.self) { t in
                            Text(L10n.caseTransformTitle(t, lang: lang)).tag(t)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 120)
                }
                GridRow {
                    Text(L10n.text("递增序号:", "Numbering:", lang: lang)).frame(width: 80, alignment: .trailing)
                    HStack(spacing: 10) {
                        Toggle(L10n.text("附加序号", "Append sequence", lang: lang), isOn: $rule.addSequenceNumber).toggleStyle(.checkbox)
                        if rule.addSequenceNumber {
                            Text(L10n.text("起始:", "Start:", lang: lang))
                            TextField("", value: $rule.sequenceStart, format: .number)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 52)
                            Text(L10n.text("位数:", "Digits:", lang: lang))
                            Stepper("\(rule.sequenceDigits)", value: $rule.sequenceDigits, in: 1...6)
                        }
                    }
                    .gridCellColumns(3)
                }
            }
            .font(.system(size: 12))

            Divider()

            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.text("实时预览（将修改 \(changedCount) 项）", "Preview (\(changedCount) will change)", lang: lang))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(previewItems) { entry in
                            HStack(spacing: 8) {
                                Text(entry.originalName)
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Image(systemName: "arrow.right")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.tertiary)
                                Text(entry.proposedName)
                                    .font(.system(size: 11.5, weight: entry.isChanged ? .semibold : .regular, design: .monospaced))
                                    .foregroundStyle(entry.hasConflict ? Color.red : (entry.isChanged ? Color.accentColor : Color.primary))
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                if let err = entry.errorMessage {
                                    Text(err)
                                        .font(.system(size: 10))
                                        .foregroundStyle(.red)
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(
                                RoundedRectangle(cornerRadius: 4)
                                    .fill(entry.hasConflict ? Color.red.opacity(0.08) : Color.primary.opacity(0.03))
                            )
                        }
                    }
                }
                .frame(height: 210)
            }

            HStack {
                if hasAnyConflict {
                    Label(L10n.text("存在重名或非法字符冲突，请先调整规则", "Resolve conflicts before renaming", lang: lang), systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.red)
                }
                Spacer()
                Button(L10n.text("取消", "Cancel", lang: lang), action: onCancel).keyboardShortcut(.cancelAction)
                Button(L10n.text("执行重命名 (\(changedCount) 项)", "Rename \(changedCount) Items", lang: lang)) {
                    onCommit(previewItems)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(hasAnyConflict || changedCount == 0)
            }
        }
        .padding(20)
        .frame(width: 680)
    }
}

/// 同名文件冲突解决对话框
public struct ConflictDialogView: View {
    let context: PendingConflictContext
    let lang: AppLanguage
    @State private var applyToAll = false

    private static let df: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    public init(context: PendingConflictContext, lang: AppLanguage) {
        self.context = context
        self.lang = lang
    }

    public var body: some View {
        let conflict = context.conflict
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 24))
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.text("目标位置已存在同名文件", "File Already Exists", lang: lang))
                        .font(.system(size: 15, weight: .semibold))
                    Text(L10n.text("“\(conflict.destinationURL.lastPathComponent)” 已存在，请选择处理方式。", "\"\(conflict.destinationURL.lastPathComponent)\" already exists in destination folder.", lang: lang))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 12) {
                comparisonCard(
                    title: conflict.isMove
                        ? L10n.text("正在移动的源文件", "Moving Source", lang: lang)
                        : L10n.text("正在复制的源文件", "Copying Source", lang: lang),
                    size: conflict.sourceSize,
                    date: conflict.sourceModified
                )
                comparisonCard(
                    title: L10n.text("目标目录已有文件", "Existing Destination", lang: lang),
                    size: conflict.destinationSize,
                    date: conflict.destinationModified
                )
            }

            if context.remainingCount > 0 {
                Toggle(L10n.text("应用到其余 \(context.remainingCount) 个冲突项", "Apply to all remaining \(context.remainingCount) item(s)", lang: lang), isOn: $applyToAll)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 12))
            }

            HStack(spacing: 10) {
                Button(L10n.text("跳过", "Skip", lang: lang)) {
                    context.onResolve(.skip, applyToAll)
                }
                Spacer()
                Button(L10n.text("替换（旧文件入废纸篓）", "Replace (Old → Trash)", lang: lang)) {
                    context.onResolve(.replace, applyToAll)
                }
                Button(L10n.text("保留两者", "Keep Both", lang: lang)) {
                    context.onResolve(.keepBoth, applyToAll)
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 480)
    }

    private func comparisonCard(title: String, size: Int64?, date: Date?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            Text("\(L10n.text("大小", "Size", lang: lang)): \(size.map(ByteFormatters.format) ?? L10n.text("文件夹", "Folder", lang: lang))")
                .font(.system(size: 12))
                .monospacedDigit()
            Text("\(L10n.text("修改时间", "Modified", lang: lang)): \(date.map { Self.df.string(from: $0) } ?? "--")")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
    }
}

/// 状态栏任务进度弹窗
public struct TaskPanelPopoverView: View {
    @ObservedObject var store: WorkspaceStore

    public init(store: WorkspaceStore) {
        self.store = store
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(store.t("文件操作任务", "File Operations"))
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Button(store.t("清空已完成", "Clear Completed")) {
                    store.clearCompletedTasks()
                }
                .buttonStyle(.link)
                .font(.system(size: 11))
            }

            if store.tasks.isEmpty {
                Text(store.t("暂无最近任务", "No recent file operations."))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 12)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(store.tasks) { task in
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 6) {
                                    Text(task.title)
                                        .font(.system(size: 12, weight: .medium))
                                    Spacer()
                                    if let speed = task.speedText, !task.isCompleted {
                                        Text(speed)
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                    }
                                    if !task.isCompleted && task.isCancellable {
                                        Button(store.t("取消", "Cancel")) {
                                            store.cancelTask(id: task.id)
                                        }
                                        .buttonStyle(.link)
                                        .font(.system(size: 10.5))
                                    } else if task.isCancelled {
                                        Text(store.t("已取消", "Cancelled"))
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(.orange)
                                    } else if let err = task.errorMessage {
                                        Text(err)
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(.red)
                                    } else if task.isCompleted {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(.green)
                                            .font(.system(size: 12))
                                    }
                                }
                                if !task.detail.isEmpty {
                                    Text(task.detail)
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                if !task.isCompleted {
                                    ProgressView(value: task.progress)
                                        .progressViewStyle(.linear)
                                }
                                if !task.failedItems.isEmpty {
                                    VStack(alignment: .leading, spacing: 3) {
                                        ForEach(task.failedItems.prefix(4)) { failed in
                                            Text("• \(failed.sourceURL.lastPathComponent): \(failed.reason)")
                                                .font(.system(size: 10))
                                                .foregroundStyle(.red)
                                                .lineLimit(2)
                                        }
                                        if task.failedItems.count > 4 {
                                            Text(store.t("…另有 \(task.failedItems.count - 4) 项失败", "…and \(task.failedItems.count - 4) more"))
                                                .font(.system(size: 10))
                                                .foregroundStyle(.secondary)
                                        }
                                        if task.destinationURL != nil {
                                            Button(store.t("重试失败项 (\(task.failedItems.count))", "Retry Failed (\(task.failedItems.count))")) {
                                                store.retryFailedTask(id: task.id)
                                            }
                                            .buttonStyle(.link)
                                            .font(.system(size: 10.5, weight: .medium))
                                        }
                                    }
                                    .padding(.top, 2)
                                }
                            }
                            .padding(8)
                            .background(
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(Color.primary.opacity(0.04))
                            )
                        }
                    }
                }
                .frame(maxHeight: 240)
            }
        }
        .padding(14)
        .frame(width: 320)
    }
}

/// 原生 macOS 偏好设置窗口 (Cmd+,)：支持中英文切换（默认简体中文）
public struct SettingsView: View {
    @ObservedObject var store: WorkspaceStore
    private let terminals = SystemIntegrationService.installedTerminalApps()
    private let editors = SystemIntegrationService.installedEditorApps()
    @State private var currentViewer: String = SystemIntegrationService.currentDefaultFileViewer()

    public init(store: WorkspaceStore) {
        self.store = store
    }

    public var body: some View {
        TabView {
            generalSettingsTab
                .tabItem {
                    Label(store.t("通用", "General"), systemImage: "gearshape")
                }

            ContextMenuOrderEditorView(store: store, showCloseButton: false)
                .tabItem {
                    Label(store.t("右键菜单", "Context Menu"), systemImage: "list.bullet.rectangle")
                }
        }
        .frame(width: 580, height: 580)
        .onChange(of: store.preferences) { _, _ in
            store.savePreferences()
        }
    }

    private var generalSettingsTab: some View {
        Form {
            Section(store.t("界面语言与外观", "Language & Appearance")) {
                Picker(store.t("显示语言", "Interface Language"), selection: $store.preferences.language) {
                    ForEach(AppLanguage.allCases, id: \.self) { lang in
                        Text(lang.displayTitle).tag(lang)
                    }
                }
                .pickerStyle(.segmented)

                Picker(store.t("窗口材质风格", "Visual Style"), selection: $store.preferences.appearanceStyle) {
                    ForEach(AppAppearanceStyle.allCases, id: \.self) { style in
                        Text(L10n.appearanceStyleTitle(style, lang: store.lang)).tag(style)
                    }
                }
                .pickerStyle(.segmented)

                Text(store.t("现代风格采用 Chrome 风格清爽连体标签 + 白色地址栏 + 原生通透玻璃侧边栏与悬浮液态玻璃提示。", "Modern style combines Chrome-like connected tabs & bright omnibox with translucent glass sidebar and floating Liquid Glass overlays."))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Section(store.t("快捷键与交互", "Keyboard & Navigation")) {
                Picker(store.t("回车键行为", "Return Key Action"), selection: $store.preferences.returnKeyBehavior) {
                    ForEach(ReturnKeyBehavior.allCases, id: \.self) { mode in
                        Text(L10n.returnBehaviorTitle(mode, lang: store.lang)).tag(mode)
                    }
                }
                Toggle(store.t("双栏模式鼠标移入自动激活窗格（无需单击切换）", "Focus follows mouse between dual panes"), isOn: $store.preferences.focusFollowsMouse)
                Toggle(store.t("双击空白处返回上一层目录", "Double-click empty area goes to parent folder"), isOn: $store.preferences.doubleClickEmptyGoesUp)
                Toggle(store.t("双击压缩包在 Wayfinder 内直接解压（不弹出原生访达）", "Extract .zip / .tar.gz inside Wayfinder on double-click (no Finder popup)"), isOn: $store.preferences.extractArchivesOnDoubleClick)
                Text(store.t("空格键始终触发原生 Quick Look 预览；F2 始终重命名；Cmd+O 始终打开。", "Spacebar always opens native macOS Quick Look; F2 always renames; Cmd+O always opens."))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Section(store.t("显示与会话", "Display & Session")) {
                Picker(store.t("列表行高", "List Row Density"), selection: $store.preferences.listRowDensity) {
                    ForEach(ListRowDensity.allCases, id: \.self) { density in
                        Text(L10n.listRowDensityTitle(density, lang: store.lang)).tag(density)
                    }
                }
                .pickerStyle(.segmented)

                Toggle(store.t("始终显示标签栏与绝对路径（关闭时单标签自动隐藏以节省纵向空间）", "Always show tab bar & absolute path (auto-hide on single tab when off)"), isOn: $store.preferences.alwaysShowTabBar)
                Toggle(store.t("右侧窗格锁定显示「下载」目录（左侧自由切换）", "Lock right pane to Downloads folder (left pane browses freely)"), isOn: $store.preferences.lockRightPaneToDownloads)
                Toggle(store.t("显示所有文件扩展名", "Show all filename extensions"), isOn: $store.preferences.showFileExtensions)
                Toggle(store.t("启动时自动恢复上次标签与布局", "Restore tabs and layout on launch"), isOn: $store.preferences.rememberSessionOnRestart)
                Toggle(store.t("默认保持文件夹置顶", "Keep folders on top by default"), isOn: $store.preferences.defaultFoldersFirst)
            }

            Section(store.t("侧边栏分区（默认仅显示快速访问）", "Sidebar Sections (Quick Access Only by Default)")) {
                Toggle(store.t("显示「最近访问」", "Show Recent Folders"), isOn: $store.preferences.showSidebarRecentFolders)
                Toggle(store.t("显示「磁盘位置」", "Show Locations"), isOn: $store.preferences.showSidebarLocations)
                Toggle(store.t("显示「标签」", "Show Tags"), isOn: $store.preferences.showSidebarTags)
                Toggle(store.t("显示「文件夹树」", "Show Folder Tree"), isOn: $store.preferences.showSidebarFolderTree)
            }

            Section(store.t("数据安全与搜索后端", "Data Safety & Search Backend")) {
                Picker(store.t("跨卷移动校验强度", "Cross-Volume Move Verification"), selection: $store.preferences.crossVolumeVerification) {
                    Text(store.t("标准（大小 + 修改时间 + 目录项）", "Standard (Size + Mtime + Tree)")).tag(CrossVolumeVerificationMode.standard)
                    Text(store.t("严格（流式 SHA-256，推荐 NAS）", "Strict (Streaming SHA-256, Best for NAS)")).tag(CrossVolumeVerificationMode.strictSHA256)
                }
                HStack {
                    Text(store.t("子目录搜索后端", "Subfolder Search Backend"))
                    Spacer()
                    Text(SearchEngine.activeSubfolderBackendDescription())
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }

            Section(store.t("外部工具", "External Tools")) {
                Picker(store.t("默认终端", "Preferred Terminal"), selection: $store.preferences.preferredTerminalApp) {
                    ForEach(terminals.isEmpty ? ["Terminal"] : terminals, id: \.self) { app in
                        Text(app).tag(app)
                    }
                }
                Picker(store.t("默认代码编辑器", "Preferred Code Editor"), selection: $store.preferences.preferredEditorApp) {
                    ForEach(editors.isEmpty ? ["Visual Studio Code"] : editors, id: \.self) { app in
                        Text(app).tag(app)
                    }
                }
            }

            Section(store.t("系统集成与权限", "System Integration & Permissions")) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(store.t("默认文件查看器 (NSFileViewer)", "Default File Viewer (NSFileViewer)"))
                        Spacer()
                        Text(currentViewer)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 8) {
                        Button(store.t("设为默认文件管理器", "Set Wayfinder as Default")) {
                            do {
                                try SystemIntegrationService.setDefaultFileViewer(bundleIdentifier: "com.lixiang.wayfinder")
                                currentViewer = SystemIntegrationService.currentDefaultFileViewer()
                                store.showToast(store.t("已设为默认文件查看器（建议将 Wayfinder.app 拖入 /Applications）", "Set Wayfinder as default file viewer"))
                            } catch {
                                store.showToast(error.localizedDescription, isError: true)
                            }
                        }
                        Button(store.t("恢复系统访达", "Restore macOS Finder")) {
                            do {
                                try SystemIntegrationService.setDefaultFileViewer(bundleIdentifier: nil)
                                currentViewer = SystemIntegrationService.currentDefaultFileViewer()
                                store.showToast(store.t("已恢复 macOS 原生访达为默认查看器", "Restored macOS Finder as default"))
                            } catch {
                                store.showToast(error.localizedDescription, isError: true)
                            }
                        }
                    }
                    Text(store.t("安全提示：默认关闭。若启用后应用启动异常，下次启动会自动回退为访达；也可随时在终端执行 `defaults delete -g NSFileViewer` 一键恢复。", "Safety note: Off by default. If launch fails while enabled, Wayfinder auto-restores Finder on next launch; or run `defaults delete -g NSFileViewer` in Terminal anytime."))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }

                HStack {
                    Label(
                        store.hasFullDiskAccess
                            ? store.t("完全磁盘访问权限：已授权", "Full Disk Access: Granted")
                            : store.t("完全磁盘访问权限：未检测到", "Full Disk Access: Not Detected"),
                        systemImage: store.hasFullDiskAccess ? "checkmark.shield.fill" : "exclamationmark.shield"
                    )
                    .foregroundStyle(store.hasFullDiskAccess ? .green : .orange)
                    Spacer()
                    Button(store.t("打开系统设置", "Open System Settings")) {
                        AppActions.openFullDiskAccessSettings()
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// 可拖拽排序 + 上移/下移/置顶 + 显隐控制的右键菜单顺序自定义编辑器（设置页与弹窗共用）
public struct ContextMenuOrderEditorView: View {
    @ObservedObject var store: WorkspaceStore
    let showCloseButton: Bool

    public init(store: WorkspaceStore, showCloseButton: Bool = true) {
        self.store = store
        self.showCloseButton = showCloseButton
    }

    private var orderedActions: [FileContextMenuAction] {
        FileContextMenuAction.normalizedOrder(store.preferences.contextMenuOrder)
    }

    private func isActionVisible(_ action: FileContextMenuAction) -> Bool {
        !store.preferences.hiddenContextMenuActions.contains(action)
    }

    private func setActionVisible(_ action: FileContextMenuAction, visible: Bool) {
        var hidden = Set(store.preferences.hiddenContextMenuActions)
        if visible {
            hidden.remove(action)
        } else {
            hidden.insert(action)
        }
        store.preferences.hiddenContextMenuActions = Array(hidden)
        store.savePreferences()
    }

    private func moveAction(from index: Int, to destination: Int) {
        var list = orderedActions
        guard index >= 0, index < list.count, destination >= 0, destination < list.count, index != destination else { return }
        let item = list.remove(at: index)
        list.insert(item, at: destination)
        store.preferences.contextMenuOrder = list
        store.savePreferences()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.t("自定义文件右键菜单顺序", "Customize File Context Menu Order"))
                        .font(.system(size: 14, weight: .semibold))
                    Text(store.t("支持上下拖拽排序、点击按钮置顶/微调，或取消勾选隐藏不常用项（即时生效）", "Drag rows, use buttons to reorder/pin to top, or uncheck items to hide (takes effect immediately)"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            List {
                ForEach(Array(orderedActions.enumerated()), id: \.element) { idx, action in
                    HStack(spacing: 8) {
                        Image(systemName: "line.3.horizontal")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                            .frame(width: 14)

                        Text("\(idx + 1)")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(width: 20, alignment: .trailing)

                        Toggle(isOn: Binding(
                            get: { isActionVisible(action) },
                            set: { setActionVisible(action, visible: $0) }
                        )) {
                            EmptyView()
                        }
                        .toggleStyle(.checkbox)
                        .labelsHidden()

                        Text(
                            L10n.contextMenuActionTitle(
                                action,
                                lang: store.lang,
                                editorApp: store.preferences.preferredEditorApp,
                                terminalApp: store.preferences.preferredTerminalApp
                            )
                        )
                        .font(.system(size: 12.5))
                        .foregroundStyle(isActionVisible(action) ? Color.primary : Color.secondary)

                        if let hint = L10n.contextMenuConditionHint(action, lang: store.lang) {
                            Text(hint)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(Color.primary.opacity(0.06)))
                        }

                        Spacer(minLength: 4)

                        HStack(spacing: 2) {
                            Button {
                                moveAction(from: idx, to: 0)
                            } label: {
                                Image(systemName: "arrow.up.to.line")
                                    .font(.system(size: 10.5))
                                    .frame(width: 20, height: 20)
                            }
                            .buttonStyle(.borderless)
                            .disabled(idx == 0)
                            .help(store.t("置顶", "Move to Top"))

                            Button {
                                moveAction(from: idx, to: idx - 1)
                            } label: {
                                Image(systemName: "chevron.up")
                                    .font(.system(size: 10.5))
                                    .frame(width: 20, height: 20)
                            }
                            .buttonStyle(.borderless)
                            .disabled(idx == 0)
                            .help(store.t("上移", "Move Up"))

                            Button {
                                moveAction(from: idx, to: idx + 1)
                            } label: {
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 10.5))
                                    .frame(width: 20, height: 20)
                            }
                            .buttonStyle(.borderless)
                            .disabled(idx == orderedActions.count - 1)
                            .help(store.t("下移", "Move Down"))
                        }
                    }
                    .padding(.vertical, 2)
                }
                .onMove { source, destination in
                    var list = orderedActions
                    list.move(fromOffsets: source, toOffset: destination)
                    store.preferences.contextMenuOrder = list
                    store.savePreferences()
                }
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Color.primary.opacity(0.1), lineWidth: 1)
            )

            HStack {
                Button(store.t("恢复默认顺序与显示", "Reset to Default")) {
                    store.preferences.contextMenuOrder = FileContextMenuAction.defaultOrder
                    store.preferences.hiddenContextMenuActions = []
                    store.savePreferences()
                }
                Spacer()
                if showCloseButton {
                    Button(store.t("完成", "Done")) {
                        store.isShowingContextMenuCustomizer = false
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(16)
    }
}

/// 原生 macOS 菜单栏命令（完整双语）
public struct WayfinderMenuCommands: Commands {
    @ObservedObject var store: WorkspaceStore

    public init(store: WorkspaceStore) {
        self.store = store
    }

    public var body: some Commands {
        CommandGroup(after: .newItem) {
            Button(store.t("新建标签页", "New Tab")) {
                if store.activePaneSide == .right && store.isRightPaneLockedToDownloads {
                    store.activatePane(.left)
                    store.leftPane.addTab()
                } else {
                    store.activePane.addTab()
                }
            }
                .keyboardShortcut("t", modifiers: .command)

            Button(store.t("恢复已关闭标签页", "Reopen Closed Tab")) { store.reopenClosedTab() }
                .keyboardShortcut("t", modifiers: [.command, .shift])
                .disabled(!store.canReopenClosedTab)

            Button(store.t("关闭当前标签页", "Close Tab")) { store.activePane.closeTab(store.activeTab.id) }
                .keyboardShortcut("w", modifiers: .command)
                .disabled(store.activePane.tabs.count <= 1)

            Divider()

            Button(store.t("新建文件夹", "New Folder")) { store.isShowingNewFolderSheet = true }
                .keyboardShortcut("n", modifiers: [.command, .shift])

            Menu(store.t("新建文件", "New File")) {
                ForEach(NewFileTemplate.allCases, id: \.self) { template in
                    Button(L10n.templateTitle(template, lang: store.lang)) {
                        store.createNewFile(template: template)
                    }
                }
            }

            Button(store.t("打开选中项", "Open Selected")) { store.openSelected() }
                .keyboardShortcut("o", modifiers: .command)
                .disabled(store.activeTab.selectedIDs.isEmpty)

            Button(store.t("重命名 (回车 / F2)", "Rename (Return / F2)")) { store.beginRenameSelected() }
                .disabled(store.primarySelectedItem == nil)

            Button(store.t("批量重命名...", "Batch Rename...")) { store.beginBatchRename() }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(store.activeTab.selectedItems.count < 2)

            Button(store.t("创建副本", "Duplicate")) { store.duplicateSelected() }
                .keyboardShortcut("d", modifiers: .command)
                .disabled(store.activeTab.selectedIDs.isEmpty)

            Button(store.t("压缩为 ZIP", "Compress to ZIP")) { store.compressSelected() }
                .disabled(store.activeTab.selectedIDs.isEmpty)

            Button(store.t("隔空投送 (AirDrop)", "Share via AirDrop")) { store.shareSelectedViaAirDrop() }

            Divider()

            Button(store.t("复制路径", "Copy Path")) { store.copySelectedPaths(style: .posix) }
                .keyboardShortcut("c", modifiers: [.command, .shift])

            Button(store.t("在 \(store.preferences.preferredTerminalApp) 中打开", "Open in \(store.preferences.preferredTerminalApp)")) { store.openInTerminal() }
                .keyboardShortcut("t", modifiers: [.command, .option])

            Button(store.t("在 \(store.preferences.preferredEditorApp) 中打开", "Open in \(store.preferences.preferredEditorApp)")) { store.openInEditor() }
                .keyboardShortcut("e", modifiers: [.command, .shift])

            Button(store.t("在访达中显示", "Reveal in Finder")) { store.revealInFinder() }
                .keyboardShortcut("r", modifiers: [.command, .option])

            Divider()

            Button(store.t("移到废纸篓", "Move to Trash")) { store.moveSelectedToTrash() }
                .disabled(store.activeTab.selectedIDs.isEmpty)
        }

        CommandGroup(replacing: .undoRedo) {
            Button(store.t("撤销", "Undo")) { store.performUndo() }
                .keyboardShortcut("z", modifiers: .command)
                .disabled(!store.undoStack.canUndo)

            Button(store.t("重做", "Redo")) { store.performRedo() }
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .disabled(!store.undoStack.canRedo)
        }

        CommandMenu(store.t("视图", "View")) {
            Button(store.isDualPane ? store.t("切换为单栏模式", "Single Pane") : store.t("切换为双栏模式", "Dual Pane")) {
                store.toggleDualPane()
            }
            .keyboardShortcut("\\", modifiers: .command)

            Button(store.isRightPaneLockedToDownloads ? store.t("解锁右侧「下载」目录", "Unlock Right Downloads Pane") : store.t("锁定右侧为「下载」目录", "Lock Right Pane to Downloads")) {
                store.toggleRightPaneDownloadsLock()
            }

            Button(store.showSidebar ? store.t("隐藏侧边栏", "Hide Sidebar") : store.t("显示侧边栏", "Show Sidebar")) {
                store.showSidebar.toggle()
                store.saveSession()
            }
            .keyboardShortcut("s", modifiers: [.command, .option])

            Button(store.showInspector ? store.t("隐藏预览检视器", "Hide Preview Inspector") : store.t("显示预览检视器", "Show Preview Inspector")) {
                store.showInspector.toggle()
                store.saveSession()
            }
            .keyboardShortcut("i", modifiers: .command)

            Divider()

            Button(store.t("详细信息列表视图", "Details List View")) { store.activeTab.setViewMode(.list) }
                .keyboardShortcut("1", modifiers: .command)

            Button(store.t("图标网格视图", "Icon Grid View")) { store.activeTab.setViewMode(.grid) }
                .keyboardShortcut("2", modifiers: .command)

            Button(store.t("一键展开全部子目录（树形）", "Expand All Folders (Tree)")) {
                store.expandAllTree(in: store.activeTab)
            }
            .keyboardShortcut("e", modifiers: [.command, .option])

            Button(store.t("全部收起子目录", "Collapse All Folders")) {
                store.activeTab.collapseAllFolders()
            }
            .keyboardShortcut("e", modifiers: [.command, .option, .shift])
            .disabled(store.activeTab.expandedFolderURLs.isEmpty && !store.activeTab.isExpandingTree)

            Menu(store.t("分组方式", "Group By")) {
                ForEach(GroupKey.allCases, id: \.self) { key in
                    Button {
                        store.activeTab.setGroupKey(key)
                    } label: {
                        HStack {
                            Text(L10n.groupTitle(key, lang: store.lang))
                            if store.activeTab.groupKey == key { Image(systemName: "checkmark") }
                        }
                    }
                }
            }

            Divider()

            Menu(store.t("界面语言 / Language", "Language / 界面语言")) {
                ForEach(AppLanguage.allCases, id: \.self) { language in
                    Button {
                        store.preferences.language = language
                        store.savePreferences()
                    } label: {
                        HStack {
                            Text(language.displayTitle)
                            if store.preferences.language == language { Image(systemName: "checkmark") }
                        }
                    }
                }
            }

            Menu(store.t("列表行高", "List Row Density")) {
                ForEach(ListRowDensity.allCases, id: \.self) { density in
                    Button {
                        store.preferences.listRowDensity = density
                        store.savePreferences()
                    } label: {
                        HStack {
                            Text(L10n.listRowDensityTitle(density, lang: store.lang))
                            if store.preferences.listRowDensity == density { Image(systemName: "checkmark") }
                        }
                    }
                }
            }

            Toggle(store.t("始终显示标签栏与路径", "Always Show Tab Bar & Path"), isOn: Binding(
                get: { store.preferences.alwaysShowTabBar },
                set: {
                    store.preferences.alwaysShowTabBar = $0
                    store.savePreferences()
                }
            ))

            Menu(store.t("外观材质风格", "Appearance Style")) {
                ForEach(AppAppearanceStyle.allCases, id: \.self) { style in
                    Button {
                        store.preferences.appearanceStyle = style
                        store.savePreferences()
                    } label: {
                        HStack {
                            Text(L10n.appearanceStyleTitle(style, lang: store.lang))
                            if store.preferences.appearanceStyle == style { Image(systemName: "checkmark") }
                        }
                    }
                }
            }

            Divider()

            Button(store.activeTab.showHiddenFiles ? store.t("隐藏隐藏文件", "Hide Hidden Files") : store.t("显示隐藏文件", "Show Hidden Files")) {
                store.activeTab.toggleHiddenFiles()
            }
            .keyboardShortcut(".", modifiers: [.command, .shift])

            Button(store.activeTab.sortConfig.foldersFirst ? store.t("取消文件夹置顶", "Mix Folders & Files") : store.t("保持文件夹置顶", "Keep Folders on Top")) {
                store.activeTab.toggleFoldersFirst()
            }

            Button(store.activeTab.calculateFolderSizes ? store.t("停止自动计算文件夹大小", "Stop Auto Folder Sizes") : store.t("计算所有文件夹大小", "Calculate All Folder Sizes")) {
                store.activeTab.toggleCalculateFolderSizes()
            }

            Divider()

            Button(store.t("刷新", "Refresh")) { store.refreshAllPanes() }
                .keyboardShortcut("r", modifiers: .command)
        }

        CommandMenu(store.t("前往", "Go")) {
            Button(store.t("后退", "Back")) { store.activeTab.goBack() }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(!store.activeTab.canGoBack)

            Button(store.t("前进", "Forward")) { store.activeTab.goForward() }
                .keyboardShortcut("]", modifiers: .command)
                .disabled(!store.activeTab.canGoForward)

            Button(store.t("上层文件夹", "Enclosing Folder")) { store.activeTab.goUp() }
                .keyboardShortcut(.upArrow, modifiers: .command)
                .disabled(!store.activeTab.canGoUp)

            Divider()

            Button(store.t("编辑地址栏", "Edit Path Bar")) { store.focusPathBarTrigger = UUID() }
                .keyboardShortcut("l", modifiers: .command)

            Button(store.t("搜索 / 筛选", "Search / Filter")) { store.focusSearchBarTrigger = UUID() }
                .keyboardShortcut("f", modifiers: .command)

            Button(store.t("全盘聚焦搜索 (类 Raycast)", "Whole-Mac Search (Raycast-like)")) {
                store.focusGlobalSpotlightSearch()
            }
            .keyboardShortcut("f", modifiers: [.command, .option])

            if store.isRaycastInstalled {
                Button(store.t("在 Raycast 文件搜索中打开", "Search in Raycast")) {
                    store.searchInRaycast()
                }
                .keyboardShortcut("f", modifiers: [.command, .shift])
            }

            Divider()

            Button(store.t("个人主目录", "Home")) { store.navigateActiveTab(to: FileManager.default.homeDirectoryForCurrentUser) }
                .keyboardShortcut("h", modifiers: [.command, .shift])

            Button(store.t("桌面", "Desktop")) { store.navigateActiveTab(to: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")) }
                .keyboardShortcut("d", modifiers: [.command, .shift])

            Button(store.t("下载", "Downloads")) { store.navigateActiveTab(to: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")) }
                .keyboardShortcut("l", modifiers: [.command, .option])

            Button(store.t("应用程序", "Applications")) { store.navigateActiveTab(to: URL(fileURLWithPath: "/Applications")) }
                .keyboardShortcut("a", modifiers: [.command, .shift])
        }
    }
}
