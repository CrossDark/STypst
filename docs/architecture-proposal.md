# STypst — Typst/Markdown 编辑器方案与架构设计

> 目标平台：macOS 14+（Sonoma 及以上，可向下适配 macOS 13）
> 开发语言：Swift 5.10+ / Swift 6
> UI 风格：仿 CodeEdit 最新版（原生 macOS 编辑器外观、三栏布局、半透明工具栏、SF Symbols 图标体系）

---

## 1. 需求拆解

| 需求 | 技术含义 |
|---|---|
| Typst 编辑 + 预览 | 需要 Typst 编译器内核（Rust 实现，无原生 Swift 版），渲染输出 PDF / SVG / HTML |
| Markdown 编辑 + 预览 | 需要 Markdown 解析器（cmark-gfm / swift-markdown / JS markdown-it）+ HTML 渲染 |
| 左右分屏、同步滚动 | 编辑区滚动事件 → 滚动映射算法 → 预览区滚动；需要行号↔渲染位置的映射 |
| 文件夹模式：最左侧文件管理区 | 文件树（递归目录）、文件监听（增删改）、单文件/文件夹两种工作区模式切换 |
| 文件夹模式：最右侧 Git 管理区 | 状态（status）、暂存/提交（stage/commit）、diff、分支操作、变更历史 |
| 仿 CodeEdit 界面 | 三栏 `NavigationSplitView`-like 布局 + 自绘工具栏 + 原生 Vibrancy 材质 + 标签页（Tabs） |

布局形态（仿 CodeEdit）：

```
┌──────────────────────────────────────────────────────────────────┐
│  Toolbar（半透明，窗口标题内联，Run/模式切换/面板开关）             │
├────────┬─────────────────────────────┬────────────────┬──────────┤
│ 文件树  │  Tab Bar                    │                │ Git 面板 │
│ (左栏)  ├──────────────┬──────────────┤   (预留扩展)    │ (右栏)   │
│        │  源码编辑区   │  预览渲染区   │                │          │
│        │  (可全宽)     │  (可隐藏)     │                │          │
├────────┴──────────────┴──────────────┴────────────────┴──────────┤
│  Status Bar（光标行列 / 编译状态 / 分支名 / 语言模式）              │
└──────────────────────────────────────────────────────────────────┘
   单文件模式：左栏、右栏整体隐藏，仅剩编辑+预览（可再各自折叠）
```

---

## 2. 总体架构（与方案无关的公共骨架）

无论选择哪种渲染方案，应用骨架一致：**SwiftUI 外壳 + AppKit 编辑内核 + 模块化 SPM 包**。

```
STypst (App 壳，SwiftUI App lifecycle)
 ├── STypstUI            —— 三栏布局、工具栏、Tab Bar、状态栏、面板容器
 ├── EditorCore          —— 文本编辑组件（NSTextView 子类/封装）、语法高亮、行号、补全
 ├── DocumentModel       —— 文档/工作区模型、脏状态、自动保存、Undo 协调
 ├── RenderEngine        —— 渲染抽象层（协议），Typst / Markdown 各一个实现
 ├── SyncScroll          —— 滚动同步引擎（双向、可关闭、防抖）
 ├── FileNavigator       —— 文件树、FSEvents/DispatchSource 监听、文件操作
 ├── GitKit              —— Git 抽象层（status/diff/commit/log/branch）
 └── TypstBridge         —— Typst 编译内核桥接（随方案不同而实现不同）
```

**架构风格建议**：轻量 MVVM + 单一 `WorkspaceState`（ObservableObject），与 CodeEdit 一致（CodeEdit 未用 TCA，采用集中式 State + 各面板自己的 ViewModel）。不建议引入 TCA/ComposableArchitecture——编辑器类应用状态高度耦合文档生命周期，TCA 样板代码收益低。

**关键抽象**：

```swift
protocol RenderBackend {
    associatedtype Output      // PDF 数据 / HTML 字符串 / 图片
    func compile(source: String, path: URL?) async -> RenderResult
    var supportsIncremental: Bool { get }
}

protocol ScrollSyncMapping {
    /// 编辑器行号 → 预览锚点；预览锚点 → 编辑器行号（反向，点击预览跳转源码）
    func anchor(forLine line: Int) -> Anchor?
    func line(forAnchor anchor: Anchor) -> Int?
}
```

---

## 3. 三套候选方案

差异集中在两点：**① Typst 内核如何接入；② 预览渲染到哪里**。编辑区、文件树、Git 面板在三套方案中基本一致。

---

### 方案 A：全原生路线 — Rust Typst FFI + CodeEdit 开源生态

**构成**

