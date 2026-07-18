import SwiftUI
import WebKit

/// WKWebView-based Typst preview backed by the native Rust typst engine (TypstCore).
///
/// Flow: debounced source text → `TypstCore.compileHTML` on a background queue →
/// inject app CSS/scroll-sync JS → `loadHTMLString` on the main thread.
///
/// 行级同步滚动：Swift 侧提取源码中的标题行（`= 标题`），注入页面后由 JS
/// 按顺序与 h1–h6 元素配对形成锚点表；锚点间线性插值，无标题时回退比例映射。
struct TypstPreviewView: NSViewRepresentable {
    @ObservedObject var workspace: WorkspaceState
    @ObservedObject var doc: DocumentState

    func makeCoordinator() -> TypstPreviewBridge {
        TypstPreviewBridge(workspace: workspace, doc: doc)
    }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.add(context.coordinator, name: "stypst")

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.setValue(false, forKey: "drawsBackground") // let the window background show through
        context.coordinator.webView = webView
        context.coordinator.attachToSyncScroll()
        context.coordinator.renderIfNeeded(text: doc.previewText)
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.renderIfNeeded(text: doc.previewText)
    }
}

/// Owns the WKWebView side of the Typst preview: drives native compilation,
/// pushes the resulting HTML into the web view, receives scroll messages back.
final class TypstPreviewBridge: NSObject, WKScriptMessageHandler, @unchecked Sendable {
    private weak var workspace: WorkspaceState?
    private weak var doc: DocumentState?
    weak var webView: WKWebView?

    /// Monotonic token: results from superseded compiles are dropped.
    private var generation = 0
    private var lastRendered: String?

    /// 最近一次源码中的标题行号（1 起始，按顺序），供行级锚点同步。
    private var headingLines: [Int] = []
    /// 是否存在标题锚点（决定行级同步是否可用，否则协调器回退比例映射）。
    private var hasHeadingAnchors: Bool { !headingLines.isEmpty }

    init(workspace: WorkspaceState, doc: DocumentState) {
        self.workspace = workspace
        self.doc = doc
        super.init()
    }

