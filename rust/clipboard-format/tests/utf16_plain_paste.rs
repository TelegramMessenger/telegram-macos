#![forbid(unsafe_code)]

use telegram_clipboard_format::text;

#[test]
fn ascii_in_either_byte_order_keeps_internal_zeros() {
    let little = b"A\0\0\0Z\0\0\0";
    let big = b"\0A\0\0\0Z\0\0";
    for (bytes, order) in [(little, "le"), (big, "be")] {
        assert_eq!(text(bytes, &format!("text/plain;charset=utf-16{order}")).as_deref(), Some("A\0Z"));
    }
    let format = "text/plain;charset=utf-16";
    assert_eq!(text(b"\xff\xfeA\0", format).as_deref(), Some("A"));
    assert_eq!(text(b"\xfe\xff\xd8\x3d\xde\x00", format).as_deref(), Some("😀"));
    assert_eq!(text(b"\xfe\xff\xd8\x3d", format), None);
}
