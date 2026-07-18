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
        // language 变化时同步给补全协调器
        .onChange(of: doc.language) { _, newLang in
            completion.fileLanguage = newLang
        }
    }

    /// 把 ThemePalette 转为 CodeEditSourceEditor 需要的 EditorTheme。
    ///
    /// All colors are resolved into the sRGB color space on access: CodeEditSourceEditor's
    /// `MinimapView.setTheme` calls `-[NSColor brightnessComponent]`, which throws on
    /// catalog/semantic colors (e.g. `.textBackgroundColor`) and crashes otherwise.
    /// Computed property so the current appearance is picked up on every evaluation.
    private static func editorTheme(from palette: ThemePalette) -> EditorTheme {
        func rgb(_ color: NSColor) -> NSColor {
            color.usingColorSpace(.sRGB) ?? color
        }
        return EditorTheme(
            text: .init(color: rgb(palette.text)),
            insertionPoint: rgb(palette.accent), // 主题特色：强调色光标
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
