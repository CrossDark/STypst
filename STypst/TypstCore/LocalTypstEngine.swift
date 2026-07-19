import Foundation

/// 本地 `typst` CLI 编译引擎。
///
/// 单例复用 typst 二进制路径；每次编译通过 **stdin/stdout 管道** 与 typst
/// 进程通信，零文件 I/O，比旧的临时文件方案更快。
///
/// `typst compile - --format html -` 从 stdin 读取源码，HTML 写入 stdout，
/// JSON 诊断写入 stderr。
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
    /// 通过 stdin 传入源码，stdout 读取 HTML，stderr 读取 JSON 诊断。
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
        args += ["--diagnostic-format", "json"]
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

        // 5. 读取 stdout（HTML）和 stderr（JSON 诊断）
        let htmlData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        let html = String(decoding: htmlData, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        let stderrText = String(decoding: stderrData, as: UTF8.self)

        let diagnostics = parseJSONDiagnostics(stderrText)

        return CompileResult(
            html: html.isEmpty ? nil : html,
            diagnostics: diagnostics
        )
    }

    /// 解析 `typst --diagnostic-format json` 的输出（每行一个 JSON 对象）。
    private func parseJSONDiagnostics(_ output: String) -> [TypstDiagnostic] {
        var result: [TypstDiagnostic] = []
        for line in output.split(separator: "\n", omittingEmptySubsequences: true) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let data = trimmed.data(using: .utf8) else { continue }
            guard let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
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
        return result
    }
}