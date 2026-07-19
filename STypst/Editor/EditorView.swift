import AppKit
import CodeEditLanguages
import CodeEditSourceEditor
import SwiftUI

/// Wraps CodeEditSourceEditor (CodeEditTextView + CodeEditLanguages highlighting).
/// 每个文档（标签页）一个实例：绑定 ``DocumentState``，状态互不干扰。
struct EditorView: View {
    @ObservedObject var doc: DocumentState
    @State private var editorState = SourceEditorState()
    @State private var bridge: EditorBridge
    @State private var completion: CompletionCoordinator
    /// 当前主题调色板（注入自 STypstApp，主题切换会触发重渲染）。
    @Environment(\.appTheme) private var theme
    /// 字体 + 字号 + 主题 ID 的运行时持有者。
    @EnvironmentObject private var themeManager: ThemeManager

    init(doc: DocumentState) {
        self.doc = doc
        _bridge = State(wrappedValue: EditorBridge(doc: doc))
        let cc = CompletionCoordinator()
        cc.fileLanguage = doc.language
        _completion = State(wrappedValue: cc)
    }

    /// CodeEditLanguages 的 Typst 语法由内置 tree-sitter-typst（vendored）提供。
    /// FTML 没有现成 grammar，先走 .default（无高亮）。
    private var codeLanguage: CodeLanguage {
        switch doc.language {
        case .markdown: return .markdown
        case .typst: return .typst
        case .wikidot: return .default
        case .plain: return .default
        }
    }

    var body: some View {
        SourceEditor(
            $doc.text,
            language: codeLanguage,
            configuration: SourceEditorConfiguration(
                appearance: .init(
                    theme: Self.editorTheme(from: theme),
                    font: themeManager.editorFont(),
                    wrapLines: true
                )
            ),
            state: $editorState,
            coordinators: [bridge, completion]
        )
        // SourceEditor 的 String binding 单向（view → binding）：程序化修改
        // doc.text 不会更新视图，打开/新建文件时主动把文本灌进编辑器。
        .onChange(of: doc.fileURL) { _, _ in
            bridge.loadText(doc.text)
        }
        .onAppear {
            bridge.loadText(doc.text)
        }
        // language 变化时同步给补全协调器
        .onChange(of: doc.language) { _, newLang in
            completion.fileLanguage = newLang
        }
    }

    /// 把 ThemePalette 转为 CodeEditSourceEditor 需要的 EditorTheme。
    ///
    /// **所有颜色都用 `usingColorSpace(.deviceRGB)` 提前 evaluate**。
    /// 原因:CodeEditSourceEditor 的 `MinimapView.setTheme` 和
    /// `ReformattingGuideView.setTheme` 调 `-[NSColor brightnessComponent]` 判断
    /// light/dark,如果 NSColor 是 dynamic(name:dynamicProvider:)形式,
    /// brightnessComponent 会抛 NSException 触发 Swift segfault。
    /// dynamic 在 EditorView.body (static func,非 view 上下文) evaluate 时
    /// 拿不到 effectiveAppearance,可能拿到错分支(系统默认 darkAqua),
    /// 但这是亮度比较用,只影响 Minimap 浅/深区分,不影响字色。
    /// 真正的字色(text / keyword / string)用 NSTextStorage 渲染,
    /// SwiftUI 视图 mount 后会按 view effectiveAppearance 重新解析 attribute
    /// (但 NSColor 用 deviceRGB evaluate 后就成 static,不再 dynamic — 字色固定)。
    ///
    /// 副作用:字色跟系统外观切换解耦。light 模式永远是 light 版的字色。
    /// 后面如需更细粒度,可以选"仅 background 静态,其他 dynamic"路径重做。
    private static func editorTheme(from palette: ThemePalette) -> EditorTheme {
        func rgb(_ color: NSColor) -> NSColor {
            color.usingColorSpace(.deviceRGB) ?? color
        }
        return EditorTheme(
            text: .init(color: rgb(palette.text)),
            insertionPoint: rgb(palette.accent),
            invisibles: .init(color: rgb(palette.invisibles)),
            background: rgb(palette.background),
            lineHighlight: rgb(palette.lineHighlight),
            selection: rgb(palette.selection),
            keywords: .init(color: rgb(palette.keyword)),
            commands: .init(color: rgb(palette.command)),
            types: .init(color: rgb(palette.type)),
            attributes: .init(color: rgb(palette.attribute)),
            variables: .init(color: rgb(palette.text)),
            values: .init(color: rgb(palette.value)),
            numbers: .init(color: rgb(palette.number)),
            strings: .init(color: rgb(palette.string)),
            characters: .init(color: rgb(palette.string)),
            comments: .init(color: rgb(palette.comment), italic: true)
        )
    }
}
