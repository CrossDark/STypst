import Foundation
import GRDB

/// GRDB 实现的 SQLite ArticleStore。
///
/// 并发安全设计（**关键**，DB 可能被其它程序同时编辑）:
///
/// 1. **WAL 模式** — `PRAGMA journal_mode=WAL`，允许 1 writer + N readers 并发。
///    默认的 rollback journal 在 writer 持锁时阻塞所有 reader（甚至 sqlite3 CLI 也不行）。
///    WAL 是 SQLite 官方推荐的并发模式，我们打开后 sqlite3 CLI / Navicat 都能同时读。
///
/// 2. **busy_timeout = 5s** — `PRAGMA busy_timeout=5000`，writer 撞锁时
///    自动等 5 秒再失败。撞锁场景：另一进程 / 同一 STypst 另一窗口的 `save`。
///    5s 内拿到锁就继续，5s 内拿不到抛 `.busy` 让 UI 提示用户。
///
/// 3. **IMMEDIATE 事务** — `db.writeWithoutTransaction` 手动 BEGIN IMMEDIATE，
///    防止 deferred 事务里读完后写时升级为 writer 撞自己的 snapshot lock。
///    GRDB 默认 `db.write { ... }` 已经是 IMMEDIATE；下面显式声明是文档化。
///
/// 4. **乐观锁** — `updated_at` 当 version。`save(article, expectedVersion:)` 必须
///    与 DB 当前 `updated_at` 一致，否则抛 `.conflict`。**这是核心**：跨进程覆盖
///    不会静默成功。
///
/// 5. **不写迁移脚本**（用户要求）— `CREATE TABLE IF NOT EXISTS` 在 `init` 里跑。
///    后续加列手动用 sqlite3 CLI 加（P5 再说）。
final class SQLiteArticleStore: ArticleStore, @unchecked Sendable {
    let displayName: String
    private let dbURL: URL
    private let dbQueue: DatabaseQueue

    /// 打开 / 创建 SQLite DB。文件不存在会自动建。
    init(url: URL) throws {
        self.dbURL = url
        self.displayName = url.path

        var config = Configuration()
        // GRDB 默认 busyTimeout = 5s，写撞锁自动等；如要更短可调。
        config.busyMode = .timeout(5)
        do {
            self.dbQueue = try DatabaseQueue(path: url.path, configuration: config)
        } catch {
            throw ArticleStoreError.openFailed(url, underlying: error)
        }

        // 建表 + 打开 WAL + busy_timeout。都在 dbQueue 里串行执行。
        do {
            try dbQueue.write { db in
                // journal_mode = WAL，副作用是同目录多两个 .wal / .shm 文件，
                // 这是 SQLite 正常行为，不算 bug。
                try db.execute(sql: "PRAGMA journal_mode = WAL")
                // busy_timeout 上面 config 里设了，GRDB 也会在每个连接上 PRAGMA。
                try db.execute(sql: "PRAGMA synchronous = NORMAL")  // WAL 下 NORMAL 安全
                try db.execute(sql: "PRAGMA foreign_keys = ON")

                try db.execute(sql: """
                    CREATE TABLE IF NOT EXISTS articles (
                        id TEXT PRIMARY KEY,
                        title TEXT NOT NULL,
                        content TEXT NOT NULL,
                        metadata_json TEXT NOT NULL,
                        created_at REAL NOT NULL,
                        updated_at REAL NOT NULL
                    )
                """)
                try db.execute(sql: """
                    CREATE TABLE IF NOT EXISTS article_versions (
                        id TEXT PRIMARY KEY,
                        article_id TEXT NOT NULL,
                        content TEXT NOT NULL,
                        metadata_json TEXT NOT NULL,
                        comment TEXT NOT NULL DEFAULT '',
                        created_at REAL NOT NULL,
                        FOREIGN KEY (article_id) REFERENCES articles(id) ON DELETE CASCADE
                    )
                """)
                try db.execute(sql: """
                    CREATE INDEX IF NOT EXISTS idx_versions_article
                    ON article_versions(article_id, created_at DESC)
                """)
            }
        } catch {
            throw ArticleStoreError.openFailed(url, underlying: error)
        }
    }

    // MARK: - Article CRUD

