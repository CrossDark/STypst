import AppKit
import Foundation

/// 单个打开文档的状态——一个标签页对应一个实例。
///
/// 每个文档持有自己的文本、诊断、光标位置与滚动同步协调器，
/// 标签页之间互不影响（各自保留编辑器视图与撤销栈）。
///
/// **来源可以是文件 OR 数据库文章**：
/// - 文件模式：``source == .file(URL)``，``articleID == nil``
/// - 数据库模式：``source == .article(UUID)``，``articleStore`` 不为 nil
/// 两者并存：同一 workspace 一时刻只一种模式，但代码层面两种都支持，
/// 方便后续"同 workspace 混合 tab"（暂未启用）。
@MainActor
final class DocumentState: ObservableObject, Identifiable {
    let id = UUID()

    @Published var text: String
    /// Debounced copy of `text` that drives the previews (~250 ms after typing stops).
    @Published var previewText: String
    @Published var fileURL: URL?
    @Published var language: FileLanguage
    @Published var isDirty = false

    // MARK: - 数据库文章相关

    /// 文章 ID（文件模式为 nil）
    @Published var articleID: UUID?
    /// 文章 store 引用（文件模式为 nil；workspace 持有强引用，本类也持一份方便
    /// 直接 save/load，避免每次都绕 workspace）
    var articleStore: ArticleStore?
    /// 文章元信息（数据库模式专用；列表/侧栏用，编辑走 metadata sheet）
    @Published var metadata: ArticleMetadata
    /// 加载时的 updatedAt（乐观锁）。保存时回传，DB 比对发现改了抛 conflict。
    private var articleVersion: Double?
    /// 当前文章快照（用于 dirty 检测 + save 拿最新 title/metadata）
    private var savedSnapshot: Article?

    // Status bar
    @Published var cursorLine = 1
    @Published var cursorColumn = 1
    @Published var diagnostics: [TypstDiagnostic] = []

    /// 该文档自己的滚动同步协调器（编辑器与预览在此注册）。
    let syncScroll = SyncScrollCoordinator()

    private var debounceTask: Task<Void, Never>?
    private var autoSaveTask: Task<Void, Never>?

    var errorCount: Int { diagnostics.filter { $0.severity == "error" }.count }

    /// 标签页显示名。
    var displayName: String {
        if let snap = savedSnapshot { return snap.title }
        return fileURL?.lastPathComponent ?? "未命名"
    }

    /// 是否为数据库文章 tab（决定 save 走 store 还是写文件）
    var isArticle: Bool { articleID != nil && articleStore != nil }

    // MARK: - 初始化

    /// 新建空文档（未命名 Typst）
    init() {
        text = ""
        previewText = ""
        fileURL = nil
        language = .typst
        articleID = nil
        articleStore = nil
        metadata = .empty
    }

    /// 从磁盘打开文档
    init(contentsOf url: URL) throws {
        let content = try String(contentsOf: url, encoding: .utf8)
        text = content
        previewText = content
        fileURL = url
        language = FileLanguage(url: url)
        articleID = nil
        articleStore = nil
        metadata = .empty
    }

    /// 数据库文章工厂：从 store 加载一个 article 成 tab
    static func article(_ article: Article, store: ArticleStore) -> DocumentState {
        let doc = DocumentState()
        doc.text = article.content
        doc.previewText = article.content
        doc.fileURL = nil
        doc.language = .typst
        doc.articleID = article.id
        doc.articleStore = store
        doc.metadata = article.metadata
        doc.savedSnapshot = article
        doc.articleVersion = article.updatedAt.timeIntervalSince1970
        return doc
    }

    // MARK: - 文本变化

