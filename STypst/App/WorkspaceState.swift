import AppKit
import Foundation
import UniformTypeIdentifiers

/// Language of the currently edited document.
enum FileLanguage: String {
    case typst
    case markdown
    case plain

    init(url: URL?) {
        switch url?.pathExtension.lowercased() {
        case "typ": self = .typst
        case "md", "markdown": self = .markdown
        default: self = .plain
        }
    }

    var displayName: String {
        switch self {
        case .typst: return "Typst"
        case .markdown: return "Markdown"
        case .plain: return "纯文本"
        }
    }
}

/// One compiler diagnostic reported by the Typst preview.
struct TypstDiagnostic: Identifiable, Equatable {
    let id = UUID()
    var line: Int
    var column: Int
    var severity: String
    var message: String
}

/// Central workspace/document state, CodeEdit-style single source of truth.
@MainActor
final class WorkspaceState: ObservableObject {
    // Document
    @Published var text: String = ""
    /// Debounced copy of `text` that drives the previews (~250 ms after typing stops).
    @Published var previewText: String = ""
    @Published var fileURL: URL?
    @Published var folderURL: URL?
    @Published var language: FileLanguage = .typst
    @Published var isDirty = false

    // Status bar
    @Published var cursorLine = 1
    @Published var cursorColumn = 1
    @Published var diagnostics: [TypstDiagnostic] = []

    // Panels
    @Published var showNavigator = true
    @Published var showGitPanel = true
    @Published var showPreview = true

    let syncScroll = SyncScrollCoordinator()
    let git = GitService()
    let fileTree = FileTreeModel()

    /// Single-file mode hides navigator/git panels entirely.
    var isSingleFileMode: Bool { folderURL == nil }

    var errorCount: Int { diagnostics.filter { $0.severity == "error" }.count }

    private var debounceTask: Task<Void, Never>?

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

    // MARK: - File commands

    func newFile() {
        text = ""
        previewText = ""
        fileURL = nil
        language = .typst
        diagnostics = []
        isDirty = false
    }

    func openFilePanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        // Direct file open => single-file mode (side bars hidden).
        folderURL = nil
        git.setFolder(nil)
        open(url: url)
    }

    func openFolderPanel() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        folderURL = url
        fileTree.load(root: url)
        git.setFolder(url)
    }

    /// Opens a file, keeping the current folder context (used by the navigator).
    func open(url: URL) {
        do {
            let content = try String(contentsOf: url, encoding: .utf8)
            text = content
            previewText = content
            fileURL = url
            language = FileLanguage(url: url)
            diagnostics = []
            isDirty = false
        } catch {
            let alert = NSAlert(error: error)
            alert.runModal()
        }
    }

    func saveFile() {
        if let url = fileURL {
            write(to: url)
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = language == .markdown ? "untitled.md" : "untitled.typ"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        fileURL = url
        language = FileLanguage(url: url)
        write(to: url)
    }

    private func write(to url: URL) {
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            isDirty = false
        } catch {
            let alert = NSAlert(error: error)
            alert.runModal()
        }
    }
}
