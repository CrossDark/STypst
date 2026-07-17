import SwiftUI

/// Right-hand preview pane: Typst (WKWebView + typst.ts) or Markdown (native NSTextView).
struct PreviewView: View {
    @ObservedObject var workspace: WorkspaceState

    var body: some View {
        VStack(spacing: 0) {
            switch workspace.language {
            case .markdown:
                MarkdownPreviewView(workspace: workspace)
            case .typst:
                TypstPreviewView(workspace: workspace)
            case .plain:
                ContentUnavailableView(
                    "无预览",
                    systemImage: "doc.text",
                    description: Text("打开 .typ 或 .md 文件即可查看实时预览。")
                )
            }
            if workspace.language == .typst && !workspace.diagnostics.isEmpty {
                Divider()
                diagnosticsList
            }
        }
    }

    private var diagnosticsList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                ForEach(workspace.diagnostics) { diagnostic in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: diagnostic.severity == "error" ? "xmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(diagnostic.severity == "error" ? .red : .yellow)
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
        .background(.bar)
    }
}
