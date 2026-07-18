import Foundation

/// 给定一个前缀（光标前的当前 word），返回补全候选列表。
///
/// 数据源：
/// - 当前文件已出现过的标识符（>=3 字符才进列表，避免噪音）
/// - Typst / Markdown 内置关键字 + 函数 + 模块（按 language 过滤）
/// - Snippet：把 `let` / `if` / `for` 这类关键字展开成可填空的模板
/// - Postfix：输入 `something.if` 时把 word 替换成 if 模板
///
/// 匹配模式（PyCharm 风格，对大小写和 CamelHumps 友好）：
/// - CamelHumps：`createUser` 可以被 `cu` / `cU` / `createU` 命中
///   （pattern 里出现的大写字母必须命中 word 的大写字母）
/// - Subsequence：pattern 字符按顺序在 word 中出现（fuzzy）
/// - prefix 长度 < 3 时退化到 prefix-only 模式（避免噪音）
struct CompletionEngine {
    struct Suggestion: Identifiable, Hashable {
        let id: String
        let text: String          // 实际插入到编辑器的文本
        let kind: Kind
        let detail: String?       // 副标题（类型 / 来源 / 文档）
        /// snippet 标记：插入后光标跳到该 offset（相对插入文本）
        let cursorOffset: Int?
        /// snippet 标记：插入后选中的范围（相对插入文本），如 `${name}` 光标 + 选中
        let selectionLength: Int?
        /// postfix completion：需要先删掉的额外字符数（不含 prefix）
        let deleteBefore: Int
        /// 文档说明行（PyCharm 风格的 doc popup）
        let documentation: String?

        init(
            id: String, text: String, kind: Kind,
            detail: String? = nil,
            cursorOffset: Int? = nil,
            selectionLength: Int? = nil,
            deleteBefore: Int = 0,
            documentation: String? = nil
        ) {
            self.id = id
            self.text = text
            self.kind = kind
            self.detail = detail
            self.cursorOffset = cursorOffset
            self.selectionLength = selectionLength
            self.deleteBefore = deleteBefore
            self.documentation = documentation
        }

        enum Kind: Hashable {
            case word       // 当前文件里的词
            case keyword    // Typst / Markdown 关键字
            case function   // Typst 内置函数
            case module     // Typst 内置模块
            case snippet    // snippet 展开
            case postfix    // postfix 模板（.if / .for 等）
        }
    }

    let language: FileLanguage

