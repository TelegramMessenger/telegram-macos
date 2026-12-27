pub const FIELD: u8 = 0xFF;
pub const LINE: u8 = 0xFE;

fn field(bytes: &[u8]) -> Option<Option<&str>> {
    if bytes == [LINE] {
        Some(None)
    } else {
        std::str::from_utf8(bytes).ok().map(Some)
    }
}

pub fn fields(input: &[u8]) -> Option<Vec<Option<&str>>> {
    let input = input.strip_suffix(&[FIELD])?;
    input.split(|byte| *byte == FIELD).map(field).collect()
}

#[test]
fn fields_can_be_empty_or_missing_and_broken_text_is_refused() {
    assert_eq!(
        fields(b"a\xFF\xFE\xFF\xFF").unwrap(),
        [Some("a"), None, Some("")]
    );
    assert_eq!(fields(b"\xFF").unwrap(), [Some("")]);
    assert!(fields(b"").is_none());
    assert!(fields(b"a").is_none());
    assert!(fields(b"\xC3\xFF").is_none());
    assert!(fields(b"a\xFEb\xFF").is_none());
}
