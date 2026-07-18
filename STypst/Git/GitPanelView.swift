import SwiftUI

/// 右侧边栏：分支 + 同步按钮 + 远程 + 变更文件 + 提交框 + 最近提交。
///
/// 同步按钮（push / pull / fetch）在分支名右侧；远程独立成 Section，
/// 末行可加新远程，悬停 / 长按单条可删。
struct GitPanelView: View {
    @ObservedObject var workspace: WorkspaceState
    @ObservedObject var git: GitService
    @Environment(\.appTheme) private var theme
    @State private var commitMessage = ""
    @State private var showingAddRemote = false
    @State private var remoteToDelete: GitRemote?

    init(workspace: WorkspaceState) {
        self.workspace = workspace
        self.git = workspace.git
    }

    var body: some View {
        VStack(spacing: 0) {
            // MARK: - 顶部：分支 + 同步
            HStack(spacing: 6) {
                Image(systemName: "arrow.triangle.branch")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.accentColor)
                if git.isRepository {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(git.branch)
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                        if !git.upstream.isEmpty {
                            Text("↑ \(git.upstream)")
                                .font(.system(size: 9, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                } else {
                    Text("Git")
                        .font(.system(size: 12, weight: .semibold))
                }
                Spacer()
                if git.isRepository {
                    syncButton(systemName: "arrow.down", help: "Fetch", op: .fetch)
                    syncButton(systemName: "arrow.down.circle", help: "Pull", op: .pull)
                    syncButton(systemName: "arrow.up.circle", help: "Push", op: .push)
                    Button {
                        Task { await git.refresh() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(.borderless)
                    .help("刷新")
                    .disabled(git.syncing != nil)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)

            Divider()

            if !git.isRepository {
                Spacer()
                VStack(spacing: 6) {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.system(size: 22))
                        .foregroundStyle(.tertiary)
                    Text("不是 Git 仓库")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            } else {
                List {
                    // MARK: - 远程
                    Section {
                        if git.remotes.isEmpty {
                            Text("还没有远程仓库")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(git.remotes) { remote in
                                remoteRow(remote)
                            }
                        }
                        Button {
                            showingAddRemote = true
                        } label: {
                            Label("添加远程…", systemImage: "plus.circle")
                                .font(.system(size: 11))
                        }
                        .buttonStyle(.borderless)
                    } header: {
                        Text("远程 (\(git.remotes.count))")
                    }

                    // MARK: - 变更
                    Section("变更 (\(git.changes.count))") {
                        ForEach(git.changes) { change in
                            HStack(spacing: 6) {
                                Text(change.status)
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .foregroundStyle(statusColor(change.status))
                                    .frame(width: 16)
                                Text(change.path)
                                    .font(.system(size: 11))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                    }

                    // MARK: - 提交历史
                    Section("提交历史") {
                        ForEach(git.commits) { commit in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(commit.message)
                                    .font(.system(size: 11))
                                    .lineLimit(1)
                                Text(commit.hash)
                                    .font(.system(size: 9, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .listStyle(.sidebar)

                Divider()

                // MARK: - 提交框
                VStack(spacing: 6) {
                    TextField("提交说明", text: $commitMessage, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11))
                        .lineLimit(1...3)
                    Button {
                        let message = commitMessage
                        commitMessage = ""
                        Task { await git.commitAll(message: message) }
                    } label: {
                        Text("提交")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(commitMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if let error = git.lastError, !error.isEmpty {
                        Text(error)
                            .font(.system(size: 10))
                            .foregroundStyle(theme.errorColor)
                            .lineLimit(3)
                    }
                }
                .padding(8)
            }
        }
        .background(GlassBackground()) // 液态玻璃（macOS 26+，低版本回退混色材质）
        .sheet(isPresented: $showingAddRemote) {
            AddRemoteSheet(git: git)
        }
        .alert(
            "删除远程？",
            isPresented: Binding(
                get: { remoteToDelete != nil },
                set: { if !$0 { remoteToDelete = nil } }
            ),
            presenting: remoteToDelete
        ) { remote in
            Button("删除", role: .destructive) {
                Task {
                    await git.removeRemote(name: remote.name)
                    remoteToDelete = nil
                }
            }
            Button("取消", role: .cancel) { remoteToDelete = nil }
        } message: { remote in
            Text("将删除远程 \"\(remote.name)\"。本地代码不受影响。")
        }
    }

    // MARK: - 子视图

    private func remoteRow(_ remote: GitRemote) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "network")
                .font(.system(size: 10))
                .foregroundStyle(theme.accentColor)
            VStack(alignment: .leading, spacing: 0) {
                Text(remote.name)
                    .font(.system(size: 11, weight: .semibold))
                Text(remote.url)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            Button {
                remoteToDelete = remote
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 10))
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("删除远程")
        }
    }

    private func syncButton(systemName: String, help: String, op: GitService.SyncOperation) -> some View {
        Button {
            Task {
                switch op {
                case .push: await git.push()
                case .pull: await git.pull()
                case .fetch: await git.fetch()
                }
            }
        } label: {
            if git.syncing == op {
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.6)
                    .frame(width: 11, height: 11)
            } else {
                Image(systemName: systemName)
                    .font(.system(size: 11))
            }
        }
        .buttonStyle(.borderless)
        .help(help)
        .disabled(git.syncing != nil)
    }

    private func statusColor(_ status: String) -> Color {
        if status.contains("?") { return .gray }
        if status.contains("A") { return .green }
        if status.contains("D") { return .red }
        return .orange // M 及其他
    }
}

// MARK: - 添加远程 sheet

private struct AddRemoteSheet: View {
    @ObservedObject var git: GitService
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @State private var name = ""
    @State private var url = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("添加远程仓库")
                .font(.headline)

            VStack(alignment: .leading, spacing: 4) {
                Text("名称")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                TextField("origin", text: $name)
                    .textFieldStyle(.roundedBorder)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("URL")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                TextField("git@github.com:user/repo.git", text: $url)
                    .textFieldStyle(.roundedBorder)
            }

            if let error {
                Text(error)
                    .font(.system(size: 11))
                    .foregroundStyle(theme.errorColor)
            }

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("添加") {
                    Task {
                        await git.addRemote(name: name, url: url)
                        if git.lastError == nil {
                            dismiss()
                        } else {
                            error = git.lastError
                        }
                    }
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty
                          || url.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 380)
    }
}
