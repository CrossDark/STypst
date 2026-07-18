import Foundation

/// 给定一个前缀（光标前的当前词），返回补全候选列表。
///
/// 数据源（v1 极简版）：
/// - 当前文件已出现过的标识符（>3 字符才进列表，避免噪音）
/// - Typst 内置关键字（按文件 language 给不同的子集）
///
/// 不做的事（v1 范围外）：
/// - 上下文感知的函数签名补全
/// - AI / LLM 补全
/// - snippet 展开（`fn` → `function name() {}`）
struct CompletionEngine {
    struct Suggestion: Identifiable, Hashable {
        let id: String
        let text: String          // 实际插入到编辑器的文本
        let kind: Kind
        let detail: String?       // 副标题（类型 / 来源）

        enum Kind: Hashable {
            case word       // 当前文件里的词
            case keyword    // Typst / Markdown 关键字
            case function   // Typst 内置函数
            case module     // Typst 内置模块
        }
    }

    let language: FileLanguage

    /// 找补全：先匹配前缀（不区分大小写），按长度 / 来源排序，最多 50 个。
    func suggest(prefix: String, fullText: String, cursorOffset: Int) -> [Suggestion] {
        let p = prefix.lowercased()
        guard p.count >= 1 else { return [] }

        var results: [Suggestion] = []
        var seen = Set<String>()   // 去重（同一 text 只加一次）

        // 1. 文件内已用过的标识符
        for word in extractWords(from: fullText) {
            if word.lowercased().hasPrefix(p), seen.insert(word).inserted {
                results.append(Suggestion(
                    id: "word-\(word)", text: word,
                    kind: .word, detail: "文件"
                ))
            }
        }

        // 2. 关键字 / 函数 / 模块（按 language 过滤）
        for entry in staticEntries {
            if entry.text.lowercased().hasPrefix(p), seen.insert(entry.text).inserted {
                results.append(Suggestion(
                    id: "static-\(entry.text)", text: entry.text,
                    kind: entry.kind, detail: entry.detail
                ))
            }
        }

        // 短前缀排前面，同长度按字母序
        return results
            .sorted { lhs, rhs in
                if lhs.text.count != rhs.text.count {
                    return lhs.text.count < rhs.text.count
                }
                return lhs.text < rhs.text
            }
            .prefix(50)
            .map { $0 }
    }

    /// 给定完整文本，提取所有看起来像标识符的子串。
    /// 简化：匹配 `[A-Za-z_][A-Za-z0-9_\-]*` 连续段。
    private func extractWords(from text: String) -> [String] {
        var words: [String] = []
        var seen = Set<String>()
        let pattern = #"[A-Za-z_][A-Za-z0-9_\-]{2,}"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        regex.enumerateMatches(in: text, range: range) { match, _, _ in
            guard let r = match?.range, let swiftRange = Range(r, in: text) else { return }
            let word = String(text[swiftRange])
            if seen.insert(word).inserted {
                words.append(word)
            }
        }
        return words
    }

    /// 按当前文件 language 给出不同的补全集合。
    private var staticEntries: [(text: String, kind: Suggestion.Kind, detail: String)] {
        switch language {
        case .typst:
            return typstEntries
        case .markdown:
            return markdownEntries
        case .wikidot, .plain:
            return typstEntries + markdownEntries
        }
    }

    /// Typst 关键字 / 常用函数 / 模块。
    private let typstEntries: [(String, Suggestion.Kind, String)] = [
        // 控制流
        ("let", .keyword, "绑定变量"),
        ("if", .keyword, "条件"),
        ("else", .keyword, "条件"),
        ("for", .keyword, "循环"),
        ("while", .keyword, "循环"),
        ("in", .keyword, "循环 / 包含"),
        ("not", .keyword, "逻辑非"),
        ("and", .keyword, "逻辑与"),
        ("or", .keyword, "逻辑或"),
        ("return", .keyword, "返回"),
        ("break", .keyword, "跳出循环"),
        ("continue", .keyword, "跳过本次"),
        ("include", .keyword, "include 文件"),
        ("import", .keyword, "import 模块"),
        ("as", .keyword, "别名"),

        // 设置 / 文本
        ("set", .keyword, "set 规则"),
        ("show", .keyword, "show 规则"),
        ("context", .keyword, "上下文"),

        // 排版
        ("heading", .function, "标题"),
        ("emph", .function, "强调"),
        ("strong", .function, "加粗"),
        ("underline", .function, "下划线"),
        ("strike", .function, "删除线"),
        ("raw", .function, "原始文本"),
        ("link", .function, "链接"),
        ("ref", .function, "引用"),
        ("cite", .function, "引用文献"),
        ("list", .function, "项目符号列表"),
        ("enum", .function, "有序列表"),
        ("terms", .function, "术语列表"),
        ("table", .function, "表格"),
        ("image", .function, "图片"),
        ("figure", .function, "图（图题）"),
        ("equation", .function, "数学公式块"),
        ("block", .function, "段落块"),
        ("par", .function, "段落"),
        ("line", .function, "换行"),
        ("v", .function, "竖向间距"),
        ("h", .function, "水平间距"),

        // 数学
        ("sum", .function, "Σ 求和"),
        ("prod", .function, "Π 求积"),
        ("int", .function, "∫ 积分"),
        ("frac", .function, "分数"),
        ("sqrt", .function, "根号"),
        ("lim", .function, "极限"),
        ("mat", .function, "矩阵"),
        ("cases", .function, "cases 块"),
        ("binom", .function, "二项式"),

        // 模块
        ("math", .module, "标准 math 模块"),
        ("calc", .module, "calc 模块"),
        ("std", .module, "std 模块"),
        ("preview", .module, "preview 模块"),
    ]

    /// Markdown 行内 / 块级语法。
    private let markdownEntries: [(String, Suggestion.Kind, String)] = [
        ("#", .keyword, "标题（H1-H6）"),
        ("##", .keyword, "H2"),
        ("###", .keyword, "H3"),
        (">", .keyword, "引用"),
        ("-", .keyword, "无序列表"),
        ("*", .keyword, "无序列表 / 强调"),
        ("1.", .keyword, "有序列表"),
        ("```", .keyword, "代码块"),
        ("---", .keyword, "分隔线"),
        ("[", .keyword, "链接"),
        ("![", .keyword, "图片"),
        ("**", .keyword, "加粗"),
        ("*", .keyword, "斜体"),
        ("~~", .keyword, "删除线"),
        ("`", .keyword, "行内代码"),
    ]
}
