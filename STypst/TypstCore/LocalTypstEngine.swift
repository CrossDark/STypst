import Foundation

/// 本地 `typst` CLI 编译引擎。
///
/// 单例复用 typst 二进制路径；每次编译通过 **stdin/stdout 管道** 与 typst
/// 进程通信，零文件 I/O，比旧的临时文件方案更快。
///
/// `typst compile - --format html -` 从 stdin 读取源码，HTML 写入 stdout，
/// 诊断写入 stderr（`--diagnostic-format short`）。
///
/// 历史坑：旧实现用 `--diagnostic-format json`，但 typst CLI 从未支持过
/// json 诊断格式（只支持 `human` / `short`），导致：
///   1. typst 启动后立刻因参数非法退出，stdout 为空；
///   2. stderr 拿到的是 `error: invalid value 'json' for ...` 这类纯文本；
///   3. 旧 JSON 解析器吃不到结构化数据，返回 `[]`；
///   4. 桥上 `html == nil && diagnostics.isEmpty` 命中"暂无内容可预览"分支，
///      把真正的错误信息吞了。
/// 现在改用 `short` 格式（`path:line:col: severity: message`）+ 兼容
/// 无位置的 warning（`warning: message`），再保留 JSON 解析器做兜底。
final class LocalTypstEngine: @unchecked Sendable {
    /// 单例。
    @MainActor static let shared: LocalTypstEngine = {
        guard let path = TypstCompiler.localPath else {
            fatalError("LocalTypstEngine.shared accessed before typst detection")
        }
        return LocalTypstEngine(binaryURL: URL(fileURLWithPath: path))
    }()

    let binaryURL: URL
    let version: String

    @MainActor
    private init(binaryURL: URL) {
        self.binaryURL = binaryURL
        self.version = TypstCompiler.localVersion ?? "?"
    }

