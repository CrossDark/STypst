import AppKit
import SwiftUI

/// Native Markdown preview: swift-markdown AST → NSAttributedString → read-only NSTextView.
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

/// Renders Markdown into the text view and exposes proportional scrolling.
final class MarkdownPreviewBridge: NSObject, @unchecked Sendable {
    private weak var workspace: WorkspaceState?
    weak var textView: NSTextView?
    weak var scrollView: NSScrollView?
    private var scrollObserver: NSObjectProtocol?
    private var lastRendered: String?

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
                self.workspace?.syncScroll.previewDidScroll(ratio: self.scrollRatio)
            }
        }
    }

    /// Re-renders the attributed string when the (debounced) source text changed.
    @MainActor
    func render(text: String) {
        guard text != lastRendered, let textView else { return }
        lastRendered = text
        let rendered = MarkdownRenderer.render(text)
        textView.textStorage?.setAttributedString(rendered)
    }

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
