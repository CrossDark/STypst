import Foundation

/// 编译结果，供 preview 桥消费。
struct CompileResult {
    /// 完整 HTML 文档，编译失败时为 nil。
    var html: String?
    var diagnostics: [TypstDiagnostic]
}

/// 本地 typst CLI 编译器。
///
/// 启动时探测系统 PATH 上的 `typst` 二进制；编译时通过 stdin/stdout
/// 管道与 typst 进程通信，零文件 I/O。
@MainActor
enum TypstCompiler {
    /// 本地 typst 是否可用。
    static var localAvailable: Bool = false
    /// 本地 typst 路径（探测结果，用于设置页展示）。
    static var localPath: String? = nil
    /// 本地 typst 版本。
    static var localVersion: String? = nil

    /// 启动时调一次，探测系统上的 typst。
    static func detect() {
        let detected = detectLocalTypst()
        if let (path, ver) = detected {
            localAvailable = true
            localPath = path
            localVersion = ver
        } else {
            localAvailable = false
            localPath = nil
            localVersion = nil
        }
    }

    /// `which typst`-style 探测：遍历常见路径 + 跑 `--version` 验证可用性。
    private static func detectLocalTypst() -> (String, String)? {
        let candidates: [String] = [
            "/opt/homebrew/bin/typst",
            "/usr/local/bin/typst",
            "/opt/local/bin/typst",
            "\(NSHomeDirectory())/.cargo/bin/typst",
            "\(NSHomeDirectory())/.local/bin/typst",
        ]
        if let pathViaWhich = whichTypst() {
            return (pathViaWhich, "0.0.0")
        }
        for c in candidates {
            if FileManager.default.isExecutableFile(atPath: c) {
                if let ver = runVersion(at: c) {
                    return (c, ver)
                }
            }
        }
        return nil
    }

    private static func whichTypst() -> String? {
        let process = Process()
        process.launchPath = "/usr/bin/which"
        process.arguments = ["typst"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        do { try process.run() } catch { return nil }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return out.isEmpty ? nil : out
    }

    private static func runVersion(at path: String) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = ["--version"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return nil }
        process.waitUntilExit()
        let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        if let range = out.range(of: #"typst (\d+\.\d+\.\d+)"#, options: .regularExpression) {
            return String(out[range]).replacingOccurrences(of: "typst ", with: "")
        }
        return nil
    }

    // MARK: - 编译入口

    /// 编译 Typst 源码为 HTML。
    ///
    /// 标记为 `nonisolated` 避免阻塞主线程；内部通过 stdin/stdout 管道与
    /// typst 进程通信，`waitUntilExit` 在 `DispatchQueue.global` 上执行。
    ///
    /// - Parameter root: 项目根目录（用于解析 `#import`、`#image` 等相对路径）。
    /// - Parameter packages: Typst 包缓存目录（`@preview` 包导入）。
    nonisolated static func compile(
        _ source: String,
        root: String? = nil,
        packages: String? = nil
    ) async -> CompileResult {
        let (available, _) = await MainActor.run(body: { (localAvailable, localPath) })
        guard available else {
            return CompileResult(
                html: nil,
                diagnostics: [TypstDiagnostic(line: 0, column: 0, severity: "error",
                                              message: "未检测到本地 typst（brew install typst）")]
            )
        }
        let engine = await MainActor.run(body: { LocalTypstEngine.shared })
        return await engine.compile(source: source, root: root, packages: packages)
    }
}