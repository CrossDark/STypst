import SwiftUI

/// 右侧边栏：分支、变更文件、提交框、最近提交。
struct GitPanelView: View {
    @ObservedObject var workspace: WorkspaceState
    @ObservedObject var git: GitService
    @State private var commitMessage = ""

    init(workspace: WorkspaceState) {
        self.workspace = workspace
        self.git = workspace.git
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "arrow.triangle.branch")
                    .font(.system(size: 11))
                Text(git.isRepository ? git.branch : "Git")
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Spacer()
                Button {
                    Task { await git.refresh() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11))
                }
                .buttonStyle(.borderless)
                .help("刷新")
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
                            .foregroundStyle(.red)
                            .lineLimit(2)
                    }
                }
                .padding(8)
            }
        }
        .background(GlassBackground()) // 液态玻璃（macOS 26+，低版本回退混色材质）
    }

    private func statusColor(_ status: String) -> Color {
        if status.contains("?") { return .gray }
        if status.contains("A") { return .green }
        if status.contains("D") { return .red }
        return .orange // M 及其他
    }
}
