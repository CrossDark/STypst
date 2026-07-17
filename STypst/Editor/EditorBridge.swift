import AppKit
import CodeEditSourceEditor
import CodeEditTextView

/// Bridges the AppKit `TextViewController` into workspace state: text changes,
/// cursor position (status bar) and scroll ratio (sync scroll).
final class EditorBridge: TextViewCoordinator, @unchecked Sendable {
    private weak var workspace: WorkspaceState?
    private weak var controller: TextViewController?
    private var scrollObserver: NSObjectProtocol?

    init(workspace: WorkspaceState) {
        self.workspace = workspace
    }

    /// Called once when the editor controller is created (on the main thread).
    func prepareCoordinator(controller: TextViewController) {
        self.controller = controller
        Task { @MainActor [weak self] in
            self?.installScrollObserver()
            guard let self else { return }
            self.workspace?.syncScroll.editor = self
        }
    }

    func controllerDidAppear(controller: TextViewController) {
        Task { @MainActor [weak self] in
            self?.installScrollObserver()
        }
    }

    /// Installs the scroll observer once the scroll view exists (idempotent).
    @MainActor
    private func installScrollObserver() {
        guard scrollObserver == nil, let clipView = controller?.scrollView?.contentView else { return }
        clipView.postsBoundsChangedNotifications = true
        scrollObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: clipView,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.handleScroll() }
        }
    }

    func textViewDidChangeText(controller: TextViewController) {
        Task { @MainActor [weak self] in
            self?.workspace?.textDidChange()
        }
    }

    func textViewDidChangeSelection(controller: TextViewController, newPositions: [CursorPosition]) {
        Task { @MainActor [weak self] in
            self?.updateCursor(controller: controller, positions: newPositions)
        }
    }

    func destroy() {
        if let scrollObserver {
            NotificationCenter.default.removeObserver(scrollObserver)
        }
    }

    // MARK: - Cursor / status bar

    @MainActor
    private func updateCursor(controller: TextViewController, positions: [CursorPosition]) {
        guard let workspace, let first = positions.first else { return }
        let nsText = controller.text as NSString
        let location = max(0, min(first.range.location, nsText.length))
        var line = 1
        var lineStart = 0
        for index in 0..<location {
            if nsText.character(at: index) == 0x0A { // '\n'
                line += 1
                lineStart = index + 1
            }
        }
        workspace.cursorLine = line
        workspace.cursorColumn = location - lineStart + 1
    }

    // MARK: - Scrolling

    /// Vertical scroll ratio of the editor (0...1).
    @MainActor
    var scrollRatio: CGFloat {
        guard let scrollView = controller?.scrollView,
              let document = scrollView.documentView else { return 0 }
        let visible = scrollView.contentView.bounds.height
        let total = document.frame.height
        guard total > visible else { return 0 }
        return scrollView.contentView.bounds.origin.y / (total - visible)
    }

    /// Scrolls the editor to a relative vertical position (0...1).
    @MainActor
    func scrollTo(ratio: CGFloat) {
        guard let scrollView = controller?.scrollView,
              let document = scrollView.documentView else { return }
        let visible = scrollView.contentView.bounds.height
        let total = document.frame.height
        guard total > visible else { return }
        let y = max(0, min(1, ratio)) * (total - visible)
        scrollView.contentView.scroll(to: CGPoint(x: 0, y: y))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    @MainActor
    private func handleScroll() {
        workspace?.syncScroll.editorDidScroll(ratio: scrollRatio)
    }
}