    func attachToSyncScroll() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.doc?.syncScroll.typstPreview = self
        }
    }

    // MARK: Swift → Rust → Web

    /// Compiles `text` unless it is identical to the last rendered source.
    @MainActor
    func renderIfNeeded(text: String) {
        guard text != lastRendered else { return }
        lastRendered = text
        headingLines = Self.extractHeadingLines(from: text)
        generation += 1
        let gen = generation
        // 编译根目录：文件夹模式用工作区根，单文件模式用文件所在目录。
        // 传入后 #import / 图片等相对路径资源从磁盘读取（沙箱限制在根目录内）。
        let root = workspace?.folderURL?.path ?? doc?.fileURL?.deletingLastPathComponent().path
        // 被编辑文件的真实路径：相对 import（含 ../）按文件真实所在目录解析。
        let main = doc?.fileURL?.path
        // @preview 包缓存目录（首次引用时由 PackageService 下载补齐）。
        let packagesDir = PackageService.cacheRoot.path

        Task.detached(priority: .userInitiated) { [weak self] in
            // 编译前确保源码引用的 @preview 包已缓存（首次触发下载）。
            let refs = PackageService.referencedPackages(in: text)
            let failures = await PackageService.ensureCached(packages: refs)
            var result = await TypstCompiler.compile(text, root: root, main: main, packages: packagesDir)
            for (ref, error) in failures {
                result.diagnostics.append(TypstDiagnostic(
                    line: 0, column: 0, severity: "error",
                    message: "包下载失败 \(ref.displayName)：\(error)"
                ))
            }
            await MainActor.run { [weak self] in
                guard let self, self.generation == gen else { return }
                self.apply(result: result)
            }
        }
    }

    /// 提取 Typst 源码中的标题行号（`= 一级标题`、`== 二级标题`……）。
    /// 近似实现：行首 `=`（至多 6 个）后跟空白即视为标题，代码块内可能误判，可接受。
    private static func extractHeadingLines(from source: String) -> [Int] {
        var lines: [Int] = []
        var lineNumber = 0
        for raw in source.split(separator: "\n", omittingEmptySubsequences: false) {
            lineNumber += 1
            let line = raw.trimmingCharacters(in: .whitespaces)
            // `=` 后必须跟空白才算标题（排除 `==` 比较等代码行）
            if line.hasPrefix("=") {
                let markers = line.prefix(while: { $0 == "=" })
                if markers.count <= 6, line.dropFirst(markers.count).first == " " {
                    lines.append(lineNumber)
                }
            }
        }
        return lines
    }

    @MainActor
    private func apply(result: TypstCore.CompileResult) {
        guard let doc, let webView else { return }
        doc.diagnostics = result.diagnostics
        let page: String
        if let html = result.html {
            page = Self.inject(into: html, headingLines: headingLines)
        } else {
            page = Self.errorPage(diagnostics: result.diagnostics)
        }
        webView.loadHTMLString(page, baseURL: nil)
    }

    // MARK: - 滚动同步

    /// Scrolls the preview to a relative vertical position (0...1).
    @MainActor
    func scrollTo(ratio: CGFloat) {
        webView?.evaluateJavaScript("window.stypstScrollTo && window.stypstScrollTo(\(ratio))", completionHandler: nil)
    }

    /// 滚动预览到指定源码行（基于标题锚点插值）；锚点可用返回 true。
    @MainActor
    @discardableResult
    func scrollTo(line: Int) -> Bool {
        guard hasHeadingAnchors else { return false }
        webView?.evaluateJavaScript("window.stypstScrollToLine && window.stypstScrollToLine(\(line))", completionHandler: nil)
        return true
    }

    // MARK: JS → Swift

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "stypst", let body = message.body as? [String: Any],
              body["type"] as? String == "scroll",
              let ratio = body["ratio"] as? Double else { return }
        let line = (body["line"] as? NSNumber)?.intValue
        Task { @MainActor [weak self] in
            self?.doc?.syncScroll.previewDidScroll(line: line, ratio: ratio)
        }
    }

    // MARK: - HTML assembly

    /// Injects the app stylesheet and scroll-sync script into a full HTML
    /// document produced by `typst_html::html` (`<!DOCTYPE html>…</html>`).
    /// Falls back to wrapping the fragment if the markers are missing.
    private static func inject(into document: String, headingLines: [Int]) -> String {
        var out = document
        if let range = out.range(of: "</head>") {
            out.replaceSubrange(range, with: Self.styleTag + "</head>")
        } else {
            out = "<!DOCTYPE html><html><head><meta charset=\"utf-8\">" + Self.styleTag
                + "</head><body>" + out
        }
        let script = Self.scriptTag(headingLines: headingLines)
        if let range = out.range(of: "</body>") {
            out.replaceSubrange(range, with: script + "</body>")
        } else {
            out += script + "</body></html>"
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
    /// 配色取自加州海岸主题：浅色台面粉白 #F5F5F7、深色台面 #1E1E1E、链接系统蓝。
    private static let styleTag = """
    <style>
      :root { color-scheme: light dark; }
      html, body { margin: 0; padding: 0; }
      body {
        background: #f5f5f7;
        font-family: "Libertinus Serif", "New York", Georgia, serif;
        font-size: 15px;
        line-height: 1.55;
      }
      a { color: #007AFF; text-decoration: none; }
      a:hover { text-decoration: underline; }
      body > * { max-width: 780px; margin-left: auto; margin-right: auto; }
      body {
        padding: 32px 24px 64px;
      }
      @media (prefers-color-scheme: dark) {
        body { background: #1e1e1e; }
        a { color: #0A84FF; }
      }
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

    /// 滚动同步脚本：比例映射 + 标题锚点行级映射（双向）。
    private static func scriptTag(headingLines: [Int]) -> String {
        let linesJSON = headingLines.map(String.init).joined(separator: ",")
        return """
        <script>
          (function () {
            var headingLines = [\(linesJSON)];
            var anchors = null; // [{line, y}] 按文档顺序

            function maxScroll() {
              return Math.max(1, document.documentElement.scrollHeight - window.innerHeight);
            }

            function setupAnchors() {
              var els = document.querySelectorAll('h1,h2,h3,h4,h5,h6');
              anchors = [];
              var n = Math.min(els.length, headingLines.length);
              for (var i = 0; i < n; i++) {
                var rect = els[i].getBoundingClientRect();
                anchors.push({ line: headingLines[i], y: rect.top + window.scrollY });
              }
            }

            // 行号 → 页面 Y（锚点间线性插值）
            function yForLine(line) {
              if (!anchors || anchors.length === 0) return null;
              if (line <= anchors[0].line) return anchors[0].y;
              for (var i = 1; i < anchors.length; i++) {
                var a = anchors[i - 1], b = anchors[i];
                if (line <= b.line) {
                  var frac = (line - a.line) / Math.max(1, b.line - a.line);
                  return a.y + frac * (b.y - a.y);
                }
              }
              return anchors[anchors.length - 1].y;
            }

            // 页面 Y → 行号（锚点间线性插值）
            function lineForY(y) {
              if (!anchors || anchors.length === 0) return null;
              if (y <= anchors[0].y) return anchors[0].line;
              for (var i = 1; i < anchors.length; i++) {
                var a = anchors[i - 1], b = anchors[i];
                if (y <= b.y) {
                  var frac = (y - a.y) / Math.max(1, b.y - a.y);
                  return Math.round(a.line + frac * (b.line - a.line));
                }
              }
              return anchors[anchors.length - 1].line;
            }

            window.stypstScrollTo = function (ratio) {
              window.scrollTo(0, Math.max(0, Math.min(1, ratio)) * maxScroll());
            };
            window.stypstScrollToLine = function (line) {
              var y = yForLine(line);
              if (y === null) { window.stypstScrollTo(0); return; }
              window.scrollTo(0, Math.max(0, y - 8));
            };

            var lastSent = 0;
            window.addEventListener('scroll', function () {
              var now = Date.now();
              if (now - lastSent < 80) return;
              lastSent = now;
              if (!window.webkit || !window.webkit.messageHandlers || !window.webkit.messageHandlers.stypst) return;
              window.webkit.messageHandlers.stypst.postMessage({
                type: 'scroll',
                ratio: window.scrollY / maxScroll(),
                line: lineForY(window.scrollY)
              });
            }, { passive: true });

            if (document.readyState === 'loading') {
              document.addEventListener('DOMContentLoaded', setupAnchors);
            } else {
              setupAnchors();
            }
          })();
        </script>
        """
    }
}
