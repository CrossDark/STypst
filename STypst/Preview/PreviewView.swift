import SwiftUI

/// Right-hand preview pane: Typst (WKWebView + Rust typst) or Markdown (native NSTextView).
/// 绑定单个文档；每个标签页持有自己的预览实例。
struct PreviewView: View {
    @ObservedObject var workspace: WorkspaceState
    @ObservedObject var doc: DocumentState
    @Environment(\.appTheme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            switch doc.language {
            case .markdown:
                MarkdownPreviewView(doc: doc)
            case .typst:
                TypstPreviewView(workspace: workspace, doc: doc)
            case .wikidot:
                // FTML 没有内嵌渲染器，提示用户用 Wikidot 网站或第三方工具
                ContentUnavailableView(
                    "FTML 无内嵌预览",
                    systemImage: "globe",
                    description: Text("Wikidot/FTML 目前没有内嵌渲染器。\n可用本工具编辑；用 Wikidot 站点预览。")
                )
            case .plain:
                ContentUnavailableView(
                    "无预览",
                    systemImage: "doc.text",
                    description: Text("打开 .typ 或 .md 文件即可查看实时预览。")
                )
            }
            if doc.language == .typst && !doc.diagnostics.isEmpty {
                Divider()
                diagnosticsList
            }
        }
    }

    private var diagnosticsList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                ForEach(doc.diagnostics) { diagnostic in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: diagnostic.severity == "error" ? "xmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(diagnostic.severity == "error" ? theme.errorColor : theme.warningColor)
                        if diagnostic.line > 0 {
                            Text("\(diagnostic.line):\(diagnostic.column)")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        Text(diagnostic.message)
                            .font(.system(size: 11))
                            .lineLimit(2)
                    }
                    .padding(.horizontal, 8)
                }
            }
            .padding(.vertical, 6)
        }
        .frame(height: 96)
        .background(theme.surfaceColor)
    }
}
