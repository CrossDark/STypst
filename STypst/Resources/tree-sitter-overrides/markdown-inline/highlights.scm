; Markdown 行内高亮（覆盖 CodeEditLanguages 0.1.20 内置 queries）
;
; 注意：行内的 strong/emphasis 只能改字体（粗/斜），但 CaptureName
; 枚举不支持 font 修饰符，所以这里只标颜色。粗体/斜体由 CaptureModifier
; 体系处理（暂未使用），未来如果 EditorTheme 接入 modifiers 再加。

; 行内 code（`...`）和链接标题
[
  (code_span)
  (code_span_delimiter)
  (link_title)
] @string

; 链接
[
  (link_destination)
  (uri_autolink)
  (link_label)
  (link_text)
  (image_description)
] @tag

; 转义 + 硬换行
[
  (backslash_escape)
  (hard_line_break)
] @string

; 标点（image / inline_link / shortcut_link 的 ![]()）
[
  (image)
  (inline_link)
  (shortcut_link)
] @type
