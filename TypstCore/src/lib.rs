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
}

impl StypstWorld {
    fn new(text: String) -> Self {
        let library = LazyHash::new(
            Library::builder()
                .with_features([Feature::Html].into_iter().collect::<Features>())
                .build(),
        );
        let (book, fonts) = load_fonts();
        let main_id = FileId::new(None, VirtualPath::new("/main.typ"));
        let source = Source::new(main_id, text);
        Self {
            library,
            book: LazyHash::new(book),
            fonts,
            main_id,
            source,
        }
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
            Ok(self.source.clone())
        } else {
            Err(FileError::NotFound(
                id.vpath().as_rootless_path().to_path_buf(),
            ))
        }
    }

    fn file(&self, id: FileId) -> FileResult<Bytes> {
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

fn compile_source(text: String) -> (Option<String>, Vec<Diagnostic>) {
    let world = StypstWorld::new(text);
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
/// The returned pointer must be freed with `stypst_free_string`.
/// Returns NULL only if the JSON itself cannot be represented as a CString
/// (should not happen, serde_json escapes control characters).
#[no_mangle]
pub extern "C" fn stypst_compile_html(source_utf8: *const c_char) -> *mut c_char {
    let result = catch_unwind(AssertUnwindSafe(|| {
        if source_utf8.is_null() {
            return error_json("null source pointer");
        }
        let text = match unsafe { CStr::from_ptr(source_utf8) }.to_str() {
            Ok(s) => s.to_owned(),
            Err(_) => return error_json("source is not valid UTF-8"),
        };
        let (html, diags) = compile_source(text);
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
        let c = CString::new(src).unwrap();
        let ptr = unsafe { stypst_compile_html(c.as_ptr()) };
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
}
