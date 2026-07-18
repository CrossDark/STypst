import AppKit

/// 主题枚举：设置页可选项。rawValue 即 UserDefaults 持久化键值，
/// 不要随便改，改了等于清空用户已选主题。
enum AppThemeID: String, CaseIterable, Identifiable, Codable {
    case californiaCoast   // 加州海岸（默认：浅白/深灰 + 系统蓝）
    case twilightForest    // 暮色森林（米/墨绿 + 琥珀）
    case sakuraBlossom     // 樱粉物语（樱白/暗樱 + 玫红）
    case midnightInk       // 墨夜深蓝（雾白/深空 + 电光蓝）
    case sunsetGlow        // 日落辉（蜜橙/紫红/金）
    case deepForest        // 深森林（苔藓/锈橙/松针，深色为主）

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .californiaCoast: return "加州海岸"
        case .twilightForest:  return "暮色森林"
        case .sakuraBlossom:   return "樱粉物语"
        case .midnightInk:     return "墨夜深蓝"
        case .sunsetGlow:      return "日落辉"
        case .deepForest:      return "深森林"
        }
    }

    /// 一句话副标题，在 Picker 行尾展示。
    var subtitle: String {
        switch self {
        case .californiaCoast: return "浅白 / 深灰 · 系统蓝"
        case .twilightForest:  return "米色 / 墨绿 · 琥珀"
        case .sakuraBlossom:   return "樱白 / 暗樱 · 玫红"
        case .midnightInk:     return "雾白 / 深空 · 电光蓝"
        case .sunsetGlow:      return "蜜橙 / 葡萄紫 · 金"
        case .deepForest:      return "苔藓 / 锈橙 · 松针绿"
        }
    }
}

/// 调色板：所有颜色以 NSColor 表达（动态浅/深色由 dynamic 工厂处理），
/// 编辑器高亮、SwiftUI 视图、状态栏、预览 CSS 都从这里取值。
///
/// 设计原则（去「割裂」感 + 多色 token）：
///   1. 每个主题围绕 1 个主色（accent = keyword = command）展开
///   2. 只用 3-4 个对比色族：主色 / 暖（红/橙）/ 冷（青/绿）/ 中性灰
///   3. selection / lineHighlight 都从主色派生，30% / 10% 透明度
///   4. surface 比 background 略深（亮色模式）/ 略浅（暗色模式），给面板「浮起」感
///   5. elevatedSurface 在 surface 之上再浮一级（popover / 弹窗 / 嵌套面板）
///   6. info / success 与 error / warning 一起组成 4 色状态语义
struct ThemePalette {
    // MARK: 基础
    let background: NSColor
    let surface: NSColor          // 面板/侧栏/状态栏底色（比 background 略浮起）
    let elevatedSurface: NSColor  // 弹窗/popover/嵌套面板（再浮一级）
    let panelHeader: NSColor      // 面板头（比 surface 再略深/略浅）
    let border: NSColor           // 1px 描边、分割线
    let divider: NSColor          // Divider() 弱分隔
    let shadow: NSColor           // 阴影
    let text: NSColor
    let mutedText: NSColor
    let lineHighlight: NSColor    // 当前行
    let invisibles: NSColor
    let accent: NSColor           // 主色
    let selection: NSColor        // 选中区（accent 30%）
    let findHighlight: NSColor    // 搜索结果高亮
    let caret: NSColor            // 光标

    // MARK: 语法色
    let keyword: NSColor          // = accent（同色不同语义）
    let command: NSColor          // 略浅/略深
    let type: NSColor             // 紫/靛
    let attribute: NSColor        // 紫
    let value: NSColor            // 暖色（橙/金）
    let number: NSColor           // 冷色（绿/青）
    let string: NSColor           // 红
    let comment: NSColor          // 中性灰
    let codeBackground: NSColor   // 内联代码块背景
    let bracketGuides: NSColor   // 缩进参考线

    // MARK: 状态色
    let error: NSColor
    let warning: NSColor
    let info: NSColor             // 提示色（蓝/青）
    let success: NSColor          // 成功色（绿）

    // MARK: 徽章 / chip（轻量背景+前景对）
    let badgeAccentBackground: NSColor   // 选中态 chip 背景
    let badgeAccentText: NSColor         // 选中态 chip 前景
    let badgeNeutralBackground: NSColor  // 未选中 chip 背景
    let badgeNeutralText: NSColor        // 未选中 chip 前景

    // MARK: 预览页超链接（CSS 颜色字符串）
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

    /// 主色用 alpha 派生 selection/lineHighlight，保证三者同色系。
    private static func accentOverlay(_ accent: NSColor, _ alpha: CGFloat) -> NSColor {
        accent.withAlphaComponent(alpha)
    }

