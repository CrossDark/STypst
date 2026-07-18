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
    /// 关键：直接传 dynamic NSColor（不要 `usingColorSpace(.sRGB)` 提前 evaluate）。
    /// 提前 evaluate 会让 dynamic provider 失去 current appearance context，
    /// 在外观不匹配时拿到错误分支（亮色模式解析到深色版 → 字色全灰）。
    /// CodeEditSourceEditor 内部在 apply 颜色时会按 view 的 effectiveAppearance
    /// 重新解析，所以传 dynamic 是正确的。
    private static func editorTheme(from palette: ThemePalette) -> EditorTheme {
        EditorTheme(
            text: .init(color: palette.text),
            insertionPoint: palette.accent, // 主题特色：强调色光标
            invisibles: .init(color: palette.invisibles),
            background: palette.background,
            lineHighlight: palette.lineHighlight,
            selection: palette.selection,
            keywords: .init(color: palette.keyword),
            commands: .init(color: palette.command),
            types: .init(color: palette.type),
            attributes: .init(color: palette.attribute),
            variables: .init(color: palette.text),
            values: .init(color: palette.value),
            numbers: .init(color: palette.number),
            strings: .init(color: palette.string),
            characters: .init(color: palette.string),
            comments: .init(color: palette.comment, italic: true)
        )
    }
}
