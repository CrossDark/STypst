import Foundation

/// 数据库 workspace 里的一篇文章。
///
/// 与本地 .typ 文件的 `DocumentState` 并存：本地文件模式（`.file` / `.folder`）
/// 完全不动，database 模式打开的"文章"走 `Article` + `ArticleStore`。
///
/// 元信息是 `ArticleMetadata`，不进 `content`：预览/编译/同步只动 `content`，
/// title/description/tags/author 在侧栏/列表展示。`extras` 给用户放任意 k-v。
struct Article: Identifiable, Codable, Equatable, Hashable {
    let id: UUID
    var title: String
    var content: String
    var metadata: ArticleMetadata

    let createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        title: String,
        content: String = "",
        metadata: ArticleMetadata = .empty,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.content = content
        self.metadata = metadata
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// 元信息：title/description/tags/author + 任意 extras。
/// Codable 让 `extras` 直接走 JSON，schema 自由。
struct ArticleMetadata: Codable, Equatable, Hashable {
    var title: String
    var description: String
    var tags: [String]
    var author: String?
    /// 任意 key-value，UI 暴露"自定义字段"tab（P1 暂不渲染，存就行）
    var extras: [String: String]

    static let empty = ArticleMetadata(
        title: "",
        description: "",
        tags: [],
        author: nil,
        extras: [:]
    )
}

/// 一篇文章的某个版本——⌘⇧S 触发保存的快照。
///
/// 存全量 `content` + `metadata`（不做 diff）：实现简单，查询和恢复 O(1)，
/// 体积换清晰度，用户在 P2 看 diff 时直接出 unified diff。
struct ArticleVersion: Identifiable, Codable, Equatable, Hashable {
    let id: UUID
    let articleID: UUID
    var content: String
    var metadata: ArticleMetadata
    /// 用户 ⌘⇧S 时填的"为什么要存这版"（"v2 草稿" / "修 typo"）
    var comment: String
    let createdAt: Date

    init(
        id: UUID = UUID(),
        articleID: UUID,
        content: String,
        metadata: ArticleMetadata,
        comment: String = "",
        createdAt: Date = Date()
    ) {
        self.id = id
        self.articleID = articleID
        self.content = content
        self.metadata = metadata
        self.comment = comment
        self.createdAt = createdAt
    }
}

/// 保存版本时附带的原因（⌘⇧S 弹的小输入框拿到）
struct VersionDraft {
    let comment: String
}