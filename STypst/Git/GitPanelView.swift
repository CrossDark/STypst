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
    @State private var showingBranchList = false
    @State private var showingNewBranch = false
    @State private var branchToDelete: GitBranch?
    @State private var stashToDrop: GitStash?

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
                    Button {
                        showingBranchList = true
                    } label: {
                        VStack(alignment: .leading, spacing: 0) {
                            HStack(spacing: 4) {
                                Text(git.branch)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(Color.primary)
                                // 当前分支的 ahead/behind 直接显示在面板上
                                if let current = git.branches.first(where: { $0.isCurrent }),
                                   current.ahead > 0 || current.behind > 0 {
                                    aheadBehindBadges(ahead: current.ahead, behind: current.behind)
                                }
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.system(size: 8, weight: .semibold))
                                    .foregroundStyle(.secondary)
                            }
                            if !git.upstream.isEmpty {
                                Text("↑ \(git.upstream)")
                                    .font(.system(size: 9, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .help("切换分支 / 查看所有分支")
                    .popover(isPresented: $showingBranchList) {
                        BranchListPopover(
                            git: git,
                            showingNewBranch: $showingNewBranch,
                            branchToDelete: $branchToDelete
                        )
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
                VStack(spacing: 10) {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.system(size: 22))
                        .foregroundStyle(.tertiary)
                    Text("不是 Git 仓库")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Button {
                        Task { await git.initRepo() }
                    } label: {
                        Label("初始化 Git 仓库", systemImage: "plus.circle")
                            .font(.system(size: 12))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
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

                    // MARK: - Stash
                    Section {
                        if git.stashes.isEmpty {
                            Text("没有 stash")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(git.stashes) { stash in
                                stashRow(stash)
                            }
                        }
                        Button {
                            Task { await git.stashPush(message: "") }
                        } label: {
                            Label("暂存当前修改", systemImage: "tray.and.arrow.down")
                                .font(.system(size: 11))
                        }
                        .buttonStyle(.borderless)
                    } header: {
                        Text("Stash (\(git.stashes.count))")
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
                                HStack(spacing: 4) {
                                    Text(commit.hash)
                                        .font(.system(size: 9, design: .monospaced))
                                        .foregroundStyle(theme.accentColor)
                                    if !commit.author.isEmpty {
                                        Text("·").font(.system(size: 9)).foregroundStyle(.tertiary)
                                        Text(commit.author)
                                            .font(.system(size: 9))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    if !commit.date.isEmpty {
                                        Text("·").font(.system(size: 9)).foregroundStyle(.tertiary)
                                        Text(commit.date)
                                            .font(.system(size: 9))
                                            .foregroundStyle(.tertiary)
                                            .lineLimit(1)
                                    }
                                }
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
        .background(theme.surfaceColor) // 与编辑区同色族，去玻璃材质断层
        .sheet(isPresented: $showingAddRemote) {
            AddRemoteSheet(git: git)
        }
        .sheet(isPresented: $showingNewBranch) {
            NewBranchSheet(git: git)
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
        .alert(
            "删除分支？",
            isPresented: Binding(
                get: { branchToDelete != nil },
                set: { if !$0 { branchToDelete = nil } }
            ),
            presenting: branchToDelete
        ) { branch in
            Button("强制删除", role: .destructive) {
                Task {
                    await git.deleteBranch(name: branch.name, force: true)
                    branchToDelete = nil
                }
            }
            Button("删除（已合并）") {
                Task {
                    await git.deleteBranch(name: branch.name, force: false)
                    branchToDelete = nil
                }
            }
            Button("取消", role: .cancel) { branchToDelete = nil }
        } message: { branch in
            Text("将删除分支 \"\(branch.name)\"。如果分支还有未合并的提交，需要强制删除。")
        }
        .alert(
            "丢弃 Stash？",
            isPresented: Binding(
                get: { stashToDrop != nil },
                set: { if !$0 { stashToDrop = nil } }
            ),
            presenting: stashToDrop
        ) { stash in
            Button("丢弃", role: .destructive) {
                Task {
                    await git.stashDrop(ref: stash.ref)
                    stashToDrop = nil
                }
            }
            Button("取消", role: .cancel) { stashToDrop = nil }
        } message: { stash in
            Text("将永久丢弃 \"\(stash.ref)\"（\(stash.message)）。此操作不可恢复。")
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

    private func stashRow(_ stash: GitStash) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "tray.and.arrow.up")
                .font(.system(size: 10))
                .foregroundStyle(theme.accentColor)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    Text(stash.ref)
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Text("on")
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                    Text(stash.branch)
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                Text(stash.message)
                    .font(.system(size: 11))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer()
            Button {
                stashToDrop = stash
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 10))
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("丢弃 stash")
        }
        .contentShape(Rectangle())
        .onTapGesture {
            Task { await git.stashApply(ref: stash.ref) }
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

    private func aheadBehindBadges(ahead: Int, behind: Int) -> some View {
        HStack(spacing: 3) {
            if ahead > 0 {
                HStack(spacing: 1) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 7, weight: .bold))
                    Text("\(ahead)")
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                }
                .foregroundStyle(theme.accentColor)
            }
            if behind > 0 {
                HStack(spacing: 1) {
                    Image(systemName: "arrow.down")
                        .font(.system(size: 7, weight: .bold))
                    Text("\(behind)")
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                }
                .foregroundStyle(theme.warningColor)
            }
        }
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

// MARK: - 分支列表 popover

private struct BranchListPopover: View {
    @ObservedObject var git: GitService
    @Binding var showingNewBranch: Bool
    @Binding var branchToDelete: GitBranch?
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    var body: some View {
        VStack(spacing: 0) {
            // 顶部：搜索框
            HStack {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                TextField("搜索分支", text: $search)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)

            Divider()

            // 当前分支头（大字）
            if let current = git.branches.first(where: { $0.isCurrent }) {
                currentHeader(current)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                Divider()
            }

            // 主体：分支列表（current 排在最前，不重复显示）
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(filteredBranches) { branch in
                        branchRow(branch)
                    }
                }
            }
            .frame(maxHeight: 360)

            Divider()

            HStack {
                Button {
                    showingNewBranch = true
                    dismiss()
                } label: {
                    Label("新建分支…", systemImage: "plus")
                        .font(.system(size: 11))
                }
                .buttonStyle(.borderless)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
        }
        .frame(width: 420)
        .background(theme.surfaceColor)
    }

    private func currentHeader(_ branch: GitBranch) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.triangle.branch")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(theme.accentColor)
                Text(branch.name)
                    .font(.system(size: 14, weight: .semibold))
                if branch.ahead > 0 || branch.behind > 0 {
                    aheadBehindBadges(ahead: branch.ahead, behind: branch.behind)
                }
                Spacer()
            }
            if !branch.lastCommitMessage.isEmpty {
                HStack(spacing: 4) {
                    Text(branch.lastCommitMessage)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if !branch.lastCommitAuthor.isEmpty {
                        Text("·").font(.system(size: 11)).foregroundStyle(.tertiary)
                        Text(branch.lastCommitAuthor)
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                    if !branch.lastCommitDate.isEmpty {
                        Text("·").font(.system(size: 11)).foregroundStyle(.tertiary)
                        Text(branch.lastCommitDate)
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
    }

    private var filteredBranches: [GitBranch] {
        let base = git.branches.filter { !$0.isCurrent }
        guard !search.isEmpty else {
            return base.sorted { ($0.lastCommitDate, $0.name) > ($1.lastCommitDate, $1.name) }
        }
        let q = search.lowercased()
        return base.filter { $0.name.lowercased().contains(q) }
            .sorted { ($0.lastCommitDate, $0.name) > ($1.lastCommitDate, $1.name) }
    }

    private func branchRow(_ branch: GitBranch) -> some View {
        HStack(alignment: .center, spacing: 8) {
            // 左侧：分支图标（graph-style，左边一条竖线表示分支「存在」）
            VStack(spacing: 0) {
                Rectangle()
                    .fill(theme.accentColor.opacity(0.5))
                    .frame(width: 1.5, height: 6)
                Image(systemName: "arrow.triangle.branch")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(theme.accentColor)
                Rectangle()
                    .fill(theme.accentColor.opacity(0.5))
                    .frame(width: 1.5)
            }
            .frame(width: 14)

            // 中部：分支名 + 副标题
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(branch.name)
                        .font(.system(size: 12, design: .monospaced))
                        .lineLimit(1)
                    if branch.ahead > 0 || branch.behind > 0 {
                        aheadBehindBadges(ahead: branch.ahead, behind: branch.behind)
                    }
                    Spacer(minLength: 0)
                }
                if !branch.lastCommitMessage.isEmpty {
                    HStack(spacing: 4) {
                        Text(branch.lastCommitMessage)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        if !branch.lastCommitAuthor.isEmpty {
                            Text("·").font(.system(size: 10)).foregroundStyle(.tertiary)
                            Text(branch.lastCommitAuthor)
                                .font(.system(size: 10))
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }
                        if !branch.lastCommitDate.isEmpty {
                            Text("·").font(.system(size: 10)).foregroundStyle(.tertiary)
                            Text(branch.lastCommitDate)
                                .font(.system(size: 10))
                                .foregroundStyle(.tertiary)
                        }
                    }
                } else {
                    Text("还没有提交")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
            }

            // 右侧：删除按钮
            Button {
                branchToDelete = branch
                dismiss()
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help("删除分支")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .onTapGesture {
            Task { await git.checkout(branch: branch.name) }
            dismiss()
        }
        .background(
            RoundedRectangle(cornerRadius: 4)
                .fill(Color.clear)
        )
    }

    private func aheadBehindBadges(ahead: Int, behind: Int) -> some View {
        HStack(spacing: 3) {
            if ahead > 0 {
                HStack(spacing: 1) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 7, weight: .bold))
                    Text("\(ahead)")
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                }
                .foregroundStyle(theme.accentColor)
            }
            if behind > 0 {
                HStack(spacing: 1) {
                    Image(systemName: "arrow.down")
                        .font(.system(size: 7, weight: .bold))
                    Text("\(behind)")
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                }
                .foregroundStyle(theme.warningColor)
            }
        }
    }
}

// MARK: - 新建分支 sheet

private struct NewBranchSheet: View {
    @ObservedObject var git: GitService
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @State private var name = ""
    @State private var checkout = true
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("新建分支")
                .font(.headline)

            VStack(alignment: .leading, spacing: 4) {
                Text("分支名")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                TextField("feature/xxx", text: $name)
                    .textFieldStyle(.roundedBorder)
            }

            Toggle("创建后立即切换", isOn: $checkout)
                .font(.system(size: 11))

            if let error {
                Text(error)
                    .font(.system(size: 11))
                    .foregroundStyle(theme.errorColor)
            }

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("创建") {
                    Task {
                        await git.createBranch(name: name, checkout: checkout)
                        if git.lastError == nil {
                            dismiss()
                        } else {
                            error = git.lastError
                        }
                    }
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 340)
    }
}