- 编辑区：直接依赖 CodeEdit 开源组件 `CodeEditTextView`（TextKit 2 实现，带行号/缩进/高亮）+ `CodeEditLanguages`（tree-sitter 高亮，含 Typst、Markdown grammar）
- Typst 内核：`typst` crate（Rust）编译为 staticlib / xcframework，经 C FFI 或 `uniffi` / `swift-bridge` 暴露给 Swift；实现 typst 的 `World` trait 以提供文件系统访问与字体
- 预览区：Typst 增量编译输出 PDF 页 → 原生 `PDFView`（或输出 SVG/PNG → `NSImageView` 自绘滚动容器）
- Markdown：`cmark-gfm`（C 库，SPM 可包装）→ HTML → 轻量 WKWebView，或 `swift-markdown` 解析后原生绘制

**优点**

- 渲染保真度最高：官方 typst 编译器，与 CLI 输出完全一致，PDF 矢量显示、可缩放、可复制文本、可直接导出打印
- 性能最好：typst 的 comemo 增量编译可做到逐键毫秒级刷新；全程原生控件，内存占用低
- 编辑器体验最完整：`CodeEditTextView` 已解决行号、换行、大文件、IME 等坑；UI 与 CodeEdit 同源，风格还原度天然最高
- 导出能力强：同一份编译结果可直接用于 PDF/SVG/PNG 导出

**缺点**

- 接入成本最高：需要 Rust 工具链，维护 `World` trait 的 Rust 侧胶水层（文件 IO、字体加载、package 缓存），FFI 边界调试困难（panic 跨边界是 UB，需 catch_unwind）
- 同步滚动映射最难：PDF 本身没有源码行号信息，需要借助 typst 的 `typst-ide`（jump_from_click）和自定义 span 注入做映射，工程量大
- 构建链复杂：Rust → xcframework → SPM binary target，CI 和新人上手成本上升
- Markdown 与 Typst 两条渲染路径不统一（PDFView vs WebView），同步滚动要做两套

**适合**：追求最终品质的长期产品形态。

---

### 方案 B：Web 渲染核心 — WKWebView + typst.ts (WASM) + 统一 HTML 预览

**构成**

- 编辑区：同方案 A（CodeEditTextView）——编辑体验保持原生
- Typst 内核：`typst.ts` / `typst-web`（官方编译器编译到 WASM，社区项目 myriaddreamin/typst.ts），在 WKWebView 内运行
- 预览区：单个 WKWebView 承担两种语言——Typst 输出 SVG（矢量、逐页）或 HTML；Markdown 用 markdown-it / marked 渲染 HTML；CSS 统一排版样式
- Swift ↔ JS 桥：`WKScriptMessageHandler` 双向通信；编辑内容增量推给 JS 侧编译

**优点**

- 两条渲染管线统一：一种语言一种通道（HTML/SVG 进同一个 WebView），同步滚动只需实现一套（DOM 锚点）
- 同步滚动最容易做好：Typst 的 SVG/HTML 输出可携带 `data-typst-source-span` 之类的位置信息（typst.ts 提供 source mapping），Markdown HTML 可在渲染时按行注入 `data-source-line` 锚点，行级映射精确
- 无 Rust 工具链：WASM 产物是现成 npm 包，打包进 App Bundle 即可
- 主题/样式灵活：预览主题 = CSS，暗色模式、字体切换成本极低
- 天然具备跨平台伏笔（WASM 内核可在 iPad / Web 复用）

**缺点**

- WKWebView 常驻内存开销大（每个预览一个 Web 进程，约 100–300MB）
- WASM 版编译速度略慢于原生 Rust（约 70–85% 性能），超大文档全量编译有感知
- 导出 PDF 需要走 JS 侧（typst.ts 支持 PDF 导出，但字体/包管理要在 WASM 沙箱内模拟文件系统，配置繁琐）
- JS 桥调试体验一般；大量文本频繁跨桥传输需要做增量 diff 和批量 message（否则主线程卡顿）
- 对字体、本地包（`@preview` 包）的支持要在虚拟文件系统里自己实现

**适合**：以预览交互体验（精确同步滚动、点击预览跳源码）为核心卖点的形态；也是想做 iPad 版的最佳选择。

---

### 方案 C：进程驱动 MVP — typst CLI 子进程 + 原生 PDF 显示

**构成**

- 编辑区：CodeEditTextView（同 A/B）
- Typst 内核：打包或调用外部 `typst` 命令行二进制，`typst compile --input ...` 或 `typst watch` 产出 PDF 到临时目录
- 预览区：`PDFView` 加载产物 PDF，监听文件变更刷新
- Markdown：cmark-gfm → HTML → WKWebView（同方案 A 的 Markdown 路径）

**优点**

- 接入成本最低：无 FFI、无 WASM 桥，一两个星期即可跑通"打字 → 出预览"闭环
- 编译内核零维护：跟随官方 CLI 升级即可
- 架构上把"渲染后端"抽象出来，后续可平滑替换为方案 A 的 FFI 实现，不推翻 UI

