import AppKit
import Foundation

/// 一条最近打开过的文件/文件夹。
///
/// 持久化用 JSON 编码存 UserDefaults（`recentFiles`），不存 bookmark——
/// 路径可能在沙盒外或被删；UI 上用 ``exists`` 标灰。
struct RecentItem: Identifiable, Codable, Equatable {
    enum Kind: String, Codable { case file, folder, database }

    let url: URL
    let displayName: String
    let lastOpened: Date
    let kind: Kind

    var id: String { url.path }

    /// 文件/文件夹是否还在磁盘上。UI 用这个标灰禁用项。
    var exists: Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
    }

    /// 菜单里显示的副标题（父目录路径），过长截断。
    var parentPath: String {
        let parent = url.deletingLastPathComponent().path
        let home = NSHomeDirectory()
        if parent.hasPrefix(home) {
            return "~" + parent.dropFirst(home.count)
        }
        return parent
    }
}

/// 最近打开的文件/文件夹服务。
///
/// 行为：
/// - 上限 10 条；新加的顶到列表头
/// - 同 URL 重复添加只更新 ``lastOpened``，不会重复占位
/// - 缺文件的项仍保留（用户可能临时拔了 U 盘），UI 上标灰
@MainActor
final class RecentFilesService: ObservableObject {
    @Published private(set) var items: [RecentItem] = []

    private let storageKey = "recentFiles"
    private let maxItems = 10

    init() { load() }

    // MARK: - 公开 API

    func add(url: URL, kind: RecentItem.Kind) {
        let item = RecentItem(
            url: url,
            displayName: displayName(for: url),
            lastOpened: Date(),
            kind: kind
        )
        var list = items.filter { $0.url != url }
        list.insert(item, at: 0)
        if list.count > maxItems { list = Array(list.prefix(maxItems)) }
        items = list
        save()
    }

    func remove(url: URL) {
        items.removeAll { $0.url == url }
        save()
    }

    func clear() {
        items = []
        save()
    }

    // MARK: - 私有

    private func displayName(for url: URL) -> String {
        if url.path == "/" { return "/" }
        return url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: storageKey) else { return }
        if let decoded = try? JSONDecoder().decode([RecentItem].self, from: data) {
            items = decoded
        }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        UserDefaults.standard.set(data, forKey: storageKey)
    }
}
