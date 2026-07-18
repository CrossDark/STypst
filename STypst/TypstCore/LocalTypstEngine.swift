import Foundation

/// 本地 `typst` CLI 引擎：把源码写到临时 `.typ` 文件，shell out 调 typst 编译成 HTML。
///
/// 性能：typst 0.13+ 启动 ~150-200ms，加上 compile 时间，所以比 embedded 引擎
/// 略慢但拿到的是最新版的 typst（embedded 在 0.11 附近）。用户可在设置里选。
///
/// 限制：typst CLI 的 `--root` 必须是合法目录（用于解析绝对路径），
/// 临时文件放在 app 的 Caches 目录，不污染用户工作区。
@MainActor
final class LocalTypstEngine {
    /// `typst` 二进制路径（`/usr/local/bin/typst` / `/opt/homebrew/bin/typst` 等）。
    let binaryURL: URL

    private let tempDir: URL
    private let inputFile: URL
    private let outputFile: URL

    /// typst 版本（启动时解析，用于诊断格式兼容性判断）
    let version: String

    init?(binaryURL: URL) {
        self.binaryURL = binaryURL

        // temp dir：~/Library/Caches/com.stypst.app/typst-tmp/
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        let dir = (caches ?? URL(fileURLWithPath: NSTemporaryDirectory()))
            .appendingPathComponent("com.stypst.app/typst-tmp", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.tempDir = dir
        self.inputFile = dir.appendingPathComponent("preview.typ")
        self.outputFile = dir.appendingPathComponent("preview.html")

        // 解析版本（"typst 0.15.0 (unknown commit)" → "0.15.0"）
        if let ver = Self.queryVersion(binary: binaryURL) {
            self.version = ver
        } else {
            return nil
        }
    }

    private static func queryVersion(binary: URL) -> String? {
        let process = Process()
        process.executableURL = binary
        process.arguments = ["--version"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
        } catch {
            return nil
        }
        process.waitUntilExit()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let out = String(decoding: data, as: UTF8.self)
        // 形如 "typst 0.15.0 (unknown commit)"
        if let range = out.range(of: #"typst (\d+\.\d+\.\d+)"#, options: .regularExpression) {
            return String(out[range]).replacingOccurrences(of: "typst ", with: "")
        }
        // 兜底：拿不到版本号就让 init 失败
        return nil
    }

    /// 编译入口。返回 HTML 字符串 + 诊断列表。
    func compile(source: String, root: String?, main: String?, packages: String?) async
        -> TypstCore.CompileResult
    {
        // 1. 写源到 temp 文件
        do {
            try source.write(to: inputFile, atomically: true, encoding: .utf8)
        } catch {
            return .failure("写临时文件失败：\(error.localizedDescription)")
        }

        // 2. 拼装命令行
        var args: [String] = ["compile"]
        if let root {
            args += ["--root", root]
        }
        if let packages {
            args += ["--package-path", packages]
        }
        args += ["--features", "html"]   // typst 0.15+ HTML 输出还是 experimental，需显式开
        args += ["--format", "html"]
        // typst 0.14+ 支持 json；0.13 只支持 human。优先用 json，更稳。
        args += ["--diagnostic-format", "json"]
        args += [inputFile.path, outputFile.path]

        // 3. 跑进程
        let stdout = Pipe()
        let stderr = Pipe()
        let process = Process()
        process.executableURL = binaryURL
        process.arguments = args
        process.standardOutput = stdout
        process.standardError = stderr
        do {
            try process.run()
        } catch {
            return .failure("启动 typst 失败：\(error.localizedDescription)")
        }

        // 等完成（用 Task 包装 + waitUntilExit 不阻塞 main actor）
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                process.waitUntilExit()
                continuation.resume()
            }
        }

        // 4. 读输出
        let stderrData = stderr.fileHandleForReading.readDataToEndOfFile()
        let stderrText = String(decoding: stderrData, as: UTF8.self)
        let html: String?
        do {
            html = try String(contentsOf: outputFile, encoding: .utf8)
        } catch {
            html = nil
        }

        // 5. 解析诊断（每行一个 JSON 对象）
        let diagnostics = parseJSONDiagnostics(stderrText)

        return TypstCore.CompileResult(html: html, diagnostics: diagnostics)
    }

    /// 解析 `typst --diagnostic-format json` 的输出（每行一个 JSON）。
    private func parseJSONDiagnostics(_ output: String) -> [TypstDiagnostic] {
        var result: [TypstDiagnostic] = []
        for line in output.split(separator: "\n", omittingEmptySubsequences: true) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let data = trimmed.data(using: .utf8) else { continue }
            guard let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                // 不是 JSON（可能是 typst 启动失败的人类可读错误），忽略
                continue
            }
            // typst JSON 诊断格式：{"severity": "error", "message": "...", "hints": [...], "location": {...}}
            let severity = (parsed["severity"] as? String) ?? "error"
            let message = (parsed["message"] as? String) ?? trimmed
            var line = 0
            var column = 0
            if let loc = parsed["location"] as? [String: Any] {
                line = (loc["line"] as? Int) ?? 0
                column = (loc["column"] as? Int) ?? 0
            }
            result.append(TypstDiagnostic(
                line: line, column: column, severity: severity, message: message
            ))
        }
        return result
    }
}

extension TypstCore.CompileResult {
    /// 失败快捷构造
    static func failure(_ message: String) -> Self {
        Self(html: nil, diagnostics: [
            TypstDiagnostic(line: 0, column: 0, severity: "error", message: message)
        ])
    }
}