    /// Called by the editor bridge whenever the text changes.
    ///
    /// 触发两件去抖任务：
    /// 1. 预览文本同步（默认 250ms 可在设置页改）
    /// 2. 自动保存（如果开启 + 已有文件路径，默认 1500ms；数据库 tab 不自动保存，
    ///    走 ⌘S 手动，避免和其它程序冲突时静默覆盖）
    func textDidChange() {
        isDirty = true
        let stored = UserDefaults.standard.double(forKey: "compileDebounceMs")
        let debounceMs = stored > 0 ? Int(stored) : 250
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(debounceMs))
            guard !Task.isCancelled, let self else { return }
            self.previewText = self.text
        }
        // 自动保存：仅文件模式触发
        if autoSaveEnabled, fileURL != nil {
            autoSaveTask?.cancel()
            autoSaveTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(1500))
                guard !Task.isCancelled, let self else { return }
                self.autoSaveSilently()
            }
        }
    }

    /// 静默保存（不弹 alert，写失败时只在控制台留痕）。
    /// 自动保存不应该打扰用户；手动 ⌘S 仍走 ``save()``，会弹错误。
    private func autoSaveSilently() {
        guard let url = fileURL else { return }
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            isDirty = false
        } catch {
            NSLog("STypst auto-save failed for \(url.path): \(error)")
        }
    }

    // 自动保存开关：默认开，可在设置页关。
    var autoSaveEnabled: Bool {
        let stored = UserDefaults.standard.object(forKey: "autoSaveEnabled") as? Bool
        return stored ?? true
    }

    // MARK: - 保存

    /// 保存：file 模式写文件；article 模式走 store.save + 乐观锁。
    ///
    /// 数据库模式返回 `Task<Bool, Never>` 而不是 `Bool`：ArticleStore 操作
    /// 是 async，菜单/alert 等同步上下文拿不到结果。调用方可以 fire-and-forget
    /// （`Task { _ = await doc.save() }`），结果异步回写 `isDirty` + 错误弹 alert。
    @discardableResult
    func save() -> Task<Bool, Never> {
        if isArticle {
            return saveArticle()
        }
        return Task { self.saveFile() }
    }

    private func saveFile() -> Bool {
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

    /// 数据库模式保存：拿当前 savedSnapshot 作底，content 用最新 text，
    /// 通过 ``ArticleStore/save(_:expectedVersion:)`` 走乐观锁。
    /// 冲突 / 忙碌 / IO 失败都弹 NSAlert。返回 Task，调用方可以 await。
    private func saveArticle() -> Task<Bool, Never> {
        let articleID = self.articleID
        let store = self.articleStore
        let version = self.articleVersion ?? 0
        let base = savedSnapshot ?? Article(
            id: articleID ?? UUID(),
            title: metadata.title,
            content: text,
            metadata: metadata
        )
        let updated = Article(
            id: base.id,
            title: base.title,
            content: text,
            metadata: metadata,
            createdAt: base.createdAt,
            updatedAt: Date()
        )
        return Task { [weak self] in
            guard let articleID, let store else { return false }
            do {
                let stored = try await store.save(updated, expectedVersion: version)
                await MainActor.run {
                    self?.savedSnapshot = stored.article
                    self?.articleVersion = stored.version
                    self?.metadata = stored.article.metadata
                    self?.isDirty = false
                }
                return true
            } catch let err as ArticleStoreError {
                await MainActor.run {
                    let alert = NSAlert(error: err)
                    alert.runModal()
                }
                _ = articleID  // silence unused-let warning
                return false
            } catch {
                await MainActor.run {
                    let alert = NSAlert(error: error)
                    alert.runModal()
                }
                return false
            }
        }
    }

    /// 数据库模式：从 store 重新加载，丢弃本地未保存修改。乐观锁冲突时
    /// 给用户一个"强制覆盖"选项——P2 再做，TODO 留给后续阶段。
    func reloadFromStore() async {
        guard let articleID, let store = articleStore else { return }
        do {
            if let stored = try await store.load(id: articleID) {
                self.text = stored.article.content
                self.previewText = stored.article.content
                self.metadata = stored.article.metadata
                self.savedSnapshot = stored.article
                self.articleVersion = stored.version
                self.isDirty = false
            }
        } catch {
            NSLog("STypst reload failed: \(error)")
        }
    }
}