#![forbid(unsafe_code)]

use telegram_clipboard_format::*;

#[test]
fn private_clipboard_names_round_trip_without_changing_their_bytes() {
    for name in ["org.telegram/a=b%2F", "метка картинки 🖼", "a.b-_", "e\u{301}", "items:1+2"] {
        let expected = name
            .bytes()
            .map(|b| match b {
                b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'.' | b'_' => char::from(b).to_string(),
                _ => format!("%{b:02X}"),
            })
            .collect::<String>();
        let formats = contents(Some(b"payload"), name);
        assert_eq!(formats.len(), 1);
        assert_eq!(formats[0].0, format!("application/x-telegram-pasteboard.{expected}"));
        assert_eq!(pasteboard_type(&formats[0].0).as_deref(), Some(name));
    }
}
