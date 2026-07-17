//! STypst native Typst engine: compiles Typst source to HTML in-process.
//!
//! C ABI:
//!   char* stypst_compile_html(const char* source_utf8);
//!   void  stypst_free_string(char*);

use std::ffi::{c_char, CStr, CString};
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::ptr;

use typst::diag::{FileError, FileResult, Severity, SourceDiagnostic};
use typst::foundations::{Bytes, Datetime};
use typst::html::HtmlDocument;
use typst::syntax::{FileId, Source, VirtualPath};
use typst::text::{Font, FontBook};
use typst::utils::LazyHash;
use typst::{Feature, Features, Library, World};

// ---------------------------------------------------------------------------
// Embedded fonts (copied from STypst/Resources/webview/fonts)
// ---------------------------------------------------------------------------

static EMBEDDED_FONTS: &[&[u8]] = &[
    include_bytes!("../fonts/LibertinusSerif-Regular.otf"),
    include_bytes!("../fonts/LibertinusSerif-Bold.otf"),
    include_bytes!("../fonts/LibertinusSerif-Italic.otf"),
    include_bytes!("../fonts/LibertinusSerif-BoldItalic.otf"),
    include_bytes!("../fonts/LibertinusSerif-Semibold.otf"),
    include_bytes!("../fonts/LibertinusSerif-SemiboldItalic.otf"),
    include_bytes!("../fonts/NewCM10-Regular.otf"),
    include_bytes!("../fonts/NewCM10-Bold.otf"),
    include_bytes!("../fonts/NewCM10-Italic.otf"),
    include_bytes!("../fonts/NewCM10-BoldItalic.otf"),
    include_bytes!("../fonts/NewCMMath-Regular.otf"),
    include_bytes!("../fonts/NewCMMath-Book.otf"),
    include_bytes!("../fonts/NewCMMath-Bold.otf"),
    include_bytes!("../fonts/DejaVuSansMono.ttf"),
    include_bytes!("../fonts/DejaVuSansMono-Bold.ttf"),
    include_bytes!("../fonts/DejaVuSansMono-Oblique.ttf"),
    include_bytes!("../fonts/DejaVuSansMono-BoldOblique.ttf"),
    include_bytes!("../fonts/NotoSerifCJKsc-Regular.otf"),
];

fn load_fonts() -> (FontBook, Vec<Font>) {
    let mut fonts = Vec::new();
    for data in EMBEDDED_FONTS {
        let bytes = Bytes::new(data.to_vec());
        // A file may be a font collection; iterate until no more faces.
        for index in 0..u32::MAX {
            match Font::new(bytes.clone(), index) {
                Some(font) => fonts.push(font),
                None => break,
            }
        }
    }
    let book = FontBook::from_fonts(&fonts);
    (book, fonts)
}

// ---------------------------------------------------------------------------
// Minimal in-memory World
// ---------------------------------------------------------------------------

struct StypstWorld {
    library: LazyHash<Library>,
    book: LazyHash<FontBook>,
    fonts: Vec<Font>,
    main_id: FileId,
    source: Source,
    /// 文件系统根目录（工作区文件夹或文件所在目录）。
    /// 为 Some 时，`#import "other.typ"`、`#image("x.png")` 等相对路径从磁盘读取；
    /// 路径被限制在根目录内（`VirtualPath::resolve` 负责沙箱化）。
    root: Option<std::path::PathBuf>,
    /// Typst 包缓存目录（如 ~/Library/Application Support/STypst/packages）。
    /// 布局：<dir>/<namespace>/<name>/<version>/（与 typst-cli 相同）。
    /// 为 Some 时，`#import "@preview/pkg:0.1.0"` 从缓存读取；未缓存的包由
    /// Swift 侧在编译前下载补齐。
    packages_dir: Option<std::path::PathBuf>,
}

impl StypstWorld {
    fn new(
        text: String,
        root: Option<std::path::PathBuf>,
        main: Option<std::path::PathBuf>,
        packages_dir: Option<std::path::PathBuf>,
    ) -> Self {
        let library = LazyHash::new(
            Library::builder()
                .with_features([Feature::Html].into_iter().collect::<Features>())
                .build(),
        );
        let (book, fonts) = load_fonts();
        let main_id = FileId::new(None, Self::main_vpath(root.as_ref(), main.as_ref()));
        let source = Source::new(main_id, text);
        Self {
            library,
            book: LazyHash::new(book),
            fonts,
            main_id,
            source,
            root,
            packages_dir,
        }
    }

