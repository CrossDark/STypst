import SwiftUI
import WebKit

/// WKWebView-based Typst preview backed by the native Rust typst engine (TypstCore).
///
/// Flow: debounced source text → `TypstCore.compileHTML` on a background queue →
/// inject app CSS/scroll-sync JS → `loadHTMLString` on the main thread.
struct TypstPreviewView: NSViewRepresentable {
    @ObservedObject var workspace: WorkspaceState

    func makeCoordinator() -> TypstPreviewBridge {
        TypstPreviewBridge(workspace: workspace)
    }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.add(context.coordinator, name: "stypst")

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.setValue(false, forKey: "drawsBackground") // let the window background show through
        context.coordinator.webView = webView
        context.coordinator.attachToSyncScroll()
        context.coordinator.renderIfNeeded(text: workspace.previewText)
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.renderIfNeeded(text: workspace.previewText)
    }
}

/// Owns the WKWebView side of the Typst preview: drives native compilation,
/// pushes the resulting HTML into the web view, receives scroll messages back.
final class TypstPreviewBridge: NSObject, WKScriptMessageHandler, @unchecked Sendable {
    private weak var workspace: WorkspaceState?
    weak var webView: WKWebView?

    /// Monotonic token: results from superseded compiles are dropped.
    private var generation = 0
    private var lastRendered: String?

    init(workspace: WorkspaceState) {
        self.workspace = workspace
        super.init()
    }

