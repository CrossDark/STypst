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
    static func compileHTML(_ source: String) -> CompileResult {
        guard let raw = source.withCString({ stypst_compile_html($0) }) else {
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
