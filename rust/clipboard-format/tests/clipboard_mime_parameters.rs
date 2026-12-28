#![forbid(unsafe_code)]

use telegram_clipboard_format::{Charset, charset};

#[test]
fn mime_parameters_keep_empty_fields_and_character_boundaries_out_of_the_charset() {
    let kind = "text/plain;;format=flowed; charset=\"UTF-16LE\";;";
    assert_eq!(charset(kind, &[]), Some(Charset::Utf16LittleEndian));
    assert_eq!(charset("text/html;charset=utf-16; charset=utf-16be", &[]), Some(Charset::Utf16BigEndian));
    assert_eq!(charset("text/plain;\u{301}charset=utf-16", &[]), None);
}
