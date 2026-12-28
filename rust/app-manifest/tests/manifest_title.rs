#![forbid(unsafe_code)]

use telegram_app_manifest::{MAX_TITLE_CHARACTERS, valid_title};

#[test]
fn title_limit_uses_characters_and_rejects_embedded_controls() {
    assert!(valid_title(&"a".repeat(MAX_TITLE_CHARACTERS)));
    assert!(valid_title(&"a\u{301}".repeat(MAX_TITLE_CHARACTERS)));
    assert!(!valid_title(&"a".repeat(MAX_TITLE_CHARACTERS + 1)));
    for invalid in ["", " a", "a ", "a\tb", "a\r\nb", "a\u{7f}b"] {
        assert!(!valid_title(invalid));
    }
}