    /// 编译 Typst 源码为 HTML。
    ///
    /// 通过 stdin 传入源码，stdout 读取 HTML，stderr 读取 `short` 格式诊断。
    /// `waitUntilExit` 在 `DispatchQueue.global` 上执行，不阻塞调用线程。
    ///
    /// - Parameter source: Typst 源码。
    /// - Parameter root: 项目根目录（用于 `#import`、`#image` 等相对路径解析）。
    /// - Parameter packages: Typst 包缓存目录（`@preview` 包导入）。
    func compile(
        source: String,
        root: String?,
        packages: String?
    ) async -> CompileResult {
        // 1. 拼装参数
        var args: [String] = ["compile"]
        if let root {
            args += ["--root", root]
        }
        if let packages {
            args += ["--package-path", packages]
        }
        args += ["--features", "html"]
        args += ["--format", "html"]
        args += ["--diagnostic-format", "short"]
        args += ["-", "-"]   // stdin → stdout

        // 2. 创建管道
        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()

        let process = Process()
        process.executableURL = binaryURL
        process.arguments = args
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        do {
            try process.run()
        } catch {
            return CompileResult(
                html: nil,
                diagnostics: [TypstDiagnostic(line: 0, column: 0, severity: "error",
                                              message: "启动 typst 失败：\(error.localizedDescription)")]
            )
        }

        // 3. 写入源码到 stdin（写完立即关闭，让 typst 开始编译）
        if let data = source.data(using: .utf8) {
            stdinPipe.fileHandleForWriting.write(data)
        }
        try? stdinPipe.fileHandleForWriting.close()

        // 4. 在后台队列等待进程结束
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                process.waitUntilExit()
                continuation.resume()
            }
        }

        // 5. 读取 stdout（HTML）和 stderr（诊断）
        let htmlData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        let html = String(decoding: htmlData, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        let stderrText = String(decoding: stderrData, as: UTF8.self)

        let diagnostics = parseDiagnostics(stderrText)

        return CompileResult(
            html: html.isEmpty ? nil : html,
            diagnostics: diagnostics
        )
    }

    // MARK: - 诊断解析

    /// typst CLI 诊断的统一解析入口：先试 JSON（老实现误以为支持），再试
    /// `short`（`path:line:col: severity: message`），最后兜底用宽松的
    /// `severity: message` 提取（如 `warning: html export is under ...`）。
    ///
    /// 不抛错——拿不到结构化数据时返回空数组，让桥走"暂无内容可预览"分支；
    /// 但只要 stderr 有任何 `error:` / `warning:` 关键字，就一定能进
    /// 诊断列表，避免再次出现"错误被吞掉"的问题。
    private func parseDiagnostics(_ output: String) -> [TypstDiagnostic] {
        if let jsonDiags = parseJSONDiagnostics(output), !jsonDiags.isEmpty {
            return jsonDiags
        }
        let short = parseShortDiagnostics(output)
        if !short.isEmpty {
            return short
        }
        return parseLooseDiagnostics(output)
    }

    /// JSON 兜底：typst CLI 实际从未支持过 json 格式，但留个接口便于以后
    /// 切换 / 调试。返回 nil 表示"不像 JSON"，不要被空数组骗了。
    private func parseJSONDiagnostics(_ output: String) -> [TypstDiagnostic]? {
        var result: [TypstDiagnostic] = []
        for line in output.split(separator: "\n", omittingEmptySubsequences: true) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let data = trimmed.data(using: .utf8) else { continue }
            guard let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return nil
            }
            let severity = (parsed["severity"] as? String) ?? "error"
            let message = (parsed["message"] as? String) ?? trimmed
            var lineNum = 0
            var column = 0
            if let loc = parsed["location"] as? [String: Any] {
                lineNum = (loc["line"] as? Int) ?? 0
                column = (loc["column"] as? Int) ?? 0
            }
            result.append(TypstDiagnostic(
                line: lineNum, column: column, severity: severity, message: message
            ))
        }
        return result.isEmpty ? nil : result
    }

    /// 主解析器：`typst --diagnostic-format short` 的输出格式是
    /// `path:line:column: severity: message`（每行一条），但 typst 也可能
    /// 输出无位置的全局提示（`warning: html export is under ...`），同样
    /// 要进诊断列表，否则会丢信息。
    ///
    /// 例子：
    /// ```
    /// <stdin>:16:9: error: the character `#` is not valid in code
    /// warning: html export is under active development and incomplete
    /// ```
    private func parseShortDiagnostics(_ output: String) -> [TypstDiagnostic] {
        // 带位置的：`[path:]line:col: severity: message`
        // 路径里可能含 `:`（Windows `C:\...`）和 `/`，所以用最末的 `line:col:` 锚定。
        let located = #"^(?:.*?):(\d+):(\d+):\s+(error|warning):\s+(.+)$"#
        let locatedRegex = try? NSRegularExpression(pattern: located, options: [.anchorsMatchLines])
        // 无位置的：`severity: message`（如 typst 的 html 导出告警）
        let headless = #"^(error|warning):\s+(.+)$"#
        let headlessRegex = try? NSRegularExpression(pattern: headless, options: [.anchorsMatchLines])

        var result: [TypstDiagnostic] = []
        let lines = output.split(separator: "\n", omittingEmptySubsequences: true)
        for raw in lines {
            let line = String(raw)
            let nsLine = line as NSString
            let full = NSRange(location: 0, length: nsLine.length)
            if let m = locatedRegex?.firstMatch(in: line, range: full) {
                let lineNum = Int(nsLine.substring(with: m.range(at: 1))) ?? 0
                let col = Int(nsLine.substring(with: m.range(at: 2))) ?? 0
                let sev = nsLine.substring(with: m.range(at: 3))
                let msg = nsLine.substring(with: m.range(at: 4))
                result.append(TypstDiagnostic(line: lineNum, column: col, severity: sev, message: msg))
                continue
            }
            if let m = headlessRegex?.firstMatch(in: line, range: full) {
                let sev = nsLine.substring(with: m.range(at: 1))
                let msg = nsLine.substring(with: m.range(at: 2))
                result.append(TypstDiagnostic(line: 0, column: 0, severity: sev, message: msg))
            }
        }
        return result
    }

    /// 最末兜底：把 stderr 里所有 `error: ...` / `warning: ...` 行抓出来，
    /// 行号未知。短格式解析失败时（比如未来 typst 改了格式）保证错误不丢。
    private func parseLooseDiagnostics(_ output: String) -> [TypstDiagnostic] {
        var result: [TypstDiagnostic] = []
        let pattern = #"^(error|warning):\s+(.+)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines]) else {
            return []
        }
        let full = NSRange(location: 0, length: (output as NSString).length)
        regex.enumerateMatches(in: output, range: full) { match, _, _ in
            guard let m = match else { return }
            let ns = output as NSString
            let sev = ns.substring(with: m.range(at: 1))
            let msg = ns.substring(with: m.range(at: 2))
            result.append(TypstDiagnostic(line: 0, column: 0, severity: sev, message: msg))
        }
        return result
    }
}