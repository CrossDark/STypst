import AppKit
import Combine
import Foundation
import SwiftUI

/// 主题 + 字体设置的运行时持有者。
///
/// 设计：
/// - 单一 ``ThemeManager`` 实例（在 ``STypstApp`` 持有）通过 `.environmentObject`
///   注入整个视图树，所有视图（包括 SettingsView、EditorView、TabBarView 等）
///   都通过 @EnvironmentObject 拿到同一份状态。
/// - 改动通过 didSet 写入 UserDefaults，启动时再读回。
/// - `objectWillChange` 由 @Published 自动发出，订阅方视图会重渲染。
@MainActor
final class ThemeManager: ObservableObject {
    // MARK: - 持久化键

    private enum Key {
        static let themeID = "appThemeID"
        static let fontFamilyID = "editorFontFamilyID"
        static let fontSize = "editorFontSize"
    }

    // MARK: - 已发布状态

    @Published var themeID: AppThemeID {
        didSet { UserDefaults.standard.set(themeID.rawValue, forKey: Key.themeID) }
    }

    /// 编辑器字体族 ID（参见 ``EditorFontFamily``）。
    @Published var fontFamilyID: String {
        didSet { UserDefaults.standard.set(fontFamilyID, forKey: Key.fontFamilyID) }
    }

    /// 编辑器字号（pt）。保持与旧 AppStorage("editorFontSize") 同名/同义，
    /// 这样 SettingsView 老的 @AppStorage 入口能继续工作。
    @Published var fontSize: Double {
        didSet { UserDefaults.standard.set(fontSize, forKey: Key.fontSize) }
    }

    // MARK: - 派生

    var palette: ThemePalette {
        ThemePresets.palette(for: themeID)
    }

    var fontFamily: EditorFontFamily {
        EditorFontFamily.family(forID: fontFamilyID)
    }

    /// 取当前字号 + 字体的 NSFont；若字体的 PostScript 名系统找不到则回退到 SF Mono。
    func editorFont() -> NSFont {
        fontFamily.font(size: CGFloat(fontSize))
    }

    // MARK: - 初始化

    init() {
        let defaults = UserDefaults.standard

        // 主题：默认加州海岸
        let raw = defaults.string(forKey: Key.themeID) ?? AppThemeID.californiaCoast.rawValue
        self.themeID = AppThemeID(rawValue: raw) ?? .californiaCoast

        // 字体族：默认 SF Mono
        self.fontFamilyID = defaults.string(forKey: Key.fontFamilyID) ?? EditorFontFamily.defaultID

        // 字号：默认 12（旧 AppStorage 默认值）
        let size = defaults.object(forKey: Key.fontSize) as? Double
        self.fontSize = size ?? 12.0
    }
}

// MARK: - 字体族定义

/// 编辑器可选字体族。`postScriptName` 是传给 `NSFont(name:size:)` 的名字，
/// 系统找不到时自动回退到 `SFMono-Regular`。
struct EditorFontFamily: Identifiable, Hashable, Codable {
    let id: String           // 短 ID，UserDefaults 持久化
    let displayName: String  // 设置页显示名
    let postScriptName: String  // NSFont PostScript 名

    /// 找不到该字体时回退到 SF Mono，避免编辑器变默认字体。
    func font(size: CGFloat) -> NSFont {
        if let f = NSFont(name: postScriptName, size: size), f.fontName == postScriptName {
            return f
        }
        return NSFont(name: "SFMono-Regular", size: size)
            ?? .monospacedSystemFont(ofSize: size, weight: .regular)
    }
}

extension EditorFontFamily {
    /// 全部可选项。前面 5 个是 macOS 系统自带，剩下是常见用户安装字体
    /// （PostScript 名以官方发布为准；找不到时静默回退 SF Mono）。
    static let allFamilies: [EditorFontFamily] = [
        .init(id: "sf-mono",        displayName: "SF Mono",          postScriptName: "SFMono-Regular"),
        .init(id: "menlo",          displayName: "Menlo",            postScriptName: "Menlo-Regular"),
        .init(id: "monaco",         displayName: "Monaco",           postScriptName: "Monaco"),
        .init(id: "courier-new",    displayName: "Courier New",      postScriptName: "CourierNewPSMT"),
        .init(id: "courier",        displayName: "Courier",          postScriptName: "Courier"),
        .init(id: "jetbrains-mono", displayName: "JetBrains Mono",   postScriptName: "JetBrainsMono-Regular"),
        .init(id: "fira-code",      displayName: "Fira Code",        postScriptName: "FiraCode-Regular"),
        .init(id: "cascadia",       displayName: "Cascadia Code",    postScriptName: "CascadiaCode-Regular"),
        .init(id: "iosevka",        displayName: "Iosevka",          postScriptName: "Iosevka-Regular"),
    ]

    static var defaultID: String { "sf-mono" }

    static func family(forID id: String) -> EditorFontFamily {
        allFamilies.first(where: { $0.id == id }) ?? allFamilies[0]
    }
}
