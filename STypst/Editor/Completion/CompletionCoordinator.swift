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
    /// 自动触发的防抖延迟（ms，默认 150 — PyCharm 风格"几乎即时"）
    static var autoTriggerDelayMs: Int {
        get {
            let v = UserDefaults.standard.integer(forKey: "completionAutoTriggerDelayMs")
            return v == 0 ? 150 : v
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
            NSLog("[STypst][Completion] textViewDidChangeText fired, lang=\(self.fileLanguage), controllerNil=\(self.controller == nil)")
            self.scheduleAutoTrigger()
        }
    }

    // MARK: - 自动触发

    @MainActor
    private func scheduleAutoTrigger() {
        // 用户手动开了弹窗就不自动重弹（避免抖动）
        guard popover?.isShown != true else { return }
        guard Self.autoTriggerEnabled else { return }
        cancelAutoTrigger()
        let delay = Self.autoTriggerDelayMs
        let minPrefix = Self.autoTriggerMinPrefix
        // 性能:把 suggest 放到后台线程(compute-heavy),showPopover 回主线程
        // Engine 是 struct + cached,Sendable 假设成立(纯函数)
        let lang = fileLanguage
        let textSnapshot: String = controller?.textView?.string ?? ""
        let cursor = controller?.textView?.selectionManager.textSelections.first?.range.location ?? 0
        let engine = engineCache[lang] ?? CompletionEngine(language: lang)
        engineCache[lang] = engine
        NSLog("[STypst][Completion] scheduleAutoTrigger: textLen=\(textSnapshot.count) cursor=\(cursor) lang=\(lang)")
        autoTriggerTask = Task.detached(priority: .userInitiated) { [weak self] in
            try? await Task.sleep(for: .milliseconds(delay))
            guard !Task.isCancelled, let self else { return }
            // background thread: 跑 suggest(cache 命中时 < 1ms)
            let (start, prefix, postfixSuffix) = await MainActor.run {
                self.currentWordAndPostfix(nsText: textSnapshot as NSString, cursor: cursor)
            }
            NSLog("[STypst][Completion] computed: prefix=\(prefix) postfix=\(postfixSuffix ?? "nil") start=\(start)")
            if let suf = postfixSuffix, !suf.isEmpty {
                let results = engine.suggest(prefix: prefix, postfixSuffix: suf, fullText: textSnapshot, cursorOffset: cursor)
                NSLog("[STypst][Completion] postfix path: results=\(results.count)")
                guard !results.isEmpty else { return }
                await MainActor.run {
                    self.applySuggestions(results, start: start, end: cursor)
                }
                return
            }
            guard prefix.count >= minPrefix else {
                NSLog("[STypst][Completion] prefix too short (\(prefix.count) < \(minPrefix)), skip")
                return
            }
            let results = engine.suggest(prefix: prefix, fullText: textSnapshot, cursorOffset: cursor)
            NSLog("[STypst][Completion] suggest path: results=\(results.count) for prefix=\(prefix)")
            guard !results.isEmpty else { return }
            await MainActor.run {
                self.applySuggestions(results, start: start, end: cursor)
            }
        }
    }

    /// 共享 engine 实例(避免每次 keypress 重建 + 重算 cached entries/regex)
    private var engineCache: [FileLanguage: CompletionEngine] = [:]

    @MainActor
    private func applySuggestions(_ results: [CompletionEngine.Suggestion], start: Int, end: Int) {
        guard let textView = controller?.textView else { return }
        guard popover?.isShown != true else { return }
        prefixStart = start
        prefixEnd = end
        suggestions = results
        currentIndex = 0
        showPopover(textView: textView, cursor: end)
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
        // 找当前 word（可能含 postfix 后缀 .xxx）
        let (start, prefix, postfixSuffix) = currentWordAndPostfix(nsText: nsText, cursor: cursor)
        // postfix 模式：触发阈值低（1 字符 .x 也弹）
        if let suf = postfixSuffix, !suf.isEmpty {
            let engine = CompletionEngine(language: fileLanguage)
            let results = engine.suggest(prefix: prefix, postfixSuffix: suf, fullText: textView.string, cursorOffset: cursor)
            guard !results.isEmpty else { return }
            prefixStart = start
            prefixEnd = cursor
            suggestions = results
            currentIndex = 0
            showPopover(textView: textView, cursor: cursor)
            return
        }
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
        let (start, prefix, postfixSuffix) = currentWordAndPostfix(nsText: nsText, cursor: cursor)
        // 手动触发允许空前缀；自动触发已在外层判过
        guard manual || !prefix.isEmpty || !(postfixSuffix?.isEmpty ?? true) else { return }
        let engine = CompletionEngine(language: fileLanguage)
        // 手动触发 + 空前缀:把所有语言相关条目列出来(把 # 当作 trigger 也走这条)
        let results: [CompletionEngine.Suggestion]
        if manual && prefix.isEmpty && (postfixSuffix?.isEmpty ?? true) {
            // 用 "#" 触发 engine,让 suggest() 走"列出所有"分支
            results = engine.suggest(prefix: "#", fullText: textView.string, cursorOffset: cursor)
        } else {
            results = engine.suggest(
                prefix: prefix,
                postfixSuffix: postfixSuffix,
                fullText: textView.string,
                cursorOffset: cursor
            )
        }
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
        popover.contentSize = NSSize(width: 320, height: 280)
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
        // 替换范围：word 起点到 word 末尾（word 末尾 = prefixEnd，postfix 已被包含在内）
        // postfix 完成时 deleteBefore > 0，把 word 末尾多出的 .xxx 也删掉
        let deleteCount = prefixEnd - prefixStart + s.deleteBefore
        let replaceRange = NSRange(location: prefixStart, length: max(0, deleteCount))
        textView.selectionManager.setSelectedRange(replaceRange)

        // Snippet / Postfix：cursorOffset + selectionLength 由 Engine.parseBody 算好
        let insertText = s.text
        let cursorOff = s.cursorOffset ?? (insertText as NSString).length
        let selLen = s.selectionLength ?? 0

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

        // 光标跳到目标位置（可附带选区长度，给第一个 var 名选中）
        let newCursor = prefixStart + cursorOff
        textView.selectionManager.setSelectedRange(NSRange(location: newCursor, length: selLen))
        dismissPopover()
    }

    // MARK: - 辅助

    /// 给定 textView 文本和光标位置，返回 (word 起始 offset, word 内容)。
    /// （保留旧接口供别处使用，内部委托到 currentWordAndPostfix）
    @MainActor
    private func currentWordPrefix(nsText: NSString, cursor: Int) -> (Int, String) {
        let (s, p, _) = currentWordAndPostfix(nsText: nsText, cursor: cursor)
        return (s, p)
    }

    /// 给定 textView 文本和光标位置，返回 (word 起始 offset, word 内容, postfix 后缀)。
    ///
    /// postfix 后缀指 word 末尾形如 `.xxx` 的部分（且 `.` 前是标识符字符）：
    /// - `something.if` → prefix="something", postfix="if"
    /// - `if` → prefix="if", postfix=nil
    /// - `.5` → 不识别为 postfix（数字）
    @MainActor
    private func currentWordAndPostfix(nsText: NSString, cursor: Int) -> (Int, String, String?) {
        var start = cursor
        // Typst 习惯: `#xxx` 是一个完整标识符,所以 `#` 也算 word 字符
        let wordCharset = CharacterSet.alphanumerics
            .union(CharacterSet(charactersIn: "_-#"))
        // postfix suffix 用纯字母 + `_`(去掉 `#`),避免 `#img.if` 被误判为 postfix
        let postfixSuffixCharset = CharacterSet.alphanumerics
            .union(CharacterSet(charactersIn: "_"))
        while start > 0 {
            let prev = nsText.substring(with: NSRange(location: start - 1, length: 1))
            if prev.rangeOfCharacter(from: wordCharset.inverted) != nil { break }
            start -= 1
        }
        let fullWord = nsText.substring(with: NSRange(location: start, length: cursor - start))
        // 找最后一个 .(字母开始) 切分
        // 例: "something.if" → 切 .if 作为 postfix，prefix="something"
        if let dotIdx = fullWord.lastIndex(of: "."),
           dotIdx > fullWord.startIndex,
           fullWord.index(after: dotIdx) < fullWord.endIndex {
            let afterDot = fullWord.index(after: dotIdx)
            let suffix = String(fullWord[afterDot...])
            // 后缀必须全是字母(标识符字符),否则不当 postfix
            if !suffix.isEmpty,
               suffix.unicodeScalars.allSatisfy({ postfixSuffixCharset.contains($0) }) {
                let prefix = String(fullWord[..<dotIdx])
                return (start, prefix, suffix)
            }
        }
        return (start, fullWord, nil)
    }
}
