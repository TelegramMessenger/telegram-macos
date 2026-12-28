#![forbid(unsafe_code)]

use telegram_clipboard_links::*;

#[test]
fn file_scheme_accepts_mixed_case_and_only_local_authorities() {
    for scheme in ["file", "FILE", "FiLe"] {
        for (tail, expected) in [
            ("/tmp/a", Some("file:///tmp/a")),
            ("//LOCALHOST/tmp/a%20b", Some("file:///tmp/a%20b")),
            ("///tmp/%D1%8F", Some("file:///tmp/%D1%8F")),
            ("//elsewhere/tmp/a", None),
            ("relative", None),
            ("/\u{301}name", None),
        ] {
            assert_eq!(file_url(&format!("{scheme}:{tail}"), false).as_deref(), expected);
        }
    }
}