    // MARK: - 加州海岸（默认）
    // 主色：系统蓝；暖：systemRed/Orange；冷：systemTeal；紫：systemIndigo
    static let californiaCoast = ThemePalette(
        background: dynamic(.white, NSColor(white: 0.118, alpha: 1)),                  // #FFFFFF / #1E1E1E
        surface:    dynamic(NSColor(white: 0.97, alpha: 1),                           // 浅：微灰浮起
                            NSColor(white: 0.155, alpha: 1)),                         // 深：#1E1E1E → #282828
        elevatedSurface: dynamic(NSColor(white: 0.995, alpha: 1),                    // 浅：近白浮起
                                  NSColor(white: 0.185, alpha: 1)),                   // 深：#2F2F2F
        panelHeader: dynamic(NSColor(white: 0.94, alpha: 1),
                             NSColor(white: 0.13, alpha: 1)),
        border: dynamic(NSColor(white: 0, alpha: 0.12),
                        NSColor(white: 1, alpha: 0.10)),
        divider: dynamic(NSColor(white: 0, alpha: 0.08),
                         NSColor(white: 1, alpha: 0.06)),
        shadow: dynamic(NSColor(white: 0, alpha: 0.20),
                        NSColor(white: 0, alpha: 0.40)),
        text: dynamic(NSColor(white: 0.10, alpha: 1),
                      NSColor(white: 0.90, alpha: 1)),                                 // 浅：黑 / 深：白偏暖
        mutedText: dynamic(NSColor(white: 0, alpha: 0.55),
                           NSColor(white: 1, alpha: 0.50)),
        lineHighlight: dynamic(accentOverlay(.systemBlue, 0.10),
                               accentOverlay(.systemBlue, 0.18)),
        invisibles: dynamic(NSColor(white: 0, alpha: 0.25),
                            NSColor(white: 1, alpha: 0.22)),
        accent: .systemBlue,
        selection: accentOverlay(.systemBlue, 0.30),
        findHighlight: dynamic(accentOverlay(.systemYellow, 0.40),
                               accentOverlay(.systemYellow, 0.35)),
        caret: .systemBlue,
        keyword: .systemBlue,
        command: dynamic(NSColor(srgbRed: 0/255,  green: 150/255, blue: 200/255, alpha: 1),  // 深：青蓝
                         NSColor(srgbRed: 80/255, green: 200/255, blue: 230/255, alpha: 1)), // 浅：青
        type: .systemIndigo,
        attribute: .systemPurple,
        value: .systemOrange,
        number: .systemTeal,
        string: .systemRed,
        comment: dynamic(NSColor(white: 0, alpha: 0.50),
                         NSColor(white: 1, alpha: 0.45)),
        codeBackground: dynamic(NSColor(white: 0, alpha: 0.06),
                                NSColor(white: 1, alpha: 0.08)),
        bracketGuides: dynamic(NSColor(white: 0, alpha: 0.10),
                               NSColor(white: 1, alpha: 0.10)),
        error: .systemRed,
        warning: .systemOrange,
        info: .systemCyan,
        success: .systemGreen,
        badgeAccentBackground: accentOverlay(.systemBlue, 0.18),
        badgeAccentText: .systemBlue,
        badgeNeutralBackground: dynamic(NSColor(white: 0, alpha: 0.07),
                                        NSColor(white: 1, alpha: 0.10)),
        badgeNeutralText: dynamic(NSColor(white: 0, alpha: 0.55),
                                  NSColor(white: 1, alpha: 0.65)),
        linkCSS: "#007AFF",
        linkCSSDark: "#0A84FF"
    )

