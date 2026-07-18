import Foundation

/// One changed file from `git status --porcelain`.
struct GitChange: Identifiable, Equatable {
    var id: String { path }
    let path: String
    /// XY status as shown by porcelain, e.g. "M ", " M", "A ", "??".
    let status: String
}

/// One entry from `git log --format=...`。
///
/// `hash` 是 7 位短 hash；`author` 是名字（不含邮箱），`date` 是相对时间
/// 字符串（如 "3 hours ago"）由 `git log --relative-date` 提供。
struct GitCommit: Identifiable, Equatable, Hashable {
    var id: String { hash }
    let hash: String
    let message: String
    let author: String
    let date: String
}

/// One entry from `git remote -v`（用 name 做 id）。
struct GitRemote: Identifiable, Equatable {
    var id: String { name }
    let name: String
    let url: String
}

/// One entry from `git branch --format`（用 name 做 id，isCurrent 标当前分支）。
///
/// `ahead` / `behind` 是相对 upstream（远端跟踪分支）：
///   - ahead > 0 → 本地有未推送的提交
///   - behind > 0 → 远端有未拉取的提交
///   - 无 upstream 时都是 0
struct GitBranch: Identifiable, Equatable, Hashable {
    var id: String { name }
    let name: String
    let isCurrent: Bool
    let ahead: Int
    let behind: Int
    /// 该分支的最近一次提交信息（用于分支 popover 副标题），可能为空。
    let lastCommitMessage: String
    let lastCommitAuthor: String
    let lastCommitDate: String
}

/// One entry from `git stash list`（完整 stash ref 字符串做 id）。
struct GitStash: Identifiable, Equatable, Hashable {
    var id: String { ref }
    let ref: String           // e.g. "stash@{0}"
    let message: String       // 人类可读说明（截断到 ~60 字符）
    let branch: String        // 当时所在的分支
}

/// Shell-based git facade，覆盖 git 面板所需的所有操作：
/// - 状态/日志/提交（已有）
/// - 远程管理（list/add/remove）
/// - 同步（push/pull/fetch）
/// 分支管理（checkout/create/delete）留到下一轮。
@MainActor
final class GitService: ObservableObject {
    @Published var branch = ""
    /// 当前分支的上游，形如 "origin/main"；分支还没推上去时为空。
    @Published var upstream: String = ""
    @Published var changes: [GitChange] = []
    @Published var commits: [GitCommit] = []
    @Published var remotes: [GitRemote] = []
    @Published var branches: [GitBranch] = []
    @Published var stashes: [GitStash] = []
    @Published var isRepository = false
    @Published var lastError: String?
    /// 当前正在跑的同步操作（push/pull/fetch），用于 UI 按钮的 loading 态。
    @Published var syncing: SyncOperation?

    enum SyncOperation: String, Equatable {
        case push, pull, fetch
    }

    private var repoPath: String?

    // MARK: - Folder

    func setFolder(_ url: URL?) {
        repoPath = url?.path
        branch = ""
        upstream = ""
        changes = []
        commits = []
        remotes = []
        branches = []
        stashes = []
        isRepository = false
        syncing = nil
        guard repoPath != nil else { return }
        Task { await refresh() }
    }

    // MARK: - Refresh

    func refresh() async {
        guard let repoPath else { return }
        let (statusCode, statusOut) = await runGit(["status", "--porcelain=v1", "-b"], in: repoPath)
        guard statusCode == 0 else {
            isRepository = false
            return
        }
        isRepository = true
        parseStatus(statusOut)

        // 上游分支（可能为空，例如新分支还没 push）
        let (upCode, upOut) = await runGit(
            ["rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{u}"],
            in: repoPath
        )
        upstream = (upCode == 0) ? upOut.trimmingCharacters(in: .whitespacesAndNewlines) : ""

        // 最近提交
        let (logCode, logOut) = await runGit(
            ["log", "-20", "--format=%h|%s|%an|%ar"],
            in: repoPath
        )
        if logCode == 0 {
            commits = logOut.split(separator: "\n").compactMap { line in
                let parts = line.split(separator: "|", maxSplits: 3, omittingEmptySubsequences: false)
                guard parts.count >= 4 else { return nil }
                return GitCommit(
                    hash: String(parts[0]).trimmingCharacters(in: .whitespaces),
                    message: String(parts[1]).trimmingCharacters(in: .whitespaces),
                    author: String(parts[2]).trimmingCharacters(in: .whitespaces),
                    date: String(parts[3]).trimmingCharacters(in: .whitespaces)
                )
            }
        }

        // 远程列表
        await refreshRemotes()
        await refreshBranches()
        await refreshStashes()
    }