    /// 主文件的虚拟路径：取 main 相对 root 的路径（加 `/` 前缀），让相对 import
    /// （包括 `../`）按真实目录结构解析；main 不在 root 内或未提供时回退 `/main.typ`。
    fn main_vpath(
        root: Option<&std::path::PathBuf>,
        main: Option<&std::path::PathBuf>,
    ) -> VirtualPath {
        if let (Some(root), Some(main)) = (root, main) {
            if let Ok(rel) = main.strip_prefix(root) {
                let rel = rel.to_string_lossy().replace('\\', "/");
                if !rel.is_empty() {
                    return VirtualPath::new(format!("/{rel}"));
                }
            }
        }
        VirtualPath::new("/main.typ")
    }

    /// 将 FileId 解析为磁盘路径。
    /// - 包路径（`@preview/pkg:0.1.0`）映射到包缓存目录
    ///   `<packages>/<namespace>/<name>/<version>/`；
    /// - 相对路径经 `VirtualPath::resolve` 沙箱化限制在 root 内。
    fn resolve(&self, id: FileId) -> Option<std::path::PathBuf> {
        if let Some(spec) = id.package() {
            let dir = self.packages_dir.as_ref()?;
            return Some(
                dir.join(spec.namespace.as_str())
                    .join(spec.name.as_str())
                    .join(spec.version.to_string())
                    .join(id.vpath().as_rootless_path()),
            );
        }
        let root = self.root.as_ref()?;
        id.vpath().resolve(root)
    }
}

impl World for StypstWorld {
    fn library(&self) -> &LazyHash<Library> {
        &self.library
    }

    fn book(&self) -> &LazyHash<FontBook> {
        &self.book
    }

    fn main(&self) -> FileId {
        self.main_id
    }

    fn source(&self, id: FileId) -> FileResult<Source> {
        if id == self.main_id {
            return Ok(self.source.clone());
        }
        let bytes = self.file(id)?;
        let text = String::from_utf8(bytes.to_vec()).map_err(|_| FileError::InvalidUtf8)?;
        Ok(Source::new(id, text))
    }

    fn file(&self, id: FileId) -> FileResult<Bytes> {
        if let Some(path) = self.resolve(id) {
            return std::fs::read(&path).map(Bytes::new).map_err(|e| match e.kind() {
                std::io::ErrorKind::NotFound => FileError::NotFound(path.clone()),
                std::io::ErrorKind::PermissionDenied => FileError::AccessDenied,
                _ => FileError::Other(None),
            });
        }
        Err(FileError::NotFound(
            id.vpath().as_rootless_path().to_path_buf(),
        ))
    }

    fn font(&self, index: usize) -> Option<Font> {
        self.fonts.get(index).cloned()
    }

    fn today(&self, _offset: Option<i64>) -> Option<Datetime> {
        // Fixed date: previews must be reproducible and offline.
        Datetime::from_ymd(2024, 1, 1)
    }
}

// ---------------------------------------------------------------------------
// Compile + diagnostics
// ---------------------------------------------------------------------------

struct Diagnostic {
    severity: &'static str,
    message: String,
    line: Option<usize>,   // 1-based
    column: Option<usize>, // 1-based
}

fn convert_diag(world: &StypstWorld, d: &SourceDiagnostic) -> Diagnostic {
    let severity = match d.severity {
        Severity::Error => "error",
        Severity::Warning => "warning",
    };
    let mut line = None;
    let mut column = None;
    if let Some(id) = d.span.id() {
        if let Ok(source) = world.source(id) {
            if let Some(range) = source.range(d.span) {
                line = source.byte_to_line(range.start).map(|l| l + 1);
                column = source.byte_to_column(range.start).map(|c| c + 1);
            }
        }
    }
    Diagnostic {
        severity,
        message: d.message.to_string(),
        line,
        column,
    }
}

