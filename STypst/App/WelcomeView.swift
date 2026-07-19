import SwiftUI

/// 启动页 / 无文件打开时的欢迎页：
/// 大 logo + 三个动作按钮 + 最近打开的文件/文件夹列表。
struct WelcomeView: View {
    @EnvironmentObject var workspace: WorkspaceState
    @Environment(\.appTheme) private var theme
    @State private var showingCloneSheet = false

    var body: some View {
        ZStack {
            // 背景跟随当前主题的窗口色（避免浅色主题配深色文本看不见）
            Color(nsColor: theme.background)

            VStack(spacing: 28) {
                header
                actions
                recentList
            }
            .padding(.horizontal, 60)
            .padding(.vertical, 40)
        }
        .sheet(isPresented: $showingCloneSheet) {
            CloneRepoSheet(workspace: workspace)
        }
    }

    // MARK: - 子视图

    private var header: some View {
        VStack(spacing: 8) {
            Image(systemName: "doc.text.fill")
                .font(.system(size: 56, weight: .light))
                .foregroundStyle(theme.accentColor)
            Text("STypst")
                .font(.system(size: 32, weight: .semibold, design: .rounded))
            Text("Typst & Markdown 编辑器")
                .font(.system(size: 13))
                .foregroundStyle(theme.mutedColor)
        }
    }

    private var actions: some View {
        HStack(spacing: 12) {
            WelcomeActionButton(
                title: "新建文件",
                systemImage: "doc.badge.plus",
                theme: theme
            ) {
                workspace.newFile()
            }
            WelcomeActionButton(
                title: "打开文件…",
                systemImage: "doc",
                theme: theme
            ) {
                workspace.openFilePanel()
            }
            WelcomeActionButton(
                title: "打开文件夹…",
                systemImage: "folder",
                theme: theme
            ) {
                workspace.openFolderPanel()
            }
            WelcomeActionButton(
                title: "克隆仓库…",
                systemImage: "arrow.down.circle",
                theme: theme
            ) {
                showingCloneSheet = true
            }
        }
    }

    @ViewBuilder
    private var recentList: some View {
        let files = workspace.recents.items.filter { $0.kind == .file }
        let folders = workspace.recents.items.filter { $0.kind == .folder }
        if files.isEmpty && folders.isEmpty {
            EmptyView()
        } else {
            HStack(alignment: .top, spacing: 24) {
                if !files.isEmpty {
                    recentColumn(title: "最近文件", icon: "doc", items: files)
                }
                if !folders.isEmpty {
                    recentColumn(title: "最近文件夹", icon: "folder", items: folders)
                }
            }
            .frame(maxWidth: 540)
        }
    }

    private func recentColumn(title: String, icon: String, items: [RecentItem]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10))
                    .foregroundStyle(theme.mutedColor)
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if items.count > 1 {
                    Button("清除") {
                        items.forEach { workspace.recents.remove(url: $0.url) }
                    }
                    .buttonStyle(.borderless)
                    .font(.system(size: 10))
                    .foregroundStyle(theme.mutedColor)
                }
            }
            ForEach(items) { item in
                recentRowButton(item)
            }
        }
        .frame(maxWidth: 260, alignment: .leading)
    }

    private func recentRowButton(_ item: RecentItem) -> some View {
        Button {
            workspace.openRecent(item)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: item.kind == .file ? "doc" : "folder")
                    .font(.system(size: 11))
                    .foregroundStyle(item.exists ? theme.accentColor : theme.mutedColor)
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.displayName)
                        .font(.system(size: 12))
                        .foregroundStyle(item.exists ? Color.primary : theme.mutedColor)
                        .lineLimit(1)
                    Text(item.parentPath)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(theme.mutedColor)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(item.exists ? item.url.path : "（文件已不存在）\(item.url.path)")
        .disabled(!item.exists)
    }
}

// MARK: - 动作按钮

private struct WelcomeActionButton: View {
    let title: String
    let systemImage: String
    let theme: ThemePalette
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.system(size: 14))
                Text(title)
                    .font(.system(size: 13, weight: .medium))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(minWidth: 120)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(theme.accentColor.opacity(0.12))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(theme.accentColor.opacity(0.3), lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
        .foregroundStyle(theme.accentColor)
    }
}

// MARK: - 克隆仓库 sheet

private struct CloneRepoSheet: View {
    @ObservedObject var workspace: WorkspaceState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @State private var url = ""
    @State private var directoryName = ""
    @State private var error: String?
    @State private var isCloning = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("克隆 Git 仓库")
                .font(.headline)

            VStack(alignment: .leading, spacing: 4) {
                Text("仓库 URL")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                TextField("git@github.com:user/repo.git", text: $url)
                    .textFieldStyle(.roundedBorder)
                    .onChange(of: url) { _, newValue in
                        if directoryName.isEmpty {
                            directoryName = inferDirectoryName(from: newValue)
                        }
                    }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("克隆到")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Text(directoryName.isEmpty ? "（从 URL 推断，点确认后选父目录）" : directoryName)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(directoryName.isEmpty ? .secondary : .primary)
            }

            if let error {
                Text(error)
                    .font(.system(size: 11))
                    .foregroundStyle(theme.errorColor)
                    .lineLimit(3)
            }

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(isCloning)
                Button {
                    Task { await performClone() }
                } label: {
                    if isCloning {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("克隆")
                    }
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(url.trimmingCharacters(in: .whitespaces).isEmpty
                          || directoryName.isEmpty || isCloning)
            }
        }
        .padding(20)
        .frame(width: 460)
    }

    private func inferDirectoryName(from url: String) -> String {
        let trimmed = url.trimmingCharacters(in: .whitespaces)
        if let last = trimmed.split(separator: "/").last.map(String.init) {
            return last.hasSuffix(".git") ? String(last.dropLast(4)) : last
        }
        return ""
    }

    private func performClone() async {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let parent = panel.url else { return }
        let fullURL = parent.appendingPathComponent(directoryName)
        isCloning = true
        await workspace.git.clone(url: url, into: directoryName, parent: parent)
        isCloning = false
        if workspace.git.lastError == nil {
            workspace.setMode(.folder(fullURL))
            workspace.fileTree.load(root: fullURL)
            workspace.git.setFolder(fullURL)
            workspace.recents.add(url: fullURL, kind: .folder)
            dismiss()
        } else {
            error = workspace.git.lastError
        }
    }
}
