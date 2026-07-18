import SwiftUI

/// 左侧边栏：工作区文件夹树（CodeEdit 导航器风格）。
struct NavigatorView: View {
    @ObservedObject var workspace: WorkspaceState
    @ObservedObject var fileTree: FileTreeModel
    @Environment(\.appTheme) private var theme

    /// List 选中项（值为节点的 url.path）。用 selection 驱动打开文件，
    /// 比在 List/OutlineGroup 行上使用 onTapGesture 可靠（行点击会被 List 的选择机制吞掉）。
    @State private var selectedPath: String?

    init(workspace: WorkspaceState) {
        self.workspace = workspace
        self.fileTree = workspace.fileTree
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(workspace.folderURL?.lastPathComponent ?? "未打开文件夹")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Button {
                    fileTree.refresh(root: workspace.folderURL)
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11))
                }
                .buttonStyle(.borderless)
                .help("刷新")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)

            Divider()

            if workspace.folderURL == nil {
                Spacer()
                Button("打开文件夹…") { workspace.openFolderPanel() }
                    .padding(.bottom, 12)
            } else {
                List(selection: $selectedPath) {
                    OutlineGroup(fileTree.roots, children: \.children) { node in
                        Label(node.name, systemImage: node.iconName)
                            .font(.system(size: 12))
                            .lineLimit(1)
                            .tag(node.id)
                    }
                }
                .listStyle(.sidebar)
                .onChange(of: selectedPath) { _, newPath in
                    guard let newPath else { return }
                    openIfFile(atPath: newPath)
                }
            }
        }
        .background(theme.surfaceColor) // 与编辑区同一色族，告别玻璃材质断层
    }

    /// 选中变化时打开可编辑的文本文件（目录与不可编辑类型忽略）。
    private func openIfFile(atPath path: String) {
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: path, isDirectory: &isDir)
        guard !isDir.boolValue else { return }
        let url = URL(fileURLWithPath: path)
        let node = FileNode(url: url, name: url.lastPathComponent, isDirectory: false, children: nil)
        guard node.isOpenable else { return }
        workspace.open(url: url)
    }
}