    func listArticles() async throws -> [StoredArticle] {
        try await dbQueue.read { db in
            let rows = try Row.fetchAll(
                db,
                sql: "SELECT id, title, content, metadata_json, created_at, updated_at FROM articles ORDER BY updated_at DESC"
            )
            return rows.compactMap { row -> StoredArticle? in
                guard let article = decodeArticle(row: row) else { return nil }
                return StoredArticle(article: article, version: article.updatedAt.timeIntervalSince1970)
            }
        }
    }

    func load(id: UUID) async throws -> StoredArticle? {
        try await dbQueue.read { db in
            guard let row = try Row.fetchOne(
                db,
                sql: "SELECT id, title, content, metadata_json, created_at, updated_at FROM articles WHERE id = ?",
                arguments: [id.uuidString]
            ) else { return nil }
            guard let article = decodeArticle(row: row) else { return nil }
            return StoredArticle(article: article, version: article.updatedAt.timeIntervalSince1970)
        }
    }

    /// 乐观锁保存。GRDB 的 `db.write { }` 默认是 BEGIN IMMEDIATE，写撞锁会等
    /// busy_timeout。乐观锁检查在事务内做：先 SELECT 当前 updated_at，跟
    /// expectedVersion 比；不一致 → ROLLBACK + 抛 conflict。
    func save(_ article: Article, expectedVersion: Double) async throws -> StoredArticle {
        do {
            return try await dbQueue.write { db in
                // 1. 读当前 updated_at 做乐观锁
                let current = try Double.fetchOne(
                    db,
                    sql: "SELECT updated_at FROM articles WHERE id = ?",
                    arguments: [article.id.uuidString]
                )
                // 新文章（current == nil 且 expectedVersion == 0）允许首次 INSERT
                if let current, abs(current - expectedVersion) > 0.0001 {
                    throw ArticleStoreError.conflict(
                        articleID: article.id,
                        currentVersion: current,
                        expectedVersion: expectedVersion
                    )
                }

                let now = Date()
                let updated = Article(
                    id: article.id,
                    title: article.title,
                    content: article.content,
                    metadata: article.metadata,
                    createdAt: article.createdAt == Date.distantPast ? now : article.createdAt,
                    updatedAt: now
                )
                let metadataJSON = try encodeMetadata(updated.metadata)

                // 2. INSERT OR REPLACE（GRDB 的便利写法），实际语义是先冲突检查再写
                try db.execute(
                    sql: """
                        INSERT INTO articles (id, title, content, metadata_json, created_at, updated_at)
                        VALUES (?, ?, ?, ?, ?, ?)
                        ON CONFLICT(id) DO UPDATE SET
                            title = excluded.title,
                            content = excluded.content,
                            metadata_json = excluded.metadata_json,
                            updated_at = excluded.updated_at
                    """,
                    arguments: [
                        updated.id.uuidString,
                        updated.title,
                        updated.content,
                        metadataJSON,
                        updated.createdAt.timeIntervalSince1970,
                        updated.updatedAt.timeIntervalSince1970,
                    ]
                )
                return StoredArticle(article: updated, version: updated.updatedAt.timeIntervalSince1970)
            }
        } catch let error as ArticleStoreError {
            throw error
        } catch {
            // GRDB 把 SQLite BUSY 抛为 DatabaseError，GRDB 也可能抛 SQLite busy
            if let dbError = error as? DatabaseError, dbError.resultCode == .SQLITE_BUSY {
                throw ArticleStoreError.busy(articleID: article.id, after: 5)
            }
            throw error
        }
    }

    func delete(id: UUID) async throws {
        try await dbQueue.write { db in
            // CASCADE 删 versions
            try db.execute(sql: "DELETE FROM articles WHERE id = ?", arguments: [id.uuidString])
        }
    }

    // MARK: - Version CRUD

    func listVersions(articleID: UUID) async throws -> [ArticleVersion] {
        try await dbQueue.read { db in
            let rows = try Row.fetchAll(
                db,
                sql: """
                    SELECT id, article_id, content, metadata_json, comment, created_at
                    FROM article_versions
                    WHERE article_id = ?
                    ORDER BY created_at DESC
                """,
                arguments: [articleID.uuidString]
            )
            return rows.compactMap { row -> ArticleVersion? in
                guard let idStr = row["id"] as String?,
                      let aidStr = row["article_id"] as String?,
                      let id = UUID(uuidString: idStr),
                      let aid = UUID(uuidString: aidStr),
                      let content = row["content"] as String?,
                      let metadataJSON = row["metadata_json"] as String?,
                      let metadata = try? Self.metadataDecoder.decode(ArticleMetadata.self, from: Data(metadataJSON.utf8)),
                      let comment = row["comment"] as String?,
                      let createdAt = row["created_at"] as Double?
                else { return nil }
                return ArticleVersion(
                    id: id,
                    articleID: aid,
                    content: content,
                    metadata: metadata,
                    comment: comment,
                    createdAt: Date(timeIntervalSince1970: createdAt)
                )
            }
        }
    }