    // MARK: - 暮色森林
    // 主色：琥珀 #C8781E；绿/棕/赭石为同一色族派生的「warm earth」
    static let twilightForest = ThemePalette(
        background: dynamic(
            NSColor(srgbRed: 245/255, green: 240/255, blue: 225/255, alpha: 1),        // 米
            NSColor(srgbRed: 22/255,  green: 33/255,  blue: 28/255,  alpha: 1)         // 墨绿
        ),
        surface: dynamic(
            NSColor(srgbRed: 238/255, green: 232/255, blue: 215/255, alpha: 1),        // 浅：稍暗于 bg
            NSColor(srgbRed: 30/255,  green: 42/255,  blue: 36/255,  alpha: 1)         // 深：稍亮于 bg
        ),
        elevatedSurface: dynamic(
            NSColor(srgbRed: 248/255, green: 243/255, blue: 228/255, alpha: 1),
            NSColor(srgbRed: 36/255,  green: 50/255,  blue: 42/255,  alpha: 1)
        ),
        panelHeader: dynamic(
            NSColor(srgbRed: 232/255, green: 225/255, blue: 207/255, alpha: 1),
            NSColor(srgbRed: 18/255,  green: 27/255,  blue: 22/255,  alpha: 1)
        ),
        border: dynamic(
            NSColor(srgbRed: 100/255, green: 90/255, blue: 70/255, alpha: 0.20),
            NSColor(srgbRed: 200/255, green: 190/255, blue: 165/255, alpha: 0.18)
        ),
        divider: dynamic(
            NSColor(srgbRed: 100/255, green: 90/255, blue: 70/255, alpha: 0.12),
            NSColor(srgbRed: 200/255, green: 190/255, blue: 165/255, alpha: 0.10)
        ),
        shadow: dynamic(
            NSColor(srgbRed: 38/255, green: 50/255, blue: 40/255, alpha: 0.25),
            NSColor(white: 0, alpha: 0.50)
        ),
        text: dynamic(
            NSColor(srgbRed: 38/255,  green: 50/255,  blue: 40/255,  alpha: 1),
            NSColor(srgbRed: 230/255, green: 222/255, blue: 200/255, alpha: 1)
        ),
        mutedText: dynamic(
            NSColor(srgbRed: 38/255,  green: 50/255,  blue: 40/255,  alpha: 0.55),
            NSColor(srgbRed: 230/255, green: 222/255, blue: 200/255, alpha: 0.55)
        ),
        lineHighlight: dynamic(
            NSColor(srgbRed: 200/255, green: 120/255, blue: 30/255, alpha: 0.10),      // 琥珀 10%
            NSColor(srgbRed: 220/255, green: 160/255, blue: 80/255,  alpha: 0.12)
        ),
        invisibles: dynamic(
            NSColor(srgbRed: 38/255,  green: 50/255,  blue: 40/255,  alpha: 0.25),
            NSColor(srgbRed: 230/255, green: 222/255, blue: 200/255, alpha: 0.22)
        ),
        accent: NSColor(srgbRed: 200/255, green: 120/255, blue: 30/255, alpha: 1),      // 琥珀
        selection: NSColor(srgbRed: 200/255, green: 120/255, blue: 30/255, alpha: 0.28),
        findHighlight: dynamic(
            NSColor(srgbRed: 220/255, green: 180/255, blue: 60/255, alpha: 0.45),
            NSColor(srgbRed: 230/255, green: 200/255, blue: 80/255, alpha: 0.40)
        ),
        caret: NSColor(srgbRed: 200/255, green: 120/255, blue: 30/255, alpha: 1),
        keyword: NSColor(srgbRed: 180/255, green: 95/255,  blue: 25/255, alpha: 1),     // 焦糖（深一点的琥珀）
        command: NSColor(srgbRed: 150/255, green: 90/255,  blue: 35/255, alpha: 1),     // 棕
        type: NSColor(srgbRed: 95/255,  green: 60/255,  blue: 25/255, alpha: 1),        // 深棕
        attribute: NSColor(srgbRed: 130/255, green: 85/255,  blue: 40/255, alpha: 1),   // 赭石
        value: NSColor(srgbRed: 175/255, green: 70/255,  blue: 30/255, alpha: 1),       // 砖红
        number: NSColor(srgbRed: 60/255,  green: 100/255, blue: 65/255, alpha: 1),      // 深绿
        string: NSColor(srgbRed: 160/255, green: 70/255,  blue: 40/255, alpha: 1),      // 焦糖红
        comment: dynamic(
            NSColor(srgbRed: 100/255, green: 90/255,  blue: 70/255,  alpha: 0.65),
            NSColor(srgbRed: 200/255, green: 190/255, blue: 165/255, alpha: 0.55)
        ),
        codeBackground: dynamic(
            NSColor(srgbRed: 100/255, green: 90/255, blue: 70/255, alpha: 0.08),
            NSColor(srgbRed: 200/255, green: 190/255, blue: 165/255, alpha: 0.08)
        ),
        bracketGuides: dynamic(
            NSColor(srgbRed: 100/255, green: 90/255, blue: 70/255, alpha: 0.18),
            NSColor(srgbRed: 200/255, green: 190/255, blue: 165/255, alpha: 0.16)
        ),
        error: NSColor(srgbRed: 195/255, green: 60/255,  blue: 50/255, alpha: 1),
        warning: NSColor(srgbRed: 210/255, green: 140/255, blue: 40/255, alpha: 1),
        info: NSColor(srgbRed: 70/255, green: 140/255, blue: 170/255, alpha: 1),        // 雨青
        success: NSColor(srgbRed: 80/255, green: 130/255, blue: 60/255, alpha: 1),       // 苔绿
        badgeAccentBackground: NSColor(srgbRed: 200/255, green: 120/255, blue: 30/255, alpha: 0.18),
        badgeAccentText: NSColor(srgbRed: 200/255, green: 120/255, blue: 30/255, alpha: 1),
        badgeNeutralBackground: dynamic(
            NSColor(srgbRed: 100/255, green: 90/255, blue: 70/255, alpha: 0.10),
            NSColor(srgbRed: 200/255, green: 190/255, blue: 165/255, alpha: 0.10)
        ),
        badgeNeutralText: dynamic(
            NSColor(srgbRed: 38/255, green: 50/255, blue: 40/255, alpha: 0.65),
            NSColor(srgbRed: 230/255, green: 222/255, blue: 200/255, alpha: 0.65)
        ),
        linkCSS: "#B07820",
        linkCSSDark: "#D49646"
    )

