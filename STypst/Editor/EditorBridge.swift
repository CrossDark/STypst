import AppKit
import CodeEditSourceEditor
import CodeEditTextView

/// Bridges the AppKit `TextViewController` into workspace state: text changes,
/// cursor position (status bar) and scroll position (sync scroll).
final class EditorBridge: TextViewCoordinator, @unchecked Sendable {
    private weak var workspace: WorkspaceState?
    private weak var controller: TextViewController?
    private var scrollObserver: NSObjectProtocol?
    /// 最近一次程序化载入的文本。SourceEditor 的 String binding 是单向的
    /// （view → binding），打开文件时需要用 setText 直接更新编辑器视图；
    /// 该值用于抑制 setText 触发的 textDidChange（避免误标脏/重复编译）。
    private var lastProgrammaticText: String?

    init(workspace: WorkspaceState) {
        self.workspace = workspace
    }

    /// 程序化载入文本（打开/新建文件时调用），直接更新编辑器视图。
    @MainActor
    func loadText(_ text: String) {
        guard let controller, let textView = controller.textView else { return }
        lastProgrammaticText = text
        textView.setText(text)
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
            guard let self else { return }
            // 抑制程序化 setText 触发的回调：文本与刚载入的内容一致则跳过，
            // 避免打开文件被误标为脏、或触发一次多余的编译。
            if let loaded = self.lastProgrammaticText {
                self.lastProgrammaticText = nil
                if controller.text == loaded { return }
            }
            self.workspace?.textDidChange()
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

    // MARK: - 行号 ↔ 字符偏移换算

    /// 字符偏移 → 源码行号（1 起始）。
    @MainActor
    private func lineForOffset(_ location: Int) -> Int {
        guard let controller else { return 1 }
        let nsText = controller.text as NSString
        let location = max(0, min(location, nsText.length))
        var line = 1
        for index in 0..<location where nsText.character(at: index) == 0x0A {
            line += 1
        }
        return line
    }

    /// 源码行号（1 起始）→ 该行首个字符的偏移。
    @MainActor
    private func offsetForLine(_ line: Int) -> Int {
        guard let controller else { return 0 }
        let nsText = controller.text as NSString
        var currentLine = 1
        for index in 0..<nsText.length {
            if currentLine == line { return index }
            if nsText.character(at: index) == 0x0A { currentLine += 1 }
        }
        return nsText.length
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

    /// 编辑器可视区顶部所处的源码行号（1 起始）；布局未就绪时为 nil。
    @MainActor
    var topVisibleLine: Int? {
        guard let controller, let textView = controller.textView else { return nil }
        let y = controller.scrollView?.contentView.bounds.origin.y ?? 0
        if let offset = textView.layoutManager.textOffsetAtPoint(CGPoint(x: 4, y: max(0, y))) {
            return lineForOffset(offset)
        }
        guard let range = textView.visibleTextRange else { return nil }
        return lineForOffset(range.location)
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

    /// 滚动编辑器，使指定源码行（1 起始）出现在可视区顶部附近。
    @MainActor
    func scrollTo(line: Int) {
        guard let controller, let textView = controller.textView,
              let scrollView = controller.scrollView else { return }
        let offset = offsetForLine(max(1, line))
        controller.textView.layoutManager.layoutLines()
        guard let rect = textView.layoutManager.rectForOffset(offset) else { return }
        let visible = scrollView.contentView.bounds.height
        let total = scrollView.documentView?.frame.height ?? (rect.origin.y + visible)
        let y = max(0, min(rect.origin.y - 4, max(0, total - visible)))
        scrollView.contentView.scroll(to: CGPoint(x: 0, y: y))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    @MainActor
    private func handleScroll() {
        workspace?.syncScroll.editorDidScroll(line: topVisibleLine, ratio: scrollRatio)
    }
}
