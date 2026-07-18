; Typst 高亮（覆盖 CodeEditLanguages 0.1.20 内置 queries）
;
; 背景：上游 queries 里 (none)/(auto) 用了 @variable.builtin（系统色板里
; 没有明显对应，会被弱化），math/code 模式没标，markup 强调（粗/斜）
; 也没捕获。本文件做以下增强：
;   1. (none)/(auto)/(lambda)/(wildcard) 重新归类（关键字/内建变量）
;   2. math 模式 (math) → @string
;   3. markup 模式：(code) → @string；(strong)/(emph) → @type
;      (注意：粗/斜体需要 CaptureModifier 支持，这里只能改颜色)
;   4. (parbreak)/(quote)/(item)/(sub) 等结构 → @type
;   5. (text) → @variable
; 所有 capture 都映射到 CodeEditSourceEditor 的 CaptureName 枚举。

; ===== 函数 / 字段 / 标签 =====
(call item: (ident) @function)
(call item: (field field: (ident) @method))
(tagged field: (ident) @parameter)
(field field: (ident) @property)

; ===== 注释 =====
(comment) @comment

; ===== 控制流关键字 =====
(let "let" @keyword)
(branch ["if" "else"] @conditional)
(while "while" @repeat)
(for ["for" "in"] @repeat)
(import "import" @include)
(include "include" @include)
(as "as" @keyword)
(show "show" @keyword)
(set "set" @keyword)
(return "return" @keyword.return)
(flow ["break" "continue"] @keyword)
(context "context" @keyword)
(lambda "lambda" @keyword.function)
(wildcard "_" @variableBuiltin)

; ===== 逻辑操作符 =====
(in ["in" "not"] @keyword)
(and "and" @keyword)
(or "or" @keyword)
(not "not" @keyword)

; ===== 字面量 =====
(raw_blck) @string
(raw_span) @string
(raw_blck lang: (ident) @type)
(label) @tag
(ref) @tag
(number) @number
(string) @string
(bool) @boolean
; none / auto 视作控制流值，不再归 variable.builtin
(none "none" @keyword)
(auto "auto" @keyword)
(ident) @variable

; ===== Markup 模式 =====
(heading) @type
(section) @type
(url) @tag
(symbol) @type
(letter) @type
(shorthand) @variableBuiltin
(linebreak) @variableBuiltin
(escape) @keyword
(parbreak) @string
(quote) @type
(item marker: (_) @type)
(sub) @type
(text) @variable
; markup 里的代码块（````typ ````）
(code) @string
; 粗/斜体：CodeEditSourceEditor 当前不支持字体修饰 capture，先用 @type 标色
(strong) @type
(emph) @type

; ===== Math 模式 =====
; math 整体作为字符串色突出，内部符号再用别的规则
(math) @string
(formula) @string