    private func refreshRemotes() async {
        guard let repoPath else { return }
        let (code, out) = await runGit(["remote", "-v"], in: repoPath)
        guard code == 0 else { remotes = []; return }
        // 每行形如 "origin\tgit@github.com:foo/bar.git (fetch)"，同一 remote 出现两次
        // (fetch/push)，去重保留 url（两条 url 大概率一样，遇到不一样就保留 fetch 的）
        var seen: [String: String] = [:]
        for line in out.split(separator: "\n", omittingEmptySubsequences: true) {
            let parts = line.split(separator: "\t", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let name = String(parts[0])
            let rest = String(parts[1])
            // rest: "<url> (fetch)" / "<url> (push)"
            let url: String = {
                if let lparen = rest.lastIndex(of: "(") {
                    return String(rest[..<lparen]).trimmingCharacters(in: .whitespaces)
                }
                return rest
            }()
            if seen[name] == nil { seen[name] = url }
        }
        remotes = seen
            .map { GitRemote(name: $0.key, url: $0.value) }
            .sorted { $0.name < $1.name }
    }

    private func refreshBranches() async {
        guard let repoPath else { return }
        // --format: %(HEAD) %(refname:short) —— "* main" / "  dev" 之类
        let (code, out) = await runGit(
            ["branch", "--format", "%(HEAD) %(refname:short)"],
            in: repoPath
        )
        guard code == 0 else { branches = []; return }
        let names = out.split(separator: "\n", omittingEmptySubsequences: true).compactMap { line -> (name: String, isCurrent: Bool)? in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { return nil }
            let isCurrent = trimmed.hasPrefix("*")
            let name = trimmed.dropFirst().trimmingCharacters(in: .whitespaces)
            return (name: name, isCurrent: isCurrent)
        }
        // 当前分支的 ahead/behind 一次算完
        let (ahead, behind) = await aheadBehindCurrent()
        // 并行取每条分支的 last commit 信息（每条 1 次 git log，N 条就 N 次；
        // 普通仓库分支数 < 50，0.5s 内能跑完；后续可换成 1 次 for-each-ref）
        let infos = await withTaskGroup(of: (String, GitBranchInfo?).self) { group -> [String: GitBranchInfo] in
            for (name, _) in names {
                group.addTask { [self] in
                    let info = await self.lastCommitInfo(for: name)
                    return (name, info)
                }
            }
            var dict: [String: GitBranchInfo] = [:]
            for await (name, info) in group { dict[name] = info }
            return dict
        }
        branches = names.map { (name, isCurrent) in
            let info = infos[name] ?? GitBranchInfo(message: "", author: "", date: "")
            return GitBranch(
                name: name, isCurrent: isCurrent,
                ahead: isCurrent ? ahead : 0,
                behind: isCurrent ? behind : 0,
                lastCommitMessage: info.message,
                lastCommitAuthor: info.author,
                lastCommitDate: info.date
            )
        }
    }

    private struct GitBranchInfo {
        let message: String
        let author: String
        let date: String
    }

    private func lastCommitInfo(for branch: String) async -> GitBranchInfo? {
        guard let repoPath else { return nil }
        // %h 短 hash, %s message, %an author name, %ar relative date
        let (code, out) = await runGit(
            ["log", "-1", "--format=%h|%s|%an|%ar", branch],
            in: repoPath
        )
        guard code == 0 else { return nil }
        let parts = out.split(separator: "|", maxSplits: 3, omittingEmptySubsequences: false)
        guard parts.count >= 4 else { return nil }
        return GitBranchInfo(
            message: String(parts[1]).trimmingCharacters(in: .whitespaces),
            author: String(parts[2]).trimmingCharacters(in: .whitespaces),
            date: String(parts[3]).trimmingCharacters(in: .whitespaces)
        )
    }

    /// `git rev-list --left-right --count <upstream>...HEAD` → 返回 (ahead, behind)；
    /// 无 upstream 时返回 (0, 0)。
    private func aheadBehindCurrent() async -> (Int, Int) {
        guard !upstream.isEmpty, let repoPath else { return (0, 0) }
        let (code, out) = await runGit(
            ["rev-list", "--left-right", "--count", "\(upstream)...HEAD"],
            in: repoPath
        )
        guard code == 0 else { return (0, 0) }
        // 输出形如 "5\t3"
        let parts = out.split(separator: "\t", maxSplits: 1)
        guard parts.count == 2,
              let ahead = Int(parts[0].trimmingCharacters(in: .whitespaces)),
              let behind = Int(parts[1].trimmingCharacters(in: .whitespaces)) else {
            return (0, 0)
        }
        return (ahead, behind)
    }

    // MARK: - Stash

    private func refreshStashes() async {
        guard let repoPath else { return }
        let (code, out) = await runGit(
            ["stash", "list", "--format=%gd|%s", "-n", "20"],
            in: repoPath
        )
        guard code != 0 || out.isEmpty else { stashes = parseStashList(out); return }
        if code != 0 { stashes = [] }
    }

    private func parseStashList(_ out: String) -> [GitStash] {
        out.split(separator: "\n", omittingEmptySubsequences: true).compactMap { line in
            // 形如 "stash@{0}|WIP on main: 1234567 commit msg"
            let parts = line.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count >= 2 else { return nil }
            let ref = String(parts[0])
            var subject = String(parts[1])
            if subject.count > 60 {
                subject = String(subject.prefix(57)) + "..."
            }
            // 解析分支（"WIP on main: ..." → "main"）
            var branch = ""
            if let onRange = subject.range(of: "WIP on "),
               let colonRange = subject.range(of: ":", range: onRange.upperBound..<subject.endIndex) {
                branch = String(subject[onRange.upperBound..<colonRange.lowerBound])
                    .trimmingCharacters(in: .whitespaces)
            } else if let onRange = subject.range(of: "On "),
                      let colonRange = subject.range(of: ":", range: onRange.upperBound..<subject.endIndex) {
                branch = String(subject[onRange.upperBound..<colonRange.lowerBound])
                    .trimmingCharacters(in: .whitespaces)
            }
            return GitStash(ref: ref, message: subject, branch: branch)
        }
    }

    /// `git stash push -u`（包含未跟踪文件），message 可选。
    func stashPush(message: String) async {
        guard let repoPath else { return }
        lastError = nil
        let trimmed = message.trimmingCharacters(in: .whitespaces)
        var args = ["stash", "push", "-u"]
        if !trimmed.isEmpty {
            args += ["-m", trimmed]
        }
        let (code, out) = await runGit(args, in: repoPath)
        if code != 0 { lastError = out }
        await refresh()
    }

    /// `git stash pop` — 弹最新一个。
    func stashPop() async {
        guard let repoPath else { return }
        lastError = nil
        let (code, out) = await runGit(["stash", "pop"], in: repoPath)
        if code != 0 { lastError = out }
        await refresh()
    }

    /// `git stash apply <ref>` — 恢复但不删除。
    func stashApply(ref: String) async {
        guard let repoPath else { return }
        lastError = nil
        let (code, out) = await runGit(["stash", "apply", ref], in: repoPath)
        if code != 0 { lastError = out }
        await refresh()
    }

    /// `git stash drop <ref>` — 丢弃。
    func stashDrop(ref: String) async {
        guard let repoPath else { return }
        lastError = nil
        let (code, out) = await runGit(["stash", "drop", ref], in: repoPath)
        if code != 0 { lastError = out }
        await refresh()
    }

    // MARK: - 提交

    /// Stages everything and commits with the given message.
    func commitAll(message: String) async {
        guard let repoPath, !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        lastError = nil
        let (addCode, addOut) = await runGit(["add", "-A"], in: repoPath)
        guard addCode == 0 else {
            lastError = addOut
            return
        }
        let (commitCode, commitOut) = await runGit(["commit", "-m", message], in: repoPath)
        guard commitCode == 0 else {
            lastError = commitOut
            return
        }
        await refresh()
    }

    // MARK: - 远程管理

    func addRemote(name: String, url: String) async {
        guard let repoPath else { return }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, !trimmedURL.isEmpty else {
            lastError = "远程名和 URL 都不能为空"
            return
        }
        lastError = nil
        // set-url 也行，但 add 第一次会冲突——已经存在就报 set-url
        let (code, out) = await runGit(["remote", "add", trimmedName, trimmedURL], in: repoPath)
        if code != 0 {
            if out.contains("already exists") {
                lastError = "远程名 \"\(trimmedName)\" 已存在"
            } else {
                lastError = out
            }
            return
        }
        await refreshRemotes()
    }

    func removeRemote(name: String) async {
        guard let repoPath else { return }
        lastError = nil
        let (code, out) = await runGit(["remote", "remove", name], in: repoPath)
        guard code == 0 else {
            lastError = out
            return
        }
        await refreshRemotes()
    }

    // MARK: - 同步（push/pull/fetch）

    /// Push 当前分支到上游（如果有），否则推 origin/<current-branch>。
    func push() async {
        guard let repoPath else { return }
        syncing = .push
        defer { syncing = nil }
        lastError = nil
        let args: [String]
        if upstream.isEmpty {
            // 没上游：git push -u origin <branch>
            args = ["push", "-u", "origin", branch]
        } else {
            args = ["push"]
        }
        let (code, out) = await runGit(args, in: repoPath)
        if code != 0 { lastError = out }
        await refresh()
    }

    /// Pull 当前分支（如果有 upstream 才会成功）。
    func pull() async {
        guard let repoPath else { return }
        if upstream.isEmpty {
            lastError = "当前分支没有上游，无法 pull"
            return
        }
        syncing = .pull
        defer { syncing = nil }
        lastError = nil
        let (code, out) = await runGit(["pull"], in: repoPath)
        if code != 0 { lastError = out }
        await refresh()
    }

    /// Fetch 所有远程（不自动 merge）。
    func fetch() async {
        guard let repoPath else { return }
        syncing = .fetch
        defer { syncing = nil }
        lastError = nil
        let (code, out) = await runGit(["fetch", "--all", "--prune"], in: repoPath)
        if code != 0 { lastError = out }
        await refresh()
    }

    // MARK: - Init / Clone

    /// 在 repoPath 目录里 `git init`（目录已存在但没 .git 时使用）。
    func initRepo() async {
        guard let repoPath else { return }
        lastError = nil
        let (code, out) = await runGit(["init"], in: repoPath)
        if code != 0 { lastError = out }
        await refresh()
    }

    /// `git clone <url> <directory>` —— 在指定目录（已存在空文件夹）里克隆。
    /// parent 用来设置 cwd（git clone 的目标必须是 cwd 的子目录）。
    func clone(url: String, into directoryName: String, parent: URL) async {
        lastError = nil
        let (code, out) = await runGit(
            ["clone", url, directoryName],
            in: parent.path
        )
        if code != 0 { lastError = out }
    }

    // MARK: - 分支

    /// 切换到已存在的分支。
    func checkout(branch name: String) async {
        guard let repoPath else { return }
        lastError = nil
        let (code, out) = await runGit(["checkout", name], in: repoPath)
        if code != 0 { lastError = out }
        await refresh()
    }

    /// 基于当前 HEAD 创建一个新分支（不切换），或同时切换。
    /// - Parameter checkout: true 时新建后立即切换
    func createBranch(name: String, checkout: Bool = true) async {
        guard let repoPath else { return }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else {
            lastError = "分支名不能为空"
            return
        }
        lastError = nil
        var args = ["branch", trimmed]
        if checkout { args.append("--") }  // placeholder for clarity
        // git branch 创建不切换；git checkout -b 同时创建+切换
        let actualArgs: [String] = checkout ? ["checkout", "-b", trimmed] : ["branch", trimmed]
        _ = args
        let (code, out) = await runGit(actualArgs, in: repoPath)
        if code != 0 { lastError = out }
        await refresh()
    }

    /// 删除分支（拒绝删除当前所在分支，UI 也不应提供此入口）。
    /// - Parameter force: true 时用 -D（强删未合并分支），false 时用 -d
    func deleteBranch(name: String, force: Bool = false) async {
        guard let repoPath else { return }
        lastError = nil
        let flag = force ? "-D" : "-d"
        let (code, out) = await runGit(["branch", flag, name], in: repoPath)
        if code != 0 { lastError = out }
        await refresh()
    }

    // MARK: - 解析

    private func parseStatus(_ output: String) {
        var parsed: [GitChange] = []
        for (index, line) in output.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            if index == 0, line.hasPrefix("##") {
                // "## main...origin/main [ahead 2]" → branch name + upstream
                let body = String(line.dropFirst(3))
                // 去掉 [...] 状态后缀
                let head = body.split(separator: "[").first.map(String.init) ?? body
                if let dots = head.range(of: "...") {
                    branch = String(head[..<dots.lowerBound])
                } else {
                    branch = head.trimmingCharacters(in: .whitespaces)
                }
                continue
            }
            guard line.count >= 3 else { continue }
            let status = String(line.prefix(2)).trimmingCharacters(in: .whitespaces)
            let path = String(line.dropFirst(3))
            guard !path.isEmpty else { continue }
            parsed.append(GitChange(path: path, status: status.isEmpty ? "?" : status))
        }
        changes = parsed
    }

    // MARK: - 进程

    private nonisolated func runGit(_ arguments: [String], in directory: String) async -> (Int32, String) {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
                process.arguments = arguments
                process.currentDirectoryURL = URL(fileURLWithPath: directory)
                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = pipe
                do {
                    try process.run()
                } catch {
                    continuation.resume(returning: (-1, error.localizedDescription))
                    return
                }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                continuation.resume(returning: (process.terminationStatus, String(decoding: data, as: UTF8.self)))
            }
        }
    }
}