**缺点**

- 每次编译是冷启动（`typst watch` 可保活，但跨进程通信只能靠文件/stdout），刷新延迟明显（大文档 0.5–2s）
- 无法获得编译过程的中间信息（精确错误定位需要解析 CLI 的 diagnostics 输出格式，字段随版本变化）
- 同步滚动只能做"比例映射"（按滚动百分比同步），无源码行级锚点
- 需要解决 CLI 分发问题（打包进 bundle 涉及签名/公证；要求用户自装则体验差）

**适合**：验证产品形态、快速出可玩 Demo 的第一阶段。

---

## 4. 方案对比总表

| 维度 | A：Rust FFI 原生 | B：WKWebView + WASM | C：CLI 子进程 |
|---|---|---|---|
| 接入/构建成本 | ★ 最高（Rust 工具链） | 中 | 最低 |
| 渲染保真度 | 最高（官方原生） | 高（同源编译器 WASM） | 最高（官方二进制） |
| 编译/刷新性能 | 最优（增量毫秒级） | 良好（增量可用） | 差（冷启动/半增量） |
| 同步滚动精度 | 可做行级（工作量大） | **最易做到行级/块级** | 只能比例映射 |
| 预览可交互性（点击跳源码） | 需 typst-ide 支持 | 天然支持 | 基本无 |
| 内存占用 | 低 | 高（Web 进程） | 低 |
| PDF 导出 | 原生直出 | 走 JS 侧，略绕 | 原生直出 |
| 风格还原 CodeEdit | 最高（同源组件） | 高（编辑区同源） | 高 |
| 长期可维护性 | 中（双语言栈） | 中高 | 中（受 CLI 输出格式牵制） |
| 跨平台潜力 | 低 | **高**（内核可复用到 iPad/Web） | 低 |

---

## 5. 推荐路线

**采用「C 起步 → B 定型 → A 可选增强」的三段式演进**，前提是第 2 节的 `RenderBackend` 协议抽象做好，渲染后端可插拔：

1. **阶段 1（MVP，2–3 周）**：方案 C。三栏骨架 + 编辑/预览分屏 + 比例同步滚动 + 文件树 + `typst watch` 子进程。目标：每天自己愿意用。
2. **阶段 2（核心体验，3–5 周）**：预览层切换为方案 B（typst.ts WASM + markdown-it 统一 WebView 预览），实现**行级同步滚动 + 点击预览反向跳转源码**；Git 面板（libgit2）在此阶段落地。CLI 后端保留为 fallback。
3. **阶段 3（打磨，按需）**：若 WASM 性能/内存成为瓶颈，再引入方案 A 的 Rust FFI 后端（仅替换 Typst 后端实现，UI 不动）；否则停留 B，把精力投入补全、LSP（tinymist）、模板库等。

> 如果团队 Rust 能力强、且确定不做 iPad 版，可以直接 A 起步，跳过 C。

---

## 6. 关键技术设计

### 6.1 编辑区

- 直接 SPM 依赖 CodeEdit 的开源包（MIT）：
  - `CodeEditTextView`：TextKit 2 文本视图，自带行号槽、高亮接口
  - `CodeEditLanguages`：tree-sitter 高亮，Typst / Markdown 均有 grammar
- 自己封装 `EditorViewController`（NSViewController），对 SwiftUI 暴露 `NSViewControllerRepresentable`，回调 `onTextChange`（节流 150–300ms 触发编译）
- 必须早期验证：中文 IME 组合输入、大文件（>1MB）滚动流畅度

### 6.2 同步滚动引擎（SyncScroll）

三层策略，按方案能力降级：

1. **行级锚点映射（方案 B）**：渲染产物中的 DOM 节点携带源码行号（Typst：typst.ts source span；Markdown：渲染器按 AST 行号注入 `data-line`）。编辑器滚动 → 找可视区域首行行号 → 二分查找最近锚点 → `element.scrollIntoView` 带偏移插值。反向同理。
2. **比例映射（方案 C/降级）**：`previewOffset = editorScrollRatio × (previewHeight − viewportHeight)`，简单但长文档会漂移。
3. **标题锚点（增强）**：提取双方 heading 序列做对齐锚点，锚点间比例插值——无源码映射时的最佳近似，可作为方案 A/C 的增强。

细节要求：

- 双向但防回环：用「滚动源标记 + 200ms 冷却窗」避免 A 滚带动 B、B 又带动 A 的死循环
- 跟随策略：编辑器为主、预览为从；预览手动滚动后 3 秒内不回拽（用户阅读时锁定）
- 编译期间冻结滚动同步，渲染完成后重锚

### 6.3 Typst 编译调度