    // MARK: - 樱粉物语
    // 主色：玫红 #DC5082；粉/紫/桃/抹茶都从主色扩
    static let sakuraBlossom = ThemePalette(
        background: dynamic(
            NSColor(srgbRed: 252/255, green: 244/255, blue: 248/255, alpha: 1),        // 樱白
            NSColor(srgbRed: 40/255,  green: 28/255,  blue: 38/255,  alpha: 1)         // 暗樱
        ),
        surface: dynamic(
            NSColor(srgbRed: 248/255, green: 238/255, blue: 244/255, alpha: 1),
            NSColor(srgbRed: 50/255,  green: 36/255,  blue: 48/255,  alpha: 1)
        ),
        elevatedSurface: dynamic(
            NSColor(srgbRed: 255/255, green: 248/255, blue: 252/255, alpha: 1),
            NSColor(srgbRed: 60/255,  green: 44/255,  blue: 58/255,  alpha: 1)
        ),
        panelHeader: dynamic(
            NSColor(srgbRed: 244/255, green: 232/255, blue: 240/255, alpha: 1),
            NSColor(srgbRed: 32/255,  green: 22/255,  blue: 30/255,  alpha: 1)
        ),
        border: dynamic(
            NSColor(srgbRed: 220/255, green: 80/255, blue: 130/255, alpha: 0.18),
            NSColor(srgbRed: 220/255, green: 150/255, blue: 180/255, alpha: 0.16)
        ),
        divider: dynamic(
            NSColor(srgbRed: 220/255, green: 80/255, blue: 130/255, alpha: 0.10),
            NSColor(srgbRed: 220/255, green: 150/255, blue: 180/255, alpha: 0.08)
        ),
        shadow: dynamic(
            NSColor(srgbRed: 130/255, green: 50/255, blue: 80/255, alpha: 0.20),
            NSColor(white: 0, alpha: 0.45)
        ),
        text: dynamic(
            NSColor(srgbRed: 60/255,  green: 40/255,  blue: 55/255,  alpha: 1),
            NSColor(srgbRed: 248/255, green: 232/255, blue: 242/255, alpha: 1)
        ),
        mutedText: dynamic(
            NSColor(srgbRed: 60/255,  green: 40/255,  blue: 55/255,  alpha: 0.55),
            NSColor(srgbRed: 248/255, green: 232/255, blue: 242/255, alpha: 0.55)
        ),
        lineHighlight: dynamic(
            NSColor(srgbRed: 220/255, green: 80/255,  blue: 130/255, alpha: 0.10),     // 玫红 10%
            NSColor(srgbRed: 230/255, green: 120/255, blue: 160/255, alpha: 0.12)
        ),
        invisibles: dynamic(
            NSColor(srgbRed: 60/255,  green: 40/255,  blue: 55/255,  alpha: 0.25),
            NSColor(srgbRed: 248/255, green: 232/255, blue: 242/255, alpha: 0.22)
        ),
        accent: NSColor(srgbRed: 220/255, green: 80/255,  blue: 130/255, alpha: 1),     // 玫红
        selection: NSColor(srgbRed: 220/255, green: 80/255,  blue: 130/255, alpha: 0.28),
        findHighlight: dynamic(
            NSColor(srgbRed: 240/255, green: 200/255, blue: 80/255, alpha: 0.45),
            NSColor(srgbRed: 250/255, green: 220/255, blue: 120/255, alpha: 0.40)
        ),
        caret: NSColor(srgbRed: 220/255, green: 80/255, blue: 130/255, alpha: 1),
        keyword: NSColor(srgbRed: 205/255, green: 65/255,  blue: 115/255, alpha: 1),    // 樱粉（深一点的玫红）
        command: NSColor(srgbRed: 185/255, green: 95/255,  blue: 145/255, alpha: 1),    // 紫粉
        type: NSColor(srgbRed: 150/255, green: 75/255,  blue: 130/255, alpha: 1),      // 紫
        attribute: NSColor(srgbRed: 200/255, green: 135/255, blue: 175/255, alpha: 1), // 浅紫
        value: NSColor(srgbRed: 240/255, green: 150/255, blue: 100/255, alpha: 1),     // 杏（暖色点缀）
        number: NSColor(srgbRed: 100/255, green: 145/255, blue: 130/255, alpha: 1),    // 抹茶
        string: NSColor(srgbRed: 215/255, green: 100/255, blue: 95/255, alpha: 1),     // 桃红
        comment: dynamic(
            NSColor(srgbRed: 130/255, green: 90/255,  blue: 110/255, alpha: 0.60),
            NSColor(srgbRed: 220/255, green: 195/255, blue: 210/255, alpha: 0.55)
        ),
        codeBackground: dynamic(
            NSColor(srgbRed: 220/255, green: 80/255, blue: 130/255, alpha: 0.06),
            NSColor(srgbRed: 220/255, green: 150/255, blue: 180/255, alpha: 0.10)
        ),
        bracketGuides: dynamic(
            NSColor(srgbRed: 220/255, green: 80/255, blue: 130/255, alpha: 0.18),
            NSColor(srgbRed: 220/255, green: 150/255, blue: 180/255, alpha: 0.16)
        ),
        error: NSColor(srgbRed: 215/255, green: 55/255,  blue: 80/255, alpha: 1),
        warning: NSColor(srgbRed: 240/255, green: 155/255, blue: 100/255, alpha: 1),
        info: NSColor(srgbRed: 90/255, green: 160/255, blue: 200/255, alpha: 1),        // 天蓝
        success: NSColor(srgbRed: 110/255, green: 165/255, blue: 100/255, alpha: 1),    // 抹茶
        badgeAccentBackground: NSColor(srgbRed: 220/255, green: 80/255, blue: 130/255, alpha: 0.18),
        badgeAccentText: NSColor(srgbRed: 220/255, green: 80/255, blue: 130/255, alpha: 1),
        badgeNeutralBackground: dynamic(
            NSColor(srgbRed: 220/255, green: 80/255, blue: 130/255, alpha: 0.08),
            NSColor(srgbRed: 220/255, green: 150/255, blue: 180/255, alpha: 0.10)
        ),
        badgeNeutralText: dynamic(
            NSColor(srgbRed: 60/255, green: 40/255, blue: 55/255, alpha: 0.65),
            NSColor(srgbRed: 248/255, green: 232/255, blue: 242/255, alpha: 0.65)
        ),
        linkCSS: "#DC5082",
        linkCSSDark: "#F08AAB"
    )

