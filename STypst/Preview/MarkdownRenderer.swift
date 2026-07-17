import AppKit
import Markdown

/// Walks a swift-markdown AST and builds a styled NSAttributedString.
///
/// 渲染过程中同时记录行级锚点（源码行号 → 输出串字符偏移），
/// 供同步滚动从比例映射升级为行级映射。
struct MarkdownRenderer: MarkupWalker {
    /// 渲染结果：富文本 + 行锚点表（按文档顺序，行号与偏移均递增）。
    struct Rendered {
        let string: NSAttributedString
        let lineAnchors: [(line: Int, offset: Int)]
    }

    /// Renders Markdown source into an attributed string (semantic colors: follows dark mode).
    static func render(_ source: String) -> Rendered {
        var renderer = MarkdownRenderer()
        let document = Document(parsing: source)
        renderer.visitDocument(document)
        return Rendered(string: renderer.output, lineAnchors: renderer.lineAnchors)
    }

    private(set) var output = NSMutableAttributedString()
    /// 行级锚点：(源码行号 1 起始, 输出串中的字符偏移)。
    private(set) var lineAnchors: [(line: Int, offset: Int)] = []

    // MARK: Style state

    private let baseFont = NSFont.systemFont(ofSize: 13)
    private let monoFont = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    private var currentAttributes: [NSAttributedString.Key: Any]
    /// Stack of saved attribute dicts backing `pushAttributes`/`popAttributes`.
    private var attributeStack: [[NSAttributedString.Key: Any]] = []

    private enum ListKind {
        case ordered(Int)
        case unordered
    }
    private var listStack: [ListKind] = []
    private var insideListItem = false

    init() {
        currentAttributes = [
            .font: baseFont,
            .foregroundColor: NSColor.labelColor,
        ]
    }

    /// 记录块级元素起始行锚点（同一行不重复记录）。
    private mutating func recordAnchor(for markup: some Markup) {
        guard let line = markup.range?.lowerBound.line, line > 0 else { return }
        if lineAnchors.last?.line == line { return }
        lineAnchors.append((line, output.length))
    }

    /// Merges `attrs` over the current attributes until `popAttributes()` is called.
    /// (Pair-based instead of a closure to avoid exclusive-access violations on `self`.)
    private mutating func pushAttributes(_ attrs: [NSAttributedString.Key: Any]) {
        attributeStack.append(currentAttributes)
        currentAttributes.merge(attrs) { _, new in new }
    }

    private mutating func popAttributes() {
        guard let saved = attributeStack.popLast() else { return }
        currentAttributes = saved
    }

    private var currentFont: NSFont {
        currentAttributes[.font] as? NSFont ?? baseFont
    }

    private func styledFont(_ traits: NSFontTraitMask) -> NSFont {
        NSFontManager.shared.convert(currentFont, toHaveTrait: traits)
    }

    private func append(_ string: String) {
        output.append(NSAttributedString(string: string, attributes: currentAttributes))
    }

    private func appendBlockBreak(count: Int = 2) {
        output.append(NSAttributedString(string: String(repeating: "\n", count: count), attributes: [
            .font: baseFont,
            .foregroundColor: NSColor.labelColor,
        ]))
    }

    // MARK: Block elements

    mutating func visitHeading(_ heading: Heading) {
        recordAnchor(for: heading)
        let size: CGFloat = switch heading.level {
        case 1: 26
        case 2: 22
        case 3: 18
        case 4: 15
        default: 13
        }
        pushAttributes([.font: NSFont.boldSystemFont(ofSize: size)])
        descendInto(heading)
        popAttributes()
        appendBlockBreak()
    }

    mutating func visitParagraph(_ paragraph: Paragraph) {
        recordAnchor(for: paragraph)
        descendInto(paragraph)
        appendBlockBreak(count: insideListItem ? 1 : 2)
    }

    mutating func visitCodeBlock(_ codeBlock: CodeBlock) {
        recordAnchor(for: codeBlock)
        let paragraph = NSMutableParagraphStyle()
        paragraph.firstLineHeadIndent = 8
        paragraph.headIndent = 8
        paragraph.tailIndent = -8
        pushAttributes([
            .font: monoFont,
            .backgroundColor: NSColor.labelColor.withAlphaComponent(0.06),
            .paragraphStyle: paragraph,
        ])
        var code = codeBlock.code
        if !code.hasSuffix("\n") { code += "\n" }
        append(code)
        popAttributes()
        appendBlockBreak(count: 1)
    }

