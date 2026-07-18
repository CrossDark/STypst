import SwiftUI

/// CodeEdit-style main window: navigator | (tab bar + editor+preview) | git, plus status bar.
/// 每个打开的文档（标签页）持有独立的编辑器与预览实例（ZStack 保活切换），
/// 各自的滚动位置、撤销栈、语法高亮状态互不影响。
struct MainWindowView: View {
    @EnvironmentObject var workspace: WorkspaceState
    @Environment(\.appTheme) private var theme
    /// 同步滚动开关（设置页可调）；变化时同步到所有文档的协调器。
    @AppStorage("syncScrollEnabled") private var syncScrollEnabled = true

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                if !workspace.isSingleFileMode && workspace.showNavigator {
                    NavigatorView(workspace: workspace)
                        .frame(minWidth: 180, idealWidth: 220, maxWidth: 280)
                    Divider()
                }
                VStack(spacing: 0) {
                    TabBarView(workspace: workspace)
                    Divider()
                    if workspace.shouldShowWelcome {
                        WelcomeView()
                    } else {
                        HSplitView {
                            documentStack { doc in
                                EditorView(doc: doc)
                            }
                            .frame(minWidth: 320)
                            if workspace.showPreview {
                                documentStack { doc in
                                    PreviewView(workspace: workspace, doc: doc)
                                }
                                .frame(minWidth: 260)
                            }
                        }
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
        .onAppear { workspace.syncScrollEnabled = syncScrollEnabled }
        .onChange(of: syncScrollEnabled) { _, newValue in
            workspace.syncScrollEnabled = newValue
        }
        .background(WindowBackgroundAccessor(palette: theme)) // 当前主题窗口底色（浅/深色变体）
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

    /// 每个文档一个内容实例，仅显示选中的（其余保活但不可见、不可交互）。
    @ViewBuilder
    private func documentStack<Content: View>(
        @ViewBuilder content: @escaping (DocumentState) -> Content
    ) -> some View {
        ZStack {
            ForEach(workspace.documents) { doc in
                let isSelected = doc.id == workspace.selectedDocumentID
                content(doc)
                    .opacity(isSelected ? 1 : 0)
                    .allowsHitTesting(isSelected)
            }
        }
    }
}
