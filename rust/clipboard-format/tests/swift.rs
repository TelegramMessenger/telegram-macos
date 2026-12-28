mod common;

fn bytes(hex: &str) -> Vec<u8> {
    let pair = |place| u8::from_str_radix(&hex[place..place + 2], 16).expect("hex");
    (0..hex.len()).step_by(2).map(pair).collect()
}

#[test]
fn answers_of_swift() {
    let recorded = include_str!("recorded.txt");
    assert!(recorded.lines().count() > 50);
    for line in recorded.lines() {
        let (input, answer) = line.split_once(' ').expect("an input and an answer");
        assert_eq!(common::answers(&bytes(input)).expect("framed"), format!("{answer}\n"), "{input}");
    }
}

#[test]
fn ascii_mime_offers_preserve_whitespace_and_quote_rules() {
    use telegram_clipboard_format::{STRING, offered, pasteboard_type};
    for gap in [" ", "\t", "\r\n", "\x0b", "\x0c", "\u{a0}"] {
        let format = format!("TeXt/PlAiN;{gap}CHARSET=\"Utf8\"");
        assert_eq!(pasteboard_type(&format).as_deref(), Some(STRING));
        assert_eq!(offered(&[&format], STRING), [format.as_str()]);
    }
}

#[test]
fn long_names_and_texts() {
    let marks = "\u{301}".repeat(1_000_000);
    let formats = ["text/plain".repeat(200_000), format!("application/x-telegram-pasteboard.{marks}")];
    for format in &formats {
        telegram_clipboard_format::pasteboard_type(format);
        telegram_clipboard_format::charset(format, b"");
        telegram_clipboard_format::offered(&[format], "public.html");
    }
    assert_eq!(
        telegram_clipboard_format::text(&vec![b'a'; 2_000_000], "text/plain").map(|text| text.len()),
        Some(2_000_000)
    );
}