    // MARK: - 墨夜深蓝
    // 主色：电光蓝 #50A0FF；青/金/薄荷/淡紫
    static let midnightInk = ThemePalette(
        background: dynamic(
            NSColor(srgbRed: 230/255, green: 235/255, blue: 245/255, alpha: 1),        // 雾白
            NSColor(srgbRed: 12/255,  green: 18/255,  blue: 32/255,  alpha: 1)         // 深空
        ),
        surface: dynamic(
            NSColor(srgbRed: 222/255, green: 228/255, blue: 240/255, alpha: 1),
            NSColor(srgbRed: 18/255,  green: 26/255,  blue: 44/255,  alpha: 1)
        ),
        elevatedSurface: dynamic(
            NSColor(srgbRed: 240/255, green: 245/255, blue: 252/255, alpha: 1),
            NSColor(srgbRed: 24/255,  green: 34/255,  blue: 56/255,  alpha: 1)
        ),
        panelHeader: dynamic(
            NSColor(srgbRed: 215/255, green: 222/255, blue: 235/255, alpha: 1),
            NSColor(srgbRed: 8/255,   green: 14/255,  blue: 26/255,  alpha: 1)
        ),
        border: dynamic(
            NSColor(srgbRed: 30/255, green: 40/255, blue: 60/255, alpha: 0.18),
            NSColor(srgbRed: 180/255, green: 200/255, blue: 225/255, alpha: 0.16)
        ),
        divider: dynamic(
            NSColor(srgbRed: 30/255, green: 40/255, blue: 60/255, alpha: 0.10),
            NSColor(srgbRed: 180/255, green: 200/255, blue: 225/255, alpha: 0.08)
        ),
        shadow: dynamic(
            NSColor(srgbRed: 30/255, green: 40/255, blue: 60/255, alpha: 0.25),
            NSColor(white: 0, alpha: 0.55)
        ),
        text: dynamic(
            NSColor(srgbRed: 30/255,  green: 40/255,  blue: 60/255,  alpha: 1),
            NSColor(srgbRed: 220/255, green: 228/255, blue: 245/255, alpha: 1)
        ),
        mutedText: dynamic(
            NSColor(srgbRed: 30/255,  green: 40/255,  blue: 60/255,  alpha: 0.55),
            NSColor(srgbRed: 220/255, green: 228/255, blue: 245/255, alpha: 0.55)
        ),
        lineHighlight: dynamic(
            NSColor(srgbRed: 80/255,  green: 160/255, blue: 255/255, alpha: 0.10),     // 电光蓝 10%
            NSColor(srgbRed: 100/255, green: 180/255, blue: 255/255, alpha: 0.15)
        ),
        invisibles: dynamic(
            NSColor(srgbRed: 30/255,  green: 40/255,  blue: 60/255,  alpha: 0.25),
            NSColor(srgbRed: 220/255, green: 228/255, blue: 245/255, alpha: 0.22)
        ),
        accent: NSColor(srgbRed: 80/255,  green: 160/255, blue: 255/255, alpha: 1),   // 电光蓝
        selection: NSColor(srgbRed: 80/255,  green: 160/255, blue: 255/255, alpha: 0.30),
        findHighlight: dynamic(
            NSColor(srgbRed: 250/255, green: 210/255, blue: 80/255, alpha: 0.45),
            NSColor(srgbRed: 255/255, green: 230/255, blue: 100/255, alpha: 0.40)
        ),
        caret: NSColor(srgbRed: 80/255, green: 160/255, blue: 255/255, alpha: 1),
        keyword: NSColor(srgbRed: 100/255, green: 180/255, blue: 255/255, alpha: 1),   // 亮蓝
        command: NSColor(srgbRed: 120/255, green: 200/255, blue: 220/255, alpha: 1),   // 青
        type: NSColor(srgbRed: 165/255, green: 140/255, blue: 240/255, alpha: 1),      // 淡紫
        attribute: NSColor(srgbRed: 200/255, green: 130/255, blue: 240/255, alpha: 1), // 紫
        value: NSColor(srgbRed: 255/255, green: 195/255, blue: 110/255, alpha: 1),    // 金
        number: NSColor(srgbRed: 100/255, green: 220/255, blue: 180/255, alpha: 1),    // 薄荷
        string: NSColor(srgbRed: 255/255, green: 130/255, blue: 160/255, alpha: 1),    // 粉
        comment: dynamic(
            NSColor(srgbRed: 80/255,  green: 100/255, blue: 130/255, alpha: 0.60),
            NSColor(srgbRed: 180/255, green: 200/255, blue: 225/255, alpha: 0.55)
        ),
        codeBackground: dynamic(
            NSColor(srgbRed: 30/255, green: 40/255, blue: 60/255, alpha: 0.06),
            NSColor(srgbRed: 180/255, green: 200/255, blue: 225/255, alpha: 0.08)
        ),
        bracketGuides: dynamic(
            NSColor(srgbRed: 30/255, green: 40/255, blue: 60/255, alpha: 0.14),
            NSColor(srgbRed: 180/255, green: 200/255, blue: 225/255, alpha: 0.14)
        ),
        error: NSColor(srgbRed: 255/255, green: 110/255, blue: 130/255, alpha: 1),
        warning: NSColor(srgbRed: 255/255, green: 195/255, blue: 110/255, alpha: 1),
        info: NSColor(srgbRed: 100/255, green: 200/255, blue: 230/255, alpha: 1),      // 电青
        success: NSColor(srgbRed: 100/255, green: 220/255, blue: 160/255, alpha: 1),    // 薄荷绿
        badgeAccentBackground: NSColor(srgbRed: 80/255, green: 160/255, blue: 255/255, alpha: 0.22),
        badgeAccentText: NSColor(srgbRed: 120/255, green: 190/255, blue: 255/255, alpha: 1),
        badgeNeutralBackground: dynamic(
            NSColor(srgbRed: 30/255, green: 40/255, blue: 60/255, alpha: 0.08),
            NSColor(srgbRed: 180/255, green: 200/255, blue: 225/255, alpha: 0.10)
        ),
        badgeNeutralText: dynamic(
            NSColor(srgbRed: 30/255, green: 40/255, blue: 60/255, alpha: 0.65),
            NSColor(srgbRed: 220/255, green: 228/255, blue: 245/255, alpha: 0.65)
        ),
        linkCSS: "#50A0FF",
        linkCSSDark: "#7AB8FF"
    )

