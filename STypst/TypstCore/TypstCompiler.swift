import Foundation

/// 编译后端：embedded (Rust staticlib) vs local (系统 `typst` CLI)。
///
/// 选择策略：
/// - 启动时调 ``detect()`` 找 PATH 上的 typst
/// - 设置里可手动覆盖（默认 auto：有本地就用本地，没本地就用 embedded）
/// - `current` 是实际跑的 backend，preview 桥只调 ``compile(...)``，不关心是哪个
@MainActor
enum TypstCompiler {
    enum Backend: Equatable {
        case embedded
        case local(path: String, version: String)
    }

    enum Mode: String, CaseIterable, Codable {
        case auto       // 有 local 用 local，没则 embedded
        case embedded   // 强制 embedded
        case local      // 强制 local（找不到时报错）
    }

    /// 当前 backend（可能是设置指定，也可能是 auto + 探测结果）
    private(set) static var current: Backend = .embedded

    /// 本地 typst 是否在 PATH 上（探测结果）
    static var localAvailable: Bool = false
    /// 本地 typst 路径（探测结果，用于设置页展示）
    static var localPath: String? = nil
    /// 本地 typst 版本
    static var localVersion: String? = nil

    /// 启动时调一次。读 UserDefaults 拿到 mode，再探测 PATH。
    static func detect() {
        // 探测本地 typst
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

        // 根据 mode 决定 current
        let modeRaw = UserDefaults.standard.string(forKey: "typstBackend") ?? Mode.auto.rawValue
        let mode = Mode(rawValue: modeRaw) ?? .auto
        switch mode {
        case .auto:
            current = detected.map { .local(path: $0.0, version: $0.1) } ?? .embedded
        case .embedded:
            current = .embedded
        case .local:
            if let (path, ver) = detected {
                current = .local(path: path, version: ver)
            } else {
                // 用户强制 local 但找不到 —— 仍跑 embedded，但 lastError 让 UI 提示
                current = .embedded
            }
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
        // 加 PATH 里的 typst（用 /usr/bin/which 走 shell）
        if let pathViaWhich = whichTypst() {
            return (pathViaWhich, "0.0.0")
        }
        for c in candidates {
            if FileManager.default.isExecutableFile(atPath: c) {
                // 验证 + 拿版本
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
        do {
            try process.run()
        } catch {
            return nil
        }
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

    /// 外部切换 mode 后重新选择 backend。
    static func setMode(_ mode: Mode) {
        UserDefaults.standard.set(mode.rawValue, forKey: "typstBackend")
        detect()
    }

    // MARK: - 编译入口（preview 桥调这个，不关心 backend）

    /// 调当前 backend 编译。返回结果与原 ``TypstCore.compileHTML`` 一致。
    static func compile(
        _ source: String,
        root: String? = nil,
        main: String? = nil,
        packages: String? = nil
    ) async -> TypstCore.CompileResult {
        switch current {
        case .embedded:
            return TypstCore.compileHTML(source, root: root, main: main, packages: packages)
        case .local(let path, _):
            // 复用 LocalTypstEngine；engine 内部维护 temp dir
            if let engine = LocalTypstEngine(binaryURL: URL(fileURLWithPath: path)) {
                return await engine.compile(
                    source: source, root: root, main: main, packages: packages
                )
            }
            // 引擎初始化失败，回退 embedded
            return await TypstCore.compileHTML(source, root: root, main: main, packages: packages)
        }
    }
}
