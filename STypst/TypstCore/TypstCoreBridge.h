#ifndef STYPST_TYPST_CORE_BRIDGE_H
#define STYPST_TYPST_CORE_BRIDGE_H

/// Compiles Typst source (UTF-8, NUL-terminated) to a JSON string:
/// `{"html": string|null, "diagnostics": [{"severity","message","line","column"}]}`.
///
/// `root_utf8` is an optional UTF-8 directory path (may be NULL). When given,
/// relative imports/resources (`#import "x.typ"`, `#image("y.png")`…) are read
/// from disk, sandboxed to that directory.
///
/// `main_utf8` is an optional UTF-8 file path (may be NULL): the absolute path
/// of the document being edited. When it lies inside `root`, relative imports
/// (including `../`) resolve against the file's real directory.
///
/// `packages_utf8` is an optional UTF-8 directory path (may be NULL): a local
/// Typst package cache laid out as `<dir>/<namespace>/<name>/<version>/`.
/// When given, `@preview` package imports resolve from it.
///
/// The returned string must be freed with `stypst_free_string`.
/// Returns NULL only on an unrecoverable internal failure.
char *stypst_compile_html(const char *source_utf8, const char *root_utf8,
                          const char *main_utf8, const char *packages_utf8);

/// Frees a string previously returned by `stypst_compile_html`. NULL is a no-op.
void stypst_free_string(char *s);

#endif /* STYPST_TYPST_CORE_BRIDGE_H */
