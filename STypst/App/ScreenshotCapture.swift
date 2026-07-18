import AppKit
import SwiftUI

/// 自动化截图工具：app 启动时若 STYPST_CAPTURE=1，渲染 4 主题 × 2 外观的主窗口
/// 到 /tmp/stypst-shots/，然后退出。
///
/// 用法（用户手动跑）：
///   1. `killall STypst 2>/dev/null; open /Applications/STypst.app`
///      （先让 app 正常启动一次，让 CoreData/UserDefaults 初始化）
///   2. `STYPST_CAPTURE=1 open /Applications/STypst.app`
///
/// 注意：截图渲染用 ImageRenderer，不需要屏幕录制权限；WKWebView 在
/// headless 渲染下可能输出空白，但主窗口外壳（侧栏/标签栏/状态栏/
/// 编辑器/主题色）会正常显示。
@MainActor
enum ScreenshotCapture {
    static let outputDir = "/tmp/stypst-shots"
    static let envVar = "STYPST_CAPTURE"

    /// 由 STypstApp 启动时调用；返回 true 表示当前是 capture 模式。
    static var isEnabled: Bool {
        ProcessInfo.processInfo.environment[envVar] == "1"
    }

    /// 在主窗口出现后调用，遍历 4 主题 + 2 外观，截图保存。
    static func run(workspace: WorkspaceState, themeManager: ThemeManager) async {
        try? FileManager.default.createDirectory(
            atPath: outputDir, withIntermediateDirectories: true
        )

        // 加载示例文档（demo.typ），让编辑器有内容可截
        let sampleURL = URL(fileURLWithPath: "/Volumes/TiPro7000/Projects.localized/Swift/STypst/Samples/demo.typ")
        if let content = try? String(contentsOf: sampleURL, encoding: .utf8) {
            workspace.open(url: sampleURL)
            workspace.currentDocument.text = content
        }

        let themes: [(id: AppThemeID, name: String)] = [
            (.californiaCoast, "加州海岸"),
            (.twilightForest,  "暮色森林"),
            (.sakuraBlossom,   "樱粉物语"),
            (.midnightInk,     "墨夜深蓝"),
        ]
        let appearances: [(dark: Bool, label: String)] = [
            (false, "light"),
            (true,  "dark"),
        ]

        for appearance in appearances {
            setAppearance(dark: appearance.dark)
            // 关键：同时设 NSApp.appearance，否则 NSColor 的 dynamic provider
            // 在 offscreen 渲染时可能拿到错误的 appearance
            NSApp.appearance = NSAppearance(named: appearance.dark ? .darkAqua : .aqua)
            try? await Task.sleep(for: .milliseconds(800))
            for theme in themes {
                themeManager.themeID = theme.id
                try? await Task.sleep(for: .milliseconds(800))
                let filename = "editor-\(theme.id.rawValue)-\(appearance.label).png"
                captureMainWindow(to: "\(outputDir)/\(filename)", label: "\(appearance.label)/\(theme.name)")
                try? await Task.sleep(for: .milliseconds(300))
            }
        }

        // 欢迎页
        setAppearance(dark: false)
        NSApp.appearance = NSAppearance(named: .aqua)
        themeManager.themeID = .californiaCoast
        // 关闭示例文档，触发欢迎页
        for doc in workspace.documents {
            doc.isDirty = false
            doc.text = ""
            doc.fileURL = nil
        }
        try? await Task.sleep(for: .milliseconds(800))
        captureMainWindow(to: "\(outputDir)/welcome.png", label: "欢迎页")

        NSLog("STYPST_CAPTURE done. Output: \(outputDir)")
    }

    private static func setAppearance(dark: Bool) {
        let script = dark
            ? "tell application \"System Events\" to tell appearance preferences to set dark mode to true"
            : "tell application \"System Events\" to tell appearance preferences to set dark mode to false"
        let task = Process()
        task.launchPath = "/usr/bin/osascript"
        task.arguments = ["-e", script]
        try? task.run()
        task.waitUntilExit()
    }

    private static func captureMainWindow(to path: String, label: String) {
        // 找主窗口，渲染其 contentView 到 NSImage
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.title == "STypst" })
              ?? NSApp.windows.first(where: { $0.isVisible }) else {
            NSLog("STYPST_CAPTURE: no window to capture for \(label)")
            return
        }
        guard let contentView = window.contentView else {
            NSLog("STYPST_CAPTURE: window has no contentView")
            return
        }
        // 用 ImageRenderer 渲染 SwiftUI 内容不可行（contentView 是 NSHostingView），
        // 改用 bitmapImageRepForCachingDisplay 直接对 NSView 做位图抓取
        let bounds = contentView.bounds
        guard let rep = contentView.bitmapImageRepForCachingDisplay(in: bounds) else {
            NSLog("STYPST_CAPTURE: failed to create bitmap rep")
            return
        }
        rep.size = bounds.size
        contentView.cacheDisplay(in: bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else {
            NSLog("STYPST_CAPTURE: failed to encode PNG")
            return
        }
        do {
            try png.write(to: URL(fileURLWithPath: path))
            NSLog("STYPST_CAPTURE: \(label) → \(path)")
        } catch {
            NSLog("STYPST_CAPTURE: write failed for \(path): \(error)")
        }
    }
}
