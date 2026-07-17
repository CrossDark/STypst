import Foundation

/// 编辑器与预览之间的双向滚动同步协调器。
///
/// 优先使用行级锚点映射（编辑区首行行号 ↔ 预览锚点），锚点不可用时
/// 退化为比例映射。防回环：A 侧驱动 B 侧时给 B 侧打标记，冷却窗（约 250ms）
/// 内来自 B 侧的滚动事件视为程序化滚动的反馈，直接忽略。
@MainActor
final class SyncScrollCoordinator {
    enum Side {
        case editor
        case preview
    }

    var isEnabled = true

    weak var editor: EditorBridge?
    weak var typstPreview: TypstPreviewBridge?
    weak var markdownPreview: MarkdownPreviewBridge?

    private var marks: [Side: ContinuousClock.Instant] = [:]
    private let cooldown: Duration = .milliseconds(250)

    private func marked(_ side: Side) -> Bool {
        guard let t = marks[side] else { return false }
        return ContinuousClock.now - t < cooldown
    }

    /// 编辑器滚动（用户）→ 同步预览。优先按行号锚定，失败按比例。
    func editorDidScroll(line: Int?, ratio: CGFloat) {
        guard isEnabled, !marked(.editor) else { return }
        marks[.preview] = .now
        var handled = false
        if let line {
            if typstPreview?.scrollTo(line: line) == true { handled = true }
            if !handled, markdownPreview?.scrollTo(line: line) == true { handled = true }
        }
        if !handled {
            typstPreview?.scrollTo(ratio: ratio)
            markdownPreview?.scrollTo(ratio: ratio)
        }
    }

    /// 预览滚动（用户）→ 同步编辑器。优先按行号锚定，失败按比例。
    func previewDidScroll(line: Int?, ratio: CGFloat) {
        guard isEnabled, !marked(.preview) else { return }
        marks[.editor] = .now
        if let line {
            editor?.scrollTo(line: line)
        } else {
            editor?.scrollTo(ratio: ratio)
        }
    }
}
