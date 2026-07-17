import SwiftUI

/// CodeEdit-style three-column main window: navigator | editor+preview | git, plus status bar.
struct MainWindowView: View {
    @EnvironmentObject var workspace: WorkspaceState
    /// 同步滚动开关（设置页可调）；变化时同步到协调器。
    @AppStorage("syncScrollEnabled") private var syncScrollEnabled = true

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                if !workspace.isSingleFileMode && workspace.showNavigator {
                    NavigatorView(workspace: workspace)
                        .frame(minWidth: 180, idealWidth: 220, maxWidth: 280)
                    Divider()
                }
                HSplitView {
                    EditorView(workspace: workspace)
                        .frame(minWidth: 320)
                    if workspace.showPreview {
                        PreviewView(workspace: workspace)
                            .frame(minWidth: 260)
                    }
                }
                if !workspace.isSingleFileMode && workspace.showGitPanel {
                    Divider()
                    GitPanelView(workspace: workspace)
                        .frame(minWidth: 200, idealWidth: 260, maxWidth: 320)
                }
            }
            Divider()
            StatusBarView(workspace: workspace)
                .frame(height: 22)
        }
        .onAppear { workspace.syncScroll.isEnabled = syncScrollEnabled }
        .onChange(of: syncScrollEnabled) { _, newValue in
            workspace.syncScroll.isEnabled = newValue
        }
        .background(WindowBackgroundAccessor()) // 加州海岸窗口底色（浅白/深 #1E1E1E）
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                if !workspace.isSingleFileMode {
                    Button {
                        workspace.showNavigator.toggle()
                    } label: {
                        Image(systemName: "sidebar.left")
                    }
                    .help("显示/隐藏文件导航")
                }
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    workspace.showPreview.toggle()
                } label: {
                    Image(systemName: workspace.showPreview ? "rectangle.split.2x1.fill" : "rectangle.split.2x1")
                }
                .help("显示/隐藏预览")
                if !workspace.isSingleFileMode {
                    Button {
                        workspace.showGitPanel.toggle()
                    } label: {
                        Image(systemName: "sidebar.right")
                    }
                    .help("显示/隐藏 Git 面板")
                }
            }
        }
    }
}
