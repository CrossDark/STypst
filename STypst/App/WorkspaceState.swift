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

/// 当前工作区模式。
///
/// - `.file` / `.folder`: 跟以前一样，纯文件系统（保留旧行为不动）
/// - `.database`: 数据库 workspace，文章来自 `articleStore`，Navigator 渲染文章列表
///
/// 一个 workspace 同一时刻只能处于一种模式；切换会关掉前一个 store 的连接。
enum WorkspaceMode: Equatable {
    case file           // 单文件 / 还没打开任何文件夹
    case folder(URL)
    case database       // articleStore != nil

    static func == (lhs: WorkspaceMode, rhs: WorkspaceMode) -> Bool {
        switch (lhs, rhs) {
        case (.file, .file): return true
        case (.folder(let a), .folder(let b)): return a == b
        case (.database, .database): return true
        default: return false
        }
    }
}

/// 工作区级状态：打开的文档集合（标签页）、文件夹上下文与各面板开关。
/// 文档级状态（文本/诊断/光标）在 ``DocumentState`` 中。
@MainActor
final class WorkspaceState: ObservableObject {
    // 标签页
    @Published var documents: [DocumentState] = []
    @Published var selectedDocumentID: DocumentState.ID?

    // 当前模式（替代原来的 `folderURL?`，但保留向后兼容的 folderURL getter）
    @Published private(set) var mode: WorkspaceMode = .file

    // 数据库 workspace 的 store（只读引用，避免 .folder 模式下也持有连接）
    private(set) var articleStore: ArticleStore?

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

    /// 兼容旧代码：folderURL 仍然是文件夹模式下的根 URL，其它模式返回 nil。
    var folderURL: URL? {
        if case .folder(let url) = mode { return url }
        return nil
    }

    /// 兼容旧代码：单文件模式 = .file（无文件夹、无数据库）
    var isSingleFileMode: Bool {
        if case .file = mode { return true }
        return false
    }

    /// 兼容旧代码：欢迎页只在没有任何文档、且不是数据库 workspace 时显示
    /// （数据库 workspace 进入就显示空文章列表）
    var shouldShowWelcome: Bool {
        switch mode {
        case .file: return documents.isEmpty
        case .folder: return false
        case .database: return false
        }
    }

    /// 当前选中的文档（不变式：documents 永不为空）。
    var currentDocument: DocumentState {
        if let selected = documents.first(where: { $0.id == selectedDocumentID }) {
            return selected
        }
        return documents[0]
    }

    /// 打开最近列表里的某条（菜单/welcome 都会用）。
    func openRecent(_ item: RecentItem) {
        switch item.kind {
        case .file:
            setMode(.file)
            git.setFolder(nil)
            open(url: item.url)
        case .folder:
            setMode(.folder(item.url))
            fileTree.load(root: item.url)
            git.setFolder(item.url)
        case .database:
            // 还没存过 db 路径到 recents（P2 再做 db recents），先 no-op。
            break
        }
        recents.add(url: item.url, kind: item.kind)
    }

    init() {
        newFile()
    }

    // MARK: - 模式切换

    /// 切到新模式。`.database` 模式需要先有 `articleStore`。
    /// 切换会清空现有 documents（防跨模式脏数据）；调用方在切前应确认无 dirty tab。
    func setMode(_ newMode: WorkspaceMode, articleStore: ArticleStore? = nil) {
        if case .database = newMode, articleStore == nil {
            assertionFailure("setMode(.database) 必须传 articleStore")
            return
        }
        // 关闭旧 store
        if let old = articleStore {
            Task { await old.close() }
        }
        self.articleStore = articleStore
        self.mode = newMode
        // 切模式时清掉旧 tabs（避免 file → database 时残留 file docs）
        documents.removeAll()
        selectedDocumentID = nil
        // 切到非 .folder 模式时清掉 fileTree 监听
        if case .folder = newMode {
            // fileTree 加载由调用方负责
        }
    }

    /// 打开 SQLite 文件作为 database workspace。
    /// 文件不存在会创建；打开失败弹 NSAlert。
    func openDatabase(url: URL) {
        do {
            let store = try SQLiteArticleStore(url: url)
            setMode(.database, articleStore: store)
            recents.add(url: url, kind: .database)
        } catch {
            let alert = NSAlert(error: error)
            alert.runModal()
        }
    }

    // MARK: - 标签页管理

    /// 新建未命名文档并选中（单文件模式专用）。
    func newFile() {
        // 数据库模式下"新建文件"语义是"新建文章"，走 addArticle
        if case .database = mode, let store = articleStore {
            addArticle(store: store)
            return
        }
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

    /// 数据库模式：新建一篇文章并打开编辑。
    func addArticle(store: ArticleStore, initialTitle: String = "未命名文章") {
        let article = Article(title: initialTitle, metadata: .empty)
        documents.append(DocumentState.article(article, store: store))
        if let last = documents.last {
            selectedDocumentID = last.id
        }
    }

    /// 数据库模式：把 store 里的某文章加载成 tab。
    func openArticle(_ stored: StoredArticle, store: ArticleStore) {
        if let existing = documents.first(where: { $0.articleID == stored.article.id }) {
            selectedDocumentID = existing.id
            return
        }
        documents.append(DocumentState.article(stored.article, store: store))
        if let last = documents.last {
            selectedDocumentID = last.id
        }
    }

    /// 关闭标签页；有未存储更改时先确认。
    func close(_ doc: DocumentState) {
        guard let index = documents.firstIndex(where: { $0.id == doc.id }) else { return }
        if doc.isDirty, !confirmClose(doc) { return }
        documents.remove(at: index)
        if documents.isEmpty {
            // 切回 .file 模式并新建一个空 doc（保持不变式）
            if case .database = mode {
                setMode(.file)
            }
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
            // fire-and-forget；doc.save() 内部把 isDirty 回写 / 错误弹 alert
            _ = doc.save()
            return true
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
        setMode(.file)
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
        setMode(.folder(url))
        fileTree.load(root: url)
        git.setFolder(url)
        recents.add(url: url, kind: .folder)
    }

    /// 数据库模式：弹文件选择器选 .sqlite 文件。P1 限定 SQLite，
    /// P3 改成 driver 选择 + MySQL 连接参数。
    func openDatabasePanel() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [UTType(filenameExtension: "sqlite") ?? .data,
                                     UTType(filenameExtension: "db") ?? .data]
        panel.title = "选择数据库文件"
        panel.prompt = "打开"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        openDatabase(url: url)
    }

    func saveFile() {
        // fire-and-forget；doc.save() 内部走 async store.save
        _ = currentDocument.save()
    }
}