fn compile_source(
    text: String,
    root: Option<std::path::PathBuf>,
    main: Option<std::path::PathBuf>,
    packages_dir: Option<std::path::PathBuf>,
) -> (Option<String>, Vec<Diagnostic>) {
    let world = StypstWorld::new(text, root, main, packages_dir);
    let warned = typst::compile::<HtmlDocument>(&world);

    let mut diags: Vec<Diagnostic> = warned
        .warnings
        .iter()
        .map(|d| convert_diag(&world, d))
        .collect();

    match warned.output {
        Ok(doc) => match typst_html::html(&doc) {
            Ok(html) => (Some(html), diags),
            Err(errors) => {
                diags.extend(errors.iter().map(|d| convert_diag(&world, d)));
                (None, diags)
            }
        },
        Err(errors) => {
            diags.extend(errors.iter().map(|d| convert_diag(&world, d)));
            (None, diags)
        }
    }
}

fn build_json(html: Option<String>, diags: &[Diagnostic]) -> String {
    let diags_json: Vec<serde_json::Value> = diags
        .iter()
        .map(|d| {
            serde_json::json!({
                "severity": d.severity,
                "message": d.message,
                "line": d.line,
                "column": d.column,
            })
        })
        .collect();
    serde_json::json!({
        "html": html,
        "diagnostics": diags_json,
    })
    .to_string()
}

fn error_json(message: &str) -> String {
    serde_json::json!({
        "html": null,
        "diagnostics": [{
            "severity": "error",
            "message": message,
            "line": null,
            "column": null,
        }],
    })
    .to_string()
}

// ---------------------------------------------------------------------------
// C ABI
// ---------------------------------------------------------------------------

/// Compile Typst source (UTF-8, NUL-terminated) to a JSON string:
/// `{"html": string|null, "diagnostics": [{"severity","message","line","column"}]}`
///
/// `root_utf8` is an optional UTF-8 directory path (may be NULL). When given,
/// relative imports/resources (`#import "x.typ"`, `#image("y.png")`…) are read
/// from disk, sandboxed to that directory.
///
/// `main_utf8` is an optional UTF-8 file path (may be NULL): the absolute path
/// of the document being edited. When it lies inside `root`, relative imports
/// (including `../`) resolve against the file's real directory; otherwise the
/// main file is treated as `/main.typ` at the virtual root.
///
/// `packages_utf8` is an optional UTF-8 directory path (may be NULL): a local
/// Typst package cache laid out as `<dir>/<namespace>/<name>/<version>/`
/// (same as typst-cli). When given, `@preview` package imports resolve from
/// it; the caller downloads missing packages before compiling.
///
/// The returned pointer must be freed with `stypst_free_string`.
/// Returns NULL only if the JSON itself cannot be represented as a CString
/// (should not happen, serde_json escapes control characters).
#[no_mangle]
pub extern "C" fn stypst_compile_html(
    source_utf8: *const c_char,
    root_utf8: *const c_char,
    main_utf8: *const c_char,
    packages_utf8: *const c_char,
) -> *mut c_char {
    fn opt_path(p: *const c_char) -> Option<std::path::PathBuf> {
        if p.is_null() {
            return None;
        }
        match unsafe { CStr::from_ptr(p) }.to_str() {
            Ok(s) if !s.is_empty() => Some(std::path::PathBuf::from(s)),
            _ => None,
        }
    }

    let result = catch_unwind(AssertUnwindSafe(|| {
        if source_utf8.is_null() {
            return error_json("null source pointer");
        }
        let text = match unsafe { CStr::from_ptr(source_utf8) }.to_str() {
            Ok(s) => s.to_owned(),
            Err(_) => return error_json("source is not valid UTF-8"),
        };
        let (html, diags) = compile_source(
            text,
            opt_path(root_utf8),
            opt_path(main_utf8),
            opt_path(packages_utf8),
        );
        build_json(html, &diags)
    }));

    let json = match result {
        Ok(json) => json,
        Err(_) => error_json("internal error: typst engine panicked"),
    };

    match CString::new(json) {
        Ok(c) => c.into_raw(),
        Err(_) => ptr::null_mut(),
    }
}

