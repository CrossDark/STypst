import AppKit
import CodeEditSourceEditor
import CodeEditTextView
import Combine
import SwiftUI

/// TextViewCoordinator：v2 加了自动触发。
///
/// 触发路径两条：
/// - 自动：textViewDidChangeText 后防抖 N ms，prefix >= 2 时弹
/// - 手动：Ctrl+Space（立即弹，强制覆盖自动）
///
/// 弹窗打开时：↑↓ 切、Tab/Enter 接受、Esc 关闭。
/// 接受：textStorage.replaceCharacters 替换当前 word；
/// snippet 插入后光标跳到 `|` 标记处（去除 `|` 字符）。
final class CompletionCoordinator: NSObject, TextViewCoordinator, ObservableObject, @unchecked Sendable {
    @MainActor @Published var currentIndex: Int = 0
    @MainActor @Published var suggestions: [CompletionEngine.Suggestion] = []
    /// 当前文件 language，外部（EditorView）注入
    var fileLanguage: FileLanguage = .plain

    private var controller: TextViewController?
    private var eventMonitor: Any?
    private var popover: NSPopover?
    /// 当前 word 在 textView.string 里的 [start, end)
    private var prefixStart: Int = 0
    private var prefixEnd: Int = 0
    /// 自动触发的防抖 task
    private var autoTriggerTask: Task<Void, Never>?