    mutating func visitBlockQuote(_ blockQuote: BlockQuote) {
        recordAnchor(for: blockQuote)
        let paragraph = NSMutableParagraphStyle()
        paragraph.firstLineHeadIndent = 20
        paragraph.headIndent = 20
        pushAttributes([
            .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: paragraph,
        ])
        descendInto(blockQuote)
        popAttributes()
    }

    mutating func visitOrderedList(_ orderedList: OrderedList) {
        recordAnchor(for: orderedList)
        listStack.append(.ordered(0))
        descendInto(orderedList)
        listStack.removeLast()
        appendBlockBreak(count: 1)
    }

    mutating func visitUnorderedList(_ unorderedList: UnorderedList) {
        recordAnchor(for: unorderedList)
        listStack.append(.unordered)
        descendInto(unorderedList)
        listStack.removeLast()
        appendBlockBreak(count: 1)
    }

    mutating func visitListItem(_ listItem: ListItem) {
        recordAnchor(for: listItem)
        let depth = max(0, listStack.count - 1)
        let indent = String(repeating: "    ", count: depth)
        let marker: String
        if case .ordered(let n) = listStack.last {
            marker = "\(n + 1). "
            listStack[listStack.count - 1] = .ordered(n + 1)
        } else {
            marker = "• "
        }
        append(indent + marker)
        let wasInside = insideListItem
        insideListItem = true
        descendInto(listItem)
        insideListItem = wasInside
    }

    mutating func visitThematicBreak(_ thematicBreak: ThematicBreak) {
        recordAnchor(for: thematicBreak)
        pushAttributes([.foregroundColor: NSColor.separatorColor])
        append("———————————————————————")
        popAttributes()
        appendBlockBreak()
    }

    mutating func visitHTMLBlock(_ html: HTMLBlock) {
        recordAnchor(for: html)
        pushAttributes([.font: monoFont, .foregroundColor: NSColor.secondaryLabelColor])
        append(html.rawHTML)
        popAttributes()
        appendBlockBreak(count: 1)
    }

    // TODO: GFM table rendering (currently falls back to inline text via descendInto).

    // MARK: Inline elements

    mutating func visitText(_ text: Text) {
        append(text.string)
    }

    mutating func visitStrong(_ strong: Strong) {
        pushAttributes([.font: styledFont(.boldFontMask)])
        descendInto(strong)
        popAttributes()
    }

    mutating func visitEmphasis(_ emphasis: Emphasis) {
        pushAttributes([.font: styledFont(.italicFontMask)])
        descendInto(emphasis)
        popAttributes()
    }

    mutating func visitStrikethrough(_ strikethrough: Strikethrough) {
        pushAttributes([.strikethroughStyle: NSUnderlineStyle.single.rawValue])
        descendInto(strikethrough)
        popAttributes()
    }

    mutating func visitInlineCode(_ inlineCode: InlineCode) {
        pushAttributes([
            .font: monoFont,
            .backgroundColor: NSColor.labelColor.withAlphaComponent(0.08),
        ])
        append(inlineCode.code)
        popAttributes()
    }

    mutating func visitLink(_ link: Link) {
        var attrs: [NSAttributedString.Key: Any] = [
            .foregroundColor: NSColor.linkColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
        ]
        if let destination = link.destination, let url = URL(string: destination) {
            attrs[.link] = url
        }
        pushAttributes(attrs)
        descendInto(link)
        popAttributes()
    }

    mutating func visitImage(_ image: Image) {
        pushAttributes([.foregroundColor: NSColor.secondaryLabelColor])
        append("🖼 ")
        descendInto(image)
        popAttributes()
    }

    mutating func visitInlineHTML(_ inlineHTML: InlineHTML) {
        pushAttributes([.font: monoFont, .foregroundColor: NSColor.secondaryLabelColor])
        append(inlineHTML.rawHTML)
        popAttributes()
    }

    mutating func visitSoftBreak(_ softBreak: SoftBreak) {
        append(" ")
    }

    mutating func visitLineBreak(_ lineBreak: LineBreak) {
        append("\n")
    }

    mutating func visitSymbolLink(_ symbolLink: SymbolLink) {
        if let destination = symbolLink.destination {
            append(destination)
        }
    }
}
