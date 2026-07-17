import Foundation

/// `@preview` 包管理：扫描源码中的包引用，从 packages.typst.org 下载缺失包到本地缓存。
///
/// 缓存目录：`~/Library/Application Support/STypst/packages/<namespace>/<name>/<version>/`
/// —— 与 typst-cli 布局一致，Rust 引擎（TypstCore）按此布局解析包文件。
/// 下载仅发生在首次引用时；网络不可用时返回错误并作为诊断显示在预览页。
enum PackageService {
    /// 包缓存根目录。
    static var cacheRoot: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("STypst/packages", isDirectory: true)
    }

    /// 一个包引用，如 `@preview/cetz:0.3.1`。
    struct PackageRef: Hashable {
        let namespace: String
        let name: String
        let version: String

        var displayName: String { "@\(namespace)/\(name):\(version)" }
    }

    /// 从源码文本提取包引用（`@namespace/name:x.y.z`，出现在 import/include 等任意位置）。
    static func referencedPackages(in source: String) -> [PackageRef] {
        let pattern = #"@([a-z][a-z0-9-]*)/([a-z0-9_-]+):(\d+\.\d+\.\d+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let nsSource = source as NSString
        var seen = Set<PackageRef>()
        var result: [PackageRef] = []
        for match in regex.matches(in: source, range: NSRange(location: 0, length: nsSource.length)) {
            let ref = PackageRef(
                namespace: nsSource.substring(with: match.range(at: 1)),
                name: nsSource.substring(with: match.range(at: 2)),
                version: nsSource.substring(with: match.range(at: 3))
            )
            if seen.insert(ref).inserted {
                result.append(ref)
            }
        }
        return result
    }

    /// 包在缓存中的目录。
    static func cacheURL(for ref: PackageRef) -> URL {
        cacheRoot
            .appendingPathComponent(ref.namespace, isDirectory: true)
            .appendingPathComponent(ref.name, isDirectory: true)
            .appendingPathComponent(ref.version, isDirectory: true)
    }

    /// 包是否已缓存（以 typst.toml 存在为准）。
    static func isCached(_ ref: PackageRef) -> Bool {
        FileManager.default.fileExists(
            atPath: cacheURL(for: ref).appendingPathComponent("typst.toml").path
        )
    }

    /// 确保所有引用的包已缓存；下载失败的包返回 `ref → 错误描述`。
    static func ensureCached(packages refs: [PackageRef]) async -> [PackageRef: String] {
        var failures: [PackageRef: String] = [:]
        for ref in refs where !isCached(ref) {
            do {
                try await download(ref)
            } catch {
                failures[ref] = error.localizedDescription
            }
        }
        return failures
    }

    enum PackageError: LocalizedError {
        case badResponse(Int)
        case extractionFailed(Int32)

        var errorDescription: String? {
            switch self {
            case .badResponse(let code):
                return "packages.typst.org 返回 HTTP \(code)（包名/版本可能有误，或网络不可用）"
            case .extractionFailed(let code):
                return "tar 解压失败（退出码 \(code)）"
            }
        }
    }

    /// 下载并解压单个包：`https://packages.typst.org/<namespace>/<name>-<version>.tar.gz`
    private static func download(_ ref: PackageRef) async throws {
        let url = URL(
            string: "https://packages.typst.org/\(ref.namespace)/\(ref.name)-\(ref.version).tar.gz"
        )!

        // 网络间歇性不稳定，重试两次。
        var lastError: Error?
        var data: Data?
        for attempt in 0..<3 {
            if attempt > 0 {
                try? await Task.sleep(for: .seconds(2))
            }
            do {
                let (d, response) = try await URLSession.shared.data(from: url)
                if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                    throw PackageError.badResponse(http.statusCode)
                }
                data = d
                lastError = nil
                break
            } catch {
                lastError = error
            }
        }
        guard let data else {
            throw lastError ?? PackageError.badResponse(-1)
        }

        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("stypst-pkg-\(UUID().uuidString).tar.gz")
        try data.write(to: tmp)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let dest = cacheURL(for: ref)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)

        // 系统 bsdtar 解压 tar.gz。
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        process.arguments = ["-xzf", tmp.path, "-C", dest.path]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            try? FileManager.default.removeItem(at: dest)
            throw PackageError.extractionFailed(process.terminationStatus)
        }
    }
}