- 防抖：输入停止 250ms 触发；连续输入不阻塞
- 增量（A/B）：仅传变更 range；全量（C）：写临时文件触发 watch
- 诊断：解析 error span → 编辑器内联错误下划线 + 问题面板列表（行号/列号/信息）
- 资源：工作区内相对路径资源（图片、`.bib`）通过虚拟文件系统/文件提供者供内核读取

### 6.4 文件管理区

- SwiftUI `OutlineGroup` + 懒加载目录枚举；大目录（>5000 项）分页展开
- 监听：`DispatchSource.makeFileSystemObjectSource` 监听已展开目录（FSEvents 作为整树备份），200ms 合并去抖
- 与 Git 状态联动：文件树项右侧显示 M/A/D 徽章（CodeEdit 同款）

### 6.5 Git 管理区

- **推荐 libgit2（SwiftGit2 或自包装 C 层）**，而非 shell git：
  - 不依赖用户环境、性能稳定、diff 结构化
  - shell 方案作为 fallback（某些高级操作如 rebase）
- 面板分三区：Changes（staged/unstaged 列表，checkbox 暂存）/ Commit Box（消息+提交按钮）/ History（简版 log + 分支切换）
- 凭证：SSH agent + keychain 托管 https token；第一期只做本地操作，push/pull 第二期

### 6.6 界面风格（仿 CodeEdit 要点）

- 窗口：`NSWindow` 标题栏透明 + `titlebarAppearsTransparent`，工具栏项内联
- 侧栏：`NSVisualEffectView` (.sidebar 材质)，图标 SF Symbols 分段控件（CodeEdit 风格 Navigator/Inspector tab 切换）
- Tab Bar：仿 Safari/CodeEdit 的圆角卡片式标签，支持拖拽排序、中键关闭
- 状态栏：高度 22pt，等宽字体，左：分支/诊断数；右：行列、语言、缩进设置
- 暗色/亮色：全部走 `NSColor` 语义色 + Asset Catalog，不做硬编码

### 6.7 设置与扩展性

- `Settings` 窗口（SwiftUI `Settings` scene）：编辑器（字号/行高/软换行）、预览（主题/缩放/同步开关）、Typst（根目录/字体路径/包缓存）、Git（身份）
- 预留 LSP 口：tinymist（Typst 官方语言服务器）接入点，第一期用其诊断，第二期补全/跳转

---

## 7. 建议的 SPM 模块与目录结构

```
STypst/
├── STypst.xcodeproj / Package.swift（workspace）
├── App/
│   ├── STypstApp.swift
│   ├── MainWindow/          # 三栏布局、工具栏、Tab Bar、状态栏
│   └── Settings/
├── Packages/
│   ├── EditorCore/          # CodeEditTextView 封装、高亮、诊断标注
│   ├── RenderEngine/        # RenderBackend 协议 + Typst/MD 实现 + SyncScroll
│   ├── TypstBridge/         # CLI / WASM / FFI 三种后端（按阶段实现）
│   ├── FileNavigator/       # 文件树 + 监听
│   ├── GitKit/              # libgit2 封装
│   └── WorkspaceKit/        # 文档模型、工作区状态、自动保存
├── Resources/
│   ├── webview/             # 方案 B 的 JS bundle（typst.ts + markdown-it + 桥接层）
│   └── Assets.xcassets
└── docs/
    └── architecture-proposal.md（本文档）
```

---

## 8. 主要风险与对策

| 风险 | 影响 | 对策 |
|---|---|---|
| tree-sitter Typst grammar 质量不及官方 | 高亮不精确 | 后期可切换 tinymist 语义高亮 |
| WASM 字体/包管理繁琐（方案 B） | `@preview` 包不可用 | 实现虚拟 FS + 包缓存目录映射；早期内置常用包 |
| WKWebView 内存膨胀 | 多标签内存爆涨 | 预览 WebView 复用池，非活动标签挂起 |
| libgit2 与系统 git 行为差异 | 边缘 case | 高级命令回退 shell git |
| 双向滚动回环 | 滚动抖动 | 源标记 + 冷却窗（6.2 已述） |
| Rust FFI panic（方案 A） | 崩溃 | catch_unwind + 错误转 Swift Result |

---

## 9. 里程碑建议

- **M1（2–3 周）**：方案 C 闭环——单文件编辑/预览/比例同步滚动/导出 PDF
- **M2（+3 周）**：文件夹模式（文件树 + 监听）+ Git 面板（status/stage/commit/log）
- **M3（+4 周）**：方案 B 预览层 + 行级同步滚动 + 点击反跳 + Markdown 预览统一
- **M4（+3 周）**：tinymist LSP（诊断/补全）、主题系统、设置完善
- **M5（按需）**：方案 A FFI 后端、iPad 版评估
