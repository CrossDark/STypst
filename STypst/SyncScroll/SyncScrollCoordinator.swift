import Foundation

/// Two-way proportional scroll synchronization between editor and preview.
///
/// Loop prevention: when side A drives side B, side B is "marked" for a short
/// cooldown window (~250 ms); scroll events coming from the marked side during
/// that window are treated as feedback of our own programmatic scroll and ignored.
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

    /// Editor scrolled (user) → scroll the preview proportionally.
    func editorDidScroll(ratio: CGFloat) {
        guard isEnabled, !marked(.editor) else { return }
        marks[.preview] = .now
        typstPreview?.scrollTo(ratio: ratio)
        markdownPreview?.scrollTo(ratio: ratio)
    }

    /// Preview scrolled (user) → scroll the editor proportionally.
    func previewDidScroll(ratio: CGFloat) {
        guard isEnabled, !marked(.preview) else { return }
        marks[.editor] = .now
        editor?.scrollTo(ratio: ratio)
    }
}
