#ifndef STYPST_TYPST_CORE_BRIDGE_H
#define STYPST_TYPST_CORE_BRIDGE_H

/// Compiles Typst source (UTF-8, NUL-terminated) to a JSON string:
/// `{"html": string|null, "diagnostics": [{"severity","message","line","column"}]}`.
/// The returned string must be freed with `stypst_free_string`.
/// Returns NULL only on an unrecoverable internal failure.
char *stypst_compile_html(const char *source_utf8);

/// Frees a string previously returned by `stypst_compile_html`. NULL is a no-op.
void stypst_free_string(char *s);

#endif /* STYPST_TYPST_CORE_BRIDGE_H */
