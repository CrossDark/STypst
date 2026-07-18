import AppKit
import CodeEditSourceEditor
import Combine
import SwiftUI

/// TextViewCoordinator：监听 Ctrl+Space 弹补全，处理方向键 / Tab / Enter / Esc。
///
/// 思路：
/// - prepareCoordinator 拿到 controller，挂 NSEvent 本地监听（只在该 textView 聚焦时触发）
/// - 弹出 NSPopover 定位到光标下
/// - 弹窗 SwiftUI 视图用 @ObservedObject 接本 coordinator，状态自动同步
/// - 方向键 / Tab / Enter / Esc 在 NSEvent 监听里拦截，弹窗关闭时解监听
///
/// TextViewCoordinator 协议没有 @MainActor，但 TextView 的修改必须在主线程。
/// 把这个类也标 @MainActor，Swift 6 编译器要求 protocol 方法 nonisolated，
/// 所以关键入口（prepareCoordinator / destroy）加 nonisolated + 内部 dispatch 回主。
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

    // MARK: - TextViewCoordinator（协议要求 nonisolated）

    nonisolated func prepareCoordinator(controller: TextViewController) {
        Task { @MainActor in
            self.controller = controller
            self.installKeyMonitor()
        }
    }

    nonisolated func destroy() {
        Task { @MainActor in
            self.removeKeyMonitor()
            self.dismissPopover()
            self.controller = nil
        }
    }

    // MARK: - 键盘监听

    @MainActor
    private func installKeyMonitor() {
        guard eventMonitor == nil else { return }
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            // 只在当前 textView 聚焦时处理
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

    /// 处理一个 keyDown event：可能吞掉（return nil），也可能放行（return event）。
    @MainActor
    private func handleKey(_ event: NSEvent) -> NSEvent? {
        let popoverOpen = popover?.isShown == true

        // Ctrl+Space：开/关补全
        if event.keyCode == 49 /* Space */, event.modifierFlags.contains(.control) {
            if popoverOpen {
                dismissPopover()
            } else {
                showCompletion()
            }
            return nil  // 阻止系统弹 emoji picker
        }

        // 弹窗打开时，方向键 / Tab / Enter / Esc 被拦截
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
    private func showCompletion() {
        guard let controller, let textView = controller.textView else { return }

        // 1. 找当前光标前的 word
        let cursor = textView.selectionManager.textSelections.first?.range.location
            ?? textView.documentRange.location
        let nsText = textView.string as NSString
        guard cursor > 0, cursor <= nsText.length else { return }

        var start = cursor
        let charset = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-"))
        while start > 0 {
            let prev = nsText.substring(with: NSRange(location: start - 1, length: 1))
            if prev.rangeOfCharacter(from: charset.inverted) != nil { break }
            start -= 1
        }
        let prefix = nsText.substring(with: NSRange(location: start, length: cursor - start))
        guard !prefix.isEmpty else { return }   // 空前缀不补全

        prefixStart = start
        prefixEnd = cursor

        // 2. 算补全
        let engine = CompletionEngine(language: fileLanguage)
        suggestions = engine.suggest(prefix: prefix, fullText: textView.string, cursorOffset: cursor)
        currentIndex = 0
        guard !suggestions.isEmpty else { return }

        // 3. 弹 NSPopover 定位到光标下
        let caret = textView.layoutManager.rectForOffset(cursor) ?? .zero
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentSize = NSSize(width: 280, height: 240)

        let host = NSHostingController(rootView: CompletionPopupView(coordinator: self))
        popover.contentViewController = host
        self.popover = popover

        // textView 自己的坐标系 → window 坐标系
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

    @MainActor
    private func acceptCurrent() {
        guard !suggestions.isEmpty else { return }
        let idx = max(0, min(currentIndex, suggestions.count - 1))
        accept(suggestions[idx])
    }

    /// 暴露给 popup 的 onTapGesture。internal 以便跨文件访问。
    @MainActor
    func accept(_ s: CompletionEngine.Suggestion) {
        guard let controller, let textView = controller.textView else { return }
        // 1. 选区移到 prefixStart..prefixEnd
        let replaceRange = NSRange(location: prefixStart, length: prefixEnd - prefixStart)
        textView.selectionManager.setSelectedRange(replaceRange)
        // 2. 用 textStorage 替换（保留 attributes / undo 走 NSTextStorage 标准路径）
        let storage = textView.textStorage
        if let storage {
            storage.beginEditing()
            storage.replaceCharacters(in: replaceRange, with: s.text)
            storage.endEditing()
        } else {
            // 兜底：整个 string 替换
            let ns = textView.string as NSString
            let new = ns.replacingCharacters(in: replaceRange, with: s.text)
            textView.string = new
        }
        // 3. 把光标放到新插入文本末尾
        let newCursor = prefixStart + (s.text as NSString).length
        textView.selectionManager.setSelectedRange(NSRange(location: newCursor, length: 0))
        // 4. 关闭弹窗
        dismissPopover()
    }
}