    // MARK: - 日落辉
    // 主色：珊瑚红 #E85A4F；蜜橙/葡萄紫/金都从主色扩
    static let sunsetGlow = ThemePalette(
        background: dynamic(
            NSColor(srgbRed: 250/255, green: 240/255, blue: 232/255, alpha: 1),        // 蜜桃
            NSColor(srgbRed: 38/255,  green: 24/255,  blue: 32/255,  alpha: 1)         // 暮色
        ),
        surface: dynamic(
            NSColor(srgbRed: 246/255, green: 232/255, blue: 220/255, alpha: 1),
            NSColor(srgbRed: 50/255,  green: 32/255,  blue: 42/255,  alpha: 1)
        ),
        elevatedSurface: dynamic(
            NSColor(srgbRed: 254/255, green: 246/255, blue: 240/255, alpha: 1),
            NSColor(srgbRed: 62/255,  green: 42/255,  blue: 54/255,  alpha: 1)
        ),
        panelHeader: dynamic(
            NSColor(srgbRed: 240/255, green: 222/255, blue: 208/255, alpha: 1),
            NSColor(srgbRed: 30/255,  green: 18/255,  blue: 26/255,  alpha: 1)
        ),
        border: dynamic(
            NSColor(srgbRed: 200/255, green: 80/255, blue: 60/255, alpha: 0.20),
            NSColor(srgbRed: 240/255, green: 130/255, blue: 110/255, alpha: 0.18)
        ),
        divider: dynamic(
            NSColor(srgbRed: 200/255, green: 80/255, blue: 60/255, alpha: 0.10),
            NSColor(srgbRed: 240/255, green: 130/255, blue: 110/255, alpha: 0.08)
        ),
        shadow: dynamic(
            NSColor(srgbRed: 200/255, green: 80/255, blue: 60/255, alpha: 0.22),
            NSColor(white: 0, alpha: 0.50)
        ),
        text: dynamic(
            NSColor(srgbRed: 56/255,  green: 30/255,  blue: 38/255,  alpha: 1),
            NSColor(srgbRed: 252/255, green: 232/255, blue: 215/255, alpha: 1)
        ),
        mutedText: dynamic(
            NSColor(srgbRed: 56/255,  green: 30/255,  blue: 38/255,  alpha: 0.55),
            NSColor(srgbRed: 252/255, green: 232/255, blue: 215/255, alpha: 0.55)
        ),
        lineHighlight: dynamic(
            NSColor(srgbRed: 232/255, green: 90/255,  blue: 79/255, alpha: 0.10),
            NSColor(srgbRed: 250/255, green: 130/255, blue: 100/255, alpha: 0.14)
        ),
        invisibles: dynamic(
            NSColor(srgbRed: 56/255,  green: 30/255,  blue: 38/255,  alpha: 0.25),
            NSColor(srgbRed: 252/255, green: 232/255, blue: 215/255, alpha: 0.22)
        ),
        accent: NSColor(srgbRed: 232/255, green: 90/255,  blue: 79/255, alpha: 1),     // 珊瑚红
        selection: NSColor(srgbRed: 232/255, green: 90/255,  blue: 79/255, alpha: 0.28),
        findHighlight: dynamic(
            NSColor(srgbRed: 250/255, green: 200/255, blue: 70/255, alpha: 0.50),
            NSColor(srgbRed: 255/255, green: 220/255, blue: 90/255, alpha: 0.45)
        ),
        caret: NSColor(srgbRed: 232/255, green: 90/255, blue: 79/255, alpha: 1),
        keyword: NSColor(srgbRed: 200/255, green: 60/255,  blue: 50/255, alpha: 1),    // 深珊瑚
        command: NSColor(srgbRed: 230/255, green: 130/255, blue: 60/255, alpha: 1),    // 蜜橙
        type: NSColor(srgbRed: 130/255, green: 80/255,  blue: 130/255, alpha: 1),      // 葡萄紫
        attribute: NSColor(srgbRed: 180/255, green: 110/255, blue: 170/255, alpha: 1), // 浅紫
        value: NSColor(srgbRed: 220/255, green: 160/255, blue: 50/255, alpha: 1),     // 金
        number: NSColor(srgbRed: 90/255,  green: 160/255, blue: 120/255, alpha: 1),    // 苔绿
        string: NSColor(srgbRed: 215/255, green: 80/255,  blue: 90/255, alpha: 1),     // 桃红
        comment: dynamic(
            NSColor(srgbRed: 140/255, green: 100/255, blue: 100/255, alpha: 0.60),
            NSColor(srgbRed: 230/255, green: 200/255, blue: 195/255, alpha: 0.55)
        ),
        codeBackground: dynamic(
            NSColor(srgbRed: 200/255, green: 80/255, blue: 60/255, alpha: 0.08),
            NSColor(srgbRed: 240/255, green: 130/255, blue: 110/255, alpha: 0.10)
        ),
        bracketGuides: dynamic(
            NSColor(srgbRed: 200/255, green: 80/255, blue: 60/255, alpha: 0.18),
            NSColor(srgbRed: 240/255, green: 130/255, blue: 110/255, alpha: 0.16)
        ),
        error: NSColor(srgbRed: 220/255, green: 50/255,  blue: 60/255, alpha: 1),
        warning: NSColor(srgbRed: 240/255, green: 165/255, blue: 60/255, alpha: 1),
        info: NSColor(srgbRed: 90/255,  green: 160/255, blue: 200/255, alpha: 1),
        success: NSColor(srgbRed: 110/255, green: 170/255, blue: 90/255, alpha: 1),
        badgeAccentBackground: NSColor(srgbRed: 232/255, green: 90/255, blue: 79/255, alpha: 0.20),
        badgeAccentText: NSColor(srgbRed: 200/255, green: 60/255, blue: 50/255, alpha: 1),
        badgeNeutralBackground: dynamic(
            NSColor(srgbRed: 200/255, green: 80/255, blue: 60/255, alpha: 0.08),
            NSColor(srgbRed: 240/255, green: 130/255, blue: 110/255, alpha: 0.10)
        ),
        badgeNeutralText: dynamic(
            NSColor(srgbRed: 56/255, green: 30/255, blue: 38/255, alpha: 0.65),
            NSColor(srgbRed: 252/255, green: 232/255, blue: 215/255, alpha: 0.65)
        ),
        linkCSS: "#E85A4F",
        linkCSSDark: "#F47668"
    )

