import Foundation

/// Swift wrapper over the native Typst engine (Rust staticlib, see TypstCore/).
///
/// The FFI is stateless — every call builds a fresh in-memory world — so
/// `compileHTML` is safe to call from any queue. Calls are not cheap
/// (~tens of ms for small documents), keep them off the main thread.
enum TypstCore {
    struct CompileResult {
        /// Full HTML document body produced by `typst_html::html`, or nil on fatal errors.
        var html: String?
        var diagnostics: [TypstDiagnostic]
    }

    /// Compiles Typst source to HTML. Never throws: failures surface as
    /// a nil `html` plus error diagnostics (including panics caught in Rust).
    ///
    /// - Parameter root: 可选的编译根目录（工作区文件夹或文件所在目录）。
    ///   传入后 `#import`、图片等相对路径资源从磁盘读取（沙箱限制在根目录内）。
    /// - Parameter main: 可选的被编辑文件绝对路径。位于 root 内时，
    ///   相对 import（含 `../`）按文件真实所在目录解析。
    /// - Parameter packages: 可选的 Typst 包缓存目录
    ///   （`<dir>/<namespace>/<name>/<version>/`），用于解析 `@preview` 包导入。
    static func compileHTML(
        _ source: String,
        root: String? = nil,
        main: String? = nil,
        packages: String? = nil
    ) -> CompileResult {
        let raw: UnsafeMutablePointer<CChar>? = source.withCString { sourcePtr in
            func withOpt<T>(_ s: String?, _ body: (UnsafePointer<CChar>?) -> T) -> T {
                guard let s else { return body(nil) }
                return s.withCString { body($0) }
            }
            return withOpt(root) { rp in
                withOpt(main) { mp in
                    withOpt(packages) { pp in
                        stypst_compile_html(sourcePtr, rp, mp, pp)
                    }
                }
            }
        }
        guard let raw else {
            return CompileResult(
                html: nil,
                diagnostics: [TypstDiagnostic(line: 0, column: 0, severity: "error",
                                              message: "typst engine returned NULL")]
            )
        }
        defer { stypst_free_string(raw) }
        let json = String(cString: raw)
        guard let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(FFIResult.self, from: data) else {
            return CompileResult(
                html: nil,
                diagnostics: [TypstDiagnostic(line: 0, column: 0, severity: "error",
                                              message: "typst engine returned malformed JSON")]
            )
        }
        return CompileResult(
            html: decoded.html,
            diagnostics: decoded.diagnostics.map {
                TypstDiagnostic(line: $0.line ?? 0, column: $0.column ?? 0,
                                severity: $0.severity, message: $0.message)
            }
        )
    }
}

private struct FFIResult: Decodable {
    let html: String?
    let diagnostics: [FFIDiagnostic]
}

private struct FFIDiagnostic: Decodable {
    let severity: String
    let message: String
    let line: Int?
    let column: Int?
}
