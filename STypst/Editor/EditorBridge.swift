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
    /// v1（ba8f191）: textView.setText + controller.language = controller.language
    /// v2（fabdc86）: controller.setText + 下一个 runloop 再 trigger
    /// v3（本版）: controller.setText + 立即 layoutManager.layoutLines() 同步
    ///
    /// v3 根因（v2 还是漏了一步）:
    ///   controller.setText 内部:
    ///     1. textView.setText → setTextStorage → layoutManager.reset()（lineStorage 清空）
    ///     2. setUpHighlighter → 全新 Highlighter → 全新 VisibleRangeProvider，
    ///        visibleSet 是 lazy var（首次访问时算）
    ///   然后 setLanguage 触发 getNextRange，**第一次**访问 visibleSet，
    ///   触发 textView.visibleTextRange:
    ///     - layoutManager.estimatedHeight() 在 reset 之后返回 0
    ///     - textLineForPosition(0) 调用 lineStorage.getLine(atPosition: 0)
    ///       —— lineStorage 是空的 → 返回 nil
    ///     - visibleTextRange 返回 nil
    ///   → visibleSet = IndexSet()（空）
    ///   → getNextRange: documentSet ∩ 空集 = 空 → 返回 nil
    ///   → 没排任何 query，整篇文档全是默认色
    ///
    ///   v2 的 async 二次 trigger 想等 layout pass 完成再算，但 visibleSet 是
    ///   lazy var，**一旦算过就不再重算**。第一次（在 setLanguage 内部）已经
    ///   拿空值缓存了，后续 trigger 也救不回来。
    ///
    /// 修法 (v3): controller.setText 之后**立即**调 layoutManager.layoutLines()
    /// 把 lineStorage 填好，再 sync 触发 controller.language = lang。这时
    /// visibleSet 第一次访问时 lineStorage 已经是新的状态，textLineForPosition
    /// 拿到合法行，visibleTextRange 返合法范围，getNextRange 拿到 range 排上
    /// query，setLanguage 的 invalidateLayoutForRect 不会清空 lineStorage
    /// （只 mark setNeedsLayout），range 仍然有效。
    @MainActor
    func loadText(_ text: String) {
        guard let controller, let textView = controller.textView else { return }
        lastProgrammaticText = text
        // 1. 替换 NSTextStorage + 重新挂 highlighter 到新 storage
        controller.setText(text)
        // 2. 同步重排 lineStorage,让 visibleSet lazy 第一次访问时拿到合法范围
        //    （不要等 AppKit draw cycle，那时已经太晚）
        textView.layoutManager.layoutLines()
        // 3. 同步触发 highlighter 重跑,这时 visibleSet / lineStorage 都是新的
        let lang = controller.language
        controller.language = lang
        NSLog("[STypst][EditorBridge] loadText: \(text.count) chars; sync post-layout re-highlight")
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