    // MARK: - 深森林
    // 主色：苔藓 #7A9E5E；锈橙/松针绿/赭石为同一色族派生
    static let deepForest = ThemePalette(
        background: dynamic(
            NSColor(srgbRed: 232/255, green: 235/255, blue: 222/255, alpha: 1),        // 雾绿
            NSColor(srgbRed: 16/255,  green: 24/255,  blue: 20/255,  alpha: 1)         // 深松针
        ),
        surface: dynamic(
            NSColor(srgbRed: 220/255, green: 224/255, blue: 210/255, alpha: 1),
            NSColor(srgbRed: 22/255,  green: 32/255,  blue: 26/255,  alpha: 1)
        ),
        elevatedSurface: dynamic(
            NSColor(srgbRed: 240/255, green: 242/255, blue: 230/255, alpha: 1),
            NSColor(srgbRed: 28/255,  green: 40/255,  blue: 32/255,  alpha: 1)
        ),
        panelHeader: dynamic(
            NSColor(srgbRed: 210/255, green: 215/255, blue: 198/255, alpha: 1),
            NSColor(srgbRed: 12/255,  green: 18/255,  blue: 14/255,  alpha: 1)
        ),
        border: dynamic(
            NSColor(srgbRed: 60/255, green: 90/255, blue: 70/255, alpha: 0.22),
            NSColor(srgbRed: 120/255, green: 150/255, blue: 110/255, alpha: 0.18)
        ),
        divider: dynamic(
            NSColor(srgbRed: 60/255, green: 90/255, blue: 70/255, alpha: 0.10),
            NSColor(srgbRed: 120/255, green: 150/255, blue: 110/255, alpha: 0.08)
        ),
        shadow: dynamic(
            NSColor(srgbRed: 30/255, green: 50/255, blue: 35/255, alpha: 0.25),
            NSColor(white: 0, alpha: 0.55)
        ),
        text: dynamic(
            NSColor(srgbRed: 30/255,  green: 50/255,  blue: 35/255,  alpha: 1),
            NSColor(srgbRed: 220/255, green: 225/255, blue: 205/255, alpha: 1)
        ),
        mutedText: dynamic(
            NSColor(srgbRed: 30/255,  green: 50/255,  blue: 35/255,  alpha: 0.55),
            NSColor(srgbRed: 220/255, green: 225/255, blue: 205/255, alpha: 0.55)
        ),
        lineHighlight: dynamic(
            NSColor(srgbRed: 122/255, green: 158/255, blue: 94/255, alpha: 0.10),     // 苔藓 10%
            NSColor(srgbRed: 140/255, green: 175/255, blue: 110/255, alpha: 0.14)
        ),
        invisibles: dynamic(
            NSColor(srgbRed: 30/255,  green: 50/255,  blue: 35/255,  alpha: 0.25),
            NSColor(srgbRed: 220/255, green: 225/255, blue: 205/255, alpha: 0.22)
        ),
        accent: NSColor(srgbRed: 122/255, green: 158/255, blue: 94/255, alpha: 1),     // 苔藓
        selection: NSColor(srgbRed: 122/255, green: 158/255, blue: 94/255, alpha: 0.30),
        findHighlight: dynamic(
            NSColor(srgbRed: 230/255, green: 180/255, blue: 70/255, alpha: 0.45),
            NSColor(srgbRed: 250/255, green: 200/255, blue: 90/255, alpha: 0.40)
        ),
        caret: NSColor(srgbRed: 122/255, green: 158/255, blue: 94/255, alpha: 1),
        keyword: NSColor(srgbRed: 100/255, green: 138/255, blue: 75/255, alpha: 1),    // 深苔藓
        command: NSColor(srgbRed: 200/255, green: 110/255, blue: 60/255, alpha: 1),    // 锈橙
        type: NSColor(srgbRed: 140/255, green: 100/255, blue: 60/255, alpha: 1),       // 赭石
        attribute: NSColor(srgbRed: 170/255, green: 130/255, blue: 70/255, alpha: 1),  // 浅赭
        value: NSColor(srgbRed: 220/255, green: 100/255, blue: 60/255, alpha: 1),      // 铁锈
        number: NSColor(srgbRed: 60/255,  green: 130/255, blue: 90/255, alpha: 1),     // 松针
        string: NSColor(srgbRed: 190/255, green: 80/255,  blue: 50/255, alpha: 1),     // 赭红
        comment: dynamic(
            NSColor(srgbRed: 80/255,  green: 100/255, blue: 75/255,  alpha: 0.60),
            NSColor(srgbRed: 180/255, green: 200/255, blue: 170/255, alpha: 0.55)
        ),
        codeBackground: dynamic(
            NSColor(srgbRed: 60/255, green: 90/255, blue: 70/255, alpha: 0.10),
            NSColor(srgbRed: 120/255, green: 150/255, blue: 110/255, alpha: 0.10)
        ),
        bracketGuides: dynamic(
            NSColor(srgbRed: 60/255, green: 90/255, blue: 70/255, alpha: 0.18),
            NSColor(srgbRed: 120/255, green: 150/255, blue: 110/255, alpha: 0.16)
        ),
        error: NSColor(srgbRed: 200/255, green: 60/255,  blue: 50/255, alpha: 1),
        warning: NSColor(srgbRed: 220/255, green: 145/255, blue: 50/255, alpha: 1),
        info: NSColor(srgbRed: 90/255,  green: 150/255, blue: 170/255, alpha: 1),
        success: NSColor(srgbRed: 100/255, green: 160/255, blue: 80/255, alpha: 1),
        badgeAccentBackground: NSColor(srgbRed: 122/255, green: 158/255, blue: 94/255, alpha: 0.20),
        badgeAccentText: NSColor(srgbRed: 90/255, green: 130/255, blue: 65/255, alpha: 1),
        badgeNeutralBackground: dynamic(
            NSColor(srgbRed: 60/255, green: 90/255, blue: 70/255, alpha: 0.10),
            NSColor(srgbRed: 120/255, green: 150/255, blue: 110/255, alpha: 0.10)
        ),
        badgeNeutralText: dynamic(
            NSColor(srgbRed: 30/255, green: 50/255, blue: 35/255, alpha: 0.65),
            NSColor(srgbRed: 220/255, green: 225/255, blue: 205/255, alpha: 0.65)
        ),
        linkCSS: "#5A7E40",
        linkCSSDark: "#92BC68"
    )

    /// 按 id 取预置。新主题在这里加一行即可。
    static func palette(for id: AppThemeID) -> ThemePalette {
        switch id {
        case .californiaCoast: return californiaCoast
        case .twilightForest:  return twilightForest
        case .sakuraBlossom:   return sakuraBlossom
        case .midnightInk:     return midnightInk
        case .sunsetGlow:      return sunsetGlow
        case .deepForest:      return deepForest
        }
    }
}