/// Free a string returned by `stypst_compile_html`.
///
/// # Safety
/// `s` must be a pointer previously returned by `stypst_compile_html`,
/// or NULL (no-op).
#[no_mangle]
pub unsafe extern "C" fn stypst_free_string(s: *mut c_char) {
    if !s.is_null() {
        drop(unsafe { CString::from_raw(s) });
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::ffi::CString;

    fn compile(src: &str) -> String {
        compile_pkgs(src, None, None, None)
    }

    fn compile_with_root(src: &str, root: Option<&str>) -> String {
        compile_pkgs(src, root, None, None)
    }

    fn compile_full(src: &str, root: Option<&str>, main: Option<&str>) -> String {
        compile_pkgs(src, root, main, None)
    }

    fn compile_pkgs(
        src: &str,
        root: Option<&str>,
        main: Option<&str>,
        packages: Option<&str>,
    ) -> String {
        let c = CString::new(src).unwrap();
        let root_c = root.map(|r| CString::new(r).unwrap());
        let root_ptr = root_c.as_ref().map_or(ptr::null(), |r| r.as_ptr());
        let main_c = main.map(|m| CString::new(m).unwrap());
        let main_ptr = main_c.as_ref().map_or(ptr::null(), |m| m.as_ptr());
        let pkgs_c = packages.map(|p| CString::new(p).unwrap());
        let pkgs_ptr = pkgs_c.as_ref().map_or(ptr::null(), |p| p.as_ptr());
        let ptr = stypst_compile_html(c.as_ptr(), root_ptr, main_ptr, pkgs_ptr);
        assert!(!ptr.is_null());
        let out = unsafe { CStr::from_ptr(ptr) }.to_string_lossy().into_owned();
        unsafe { stypst_free_string(ptr) };
        out
    }

    #[test]
    fn compiles_basic_document() {
        let json = compile("= Hello\n\nWorld *bold* text.");
        let v: serde_json::Value = serde_json::from_str(&json).unwrap();
        let html = v["html"].as_str().expect("html should be present");
        assert!(html.contains("Hello"), "html missing heading: {html}");
        assert!(html.contains("bold"), "html missing body text");
    }

    #[test]
    fn compiles_cjk_and_math() {
        let json = compile("中文测试 $E = m c^2$");
        let v: serde_json::Value = serde_json::from_str(&json).unwrap();
        assert!(v["html"].as_str().unwrap().contains("中文测试"));
    }

    #[test]
    fn reports_diagnostics_on_error() {
        let json = compile("#let x = #unknown-function-qwerty()");
        let v: serde_json::Value = serde_json::from_str(&json).unwrap();
        let diags = v["diagnostics"].as_array().unwrap();
        assert!(!diags.is_empty(), "expected diagnostics for bad source");
        assert!(
            diags.iter().any(|d| d["severity"] == "error"),
            "expected at least one error diagnostic: {json}"
        );
    }

    #[test]
    fn resolves_relative_imports_from_root() {
        // 在临时目录写入被导入文件，验证 #import 可以从 root 读取。
        let dir = std::env::temp_dir().join(format!("stypst-test-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::write(dir.join("defs.typ"), "#let greet(name) = [你好，#name！]").unwrap();

        let src = "#import \"defs.typ\": greet\n\n#greet[STypst]";
        let json = compile_with_root(src, Some(dir.to_str().unwrap()));
        let v: serde_json::Value = serde_json::from_str(&json).unwrap();
        let html = v["html"].as_str().expect("import should compile: {json}");
        assert!(html.contains("你好"), "imported content missing: {html}");

        std::fs::remove_dir_all(&dir).ok();
    }

    #[test]
    fn import_escaping_root_is_rejected() {
        // 根目录外的路径必须被拒绝（沙箱）。
        let dir = std::env::temp_dir().join(format!("stypst-test-esc-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let json = compile_with_root("#import \"../etc/passwd\": x\n\nx", Some(dir.to_str().unwrap()));
        let v: serde_json::Value = serde_json::from_str(&json).unwrap();
        let diags = v["diagnostics"].as_array().unwrap();
        assert!(!diags.is_empty(), "escape should be diagnosed: {json}");
        std::fs::remove_dir_all(&dir).ok();
    }

    #[test]
    fn sibling_import_in_subdirectory_resolves_next_to_main() {
        // 主文件在子目录：同目录 import 必须命中子目录文件，而非根目录同名文件。
        let dir = std::env::temp_dir().join(format!("stypst-test-sub-{}", std::process::id()));
        std::fs::create_dir_all(dir.join("docs")).unwrap();
        std::fs::write(dir.join("defs.typ"), "#let m = [ROOT级]").unwrap();
        std::fs::write(dir.join("docs/defs.typ"), "#let m = [DOCS子目录]").unwrap();

        let main = dir.join("docs/main.typ");
        let src = "#import \"defs.typ\": m\n\n#m";
        let json = compile_full(
            src,
            Some(dir.to_str().unwrap()),
            Some(main.to_str().unwrap()),
        );
        let v: serde_json::Value = serde_json::from_str(&json).unwrap();
        let html = v["html"].as_str().expect("should compile: {json}");
        assert!(html.contains("DOCS子目录"), "wrong resolution: {html}");
        assert!(!html.contains("ROOT级"), "hit root-level file: {html}");

        std::fs::remove_dir_all(&dir).ok();
    }

    #[test]
    fn parent_import_within_root_resolves() {
        // 主文件在子目录：`../` 引用根内其他目录的文件必须可解析。
        let dir = std::env::temp_dir().join(format!("stypst-test-up-{}", std::process::id()));
        std::fs::create_dir_all(dir.join("docs")).unwrap();
        std::fs::create_dir_all(dir.join("common")).unwrap();
        std::fs::write(dir.join("common/defs.typ"), "#let m = [来自common目录]").unwrap();

        let main = dir.join("docs/main.typ");
        let src = "#import \"../common/defs.typ\": m\n\n#m";
        let json = compile_full(
            src,
            Some(dir.to_str().unwrap()),
            Some(main.to_str().unwrap()),
        );
        let v: serde_json::Value = serde_json::from_str(&json).unwrap();
        let html = v["html"].as_str().expect("parent import should compile: {json}");
        assert!(html.contains("来自common目录"), "parent import missing: {html}");

        std::fs::remove_dir_all(&dir).ok();
    }

    #[test]
    fn preview_package_resolves_from_cache() {
        // 构造假包 preview/testpkg/0.1.0（typst.toml + lib.typ），验证 @preview 导入。
        let pkgs = std::env::temp_dir().join(format!("stypst-test-pkgs-{}", std::process::id()));
        let pkg = pkgs.join("preview/testpkg/0.1.0");
        std::fs::create_dir_all(&pkg).unwrap();
        std::fs::write(
            pkg.join("typst.toml"),
            "[package]\nname = \"testpkg\"\nversion = \"0.1.0\"\nentrypoint = \"lib.typ\"\n",
        )
        .unwrap();
        std::fs::write(pkg.join("lib.typ"), "#let shout(x) = [*包内容：#x*]").unwrap();

        let src = "#import \"@preview/testpkg:0.1.0\": shout\n\n#shout[你好]";
        let json = compile_pkgs(src, None, None, Some(pkgs.to_str().unwrap()));
        let v: serde_json::Value = serde_json::from_str(&json).unwrap();
        let html = v["html"].as_str().expect("package import should compile: {json}");
        assert!(html.contains("包内容"), "package content missing: {html}");

        std::fs::remove_dir_all(&pkgs).ok();
    }

    #[test]
    fn missing_package_reports_diagnostic() {
        // 未缓存的包：必须报错而不是静默成功。
        let pkgs = std::env::temp_dir().join(format!("stypst-test-pkgs-miss-{}", std::process::id()));
        std::fs::create_dir_all(&pkgs).unwrap();
        let src = "#import \"@preview/no-such-pkg:9.9.9\": x\n\nx";
        let json = compile_pkgs(src, None, None, Some(pkgs.to_str().unwrap()));
        let v: serde_json::Value = serde_json::from_str(&json).unwrap();
        let diags = v["diagnostics"].as_array().unwrap();
        assert!(
            diags.iter().any(|d| d["severity"] == "error"),
            "missing package should be diagnosed: {json}"
        );
        std::fs::remove_dir_all(&pkgs).ok();
    }
}
