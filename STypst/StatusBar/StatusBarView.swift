import SwiftUI

/// Bottom status bar (~22 pt), CodeEdit style: branch/diagnostics left, cursor/language/path right.
struct StatusBarView: View {
    @ObservedObject var workspace: WorkspaceState
    @ObservedObject var git: GitService

    init(workspace: WorkspaceState) {
        self.workspace = workspace
        self.git = workspace.git
    }

    var body: some View {
        HStack(spacing: 10) {
            if git.isRepository {
                Label(git.branch, systemImage: "arrow.triangle.branch")
            }
            if workspace.errorCount > 0 {
                Label("\(workspace.errorCount)", systemImage: "xmark.circle.fill")
                    .foregroundStyle(Color(nsColor: AppTheme.errorNS))
            } else if !workspace.diagnostics.isEmpty {
                Label("\(workspace.diagnostics.count)", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Color(nsColor: AppTheme.warningNS))
            }
            if workspace.isDirty {
                Circle()
                    .fill(.secondary)
                    .frame(width: 6, height: 6)
                    .help("有未存储的更改")
            }
            Spacer()
            Text("行 \(workspace.cursorLine)，列 \(workspace.cursorColumn)")
            Divider().frame(height: 12)
            Text(workspace.language.displayName)
            if let path = workspace.fileURL?.path {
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
