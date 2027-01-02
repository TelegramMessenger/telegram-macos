use telegram_document_records::{is_plain_link, is_safe_link};

#[test]
fn a_plain_link_is_one_that_foundation_keeps_as_written() {
    assert!(is_plain_link(b"https://example.org/a"));
    assert!(!is_plain_link(b"https://example.org/a b"));
    let mut plain = 0;
    for line in include_str!("foundation-plain-links.txt").lines() {
        let (written, answer) = line.split_once(' ').unwrap();
        let bytes: Vec<u8> =
            (0..written.len() / 2).map(|at| u8::from_str_radix(&written[2 * at..2 * at + 2], 16).unwrap()).collect();
        if is_plain_link(&bytes) {
            plain += 1;
            assert_eq!(answer.strip_prefix('='), Some(written));
            assert!(is_safe_link(std::str::from_utf8(&bytes).unwrap()), "{line}");
        }
    }
    assert!(plain > 25, "{plain}");
}
