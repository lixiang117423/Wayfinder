// 增强型地址栏：面包屑各级子目录弹出菜单 + 拖放文件到面包屑移动 + 编辑模式 Tab 补全 + 中英文界面

import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WayfinderCore

/// 支持 Tab 路径自动补全的 NSTextField
private struct PathAutocompleteTextField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let onCommit: () -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.stringValue = text
        field.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.placeholderString = placeholder
        field.delegate = context.coordinator

        DispatchQueue.main.async {
            field.window?.makeFirstResponder(field)
            field.currentEditor()?.selectAll(nil)
        }
        return field
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        if nsView.stringValue != text {
            nsView.stringValue = text
            if let editor = nsView.currentEditor() {
                editor.selectedRange = NSRange(location: (text as NSString).length, length: 0)
            }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        let parent: PathAutocompleteTextField
        init(_ parent: PathAutocompleteTextField) { self.parent = parent }

        func controlTextDidChange(_ obj: Notification) {
            if let field = obj.object as? NSTextField {
                parent.text = field.stringValue
            }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertTab(_:)) {
                let result = SystemIntegrationService.autocompletePath(parent.text)
                if result.completed != parent.text {
                    parent.text = result.completed
                }
                return true
            }
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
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

/// 窗格顶部地址栏
public struct PathBarView: View {
    @ObservedObject var tab: TabState
    @ObservedObject var store: WorkspaceStore
    let isActivePane: Bool

    @State private var isEditing = false
    @State private var draftPath = ""

    public init(tab: TabState, store: WorkspaceStore, isActivePane: Bool) {
        self.tab = tab
        self.store = store
        self.isActivePane = isActivePane
    }

    private struct Crumb: Identifiable {
        let id: String
        let title: String
        let url: URL
    }

    private var breadcrumbs: [Crumb] {
        let path = tab.currentURL.standardizedFileURL.path
        if path == "/" {
            return [Crumb(id: "/", title: "Macintosh HD", url: URL(fileURLWithPath: "/"))]
        }
        let parts = path.split(separator: "/").map(String.init)
        var crumbs: [Crumb] = [
            Crumb(id: "/", title: "/", url: URL(fileURLWithPath: "/"))
        ]
        var running = ""
        for part in parts {
            running += "/" + part
            crumbs.append(Crumb(id: running, title: part, url: URL(fileURLWithPath: running)))
        }
        return crumbs
    }

    public var body: some View {
        HStack(spacing: 5) {
            if isEditing {
                HStack(spacing: 6) {
                    Image(systemName: "folder")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    PathAutocompleteTextField(
                        text: $draftPath,
                        placeholder: store.t("输入路径（支持 ~、$HOME、Tab 自动补全）", "Enter path (supports ~, $HOME, Tab completion)"),
                        onCommit: { commitPathEdit() },
                        onCancel: { cancelPathEdit() }
                    )
                    .frame(height: 18)

                    Button {
                        cancelPathEdit()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(store.t("取消 (Esc)", "Cancel (Esc)"))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color(nsColor: .textBackgroundColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(Color.accentColor, lineWidth: 1.5)
                )
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 1) {
                            ForEach(Array(breadcrumbs.enumerated()), id: \.element.id) { index, crumb in
                                BreadcrumbSegmentView(
                                    title: crumb.title,
                                    url: crumb.url,
                                    isLast: index == breadcrumbs.count - 1,
                                    tab: tab,
                                    store: store
                                )
                                .id(crumb.id)

                                if index < breadcrumbs.count - 1 {
                                    SubfolderMenuChevron(parentURL: crumb.url, tab: tab, store: store)
                                }
                            }
                            Spacer(minLength: 20)
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                    }
                    .onChange(of: tab.currentURL) { _, _ in
                        if let last = breadcrumbs.last {
                            proxy.scrollTo(last.id, anchor: .trailing)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor).opacity(0.85))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(Color.primary.opacity(0.1), lineWidth: 0.8)
                )
                .contentShape(Rectangle())
                .onTapGesture {
                    beginPathEdit()
                }
                .help(store.t("单击空白处或按 Cmd+L 编辑路径（支持 Tab 补全）", "Click empty area or press Cmd+L to edit path (Tab to autocomplete)"))
            }

            Menu {
                if store.pathHistory.isEmpty {
                    Text(store.t("暂无历史路径", "No history yet"))
                } else {
                    ForEach(store.pathHistory, id: \.self) { path in
                        Button(path) {
                            tab.navigate(to: URL(fileURLWithPath: path))
                        }
                    }
                }
            } label: {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 22)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 20)
            .help(store.t("历史路径", "Recent Path History"))

            Button {
                store.copyPath(tab.currentURL)
            } label: {
                Image(systemName: "doc.on.clipboard")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(store.t("复制当前目录路径", "Copy current folder path"))

            Button {
                store.openInTerminal(tab.currentURL)
            } label: {
                Image(systemName: "terminal")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(store.t("在 \(store.preferences.preferredTerminalApp) 中打开", "Open in \(store.preferences.preferredTerminalApp)"))
        }
        .onChange(of: store.focusPathBarTrigger) { _, _ in
            if isActivePane {
                beginPathEdit()
            }
        }
    }

    private func beginPathEdit() {
        draftPath = tab.currentURL.path
        isEditing = true
    }

    private func cancelPathEdit() {
        isEditing = false
        QuickLookCoordinator.shared.claimFocus()
    }

    private func commitPathEdit() {
        defer {
            isEditing = false
            QuickLookCoordinator.shared.claimFocus()
        }
        guard let resolved = store.service.resolvePath(draftPath, relativeTo: tab.currentURL) else {
            return
        }
        do {
            let valid = try store.service.validateDirectory(resolved)
            tab.navigate(to: valid)
        } catch {
            if FileManager.default.fileExists(atPath: resolved.path) {
                let parent = resolved.deletingLastPathComponent()
                tab.navigate(to: parent)
                tab.select(urls: [resolved])
            } else {
                store.showToast(error.localizedDescription, isError: true)
            }
        }
    }
}

/// 单个面包屑节点：支持点击跳转与拖放文件移入该目录
private struct BreadcrumbSegmentView: View {
    let title: String
    let url: URL
    let isLast: Bool
    @ObservedObject var tab: TabState
    @ObservedObject var store: WorkspaceStore

    @State private var isDropTargeted = false

    var body: some View {
        Button {
            QuickLookCoordinator.shared.claimFocus()
            tab.navigate(to: url)
        } label: {
            Text(title)
                .font(.system(size: 12, weight: isLast ? .semibold : .regular))
                .foregroundStyle(isDropTargeted ? Color.white : (isLast ? .primary : .secondary))
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(
                            isDropTargeted
                                ? Color.accentColor
                                : (isLast ? Color.primary.opacity(0.06) : Color.clear)
                        )
                )
        }
        .buttonStyle(.plain)
        .dropDestination(for: URL.self) { urls, _ in
            guard !urls.isEmpty else { return false }
            let isOption = NSEvent.modifierFlags.contains(.option)
            store.handleDroppedURLs(urls, into: url, copy: isOption)
            return true
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
    }
}

/// 面包屑右侧 `›` 子目录下拉菜单
private struct SubfolderMenuChevron: View {
    let parentURL: URL
    @ObservedObject var tab: TabState
    @ObservedObject var store: WorkspaceStore

    var body: some View {
        Menu {
            let subdirs = store.service.listSubdirectories(at: parentURL, showHidden: tab.showHiddenFiles)
            if subdirs.isEmpty {
                Text(store.t("无子文件夹", "No subfolders"))
            } else {
                ForEach(subdirs.prefix(40)) { dir in
                    Button {
                        tab.navigate(to: dir.url)
                    } label: {
                        Label(dir.name, systemImage: "folder")
                    }
                }
            }
        } label: {
            Image(systemName: "chevron.right")
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(.tertiary)
                .frame(width: 12, height: 16)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(width: 12)
        .help(store.t("浏览子目录", "Browse subfolders"))
    }
}
