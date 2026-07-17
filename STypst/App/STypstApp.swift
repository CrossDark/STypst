import SwiftUI

/// Application entry point. Single-window CodeEdit-style editor for Typst & Markdown.
@main
struct STypstApp: App {
    @StateObject private var workspace = WorkspaceState()

    var body: some Scene {
        WindowGroup {
            MainWindowView()
                .environmentObject(workspace)
                .frame(minWidth: 800, minHeight: 520)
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
                Divider()
                Button("存储") { workspace.saveFile() }
                    .keyboardShortcut("s", modifiers: .command)
            }
        }
    }
}
