import AppKit
import SwiftUI

/// 主题 + 玻璃背景相关的 SwiftUI 适配层。
///
/// 颜色定义全部在 ``Theme`` / ``ThemePalette`` 里；本文件只负责：
/// 1. 通过 `@Environment(\.appTheme)` 暴露当前调色板；
/// 2. 在宿主窗口背景上画主题色（``WindowBackgroundAccessor``）；
/// 3. macOS 26+ 液态玻璃背景（``GlassBackground``）。
///
/// 历史背景：本枚举原本持有所有色值（"加州海岸"硬编码），重构后变成
/// 兼容层，新代码请直接用 `theme.xxx` / `Color(nsColor: theme.xxx)`。

// MARK: - SwiftUI Environment 集成

private struct AppThemeEnvironmentKey: EnvironmentKey {
    /// fallback：理论上永远不会被使用（STypstApp 总是注入），
    /// 但提供一个默认的"加州海岸"避免在预览/单元测试中读到空值。
    static let defaultValue: ThemePalette = ThemePresets.californiaCoast
}

extension EnvironmentValues {
    /// 当前调色板。所有读主题色的视图都通过 `@Environment(\.appTheme)` 获取，
    /// 主题变更时 ``STypstApp`` 注入新值，SwiftUI 自动重渲染订阅方视图。
    var appTheme: ThemePalette {
        get { self[AppThemeEnvironmentKey.self] }
        set { self[AppThemeEnvironmentKey.self] = newValue }
    }
}

// MARK: - Color 便捷桥接

extension ThemePalette {
    var backgroundColor: Color { Color(nsColor: background) }
    /// 面板/侧栏/状态栏底色，比 background 略浮起，让 chrome 不与编辑区糊在一起。
    var surfaceColor: Color { Color(nsColor: surface) }
    /// 弹窗 / popover / 嵌套面板底色，比 surface 再浮一级。
    var elevatedSurfaceColor: Color { Color(nsColor: elevatedSurface) }
    /// 面板头底色（比 surface 再略深/略浅）。
    var panelHeaderColor: Color { Color(nsColor: panelHeader) }
    var borderColor: Color { Color(nsColor: border) }
    var dividerColor: Color { Color(nsColor: divider) }
    var shadowColor: Color { Color(nsColor: shadow) }
    var textColor: Color { Color(nsColor: text) }
    var mutedColor: Color { Color(nsColor: mutedText) }
    var accentColor: Color { Color(nsColor: accent) }
    var errorColor: Color { Color(nsColor: error) }
    var warningColor: Color { Color(nsColor: warning) }
    var infoColor: Color { Color(nsColor: info) }
    var successColor: Color { Color(nsColor: success) }
    var caretColor: Color { Color(nsColor: caret) }
    var findHighlightColor: Color { Color(nsColor: findHighlight) }
    var codeBackgroundColor: Color { Color(nsColor: codeBackground) }
    var badgeAccentBackgroundColor: Color { Color(nsColor: badgeAccentBackground) }
    var badgeAccentTextColor: Color { Color(nsColor: badgeAccentText) }
    var badgeNeutralBackgroundColor: Color { Color(nsColor: badgeNeutralBackground) }
    var badgeNeutralTextColor: Color { Color(nsColor: badgeNeutralText) }
}

// MARK: - 液态玻璃背景（TabBarView 等用）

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

// MARK: - 窗口背景

/// 把宿主窗口背景刷成主题色，并跟随外观切换。
/// 挂在 SwiftUI 背景层即可：`.background(WindowBackgroundAccessor(palette:))`。
struct WindowBackgroundAccessor: NSViewRepresentable {
    let palette: ThemePalette

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        Task { @MainActor in
            Self.apply(palette: palette, to: view.window)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        Task { @MainActor in
            Self.apply(palette: palette, to: nsView.window)
        }
    }

    @MainActor
    private static func apply(palette: ThemePalette, to window: NSWindow?) {
        guard let window, window.backgroundColor != palette.background else { return }
        window.backgroundColor = palette.background
    }
}
