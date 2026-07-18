import AppKit

/// 主题枚举：设置页可选项。rawValue 即 UserDefaults 持久化键值，
/// 不要随便改，改了等于清空用户已选主题。
enum AppThemeID: String, CaseIterable, Identifiable, Codable {
    case californiaCoast   // 加州海岸（原默认：浅白/深灰 + 系统蓝）
    case twilightForest    // 暮色森林（米/墨绿 + 琥珀）
    case sakuraBlossom     // 樱粉物语（樱白/暗樱 + 玫红）
    case midnightInk       // 墨夜深蓝（雾白/深空 + 电光蓝）

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .californiaCoast: return "加州海岸"
        case .twilightForest:  return "暮色森林"
        case .sakuraBlossom:   return "樱粉物语"
        case .midnightInk:     return "墨夜深蓝"
        }
    }

    /// 一句话副标题，在 Picker 行尾展示。
    var subtitle: String {
        switch self {
        case .californiaCoast: return "浅白 / 深灰 · 系统蓝"
        case .twilightForest:  return "米色 / 墨绿 · 琥珀"
        case .sakuraBlossom:   return "樱白 / 暗樱 · 玫红"
        case .midnightInk:     return "雾白 / 深空 · 电光蓝"
        }
    }
}

/// 调色板：所有颜色以 NSColor 表达（动态浅/深色由 dynamic 工厂处理），
/// 编辑器高亮、SwiftUI 视图、状态栏、预览 CSS 都从这里取值。
struct ThemePalette {
    let background: NSColor
    let text: NSColor
    let mutedText: NSColor
    let lineHighlight: NSColor
    let invisibles: NSColor
    let accent: NSColor
    let selection: NSColor

    // 语法色
    let keyword: NSColor
    let command: NSColor
    let type: NSColor
    let attribute: NSColor
    let value: NSColor
    let number: NSColor
    let string: NSColor
    let comment: NSColor

    // 状态色
    let error: NSColor
    let warning: NSColor

    // 预览页超链接（CSS 颜色字符串）
    let linkCSS: String
    let linkCSSDark: String
}

