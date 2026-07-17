import AppKit
import SwiftUI

/// 「加州海岸」主题（Obsidian California Coast）—— 即 Apple 系统色板：
/// 浅色 #FFFFFF / 深色 #1E1E1E 背景，系统蓝强调色，语法色取自 system 系列。
/// 搭配 macOS 26 液态玻璃（NSGlassEffectView，低版本回退 NSVisualEffectView）。
enum AppTheme {
    /// 动态颜色：依据当前外观返回浅色/深色变体。
    private static func dynamic(_ light: NSColor, _ dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        }
    }

    // MARK: - 基础色

    /// 窗口/编辑器背景：浅 #FFFFFF，深 #1E1E1E
    static let backgroundNS = dynamic(.white, NSColor(srgbRed: 30 / 255, green: 30 / 255, blue: 30 / 255, alpha: 1))
    static var background: Color { Color(nsColor: backgroundNS) }

    /// 正文：浅 #1A1A1A，深 #CCCCCC
    static let textNS = dynamic(NSColor(white: 0.1, alpha: 1),
                                NSColor(srgbRed: 204 / 255, green: 204 / 255, blue: 204 / 255, alpha: 1))

    /// 次级文字（前景 55%）：注释、弱提示
    static let mutedTextNS = dynamic(NSColor(white: 0, alpha: 0.55),
                                     NSColor(srgbRed: 204 / 255, green: 204 / 255, blue: 204 / 255, alpha: 0.55))

    /// 当前行行高亮（前景 5%）
    static let lineHighlightNS = dynamic(NSColor(white: 0, alpha: 0.05),
                                         NSColor(srgbRed: 204 / 255, green: 204 / 255, blue: 204 / 255, alpha: 0.05))

    /// 不可见字符（前景 25%）
    static let invisiblesNS = dynamic(NSColor(white: 0, alpha: 0.25),
                                      NSColor(srgbRed: 204 / 255, green: 204 / 255, blue: 204 / 255, alpha: 0.25))

    /// 强调色（加州海岸 = 系统蓝 #007AFF / #0A84FF）
    static let accentNS = NSColor.systemBlue
    static var accent: Color { Color(nsColor: accentNS) }

    /// 选中区：强调蓝 25%（主题定义 selection 为前景 8%，编辑器取更醒目的蓝调）
    static let selectionNS = NSColor.systemBlue.withAlphaComponent(0.25)

    // MARK: - 语法色（Apple system 色板）

    static let keywordNS = NSColor.systemBlue
    static let commandNS = NSColor.systemTeal
    static let typeNS = NSColor.systemIndigo
    static let attributeNS = NSColor.systemPurple
    static let valueNS = NSColor.systemOrange
    static let numberNS = NSColor.systemGreen
    static let stringNS = NSColor.systemRed

    static let errorNS = NSColor.systemRed
    static let warningNS = NSColor.systemOrange

    /// 预览页超链接蓝（CSS 用）：浅 #007AFF，深 #0A84FF
    static var linkCSS: String { "#007AFF" }
    static var linkCSSDark: String { "#0A84FF" }
}

/// 液态玻璃背景：macOS 26+ 使用 NSGlassEffectView，
/// 低版本回退 NSVisualEffectView（behindWindow 混合）。
struct GlassBackground: NSViewRepresentable {
    var cornerRadius: CGFloat = 0

    func makeNSView(context: Context) -> NSView {
        if #available(macOS 26.0, *) {
            let view = NSGlassEffectView()
            view.cornerRadius = cornerRadius
            return view
        }
        let view = NSVisualEffectView()
        view.material = .underWindowBackground
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if #available(macOS 26.0, *), let glass = nsView as? NSGlassEffectView {
            glass.cornerRadius = cornerRadius
        }
    }
}

/// 把宿主窗口背景刷成主题色（浅 #FFFFFF / 深 #1E1E1E），并跟随外观切换。
/// 挂在 SwiftUI 背景层即可：`.background(WindowBackgroundAccessor())`。
struct WindowBackgroundAccessor: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        Task { @MainActor in
            Self.apply(to: view.window)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        Task { @MainActor in
            Self.apply(to: nsView.window)
        }
    }

    @MainActor
    private static func apply(to window: NSWindow?) {
        guard let window, window.backgroundColor != AppTheme.backgroundNS else { return }
        window.backgroundColor = AppTheme.backgroundNS
    }
}
