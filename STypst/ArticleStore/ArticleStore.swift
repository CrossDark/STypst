import Foundation

/// 跨进程冲突（STypst + 其它编辑器 / sqlite3 CLI / Navicat / 任何写者）。
///
/// 乐观锁策略：调用方在 `load` 时拿到 `version`（= `updatedAt.timeIntervalSince1970`），
/// `save` 时必须带回 `expectedVersion`：
///   - DB 里 `updated_at` 没变 → 写入成功，更新 `version` 返回
///   - DB 里 `updated_at` 已被别人改 → 抛 `ArticleStoreError.conflict`，
///     UI 提示"该文章被其它程序修改"，让用户决定覆盖/重新加载。
///
/// 不靠"SQLite 文件锁"——WAL 下读不阻塞写，单进程内 in-memory 乐观锁才有意义。
struct StoredArticle {
    let article: Article
    /// 写入时回传用于乐观锁；当前实现 = `article.updatedAt.timeIntervalSince1970`
    let version: Double
}

/// 公共错误：UI 层 try-catch 后弹 NSAlert 用。
enum ArticleStoreError: LocalizedError {
    case openFailed(URL, underlying: Error)
    case conflict(articleID: UUID, currentVersion: Double, expectedVersion: Double)
    case busy(articleID: UUID, after: TimeInterval)
    case notFound(articleID: UUID)
    case unsupportedDriver(String)
    case other(String)

    var errorDescription: String? {
        switch self {
        case .openFailed(let url, let err):
            return "无法打开数据库 \(url.path): \(err.localizedDescription)"
        case .conflict(let id, let current, let expected):
            return "文章 \(id) 已被其它程序修改（当前版本 \(current)，预期 \(expected)）。\n请重新加载后再次保存。"
        case .busy(let id, let after):
            return "数据库正忙，文章 \(id) 等锁超过 \(Int(after))s。"
        case .notFound(let id):
            return "文章 \(id) 不存在。"
        case .unsupportedDriver(let name):
            return "不支持的数据库驱动: \(name)"
        case .other(let msg):
            return msg
        }
    }
}

/// Article / ArticleVersion 持久化抽象。
///
/// 协议方法是 `async throws` 的：实现里在后台队列跑 SQLite / MySQL，
/// UI 层 `Task { try await store.listArticles() }` 即可。
///
/// P1 只实现 SQLite（GRDB），P3 加 MySQL（SwiftMySQLClient）。
protocol ArticleStore: AnyObject {
    /// 显示名（"~/Library/Application Support/STypst/articles.sqlite" 等）
    var displayName: String { get }

    func listArticles() async throws -> [StoredArticle]
    func load(id: UUID) async throws -> StoredArticle?
    /// 乐观锁保存：`expectedVersion` 必须等于 DB 当前 `updated_at`。
    /// 失败抛 `ArticleStoreError.conflict`，UI 提示重载。
    func save(_ article: Article, expectedVersion: Double) async throws -> StoredArticle
    func delete(id: UUID) async throws

    /// 列出某文章的所有版本，按 `createdAt DESC` 排。
    func listVersions(articleID: UUID) async throws -> [ArticleVersion]
    /// 取一个版本的快照。
    func loadVersion(id: UUID) async throws -> ArticleVersion?
    /// ⌘⇧S 触发：存一版快照（content + metadata 一起存全量）。
    func saveVersion(articleID: UUID, draft: VersionDraft, content: String, metadata: ArticleMetadata) async throws -> ArticleVersion
    /// 删一个版本。
    func deleteVersion(id: UUID) async throws

    /// 关闭连接（drop 写锁、释放 fd）。WorkspaceState 切模式时调。
    func close() async
}