    /// 自动触发是否开（UserDefaults 持久化，默认开）
    static var autoTriggerEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: "completionAutoTrigger") == nil { return true }
            return UserDefaults.standard.bool(forKey: "completionAutoTrigger")
        }
        set { UserDefaults.standard.set(newValue, forKey: "completionAutoTrigger") }
    }
    /// 自动触发的最小前缀长度（默认 2）
    static var autoTriggerMinPrefix: Int {
        get {
            let v = UserDefaults.standard.integer(forKey: "completionAutoTriggerMinPrefix")
            return v == 0 ? 2 : v
        }
        set { UserDefaults.standard.set(newValue, forKey: "completionAutoTriggerMinPrefix") }
    }
    /// 自动触发的防抖延迟（ms，默认 350）
    static var autoTriggerDelayMs: Int {
        get {
            let v = UserDefaults.standard.integer(forKey: "completionAutoTriggerDelayMs")
            return v == 0 ? 350 : v
        }
        set { UserDefaults.standard.set(newValue, forKey: "completionAutoTriggerDelayMs") }
    }

    // MARK: - TextViewCoordinator（协议要求 nonisolated）

    nonisolated func prepareCoordinator(controller: TextViewController) {
        Task { @MainActor in
            self.controller = controller
            self.installKeyMonitor()
        }
    }

    nonisolated func destroy() {
        Task { @MainActor in
            self.cancelAutoTrigger()
            self.removeKeyMonitor()
            self.dismissPopover()
            self.controller = nil
        }
    }

    /// 文本变化回调：自动触发的入口。
    nonisolated func textViewDidChangeText(controller: TextViewController) {
        Task { @MainActor in
            self.scheduleAutoTrigger()
        }
    }

    // MARK: - 自动触发

    @MainActor
    private func scheduleAutoTrigger() {
        // 用户手动开了弹窗就不自动重弹（避免抖动）
        guard popover?.isShown != true else { return }
        guard Self.autoTriggerEnabled else { return }
        // 弹窗开着就别自动开
        cancelAutoTrigger()
        let delay = Self.autoTriggerDelayMs
        let minPrefix = Self.autoTriggerMinPrefix
        autoTriggerTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(delay))
            guard !Task.isCancelled, let self else { return }
            await MainActor.run { self.tryAutoShow(minPrefix: minPrefix) }
        }
    }

    @MainActor
    private func cancelAutoTrigger() {
        autoTriggerTask?.cancel()
        autoTriggerTask = nil
    }

    @MainActor
    private func tryAutoShow(minPrefix: Int) {
        // 弹窗已开 / 无 controller / 弹窗正在关 → 跳过
        guard popover?.isShown != true, let controller, let textView = controller.textView else { return }
        let cursor = textView.selectionManager.textSelections.first?.range.location ?? 0
        let nsText = textView.string as NSString
        guard cursor > 0, cursor <= nsText.length else { return }
        // 找当前 word
        let (start, prefix) = currentWordPrefix(nsText: nsText, cursor: cursor)
        guard prefix.count >= minPrefix else { return }
        // 算补全
        let engine = CompletionEngine(language: fileLanguage)
        let results = engine.suggest(prefix: prefix, fullText: textView.string, cursorOffset: cursor)
        guard !results.isEmpty else { return }
        // 落到和手动 show 一样的逻辑
        prefixStart = start
        prefixEnd = cursor
        suggestions = results
        currentIndex = 0
        showPopover(textView: textView, cursor: cursor)
    }

    // MARK: - 键盘监听

    @MainActor
    private func installKeyMonitor() {
        guard eventMonitor == nil else { return }
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            guard let tv = self.controller?.textView,
                  NSApp.keyWindow?.firstResponder === tv else { return event }
            return self.handleKey(event)
        }
    }

    @MainActor
    private func removeKeyMonitor() {
        if let m = eventMonitor {
            NSEvent.removeMonitor(m)
            eventMonitor = nil
        }
    }

    @MainActor
    private func handleKey(_ event: NSEvent) -> NSEvent? {
        let popoverOpen = popover?.isShown == true

        // Ctrl+Space：开/关补全
        if event.keyCode == 49 /* Space */, event.modifierFlags.contains(.control) {
            cancelAutoTrigger()
            if popoverOpen {
                dismissPopover()
            } else {
                showCompletion(manual: true)
            }
            return nil
        }

        // 弹窗打开时拦截方向键 / Tab / Enter / Esc
        if popoverOpen {
            switch event.keyCode {
            case 125 /* Down */:
                moveSelection(by: 1); return nil
            case 126 /* Up */:
                moveSelection(by: -1); return nil
            case 36 /* Return */, 48 /* Tab */:
                acceptCurrent(); return nil
            case 53 /* Esc */:
                dismissPopover(); return nil
            default:
                return event
            }
        }
        return event
    }

    @MainActor
    private func moveSelection(by delta: Int) {
        guard !suggestions.isEmpty else { return }
        let upper = suggestions.count - 1
        currentIndex = max(0, min(currentIndex + delta, upper))
    }

    // MARK: - 弹窗

    @MainActor
    private func showCompletion(manual: Bool = false) {
        guard let textView = controller?.textView else { return }
        let cursor = textView.selectionManager.textSelections.first?.range.location ?? 0
        let nsText = textView.string as NSString
        guard cursor <= nsText.length else { return }
        let (start, prefix) = currentWordPrefix(nsText: nsText, cursor: cursor)
        // 手动触发允许空前缀；自动触发已在外层判过
        guard manual || !prefix.isEmpty else { return }
        if prefix.isEmpty {
            // 手动 + 空前缀：仍用此位置的 prefix 为空跑补全，但结果通常会空
        }
        let engine = CompletionEngine(language: fileLanguage)
        let results = engine.suggest(prefix: prefix, fullText: textView.string, cursorOffset: cursor)
        prefixStart = start
        prefixEnd = cursor
        suggestions = results
        currentIndex = 0
        guard !results.isEmpty else { return }
        showPopover(textView: textView, cursor: cursor)
    }

    /// 共享的 popover 创建 + 位置逻辑
    @MainActor
    private func showPopover(textView: TextView, cursor: Int) {
        let caret = textView.layoutManager.rectForOffset(cursor) ?? .zero
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentSize = NSSize(width: 280, height: 240)
        let host = NSHostingController(rootView: CompletionPopupView(coordinator: self))
        popover.contentViewController = host
        self.popover = popover
        let positioningRect = NSRect(
            x: caret.origin.x,
            y: caret.origin.y + caret.height,
            width: caret.width,
            height: 0
        ).integral
        guard let window = textView.window else { return }
        let rectInWindow = textView.convert(positioningRect, to: window.contentView)
        popover.show(relativeTo: rectInWindow, of: window.contentView!, preferredEdge: .maxY)
    }

    @MainActor
    private func dismissPopover() {
        popover?.performClose(nil)
        popover = nil
        suggestions = []
        currentIndex = 0
    }

    // MARK: - 接受

    @MainActor
    private func acceptCurrent() {
        guard !suggestions.isEmpty else { return }
        let idx = max(0, min(currentIndex, suggestions.count - 1))
        accept(suggestions[idx])
    }

    @MainActor
    func accept(_ s: CompletionEngine.Suggestion) {
        guard let textView = controller?.textView else { return }
        let replaceRange = NSRange(location: prefixStart, length: prefixEnd - prefixStart)
        textView.selectionManager.setSelectedRange(replaceRange)

        // Snippet 展开：body 里的 `|` 标记是光标要去的位置（去掉 `|`）
        var insertText = s.text
        var insertCursorOffset: Int = (insertText as NSString).length  // 默认末尾
        if s.kind == .snippet, let pipeIdx = insertText.firstIndex(of: "|") {
            insertCursorOffset = insertText.distance(from: insertText.startIndex, to: pipeIdx)
            insertText.remove(at: pipeIdx)
        } else if let offset = s.cursorOffset {
            insertCursorOffset = offset
        }

        // textStorage 替换（保留 attributes / undo 走 NSTextStorage 标准路径）
        if let storage = textView.textStorage {
            storage.beginEditing()
            storage.replaceCharacters(in: replaceRange, with: insertText)
            storage.endEditing()
        } else {
            let ns = textView.string as NSString
            let new = ns.replacingCharacters(in: replaceRange, with: insertText)
            textView.string = new
        }

        // 光标跳到目标位置
        let newCursor = prefixStart + insertCursorOffset
        textView.selectionManager.setSelectedRange(NSRange(location: newCursor, length: 0))
        dismissPopover()
    }

    // MARK: - 辅助

    /// 给定 textView 文本和光标位置，返回 (word 起始 offset, word 内容)。
    @MainActor
    private func currentWordPrefix(nsText: NSString, cursor: Int) -> (Int, String) {
        var start = cursor
        let charset = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-"))
        while start > 0 {
            let prev = nsText.substring(with: NSRange(location: start - 1, length: 1))
            if prev.rangeOfCharacter(from: charset.inverted) != nil { break }
            start -= 1
        }
        let prefix = nsText.substring(with: NSRange(location: start, length: cursor - start))
        return (start, prefix)
    }
}
