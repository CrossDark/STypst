import SwiftUI

/// 应用入口：单窗口 CodeEdit 风格的 Typst & Markdown 编辑器。
@main
struct STypstApp: App {
    @StateObject private var workspace = WorkspaceState()
    @StateObject private var themeManager = ThemeManager()

    init() {
        // 启动时探测 typst 位置 + 读 UserDefaults 决定 backend
        TypstCompiler.detect()
    }

    var body: some Scene {
        WindowGroup {
            MainWindowView()
                .environmentObject(workspace)
                .environmentObject(themeManager)
                .environment(\.appTheme, themeManager.palette)
                .frame(minWidth: 800, minHeight: 520)
                // 强调色跟随当前主题
                .tint(Color(nsColor: themeManager.palette.accent))
                .onAppear {
                    // 截图模式：STYPST_CAPTURE=1 时遍历 4 主题 + 2 外观渲染主窗口后退出
                    if ScreenshotCapture.isEnabled {
                        Task { @MainActor in
                            try? await Task.sleep(for: .seconds(2))
                            await ScreenshotCapture.run(workspace: workspace, themeManager: themeManager)
                            NSApp.terminate(nil)
                        }
                    }
                }
        }
        .windowStyle(.hiddenTitleBar)
        .windowToolbarStyle(.unified)
        .defaultSize(width: 1280, height: 820)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("新建文件") { workspace.newFile() }
                    .keyboardShortcut("n", modifiers: .command)
                Button("打开文件…") { workspace.openFilePanel() }
                    .keyboardShortcut("o", modifiers: .command)
                Button("打开文件夹…") { workspace.openFolderPanel() }
                    .keyboardShortcut("o", modifiers: [.command, .shift])
                Menu("打开最近") {
                    if workspace.recents.items.isEmpty {
                        Text("没有最近文件")
                    } else {
                        ForEach(workspace.recents.items) { item in
                            Button {
                                workspace.openRecent(item)
                            } label: {
                                Text(item.displayName)
                            }
                            .disabled(!item.exists)
                        }
                        Divider()
                        Button("清除最近") {
                            workspace.recents.clear()
                        }
                    }
                }
                Divider()
                Button("存储") { workspace.saveFile() }
                    .keyboardShortcut("s", modifiers: .command)
                Divider()
                Button("关闭标签页") { workspace.close(workspace.currentDocument) }
                    .keyboardShortcut("w", modifiers: .command)
            }
        }

        // 设置场景：自动获得 ⌘, 快捷键与"设置…"菜单项。
        Settings {
            SettingsView()
                .environmentObject(themeManager)
        }
    }
}
