import SwiftUI

/// Bottom status bar (~22 pt), CodeEdit style: branch/diagnostics left, cursor/language/path right.
/// 显示当前选中标签页（文档）的状态。
struct StatusBarView: View {
    @ObservedObject var workspace: WorkspaceState

    var body: some View {
        StatusBarContent(workspace: workspace, doc: workspace.currentDocument)
    }
}

private struct StatusBarContent: View {
    @ObservedObject var workspace: WorkspaceState
    @ObservedObject var doc: DocumentState
    @ObservedObject var git: GitService
    @Environment(\.appTheme) private var theme

    init(workspace: WorkspaceState, doc: DocumentState) {
        self.workspace = workspace
        self.doc = doc
        self.git = workspace.git
    }

    var body: some View {
        HStack(spacing: 10) {
            if git.isRepository {
                Label(git.branch, systemImage: "arrow.triangle.branch")
            }
            if doc.errorCount > 0 {
                Label("\(doc.errorCount)", systemImage: "xmark.circle.fill")
                    .foregroundStyle(theme.errorColor)
            } else if !doc.diagnostics.isEmpty {
                Label("\(doc.diagnostics.count)", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(theme.warningColor)
            }
            if doc.isDirty {
                Circle()
                    .fill(.secondary)
                    .frame(width: 6, height: 6)
                    .help("有未存储的更改")
            }
            Spacer()
            Text("行 \(doc.cursorLine)，列 \(doc.cursorColumn)")
            Divider().frame(height: 12)
            Text(doc.language.displayName)
            if let path = doc.fileURL?.path {
                Divider().frame(height: 12)
                Text(path)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: 320, alignment: .trailing)
            }
        }
        .font(.system(size: 11, design: .monospaced))
        .padding(.horizontal, 10)
        .background(GlassBackground()) // 液态玻璃状态栏
    }
}
