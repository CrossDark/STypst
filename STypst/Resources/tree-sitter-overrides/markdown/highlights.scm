; Markdown 块级高亮（覆盖 CodeEditLanguages 0.1.20 内置 queries）
;
; 背景：上游 queries 使用了 CodeEditSourceEditor 不识别的 capture 名
; （如 @text.title、@text.literal、@punctuation.special），
; 而 CodeEditSourceEditor 的 CaptureName 枚举只支持：
;   include, constructor, keyword, boolean, repeat, conditional,
;   tag, comment, variable, property, function, method, number,
;   float, string, type, parameter, typeAlternate, variableBuiltin,
;   keywordReturn, keywordFunction
; 未识别的 capture 会被静默忽略，渲染为纯文本。
;
; 本文件把所有 capture 映射到支持的枚举。

; 标题（atx # / setext ===）
(atx_heading (inline) @type)
(setext_heading (paragraph) @type)

[
  (atx_h1_marker)
  (atx_h2_marker)
  (atx_h3_marker)
  (atx_h4_marker)
  (atx_h5_marker)
  (atx_h6_marker)
  (setext_h1_underline)
  (setext_h2_underline)
] @type

; 代码块（缩进式/围栏式）
[
  (indented_code_block)
  (fenced_code_block)
] @string

[
  (fenced_code_block_delimiter)
] @string

; 列表/分隔线/引用标记
[
  (list_marker_plus)
  (list_marker_minus)
  (list_marker_star)
  (list_marker_dot)
  (list_marker_parenthesis)
  (thematic_break)
  (block_continuation)
  (block_quote_marker)
] @type

; 链接目的 / 标签 / 引用
[
  (link_destination)
  (link_label)
] @tag

; 转义
(backslash_escape) @string
