#![forbid(unsafe_code)]

use telegram_source_diff::dictation_changes;

fn changes(old: &str, new: &str) -> Vec<(usize, usize)> {
    dictation_changes(old, new).into_iter().map(|range| (range.start, range.len())).collect()
}

#[test]
fn highlights_only_new_text_and_merges_neighbors() {
    assert_eq!(changes("hello how are you", "Hello, how are you?"), [(0, 1), (5, 1), (18, 1)]);
    assert_eq!(changes("ok 👍🏽", "OK 👍🏽!"), [(0, 2), (7, 1)]);
    assert!(changes("xabc", "abc").is_empty());
    assert!(changes("abc", "").is_empty());
    assert!(changes("same", "same").is_empty());
    assert_eq!(changes("ab", "ba"), [(1, 1)]);
}

#[test]
fn measures_the_new_spelling_in_utf16() {
    assert_eq!(changes("👍🏽 yes", "👍🏽 Yes!"), [(5, 1), (8, 1)]);
    assert_eq!(changes("👍🏻", "👍🏽"), [(0, 4)]);
    assert_eq!(changes("éa", "e\u{301}B"), [(2, 1)]);
    assert_eq!(changes("Xéa", "Ye\u{301}B"), [(0, 1), (3, 1)]);
    assert!(changes("e\u{301}", "é").is_empty());
    assert_eq!(changes("", "👩‍💻"), [(0, 5)]);
    assert_eq!(changes("a\r\nb", "a\nb"), [(1, 1)]);
}

#[test]
fn applies_the_cell_limit_after_trimming_equal_ends() {
    let before = format!("p{}s", "a".repeat(800));
    assert_eq!(changes(&before, &format!("pb{}cs", "a".repeat(798))), [(1, 1), (800, 1)]);
    assert_eq!(changes(&before, &format!("pb{}cs", "a".repeat(799))), [(1, 801)]);
}
