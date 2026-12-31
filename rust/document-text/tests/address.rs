use telegram_document_text::encoded;

#[test]
fn long_runs_of_plain_bytes_are_kept_and_the_rest_is_escaped() {
    let long = "abcDEF0123-._~!$&'()*+,;=:@/?".repeat(64);
    let written = format!("https://exa mple.com/{long} {long}%4F%4#first#second%");
    let expected = format!("https://exa mple.com/{long}%20{long}%4F%254#first%23second%25");
    assert_eq!(encoded(written.as_bytes()), expected.as_bytes());
}

#[test]
fn letters_outside_ascii_are_escaped_and_direction_marks_are_dropped() {
    assert_eq!(encoded("https://example.com/\u{202e}é/a".as_bytes()), b"https://example.com/%C3%A9/a");
    assert_eq!(encoded(b""), b"");
    assert_eq!(encoded(b"%"), b"%25");
}

#[test]
fn simple_web_links_are_unchanged() {
    for address in ["https://example.org", "http://a.test/b/c?d=e&f=1#g", "https://www.example.org:8080/a-b_c.d~e"] {
        assert_eq!(encoded(address.as_bytes()), address.as_bytes(), "{address}");
    }
    assert_eq!(encoded(b"https://example.org/a b"), b"https://example.org/a%20b");
}
