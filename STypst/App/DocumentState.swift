import AppKit
import Foundation

/// 单个打开文档的状态——一个标签页对应一个实例。
///
/// 每个文档持有自己的文本、诊断、光标位置与滚动同步协调器，
/// 标签页之间互不影响（各自保留编辑器视图与撤销栈）。
@MainActor
final class DocumentState: ObservableObject, Identifiable {
    let id = UUID()

    @Published var text: String
    /// Debounced copy of `text` that drives the previews (~250 ms after typing stops).
    @Published var previewText: String
    @Published var fileURL: URL?
    @Published var language: FileLanguage
    @Published var isDirty = false

    // Status bar
    @Published var cursorLine = 1
    @Published var cursorColumn = 1
    @Published var diagnostics: [TypstDiagnostic] = []

    /// 该文档自己的滚动同步协调器（编辑器与预览在此注册）。
    let syncScroll = SyncScrollCoordinator()

    private var debounceTask: Task<Void, Never>?

    var errorCount: Int { diagnostics.filter { $0.severity == "error" }.count }

    /// 标签页显示名。
    var displayName: String {
        fileURL?.lastPathComponent ?? "未命名"
    }

    /// 新建空文档（未命名 Typst）。
    init() {
        text = ""
        previewText = ""
        fileURL = nil
        language = .typst
    }

    /// 从磁盘打开文档。
    init(contentsOf url: URL) throws {
        let content = try String(contentsOf: url, encoding: .utf8)
        text = content
        previewText = content
        fileURL = url
        language = FileLanguage(url: url)
    }

    // MARK: - Text updates

    /// Called by the editor bridge whenever the text changes.
    func textDidChange() {
        isDirty = true
        // 编译延迟可在设置页调整（未设置时默认 250ms）。
        let stored = UserDefaults.standard.double(forKey: "compileDebounceMs")
        let debounceMs = stored > 0 ? Int(stored) : 250
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(debounceMs))
            guard !Task.isCancelled, let self else { return }
            self.previewText = self.text
        }
    }

    // MARK: - Save

    /// 保存：无路径时弹另存面板。返回是否已保存（取消另存返回 false）。
    @discardableResult
    func save() -> Bool {
        if let url = fileURL {
            return write(to: url)
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = language == .markdown ? "untitled.md" : "untitled.typ"
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        fileURL = url
        language = FileLanguage(url: url)
        return write(to: url)
    }

    private func write(to url: URL) -> Bool {
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            isDirty = false
            return true
        } catch {
            let alert = NSAlert(error: error)
            alert.runModal()
            return false
        }
    }
}
