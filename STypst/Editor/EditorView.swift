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

    /// CodeEditLanguages has no Typst grammar; `.typ` falls back to plain text.
    /// (Limitation verified against CodeLanguage's supported list — see README notes.)
    private var codeLanguage: CodeLanguage {
        switch workspace.language {
        case .markdown: return .markdown
        case .typst, .plain: return .default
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

    /// Semantic-color theme that follows system light/dark automatically.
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
            text: .init(color: rgb(.textColor)),
            insertionPoint: rgb(.textColor),
            invisibles: .init(color: rgb(.tertiaryLabelColor)),
            background: rgb(.textBackgroundColor),
            lineHighlight: rgb(.quaternaryLabelColor),
            selection: rgb(.selectedTextBackgroundColor).withAlphaComponent(0.35),
            keywords: .init(color: rgb(.systemPurple)),
            commands: .init(color: rgb(.systemBlue)),
            types: .init(color: rgb(.systemTeal)),
            attributes: .init(color: rgb(.systemOrange)),
            variables: .init(color: rgb(.systemBlue)),
            values: .init(color: rgb(.systemPink)),
            numbers: .init(color: rgb(.systemIndigo)),
            strings: .init(color: rgb(.systemRed)),
            characters: .init(color: rgb(.systemRed)),
            comments: .init(color: rgb(.systemGreen), italic: true)
        )
    }
}