/// 4 个预置调色板。所有动态浅/深色在取值时才求值，
/// 因此外观切换瞬间即可反映在编辑器 / 视图上。
enum ThemePresets {
    /// 依据当前外观返回浅/深变体。appearance 参数来自 NSColor 系统，
    /// bestMatch 在 .darkAqua 时返回深色变体。
    private static func dynamic(_ light: NSColor, _ dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        }
    }

    // MARK: - 加州海岸（原默认）
    static let californiaCoast = ThemePalette(
        background: dynamic(.white,
                            NSColor(srgbRed: 30 / 255, green: 30 / 255, blue: 30 / 255, alpha: 1)),
        text: dynamic(NSColor(white: 0.1, alpha: 1),
                      NSColor(srgbRed: 204 / 255, green: 204 / 255, blue: 204 / 255, alpha: 1)),
        mutedText: dynamic(NSColor(white: 0, alpha: 0.55),
                           NSColor(srgbRed: 204 / 255, green: 204 / 255, blue: 204 / 255, alpha: 0.55)),
        lineHighlight: dynamic(NSColor(white: 0, alpha: 0.05),
                               NSColor(srgbRed: 204 / 255, green: 204 / 255, blue: 204 / 255, alpha: 0.05)),
        invisibles: dynamic(NSColor(white: 0, alpha: 0.25),
                            NSColor(srgbRed: 204 / 255, green: 204 / 255, blue: 204 / 255, alpha: 0.25)),
        accent: .systemBlue,
        selection: NSColor.systemBlue.withAlphaComponent(0.25),
        keyword: .systemBlue,
        command: .systemTeal,
        type: .systemIndigo,
        attribute: .systemPurple,
        value: .systemOrange,
        number: .systemGreen,
        string: .systemRed,
        comment: dynamic(NSColor(white: 0, alpha: 0.55),
                         NSColor(srgbRed: 204 / 255, green: 204 / 255, blue: 204 / 255, alpha: 0.55)),
        error: .systemRed,
        warning: .systemOrange,
        linkCSS: "#007AFF",
        linkCSSDark: "#0A84FF"
    )

    // MARK: - 暮色森林
    static let twilightForest = ThemePalette(
        background: dynamic(
            NSColor(srgbRed: 245 / 255, green: 240 / 255, blue: 225 / 255, alpha: 1), // 米色
            NSColor(srgbRed: 22 / 255, green: 33 / 255, blue: 28 / 255, alpha: 1)     // 墨绿
        ),
        text: dynamic(
            NSColor(srgbRed: 38 / 255, green: 50 / 255, blue: 40 / 255, alpha: 1),
            NSColor(srgbRed: 220 / 255, green: 215 / 255, blue: 195 / 255, alpha: 1)
        ),
        mutedText: dynamic(
            NSColor(srgbRed: 38 / 255, green: 50 / 255, blue: 40 / 255, alpha: 0.6),
            NSColor(srgbRed: 220 / 255, green: 215 / 255, blue: 195 / 255, alpha: 0.6)
        ),
        lineHighlight: dynamic(
            NSColor(white: 0, alpha: 0.04),
            NSColor(srgbRed: 220 / 255, green: 215 / 255, blue: 195 / 255, alpha: 0.04)
        ),
        invisibles: dynamic(
            NSColor(white: 0, alpha: 0.2),
            NSColor(srgbRed: 220 / 255, green: 215 / 255, blue: 195 / 255, alpha: 0.2)
        ),
        accent: NSColor(srgbRed: 200 / 255, green: 120 / 255, blue: 30 / 255, alpha: 1), // 琥珀
        selection: NSColor(srgbRed: 200 / 255, green: 120 / 255, blue: 30 / 255, alpha: 0.25),
        keyword: NSColor(srgbRed: 70 / 255, green: 110 / 255, blue: 50 / 255, alpha: 1),   // 苔色
        command: NSColor(srgbRed: 110 / 255, green: 140 / 255, blue: 80 / 255, alpha: 1),  // 草绿
        type: NSColor(srgbRed: 100 / 255, green: 70 / 255, blue: 30 / 255, alpha: 1),      // 棕
        attribute: NSColor(srgbRed: 150 / 255, green: 100 / 255, blue: 50 / 255, alpha: 1),// 赭石
        value: NSColor(srgbRed: 180 / 255, green: 60 / 255, blue: 30 / 255, alpha: 1),     // 砖红
        number: NSColor(srgbRed: 50 / 255, green: 90 / 255, blue: 60 / 255, alpha: 1),     // 深绿
        string: NSColor(srgbRed: 130 / 255, green: 60 / 255, blue: 30 / 255, alpha: 1),    // 焦糖
        comment: dynamic(
            NSColor(srgbRed: 38 / 255, green: 50 / 255, blue: 40 / 255, alpha: 0.55),
            NSColor(srgbRed: 220 / 255, green: 215 / 255, blue: 195 / 255, alpha: 0.55)
        ),
        error: .systemRed,
        warning: NSColor(srgbRed: 200 / 255, green: 120 / 255, blue: 30 / 255, alpha: 1),
        linkCSS: "#B07820",
        linkCSSDark: "#D49646"
    )

    // MARK: - 樱粉物语
    static let sakuraBlossom = ThemePalette(
        background: dynamic(
            NSColor(srgbRed: 252 / 255, green: 244 / 255, blue: 248 / 255, alpha: 1), // 樱白
            NSColor(srgbRed: 40 / 255, green: 28 / 255, blue: 38 / 255, alpha: 1)     // 暗樱
        ),
        text: dynamic(
            NSColor(srgbRed: 60 / 255, green: 40 / 255, blue: 55 / 255, alpha: 1),
            NSColor(srgbRed: 245 / 255, green: 230 / 255, blue: 240 / 255, alpha: 1)
        ),
        mutedText: dynamic(
            NSColor(srgbRed: 60 / 255, green: 40 / 255, blue: 55 / 255, alpha: 0.6),
            NSColor(srgbRed: 245 / 255, green: 230 / 255, blue: 240 / 255, alpha: 0.6)
        ),
        lineHighlight: dynamic(
            NSColor(white: 0, alpha: 0.04),
            NSColor(srgbRed: 245 / 255, green: 230 / 255, blue: 240 / 255, alpha: 0.04)
        ),
        invisibles: dynamic(
            NSColor(white: 0, alpha: 0.2),
            NSColor(srgbRed: 245 / 255, green: 230 / 255, blue: 240 / 255, alpha: 0.2)
        ),
        accent: NSColor(srgbRed: 220 / 255, green: 80 / 255, blue: 130 / 255, alpha: 1), // 玫红
        selection: NSColor(srgbRed: 220 / 255, green: 80 / 255, blue: 130 / 255, alpha: 0.25),
        keyword: NSColor(srgbRed: 200 / 255, green: 60 / 255, blue: 110 / 255, alpha: 1), // 樱粉
        command: NSColor(srgbRed: 180 / 255, green: 90 / 255, blue: 140 / 255, alpha: 1),
        type: NSColor(srgbRed: 150 / 255, green: 70 / 255, blue: 120 / 255, alpha: 1),
        attribute: NSColor(srgbRed: 200 / 255, green: 130 / 255, blue: 170 / 255, alpha: 1),
        value: NSColor(srgbRed: 240 / 255, green: 150 / 255, blue: 100 / 255, alpha: 1),  // 杏
        number: NSColor(srgbRed: 100 / 255, green: 140 / 255, blue: 130 / 255, alpha: 1), // 抹茶
        string: NSColor(srgbRed: 210 / 255, green: 100 / 255, blue: 90 / 255, alpha: 1),  // 桃
        comment: dynamic(
            NSColor(srgbRed: 60 / 255, green: 40 / 255, blue: 55 / 255, alpha: 0.55),
            NSColor(srgbRed: 245 / 255, green: 230 / 255, blue: 240 / 255, alpha: 0.55)
        ),
        error: NSColor(srgbRed: 220 / 255, green: 50 / 255, blue: 80 / 255, alpha: 1),
        warning: NSColor(srgbRed: 240 / 255, green: 150 / 255, blue: 100 / 255, alpha: 1),
        linkCSS: "#DC5082",
        linkCSSDark: "#F08AAB"
    )

    // MARK: - 墨夜深蓝
    static let midnightInk = ThemePalette(
        background: dynamic(
            NSColor(srgbRed: 230 / 255, green: 235 / 255, blue: 245 / 255, alpha: 1), // 雾白
            NSColor(srgbRed: 12 / 255, green: 18 / 255, blue: 32 / 255, alpha: 1)     // 深空
        ),
        text: dynamic(
            NSColor(srgbRed: 30 / 255, green: 40 / 255, blue: 60 / 255, alpha: 1),
            NSColor(srgbRed: 210 / 255, green: 220 / 255, blue: 240 / 255, alpha: 1)
        ),
        mutedText: dynamic(
            NSColor(srgbRed: 30 / 255, green: 40 / 255, blue: 60 / 255, alpha: 0.6),
            NSColor(srgbRed: 210 / 255, green: 220 / 255, blue: 240 / 255, alpha: 0.6)
        ),
        lineHighlight: dynamic(
            NSColor(white: 0, alpha: 0.04),
            NSColor(srgbRed: 210 / 255, green: 220 / 255, blue: 240 / 255, alpha: 0.04)
        ),
        invisibles: dynamic(
            NSColor(white: 0, alpha: 0.2),
            NSColor(srgbRed: 210 / 255, green: 220 / 255, blue: 240 / 255, alpha: 0.2)
        ),
        accent: NSColor(srgbRed: 80 / 255, green: 160 / 255, blue: 255 / 255, alpha: 1),  // 电光蓝
        selection: NSColor(srgbRed: 80 / 255, green: 160 / 255, blue: 255 / 255, alpha: 0.3),
        keyword: NSColor(srgbRed: 80 / 255, green: 160 / 255, blue: 255 / 255, alpha: 1),
        command: NSColor(srgbRed: 120 / 255, green: 200 / 255, blue: 220 / 255, alpha: 1), // 青
        type: NSColor(srgbRed: 150 / 255, green: 130 / 255, blue: 240 / 255, alpha: 1),   // 淡紫
        attribute: NSColor(srgbRed: 200 / 255, green: 130 / 255, blue: 240 / 255, alpha: 1),
        value: NSColor(srgbRed: 255 / 255, green: 180 / 255, blue: 100 / 255, alpha: 1),  // 金
        number: NSColor(srgbRed: 100 / 255, green: 220 / 255, blue: 180 / 255, alpha: 1), // 薄荷
        string: NSColor(srgbRed: 255 / 255, green: 130 / 255, blue: 160 / 255, alpha: 1), // 粉
        comment: dynamic(
            NSColor(srgbRed: 30 / 255, green: 40 / 255, blue: 60 / 255, alpha: 0.55),
            NSColor(srgbRed: 210 / 255, green: 220 / 255, blue: 240 / 255, alpha: 0.55)
        ),
        error: NSColor(srgbRed: 255 / 255, green: 100 / 255, blue: 120 / 255, alpha: 1),
        warning: NSColor(srgbRed: 255 / 255, green: 180 / 255, blue: 100 / 255, alpha: 1),
        linkCSS: "#50A0FF",
        linkCSSDark: "#7AB8FF"
    )

    /// 按 id 取预置。新主题在这里加一行即可。
    static func palette(for id: AppThemeID) -> ThemePalette {
        switch id {
        case .californiaCoast: return californiaCoast
        case .twilightForest:  return twilightForest
        case .sakuraBlossom:   return sakuraBlossom
        case .midnightInk:     return midnightInk
        }
    }
}