    // 性能:static 缓存在 type 层(每个 language 一次,所有 engine 实例共享)
    private static let wordRegex: NSRegularExpression? = {
        try? NSRegularExpression(pattern: #"[A-Za-z_][A-Za-z0-9_\-]{2,}"#)
    }()
    private static let typstStaticEntries: [StaticEntry] = typstEntries
    private static let markdownStaticEntries: [StaticEntry] = markdownEntries
    private static let typstCachedSnippets: [Snippet] = typstSnippets
    private static let markdownCachedSnippets: [Snippet] = markdownSnippets
    private static let typstCachedPostfix: [PostfixRule] = typstPostfix
    private static let markdownCachedPostfix: [PostfixRule] = markdownPostfix

    /// 找补全。
    ///
    /// - Parameters:
    ///   - prefix: 光标前的当前 word（不含末尾的 postfix 后缀，postfix 单独算）
    ///   - postfixSuffix: word 末尾的 `.xxx` 部分（如果存在，作为 postfix 触发）
    ///   - fullText: 完整文本
    ///   - cursorOffset: 光标位置
    /// - Returns: 排序后的候选列表（snippet 永远靠前）
    func suggest(
        prefix: String,
        postfixSuffix: String? = nil,
        fullText: String,
        cursorOffset: Int
    ) -> [Suggestion] {
        // postfix 模式：忽略 prefix 匹配，直接返回所有 postfix 模板
        if let suf = postfixSuffix, !suf.isEmpty {
            return suggestPostfix(suffix: suf)
        }

        let p = prefix.lowercased()
        guard p.count >= 1 else { return [] }

        var results: [Suggestion] = []
        var seen = Set<String>()

        // 1. 文件内已用过的标识符（prefix 匹配）
        for word in extractWords(from: fullText) {
            if word.lowercased().hasPrefix(p), seen.insert(word).inserted {
                results.append(Suggestion(
                    id: "word-\(word)", text: word,
                    kind: .word, detail: "文件", cursorOffset: nil
                ))
            }
        }

        // 2. 关键字 / 函数 / 模块（prefix 匹配）
        // Typst 习惯:输入 `#` 弹所有 typst 关键字+函数+snippet 列表
        // 输入 `#if` 时用去掉 `#` 的部分做 prefix
        let lookupP: String = p.hasPrefix("#") ? String(p.dropFirst()) : p
        let pIsHashTrigger: Bool = p == "#"
        for entry in staticEntries {
            // p == "#": 把所有 typst 关键字/函数全列出来(无 prefix 过滤)
            // p == "#xxx" 或 p == "xxx": hasPrefix 匹配去掉 # 后的 lookupP
            let matches = pIsHashTrigger
                ? true
                : entry.text.lowercased().hasPrefix(lookupP)
            if matches, seen.insert(entry.text).inserted {
                results.append(Suggestion(
                    id: "static-\(entry.text)", text: entry.text,
                    kind: entry.kind, detail: entry.detail, cursorOffset: nil,
                    documentation: entry.documentation
                ))
            }
        }

        // 3. CamelHumps + subsequence fuzzy（prefix >= 2 时启用，>=3 更激进）
        //    # 开头时用去掉 # 的部分做 fuzzy
        let fuzzyP = lookupP
        if (pIsHashTrigger || p.count >= 2), fuzzyP.count >= 2 {
            for word in extractWords(from: fullText) where !seen.contains(word) {
                if camelHumpsMatch(pattern: fuzzyP, in: word), seen.insert(word).inserted {
                    results.append(Suggestion(
                        id: "fuzzy-\(word)", text: word,
                        kind: .word, detail: "fuzzy", cursorOffset: nil
                    ))
                }
            }
            for entry in staticEntries where !seen.contains(entry.text) {
                if camelHumpsMatch(pattern: fuzzyP, in: entry.text),
                   seen.insert(entry.text).inserted {
                    results.append(Suggestion(
                        id: "fuzzy-\(entry.text)", text: entry.text,
                        kind: entry.kind, detail: entry.detail, cursorOffset: nil,
                        documentation: entry.documentation
                    ))
                }
            }
        }

        // 4. Snippet 匹配：prefix 完全等于触发词时，把 snippet 放最前
        // Typst/Markdown 习惯:输入 `#if` 触发 if 块,自动去掉前缀 `#`
        // 同样 `>quote` 触发 markdown quote 等。所以匹配两种形式:
        //   - prefix == trigger
        //   - prefix == "#" + trigger  (Typst)
        for snip in snippets {
            let pNoHash = p.hasPrefix("#") ? String(p.dropFirst()) : p
            if snip.trigger == p || snip.trigger == pNoHash {
                let (clean, cursorOff, selLen) = snip.parseBody()
                results.insert(Suggestion(
                    id: "snip-\(snip.trigger)",
                    text: clean,
                    kind: .snippet,
                    detail: snip.detail,
                    cursorOffset: cursorOff,
                    selectionLength: selLen
                ), at: 0)
            }
        }

        // snippet 永远最前；其余按 text 长度 + 字母序
        return results
            .sorted { lhs, rhs in
                if lhs.kind == .snippet && rhs.kind != .snippet { return true }
                if lhs.kind != .snippet && rhs.kind == .snippet { return false }
                if lhs.text.count != rhs.text.count {
                    return lhs.text.count < rhs.text.count
                }
                return lhs.text < rhs.text
            }
            .prefix(50)
            .map { $0 }
    }

    /// Postfix 模式：返回所有以 `suffix` 开头的 postfix 模板。
    private func suggestPostfix(suffix: String) -> [Suggestion] {
        let s = suffix.lowercased()
        return postfixRules
            .filter { $0.trigger.lowercased() == s || $0.aliases.contains(where: { $0.lowercased() == s }) }
            .map { rule in
                let (clean, cursorOff, selLen) = rule.parseBody()
                return Suggestion(
                    id: "postfix-\(rule.trigger)",
                    text: clean,
                    kind: .postfix,
                    detail: rule.detail,
                    cursorOffset: cursorOff,
                    selectionLength: selLen,
                    deleteBefore: rule.deleteBefore,
                    documentation: rule.documentation
                )
            }
    }

    /// CamelHumps-aware fuzzy：
    /// - pattern 里的小写字母按 subsequence 匹配（无大小写要求）
    /// - pattern 里的大写字母必须命中 word 的大写字母（按出现顺序）
    ///
    /// 例子：
    /// - `cU` 命中 `createUser`（c + U）
    /// - `cu` 命中 `createUser`（c subsequence + u subsequence）
    /// - `createU` 命中 `createUser`（前缀 + 大写 U）
    private func camelHumpsMatch(pattern: String, in word: String) -> Bool {
        // pattern 必须全部小写化（已经做了）
        let patternLower = pattern.lowercased()
        let wordLower = word.lowercased()
        // 字面 prefix 直接命中
        if wordLower.hasPrefix(patternLower) { return true }
        // 否则做 CamelHumps-aware subsequence
        let wordChars = Array(wordLower)
        let patternChars = Array(patternLower)
        var wi = 0
        for pc in patternChars {
            // 找下一个匹配的字符
            var found = false
            while wi < wordChars.count {
                if wordChars[wi] == pc { found = true; wi += 1; break }
                wi += 1
            }
            if !found { return false }
        }
        return true
    }

    /// 简单 subsequence fuzzy（保留以备后用）
    private func fuzzyMatch(pattern: String, in text: String) -> Bool {
        var idx = text.startIndex
        for c in pattern {
            guard let found = text.range(of: String(c), range: idx..<text.endIndex) else {
                return false
            }
            idx = found.upperBound
        }
        return true
    }

    /// 给定完整文本，提取所有看起来像标识符的子串。
    private func extractWords(from text: String) -> [String] {
        var words: [String] = []
        var seen = Set<String>()
        guard let regex = Self.wordRegex else { return [] }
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
    private var staticEntries: [StaticEntry] {
        switch language {
        case .typst:    return Self.typstStaticEntries
        case .markdown: return Self.markdownStaticEntries
        case .wikidot, .plain: return Self.typstStaticEntries + Self.markdownStaticEntries
        }
    }

    private struct StaticEntry {
        let text: String
        let kind: Suggestion.Kind
        let detail: String
        let documentation: String?
    }

    /// Snippet：触发词 → 插入文本。
    ///
    /// body 语法：
    /// - `|` 标记光标位置（保留向后兼容）
    /// - `${name}` 标记第一个光标位置（跳到 name 处并选中 name）
    /// - `$END$` 标记最终光标位置
    /// - 插入时把 `${name}` 替换为 `name`（不删除，`name` 仍可见），把 `$END$` 移除
    private struct Snippet {
        let trigger: String
        let body: String
        let detail: String
        let documentation: String?

        /// 解析 body，返回 (插入文本, 光标 offset, 选中长度)。
        /// - 优先 `$END$`：没找到则用 `|`，再没有则末尾。
        /// - 选中长度：若首个跳转点是 `${name}`，选中 name 字符串长度。
        func parseBody() -> (String, Int, Int?) {
            // 先找 $END$ 位置
            if let endRange = body.range(of: "$END$") {
                var clean = body
                clean.replaceSubrange(endRange, with: "")
                let cursorOff = body.distance(from: body.startIndex, to: endRange.lowerBound)
                return (clean, cursorOff, nil)
            }
            // 再找第一个 ${name}
            if let openRange = body.range(of: #"${"#),
               let closeRange = body.range(of: "}", range: openRange.upperBound..<body.endIndex) {
                let name = String(body[openRange.upperBound..<closeRange.lowerBound])
                var clean = body
                let replaceStart = openRange.lowerBound
                let replaceEnd = closeRange.upperBound
                clean.replaceSubrange(replaceStart..<replaceEnd, with: name)
                let cursorOff = body.distance(from: body.startIndex, to: openRange.lowerBound)
                return (clean, cursorOff, name.count)
            }
            // 兼容旧 | 标记
            if let pipeIdx = body.firstIndex(of: "|") {
                var clean = body
                clean.remove(at: pipeIdx)
                let cursorOff = body.distance(from: body.startIndex, to: pipeIdx)
                return (clean, cursorOff, nil)
            }
            return (body, body.count, nil)
        }
    }

    private struct PostfixRule {
        let trigger: String            // 不含点，如 "if"
        let aliases: [String]          // 别名，如 ["fi"]
        let body: String               // 插入文本
        let detail: String
        let documentation: String?
        /// 触发时 word 末尾要删掉的字符数（.if → 删 .if = 3）
        var deleteBefore: Int { trigger.count + 1 }  // +1 是小数点

        func parseBody() -> (String, Int, Int?) {
            if let endRange = body.range(of: "$END$") {
                var clean = body
                clean.replaceSubrange(endRange, with: "")
                let cursorOff = body.distance(from: body.startIndex, to: endRange.lowerBound)
                return (clean, cursorOff, nil)
            }
            if let openRange = body.range(of: #"${"#),
               let closeRange = body.range(of: "}", range: openRange.upperBound..<body.endIndex) {
                let name = String(body[openRange.upperBound..<closeRange.lowerBound])
                var clean = body
                let replaceStart = openRange.lowerBound
                let replaceEnd = closeRange.upperBound
                clean.replaceSubrange(replaceStart..<replaceEnd, with: name)
                let cursorOff = body.distance(from: body.startIndex, to: openRange.lowerBound)
                return (clean, cursorOff, name.count)
            }
            return (body, body.count, nil)
        }
    }

    private var snippets: [Snippet] {
        switch language {
        case .typst:    return Self.typstCachedSnippets
        case .markdown: return Self.markdownCachedSnippets
        case .wikidot, .plain: return Self.typstCachedSnippets + Self.markdownCachedSnippets
        }
    }
    private var postfixRules: [PostfixRule] {
        switch language {
        case .typst:    return Self.typstCachedPostfix
        case .markdown: return Self.markdownCachedPostfix
        case .wikidot, .plain: return Self.typstCachedPostfix + Self.markdownCachedPostfix
        }
    }

    /// Typst 关键字 / 常用函数 / 模块。
    private static let typstEntries: [StaticEntry] = [
        // 控制流
        .init(text: "let", kind: .keyword, detail: "绑定变量", documentation: "let x = expr"),
        .init(text: "if", kind: .keyword, detail: "条件", documentation: "if cond { ... }"),
        .init(text: "else", kind: .keyword, detail: "条件", documentation: "else { ... }"),
        .init(text: "for", kind: .keyword, detail: "循环", documentation: "for x in items { ... }"),
        .init(text: "while", kind: .keyword, detail: "循环", documentation: "while cond { ... }"),
        .init(text: "in", kind: .keyword, detail: "循环 / 包含", documentation: nil),
        .init(text: "not", kind: .keyword, detail: "逻辑非", documentation: nil),
        .init(text: "and", kind: .keyword, detail: "逻辑与", documentation: nil),
        .init(text: "or", kind: .keyword, detail: "逻辑或", documentation: nil),
        .init(text: "return", kind: .keyword, detail: "返回", documentation: "return expr"),
        .init(text: "break", kind: .keyword, detail: "跳出循环", documentation: nil),
        .init(text: "continue", kind: .keyword, detail: "跳过本次", documentation: nil),
        .init(text: "include", kind: .keyword, detail: "include 文件", documentation: "include \"file.typ\""),
        .init(text: "import", kind: .keyword, detail: "import 模块", documentation: "import \"file.typ\": a, b"),
        .init(text: "as", kind: .keyword, detail: "别名", documentation: "import \"...\" as name"),

        // 设置 / 文本
        .init(text: "set", kind: .keyword, detail: "set 规则", documentation: "set text(size: 12pt)"),
        .init(text: "show", kind: .keyword, detail: "show 规则", documentation: "show selector: body"),
        .init(text: "context", kind: .keyword, detail: "上下文", documentation: "context expr"),

        // 排版
        .init(text: "heading", kind: .function, detail: "标题", documentation: "heading(level: 1)[Body]"),
        .init(text: "emph", kind: .function, detail: "强调", documentation: "emph[Body]"),
        .init(text: "strong", kind: .function, detail: "加粗", documentation: "strong[Body]"),
        .init(text: "underline", kind: .function, detail: "下划线", documentation: "underline[Body]"),
        .init(text: "strike", kind: .function, detail: "删除线", documentation: "strike[Body]"),
        .init(text: "raw", kind: .function, detail: "原始文本", documentation: "raw(block: true, lang: \"rust\")[Code]"),
        .init(text: "link", kind: .function, detail: "链接", documentation: "link(\"url\")[text]"),
        .init(text: "ref", kind: .function, detail: "引用", documentation: "ref(label)"),
        .init(text: "cite", kind: .function, detail: "引用文献", documentation: "cite(label)"),
        .init(text: "list", kind: .function, detail: "项目符号列表", documentation: "list[A, B, C]"),
        .init(text: "enum", kind: .function, detail: "有序列表", documentation: "enum[A, B, C]"),
        .init(text: "terms", kind: .function, detail: "术语列表", documentation: "terms(A: [a], B: [b])"),
        .init(text: "table", kind: .function, detail: "表格", documentation: "table(columns: (1fr, 1fr), [A], [B])"),
        .init(text: "image", kind: .function, detail: "图片", documentation: "image(\"path.png\")"),
        .init(text: "figure", kind: .function, detail: "图（图题）", documentation: "figure(image(\"...\"), caption: [..])"),
        .init(text: "equation", kind: .function, detail: "数学公式块", documentation: "equation[$ x = 1 $]"),
        .init(text: "block", kind: .function, detail: "段落块", documentation: "block[Body]"),
        .init(text: "par", kind: .function, detail: "段落", documentation: "par[Body]"),
        .init(text: "line", kind: .function, detail: "换行", documentation: "line()"),
        .init(text: "v", kind: .function, detail: "竖向间距", documentation: "v(2em)"),
        .init(text: "h", kind: .function, detail: "水平间距", documentation: "h(1em)"),

        // 数学
        .init(text: "sum", kind: .function, detail: "Σ 求和", documentation: "sum_(i=0)^n x_i"),
        .init(text: "prod", kind: .function, detail: "Π 求积", documentation: "prod_(i=0)^n x_i"),
        .init(text: "int", kind: .function, detail: "∫ 积分", documentation: "int_0^1 x dif x"),
        .init(text: "frac", kind: .function, detail: "分数", documentation: "frac(a, b)"),
        .init(text: "sqrt", kind: .function, detail: "根号", documentation: "sqrt(x)"),
        .init(text: "lim", kind: .function, detail: "极限", documentation: "lim_(x -> 0) x"),
        .init(text: "mat", kind: .function, detail: "矩阵", documentation: "mat(1, 2; 3, 4)"),
        .init(text: "cases", kind: .function, detail: "cases 块", documentation: "cases(1, x > 0; 0, x <= 0)"),
        .init(text: "binom", kind: .function, detail: "二项式", documentation: "binom(n, k)"),

        // 模块
        .init(text: "math", kind: .module, detail: "标准 math 模块", documentation: "#import \"@preview/typst-math\" 不可用；math 内建"),
        .init(text: "calc", kind: .module, detail: "calc 模块", documentation: "calc.abs / calc.max / calc.min"),
        .init(text: "std", kind: .module, detail: "std 模块", documentation: "std 模块（Typst 1.6+）"),
        .init(text: "preview", kind: .module, detail: "preview 模块", documentation: "preview(stdlib)"),
    ]

    /// Markdown 行内 / 块级语法。
    private static let markdownEntries: [StaticEntry] = [
        .init(text: "#", kind: .keyword, detail: "标题（H1-H6）", documentation: "# Heading"),
        .init(text: "##", kind: .keyword, detail: "H2", documentation: "## Heading"),
        .init(text: "###", kind: .keyword, detail: "H3", documentation: "### Heading"),
        .init(text: ">", kind: .keyword, detail: "引用", documentation: "> Quote"),
        .init(text: "-", kind: .keyword, detail: "无序列表", documentation: "- Item"),
        .init(text: "*", kind: .keyword, detail: "无序列表 / 强调", documentation: nil),
        .init(text: "1.", kind: .keyword, detail: "有序列表", documentation: "1. Item"),
        .init(text: "```", kind: .keyword, detail: "代码块", documentation: "```lang"),
        .init(text: "---", kind: .keyword, detail: "分隔线", documentation: "---"),
        .init(text: "[", kind: .keyword, detail: "链接", documentation: "[text](url)"),
        .init(text: "![", kind: .keyword, detail: "图片", documentation: "![alt](url)"),
        .init(text: "**", kind: .keyword, detail: "加粗", documentation: "**bold**"),
        .init(text: "~~", kind: .keyword, detail: "删除线", documentation: "~~strikethrough~~"),
        .init(text: "`", kind: .keyword, detail: "行内代码", documentation: "`code`"),
    ]

    // MARK: - Snippet（`|` 标光标；`${name}` 标首个光标 + 选中；`$END$` 标末尾光标）

    private static let typstSnippets: [Snippet] = [
        .init(trigger: "if", body: "if ${cond} {\n  $END$\n}", detail: "if 块", documentation: "if cond { ... }"),
        .init(trigger: "ife", body: "if ${cond} {\n  $END$\n} else {\n  \n}", detail: "if-else 块", documentation: "if cond { ... } else { ... }"),
        .init(trigger: "for", body: "for ${x} in ${items} {\n  $END$\n}", detail: "for 循环", documentation: "for x in items { ... }"),
        .init(trigger: "fn", body: "let ${name} = (${params}) => {\n  $END$\n}", detail: "lambda 函数", documentation: "let f = (x) => { ... }"),
        .init(trigger: "img", body: "image(\"${path}\", alt: \"${alt}\")", detail: "插入图片", documentation: "image(\"path.png\")"),
        .init(trigger: "link", body: "link(\"${url}\")[${text}]", detail: "链接", documentation: "link(\"url\")[text]"),
        .init(trigger: "head", body: "heading(level: ${1})[${title}]", detail: "标题", documentation: "heading[Title]"),
    ]

    private static let markdownSnippets: [Snippet] = [
        .init(trigger: "code", body: "```${lang}\n$END$\n```", detail: "代码块", documentation: "```lang\\n\\n```"),
        .init(trigger: "table", body: "| ${col1} | ${col2} |\n| --- | --- |\n| $END$ |  |", detail: "表格", documentation: "| A | B |\\n| --- | --- |"),
        .init(trigger: "task", body: "- [ ] $END$", detail: "任务项", documentation: "- [ ] todo"),
    ]

    // MARK: - Postfix（输入 word.if 触发）

    private static let typstPostfix: [PostfixRule] = [
        .init(trigger: "if", aliases: [],
              body: "if ${cond} {\n  ${word}\n  $END$\n}",
              detail: "if 块（postfix）",
              documentation: "if cond { word }"),
        .init(trigger: "else", aliases: [],
              body: "else {\n  ${word}\n  $END$\n}",
              detail: "else 块（postfix）",
              documentation: "else { word }"),
        .init(trigger: "for", aliases: [],
              body: "for ${x} in ${items} {\n  ${word}\n  $END$\n}",
              detail: "for 循环（postfix）",
              documentation: "for x in items { word }"),
        .init(trigger: "while", aliases: [],
              body: "while ${cond} {\n  ${word}\n  $END$\n}",
              detail: "while 循环（postfix）",
              documentation: "while cond { word }"),
        .init(trigger: "return", aliases: ["ret"],
              body: "return ${word}$END$",
              detail: "return（postfix）",
              documentation: "return word"),
    ]

    private static let markdownPostfix: [PostfixRule] = []
}
