import Foundation

/// One changed file from `git status --porcelain`.
struct GitChange: Identifiable, Equatable {
    var id: String { path }
    let path: String
    /// XY status as shown by porcelain, e.g. "M ", " M", "A ", "??".
    let status: String
}

/// One entry from `git log --oneline`.
struct GitCommit: Identifiable, Equatable {
    var id: String { hash }
    let hash: String
    let message: String
}

/// Minimal shell-based git facade (status / log / add+commit) for the git panel.
@MainActor
final class GitService: ObservableObject {
    @Published var branch = ""
    @Published var changes: [GitChange] = []
    @Published var commits: [GitCommit] = []
    @Published var isRepository = false
    @Published var lastError: String?

    private var repoPath: String?

    func setFolder(_ url: URL?) {
        repoPath = url?.path
        branch = ""
        changes = []
        commits = []
        isRepository = false
        guard repoPath != nil else { return }
        Task { await refresh() }
    }

    func refresh() async {
        guard let repoPath else { return }
        let (statusCode, statusOut) = await runGit(["status", "--porcelain=v1", "-b"], in: repoPath)
        guard statusCode == 0 else {
            isRepository = false
            return
        }
        isRepository = true
        parseStatus(statusOut)

        let (logCode, logOut) = await runGit(["log", "--oneline", "-20"], in: repoPath)
        if logCode == 0 {
            commits = logOut.split(separator: "\n").compactMap { line in
                guard let space = line.firstIndex(of: " ") else { return nil }
                return GitCommit(hash: String(line[..<space]), message: String(line[line.index(after: space)...]))
            }
        }
    }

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

    // MARK: - Parsing

    private func parseStatus(_ output: String) {
        var parsed: [GitChange] = []
        for (index, line) in output.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            if index == 0, line.hasPrefix("##") {
                // "## main...origin/main" → branch name between "## " and "..." / end
                var name = String(line.dropFirst(3))
                if let dots = name.range(of: "...") { name = String(name[..<dots.lowerBound]) }
                branch = name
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

    // MARK: - Process runner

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
