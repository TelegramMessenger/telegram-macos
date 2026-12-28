#![forbid(unsafe_code)]

use telegram_clipboard_links::{Links, contents};

#[test]
fn browser_gets_just_the_first_link_with_a_line_ending() {
    let first = "https://example.org/🌷";
    let links = Links { files: vec![], web: vec![first.into(), "https://example.org/two".into()] };
    let expected: Vec<_> = format!("{first}\n").encode_utf16().flat_map(u16::to_le_bytes).collect();
    let data = contents(&links);
    assert_eq!(data[1], ("text/x-moz-url", expected));
    assert!(data[0].1.ends_with(b"/two\r\n"));
}
