import AppKit
import CodeEditLanguages
import CodeEditSourceEditor
import SwiftUI

/// Wraps CodeEditSourceEditor (CodeEditTextView + CodeEditLanguages highlighting).
struct EditorView: View {
    @ObservedObject var workspace: WorkspaceState
    @State private var editorState = SourceEditorState()
    @State private var bridge: EditorBridge
    /// 编辑器字号（设置页可调，⌘, 打开设置）。
    @AppStorage("editorFontSize") private var editorFontSize = 12.0

    init(workspace: WorkspaceState) {
        self.workspace = workspace
        _bridge = State(wrappedValue: EditorBridge(workspace: workspace))
    }

    /// CodeEditLanguages 的 Typst 语法由内置 tree-sitter-typst（vendored）提供。
    private var codeLanguage: CodeLanguage {
        switch workspace.language {
        case .markdown: return .markdown
        case .typst: return .typst
        case .plain: return .default
        }
    }

    var body: some View {
        SourceEditor(
            $workspace.text,
            language: codeLanguage,
            configuration: SourceEditorConfiguration(
                appearance: .init(
                    theme: Self.editorTheme,
                    font: .monospacedSystemFont(ofSize: editorFontSize, weight: .regular),
                    wrapLines: true
                )
            ),
            state: $editorState,
            coordinators: [bridge]
        )
        // SourceEditor 的 String binding 单向（view → binding）：程序化修改
        // workspace.text 不会更新视图，打开/新建文件时主动把文本灌进编辑器。
        .onChange(of: workspace.fileURL) { _, _ in
            bridge.loadText(workspace.text)
        }
    }

    /// 「加州海岸」编辑器主题：浅色白底 / 深色 #1E1E1E，语法色取 Apple system 色板。
    ///
    /// All colors are resolved into the sRGB color space on access: CodeEditSourceEditor's
    /// `MinimapView.setTheme` calls `-[NSColor brightnessComponent]`, which throws on
    /// catalog/semantic colors (e.g. `.textBackgroundColor`) and crashes otherwise.
    /// Computed property so the current appearance is picked up on every evaluation.
    private static var editorTheme: EditorTheme {
        func rgb(_ color: NSColor) -> NSColor {
            color.usingColorSpace(.sRGB) ?? color
        }
        return EditorTheme(
            text: .init(color: rgb(AppTheme.textNS)),
            insertionPoint: rgb(AppTheme.accentNS), // 主题特色：强调色光标
            invisibles: .init(color: rgb(AppTheme.invisiblesNS)),
            background: rgb(AppTheme.backgroundNS),
            lineHighlight: rgb(AppTheme.lineHighlightNS),
            selection: rgb(AppTheme.selectionNS),
            keywords: .init(color: rgb(AppTheme.keywordNS)),
            commands: .init(color: rgb(AppTheme.commandNS)),
            types: .init(color: rgb(AppTheme.typeNS)),
            attributes: .init(color: rgb(AppTheme.attributeNS)),
            variables: .init(color: rgb(AppTheme.textNS)),
            values: .init(color: rgb(AppTheme.valueNS)),
            numbers: .init(color: rgb(AppTheme.numberNS)),
            strings: .init(color: rgb(AppTheme.stringNS)),
            characters: .init(color: rgb(AppTheme.stringNS)),
            comments: .init(color: rgb(AppTheme.mutedTextNS), italic: true)
        )
    }
}
