import AppKit
import CodeEditSourceEditor
import CodeEditTextView

/// Bridges the AppKit `TextViewController` into document state: text changes,
/// cursor position (status bar) and scroll position (sync scroll).
final class EditorBridge: TextViewCoordinator, @unchecked Sendable {
    private weak var doc: DocumentState?
    private weak var controller: TextViewController?
    private var scrollObserver: NSObjectProtocol?
    /// 最近一次程序化载入的文本。SourceEditor 的 String binding 是单向的
    /// （view → binding），打开文件时需要用 setText 直接更新编辑器视图；
    /// 该值用于抑制 setText 触发的 textDidChange（避免误标脏/重复编译）。
    private var lastProgrammaticText: String?

    init(doc: DocumentState) {
        self.doc = doc
    }

    /// 程序化载入文本（打开/新建文件时调用），直接更新编辑器视图。
    ///
    /// **必须**在 `setText` 之后**强制触发高亮**。原因（v1，已被下方 v2 取代）：
    /// `TextView.setText` 会替换 NSTextStorage 但不会触发 `didProcessEditing`，
    /// 而 `setUpHighlighter` 在 `loadView` 期间设置的高亮器是全新的（validSet=空）。
    /// 后续 `visibleTextChanged` 因 contentSize 边界变化也会触发，但高亮
    /// provider 的 `getNextRange` 用 `documentSet.intersection(visibleSet)`，
    /// 首次 layout 之前 visibleSet 可能还没扩展到整个文档 — 结果是
    /// 整个文件打开后**无任何高亮**，直到用户敲键盘产生第一次 edit。
    ///
    /// v2 根因 + 修法：
    /// 1. `textView.setText` 替换 NSTextStorage，但 highlighter 还是
    ///    旧 NSTextStorage 的 storage delegate — 替换后高亮器收不到
    ///    `didProcessEditing` 事件，整个文档对它来说"无变化"，永远不刷新。
    /// 2. `controller.language = controller.language` 触发 didSet →
    ///    `highlighter.setLanguage`，会把所有 attribute 重置为默认色 +
    ///    调 `provider.setUp` 重新初始化 TreeSitterClient + `invalidate`
    ///    → `getNextRange` 用 `documentSet.intersection(visibleSet)`，
    ///    `visibleSet` 是 `lazy var`，首次访问时若视图还没 layout
    ///    （visibleTextRange 为空），整个 documentSet 会被交集砍光，
    ///    返回 nil，**没有任何高亮区间被排队**。
    /// 3. 后面 `visibleTextChanged` 因 bounds 变化会再触发
    ///    `visibleSetDidUpdate` → `highlightInvalidRanges`，但此时
    ///    TreeSitterClient 已经被 reset 回初始状态、需要重新 parse，
    ///    整条链路有可能在 `executor` 队列里被 `cancelAll(below: .reset)`
    ///    取消或赶不上当前 layout pass，最终 UI 上看到的还是无高亮。
    ///
    /// 修法：直接调 `controller.setText(text)`（不是 `textView.setText`），
    /// 它会同时做 `textView.setText` + `setUpHighlighter()` —— 后者会把旧
    /// highlighter 从 storage delegate 摘掉、装上一个全新的 highlighter
    /// 绑到当前 NSTextStorage 上。然后在下一个 runloop 显式 invalidate
    /// 一次（layout 已有时间发生，visibleSet 已被 visibleTextChanged 填好），
    /// 这时 `getNextRange` 才会拿到合法区间、排队 query。
    @MainActor
    func loadText(_ text: String) {
        guard let controller else { return }
        lastProgrammaticText = text
        // controller.setText = textView.setText + setUpHighlighter()，
        // 比手动调 textView.setText 后再触发 language didSet 更彻底：
        // 高亮器会和当前 NSTextStorage 重新建立 delegate 关系。
        controller.setText(text)
        NSLog("[STypst][EditorBridge] loadText: \(text.count) chars; lang=\(controller.language)")
        // 下个 runloop 显式 invalidate 一次。等 layout 把 visibleSet 填好，
        // 再让高亮器走 documentSet ∩ visibleSet 路径，把整篇文档都高亮。
        DispatchQueue.main.async { [weak controller] in
            guard let controller else { return }
            // 触发 language didSet → highlighter.setLanguage → provider.setUp + invalidate
            let lang = controller.language
            controller.language = lang
            NSLog("[STypst][EditorBridge] loadText: post-layout re-highlight, lang=\(lang)")
        }
    }

    /// Called once when the editor controller is created (on the main thread).
    func prepareCoordinator(controller: TextViewController) {
        self.controller = controller
        Task { @MainActor [weak self] in
            self?.installScrollObserver()
            guard let self else { return }
            self.doc?.syncScroll.editor = self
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
            self.doc?.textDidChange()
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
        guard let doc, let first = positions.first else { return }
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
        doc.cursorLine = line
        doc.cursorColumn = location - lineStart + 1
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
        doc?.syncScroll.editorDidScroll(line: topVisibleLine, ratio: scrollRatio)
    }
}
