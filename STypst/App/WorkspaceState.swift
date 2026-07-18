import AppKit
import Foundation
import UniformTypeIdentifiers

/// Language of the currently edited document.
///
/// FTML（Wikidot markup）目前没有现成 tree-sitter grammar，所以走 .plain
/// 走无高亮；后续若想给 FTML 写正式高亮，需要新加一个 SPM grammar 包
/// 或 fork CodeEditLanguages 加上 FTML 节点定义。
enum FileLanguage: String {
    case typst
    case markdown
    case wikidot       // FTML (Wikidot markup)
    case plain

    init(url: URL?) {
        switch url?.pathExtension.lowercased() {
        case "typ": self = .typst
        case "md", "markdown": self = .markdown
        case "ftml", "wikidot": self = .wikidot
        default: self = .plain
        }
    }

    var displayName: String {
        switch self {
        case .typst: return "Typst"
        case .markdown: return "Markdown"
        case .wikidot: return "FTML (Wikidot)"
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

/// 工作区级状态：打开的文档集合（标签页）、文件夹上下文与各面板开关。
/// 文档级状态（文本/诊断/光标）在 ``DocumentState`` 中。
@MainActor
final class WorkspaceState: ObservableObject {
    // 标签页
    @Published var documents: [DocumentState] = []
    @Published var selectedDocumentID: DocumentState.ID?

    // 文件夹模式
    @Published var folderURL: URL?

    // Panels
    @Published var showNavigator = true
    @Published var showGitPanel = true
    @Published var showPreview = true

    /// 同步滚动开关（应用到所有文档；新建文档继承当前值）。
    var syncScrollEnabled = true {
        didSet { documents.forEach { $0.syncScroll.isEnabled = syncScrollEnabled } }
    }

    let git = GitService()
    let fileTree = FileTreeModel()
    let recents = RecentFilesService()

    /// Single-file mode hides navigator/git panels entirely.
    var isSingleFileMode: Bool { folderURL == nil }

    /// 当前选中的文档（不变式：documents 永不为空）。
    var currentDocument: DocumentState {
        if let selected = documents.first(where: { $0.id == selectedDocumentID }) {
            return selected
        }
        return documents[0]
    }

    /// 欢迎页应当出现的条件：未打开文件夹，且当前标签页是「未保存、未编辑」的占位文档。
    /// 有这个条件，MainWindowView 会用 WelcomeView 替代编辑区。
    var shouldShowWelcome: Bool {
        guard folderURL == nil else { return false }
        guard let id = selectedDocumentID,
              let doc = documents.first(where: { $0.id == id }) else { return true }
        return doc.fileURL == nil && doc.text.isEmpty
    }

    /// 打开最近列表里的某条（菜单/welcome 都会用）。
    func openRecent(_ item: RecentItem) {
        switch item.kind {
        case .file:
            folderURL = nil
            git.setFolder(nil)
            open(url: item.url)
        case .folder:
            folderURL = item.url
            fileTree.load(root: item.url)
            git.setFolder(item.url)
        }
        recents.add(url: item.url, kind: item.kind)
    }

    init() {
        newFile()
    }

    // MARK: - 标签页管理

    /// 新建未命名文档并选中。
    func newFile() {
        let doc = DocumentState()
        doc.syncScroll.isEnabled = syncScrollEnabled
        documents.append(doc)
        selectedDocumentID = doc.id
    }

    /// 打开文件为新标签页；已打开则切换选中。
    func open(url: URL) {
        if let existing = documents.first(where: { $0.fileURL == url }) {
            selectedDocumentID = existing.id
            return
        }
        do {
            let doc = try DocumentState(contentsOf: url)
            doc.syncScroll.isEnabled = syncScrollEnabled
            documents.append(doc)
            selectedDocumentID = doc.id
        } catch {
            let alert = NSAlert(error: error)
            alert.runModal()
        }
    }

    /// 关闭标签页；有未存储更改时先确认。
    func close(_ doc: DocumentState) {
        guard let index = documents.firstIndex(where: { $0.id == doc.id }) else { return }
        if doc.isDirty, !confirmClose(doc) { return }
        documents.remove(at: index)
        if documents.isEmpty {
            newFile()
            return
        }
        if selectedDocumentID == doc.id {
            selectedDocumentID = documents[min(index, documents.count - 1)].id
        }
    }

    /// 关闭确认：存储 / 不存储 / 取消。返回 true 表示可以关闭。
    private func confirmClose(_ doc: DocumentState) -> Bool {
        let alert = NSAlert()
        alert.messageText = "是否存储对“\(doc.displayName)”的更改？"
        alert.informativeText = "关闭标签页后，未存储的更改将丢失。"
        alert.addButton(withTitle: "存储")
        alert.addButton(withTitle: "不存储")
        alert.addButton(withTitle: "取消")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            return doc.save()
        case .alertSecondButtonReturn:
            return true
        default:
            return false
        }
    }

    // MARK: - 面板命令

    func openFilePanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        // Direct file open => single-file mode (side bars hidden).
        folderURL = nil
        git.setFolder(nil)
        recents.add(url: url, kind: .file)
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
        recents.add(url: url, kind: .folder)
    }

    func saveFile() {
        currentDocument.save()
    }
}