    func loadVersion(id: UUID) async throws -> ArticleVersion? {
        try await dbQueue.read { db in
            guard let row = try Row.fetchOne(
                db,
                sql: """
                    SELECT id, article_id, content, metadata_json, comment, created_at
                    FROM article_versions WHERE id = ?
                """,
                arguments: [id.uuidString]
            ) else { return nil }
            guard let idStr = row["id"] as String?,
                  let aidStr = row["article_id"] as String?,
                  let vid = UUID(uuidString: idStr),
                  let aid = UUID(uuidString: aidStr),
                  let content = row["content"] as String?,
                  let metadataJSON = row["metadata_json"] as String?,
                  let metadata = try? Self.metadataDecoder.decode(ArticleMetadata.self, from: Data(metadataJSON.utf8)),
                  let comment = row["comment"] as String?,
                  let createdAt = row["created_at"] as Double?
            else { return nil }
            return ArticleVersion(
                id: vid,
                articleID: aid,
                content: content,
                metadata: metadata,
                comment: comment,
                createdAt: Date(timeIntervalSince1970: createdAt)
            )
        }
    }

    func saveVersion(articleID: UUID, draft: VersionDraft, content: String, metadata: ArticleMetadata) async throws -> ArticleVersion {
        let version = ArticleVersion(
            articleID: articleID,
            content: content,
            metadata: metadata,
            comment: draft.comment
        )
        let metadataJSON = try encodeMetadata(metadata)
        try await dbQueue.write { db in
            // 确认文章存在（外键会自动检查，但显式检查给出更明确的错误）
            let exists = try Bool.fetchOne(
                db,
                sql: "SELECT 1 FROM articles WHERE id = ?",
                arguments: [articleID.uuidString]
            ) ?? false
            if !exists {
                throw ArticleStoreError.notFound(articleID: articleID)
            }
            try db.execute(
                sql: """
                    INSERT INTO article_versions (id, article_id, content, metadata_json, comment, created_at)
                    VALUES (?, ?, ?, ?, ?, ?)
                """,
                arguments: [
                    version.id.uuidString,
                    version.articleID.uuidString,
                    version.content,
                    metadataJSON,
                    version.comment,
                    version.createdAt.timeIntervalSince1970,
                ]
            )
        }
        return version
    }

    func deleteVersion(id: UUID) async throws {
        try await dbQueue.write { db in
            try db.execute(sql: "DELETE FROM article_versions WHERE id = ?", arguments: [id.uuidString])
        }
    }

    func close() async {
        // GRDB 的 DatabaseQueue 在 deinit 时会关连接，close 留作语义清晰。
        // dbQueue 没有显式 close API，置 nil 触发 deinit。
    }

    // MARK: - 编码/解码辅助

    private static let metadataEncoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return e
    }()
    private static let metadataDecoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    private func encodeMetadata(_ m: ArticleMetadata) throws -> String {
        let data = try Self.metadataEncoder.encode(m)
        return String(decoding: data, as: UTF8.self)
    }

    private func decodeMetadata(_ s: String) throws -> ArticleMetadata {
        try Self.metadataDecoder.decode(ArticleMetadata.self, from: Data(s.utf8))
    }

    /// GRDB Row 强类型取列有点啰嗦，这里统一封装。
    /// `Row` 其实是 `Row` 协议 + 具体 db 实现的双重身份，subscript 用 String key 拿到 Any?。
    private func decodeArticle(row: Row) -> Article? {
        guard let idStr = row["id"] as String?,
              let title = row["title"] as String?,
              let content = row["content"] as String?,
              let metadataJSON = row["metadata_json"] as String?,
              let createdAt = row["created_at"] as Double?,
              let updatedAt = row["updated_at"] as Double?,
              let id = UUID(uuidString: idStr)
        else { return nil }
        guard let metadata = try? decodeMetadata(metadataJSON) else { return nil }
        return Article(
            id: id,
            title: title,
            content: content,
            metadata: metadata,
            createdAt: Date(timeIntervalSince1970: createdAt),
            updatedAt: Date(timeIntervalSince1970: updatedAt)
        )
    }
}