    func attachToSyncScroll() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.workspace?.syncScroll.typstPreview = self
        }
    }

    // MARK: Swift → Rust → Web

    /// Compiles `text` unless it is identical to the last rendered source.
    @MainActor
    func renderIfNeeded(text: String) {
        guard text != lastRendered else { return }
        lastRendered = text
        generation += 1
        let gen = generation

        Task.detached(priority: .userInitiated) { [weak self] in
            let result = TypstCore.compileHTML(text)
            await MainActor.run { [weak self] in
                guard let self, self.generation == gen else { return }
                self.apply(result: result)
            }
        }
    }

    @MainActor
    private func apply(result: TypstCore.CompileResult) {
        guard let workspace, let webView else { return }
        workspace.diagnostics = result.diagnostics
        let page: String
        if let html = result.html {
            page = Self.inject(into: html)
        } else {
            page = Self.errorPage(diagnostics: result.diagnostics)
        }
        webView.loadHTMLString(page, baseURL: nil)
    }

    /// Scrolls the preview to a relative vertical position (0...1).
    @MainActor
    func scrollTo(ratio: CGFloat) {
        webView?.evaluateJavaScript("window.stypstScrollTo && window.stypstScrollTo(\(ratio))", completionHandler: nil)
    }

    // MARK: JS → Swift

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "stypst", let body = message.body as? [String: Any],
              body["type"] as? String == "scroll",
              let ratio = body["ratio"] as? Double else { return }
        Task { @MainActor [weak self] in
            self?.workspace?.syncScroll.previewDidScroll(ratio: ratio)
        }
    }

    // MARK: - HTML assembly

    /// Injects the app stylesheet and scroll-sync script into a full HTML
    /// document produced by `typst_html::html` (`<!DOCTYPE html>…</html>`).
    /// Falls back to wrapping the fragment if the markers are missing.
    private static func inject(into document: String) -> String {
        var out = document
        if let range = out.range(of: "</head>") {
            out.replaceSubrange(range, with: Self.styleTag + "</head>")
        } else {
            out = "<!DOCTYPE html><html><head><meta charset=\"utf-8\">" + Self.styleTag
                + "</head><body>" + out
        }
        if let range = out.range(of: "</body>") {
            out.replaceSubrange(range, with: Self.scriptTag + "</body>")
        } else {
            out += Self.scriptTag + "</body></html>"
        }
        return out
    }

    private static func errorPage(diagnostics: [TypstDiagnostic]) -> String {
        let items = diagnostics.map { d -> String in
            let whereabout = d.line > 0 ? ":\(d.line)\(d.column > 0 ? ":\(d.column)" : "")" : ""
            return "<li class=\"\(d.severity)\"><span class=\"badge\">\(d.severity)</span>"
                + "<code>\(escapeHTML(d.message))</code>"
                + (whereabout.isEmpty ? "" : "<span class=\"loc\">\(whereabout)</span>")
                + "</li>"
        }.joined()
        let body = items.isEmpty
            ? "<p class=\"empty\">暂无内容可预览。</p>"
            : "<h1>Typst 编译错误</h1><ul class=\"diags\">\(items)</ul>"
        return """
        <!DOCTYPE html><html><head><meta charset="utf-8">\(styleTag)</head>
        <body><div class="page errors">\(body)</div></body></html>
        """
    }

    private static func escapeHTML(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    // MARK: Style / script

    /// Paper-style preview: centered white sheet; dark chrome in dark mode
    /// (the sheet itself stays white, like a PDF viewer).
    private static let styleTag = """
    <style>
      :root { color-scheme: light dark; }
      html, body { margin: 0; padding: 0; }
      body {
        background: #e9e9ec;
        font-family: "Libertinus Serif", "New York", Georgia, serif;
        font-size: 15px;
        line-height: 1.55;
      }
      body > * { max-width: 780px; margin-left: auto; margin-right: auto; }
      body {
        padding: 32px 24px 64px;
      }
      @media (prefers-color-scheme: dark) {
        body { background: #1c1c1e; }
      }
      /* Wrap the typst output in a "sheet": typst html export puts block
         elements directly under <body>, so we style a synthetic sheet via
         the children when JS is present; simpler: give body itself the sheet. */
      body {
        background-clip: padding-box;
      }
      body > h1, body > h2, body > h3, body > h4, body > p, body > ul,
      body > ol, body > blockquote, body > table, body > figure, body > pre {
        background: #ffffff;
        color: #111;
        margin-top: 0; margin-bottom: 0;
        padding: 0 56px;
      }
      body > :first-child { padding-top: 48px; border-radius: 4px 4px 0 0; }
      body > :last-child { padding-bottom: 56px; border-radius: 0 0 4px 4px; }
      body > h1, body > h2, body > h3, body > h4 { padding-top: 18px; }
      body > p + p { text-indent: 0; }
      body > ul, body > ol { padding-left: 96px; }
      pre, code { font-family: "DejaVu Sans Mono", Menlo, monospace; font-size: 0.92em; }
      img { max-width: 100%; }
      /* Error page */
      .page.errors { background: #fff; color: #111; border-radius: 4px; padding: 32px 40px; max-width: 780px; margin: 0 auto; }
      .diags { list-style: none; padding: 0; }
      .diags li { padding: 10px 0; border-bottom: 1px solid #eee; }
      .diags .badge { display: inline-block; min-width: 56px; font: 600 11px/1.6 Menlo, monospace;
        text-transform: uppercase; border-radius: 3px; text-align: center; margin-right: 10px; color: #fff; }
      .diags .error .badge { background: #d70015; }
      .diags .warning .badge { background: #b25000; }
      .diags code { white-space: pre-wrap; }
      .diags .loc { color: #888; font: 12px Menlo, monospace; margin-left: 8px; }
      .empty { color: #888; text-align: center; padding: 48px 0; }
    </style>
    """

    /// Reports user scroll position to Swift; exposes stypstScrollTo(ratio)
    /// for editor→preview proportional sync.
    private static let scriptTag = """
    <script>
      (function () {
        var lastSent = 0;
        function maxScroll() {
          return Math.max(1, document.documentElement.scrollHeight - window.innerHeight);
        }
        window.addEventListener('scroll', function () {
          var now = Date.now();
          if (now - lastSent < 80) return;
          lastSent = now;
          if (!window.webkit || !window.webkit.messageHandlers || !window.webkit.messageHandlers.stypst) return;
          window.webkit.messageHandlers.stypst.postMessage({ type: 'scroll', ratio: window.scrollY / maxScroll() });
        }, { passive: true });
        window.stypstScrollTo = function (ratio) {
          window.scrollTo(0, Math.max(0, Math.min(1, ratio)) * maxScroll());
        };
      })();
    </script>
    """
}
