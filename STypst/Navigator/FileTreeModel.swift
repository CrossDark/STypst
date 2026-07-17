import Foundation

/// One node in the navigator file tree.
struct FileNode: Identifiable, Hashable {
    let url: URL
    let name: String
    let isDirectory: Bool
    var children: [FileNode]?

    var id: String { url.path }

    var iconName: String {
        if isDirectory { return "folder" }
        switch url.pathExtension.lowercased() {
        case "typ": return "doc.text"
        case "md", "markdown": return "doc.richtext"
        default: return "doc"
        }
    }

    var isOpenable: Bool {
        ["typ", "md", "markdown", "txt"].contains(url.pathExtension.lowercased())
    }
}

/// Loads and holds the workspace folder tree for the navigator.
/// TODO: watch the directory with DispatchSource/FSEvents and refresh automatically.
@MainActor
final class FileTreeModel: ObservableObject {
    @Published var roots: [FileNode] = []

    private let maxDepth = 8

    func load(root: URL) {
        roots = [buildNode(url: root, depth: 0)]
    }

    func refresh(root: URL?) {
        guard let root else { return }
        load(root: root)
    }

    /// Eager recursive load with a depth cap; hidden files are filtered out.
    private func buildNode(url: URL, depth: Int) -> FileNode {
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
        let name = url.lastPathComponent
        guard isDir.boolValue, depth < maxDepth else {
            return FileNode(url: url, name: name, isDirectory: false, children: nil)
        }
        let children: [FileNode]? = (try? FileManager.default.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ))?
            .sorted { lhs, rhs in
                let l = (try? lhs.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                let r = (try? rhs.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                if l != r { return l && !r } // folders first
                return lhs.lastPathComponent.localizedStandardCompare(rhs.lastPathComponent) == .orderedAscending
            }
            .map { buildNode(url: $0, depth: depth + 1) }
        return FileNode(url: url, name: name, isDirectory: true, children: children)
    }
}
