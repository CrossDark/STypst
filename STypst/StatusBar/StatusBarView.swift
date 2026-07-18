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
                    .frame(maxWidth: 280, alignment: .trailing)
            }
            // DEBUG: 显示当前 dylib build 时间,方便确认跑的是新代码
            Divider().frame(height: 12)
            Text("build \(Self.buildTag)")
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(.tertiary)
                .help("当前 STypst.app 的 dylib build 时间(精确到分钟)。如果落后于 git HEAD 说明 dylib 没重载")
        }
        .font(.system(size: 11, design: .monospaced))
        .padding(.horizontal, 10)
        .background(theme.surfaceColor)
    }

    /// build 时静态算好 — 每次 build dylib 时这个值会变,
    /// 用户看时间戳就能判断自己跑的是不是最新 dylib
    /// 读 dylib 的 file modification time(每次 build 会变)
    private static let buildTag: String = {
        let main = Bundle.main.executableURL?.path ?? ""
        let dylib = (main as NSString).deletingLastPathComponent + "/STypst.debug.dylib"
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: dylib),
              let mtime = attrs[.modificationDate] as? Date else {
            return "?"
        }
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return f.string(from: mtime)
    }()
}
