import AppKit
import SwiftUI

/// 原生 Markdown 预览：swift-markdown AST → NSAttributedString → 只读 NSTextView。
struct MarkdownPreviewView: NSViewRepresentable {
    @ObservedObject var workspace: WorkspaceState

    func makeCoordinator() -> MarkdownPreviewBridge {
        MarkdownPreviewBridge(workspace: workspace)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false

        let textView = NSTextView()
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 14, height: 18)
        textView.linkTextAttributes = [
            .foregroundColor: NSColor.linkColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
        ]
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false

        scrollView.documentView = textView
        textView.frame = NSRect(origin: .zero, size: scrollView.contentSize)
        textView.textContainer?.containerSize = NSSize(
            width: scrollView.contentSize.width,
            height: .greatestFiniteMagnitude
        )
        context.coordinator.textView = textView
        context.coordinator.scrollView = scrollView
        context.coordinator.installScrollObserver()
        context.coordinator.attachToSyncScroll()
        context.coordinator.render(text: workspace.previewText)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.render(text: workspace.previewText)
    }
}

/// 渲染 Markdown 到 NSTextView，并维护行级锚点用于行级同步滚动（比例映射兜底）。
final class MarkdownPreviewBridge: NSObject, @unchecked Sendable {
    private weak var workspace: WorkspaceState?
    weak var textView: NSTextView?
    weak var scrollView: NSScrollView?
    private var scrollObserver: NSObjectProtocol?
    private var lastRendered: String?

    /// 当前渲染产物的行锚点表（源码行号 → 富文本字符偏移）。
    private var lineAnchors: [(line: Int, offset: Int)] = []

    init(workspace: WorkspaceState) {
        self.workspace = workspace
        super.init()
    }

    func attachToSyncScroll() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.workspace?.syncScroll.markdownPreview = self
        }
    }

    func installScrollObserver() {
        guard let clipView = scrollView?.contentView else { return }
        clipView.postsBoundsChangedNotifications = true
        scrollObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: clipView,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.workspace?.syncScroll.previewDidScroll(line: self.topLine, ratio: self.scrollRatio)
            }
        }
    }

    /// Re-renders the attributed string when the (debounced) source text changed.
    @MainActor
    func render(text: String) {
        guard text != lastRendered, let textView else { return }
        lastRendered = text
        let rendered = MarkdownRenderer.render(text)
        lineAnchors = rendered.lineAnchors
        textView.textStorage?.setAttributedString(rendered.string)
    }

    // MARK: - 行级锚点映射

    /// 行号 → 预览字符偏移（在相邻锚点间线性插值）。
    private func offsetForLine(_ line: Int) -> Int? {
        guard !lineAnchors.isEmpty else { return nil }
        if line <= lineAnchors[0].line { return lineAnchors[0].offset }
        for i in 1..<lineAnchors.count {
            let a = lineAnchors[i - 1], b = lineAnchors[i]
            if line <= b.line {
                let span = max(1, b.line - a.line)
                let frac = CGFloat(line - a.line) / CGFloat(span)
                return a.offset + Int(frac * CGFloat(b.offset - a.offset))
            }
        }
        return lineAnchors.last?.offset
    }

    /// 预览字符偏移 → 行号（在相邻锚点间线性插值）。
    private func lineForOffset(_ offset: Int) -> Int? {
        guard !lineAnchors.isEmpty else { return nil }
        if offset <= lineAnchors[0].offset { return lineAnchors[0].line }
        for i in 1..<lineAnchors.count {
            let a = lineAnchors[i - 1], b = lineAnchors[i]
            if offset <= b.offset {
                let span = max(1, b.offset - a.offset)
                let frac = CGFloat(offset - a.offset) / CGFloat(span)
                return a.line + Int((frac * CGFloat(b.line - a.line)).rounded())
            }
        }
        return lineAnchors.last?.line
    }

    /// 预览可视区顶部对应的源码行号（无锚点时为 nil，回退比例映射）。
    @MainActor
    private var topLine: Int? {
        guard let scrollView, let textView,
              let layoutManager = textView.layoutManager,
              let container = textView.textContainer else { return nil }
        let inset = textView.textContainerInset.height
        let y = max(0, scrollView.contentView.bounds.origin.y - inset)
        let charIndex = layoutManager.characterIndex(
            for: CGPoint(x: 4, y: y),
            in: container,
            fractionOfDistanceBetweenInsertionPoints: nil
        )
        return lineForOffset(charIndex)
    }

    /// 滚动预览使指定源码行（1 起始）的内容出现在顶部；锚点可用返回 true。
    @MainActor
    @discardableResult
    func scrollTo(line: Int) -> Bool {
        guard let offset = offsetForLine(line),
              let scrollView, let textView,
              let layoutManager = textView.layoutManager,
              let container = textView.textContainer else { return false }
        let clamped = max(0, min(offset, textView.string.count))
        guard clamped < textView.string.count else { return false }
        let glyphRange = layoutManager.glyphRange(
            forCharacterRange: NSRange(location: clamped, length: 1),
            actualCharacterRange: nil
        )
        let rect = layoutManager.boundingRect(forGlyphRange: glyphRange, in: container)
        let y = rect.origin.y + textView.textContainerInset.height - 4
        let visible = scrollView.contentView.bounds.height
        let total = scrollView.documentView?.frame.height ?? (y + visible)
        scrollView.contentView.scroll(to: CGPoint(x: 0, y: max(0, min(y, max(0, total - visible)))))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        return true
    }

    // MARK: - 比例映射（兜底）

    @MainActor
    private var scrollRatio: CGFloat {
        guard let scrollView, let document = scrollView.documentView else { return 0 }
        let visible = scrollView.contentView.bounds.height
        let total = document.frame.height
        guard total > visible else { return 0 }
        return scrollView.contentView.bounds.origin.y / (total - visible)
    }

    /// Scrolls the preview to a relative vertical position (0...1).
    @MainActor
    func scrollTo(ratio: CGFloat) {
        guard let scrollView, let document = scrollView.documentView else { return }
        let visible = scrollView.contentView.bounds.height
        let total = document.frame.height
        guard total > visible else { return }
        let y = max(0, min(1, ratio)) * (total - visible)
        scrollView.contentView.scroll(to: CGPoint(x: 0, y: y))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    deinit {
        if let scrollObserver {
            NotificationCenter.default.removeObserver(scrollObserver)
        }
    }
}
