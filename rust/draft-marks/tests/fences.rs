#![forbid(unsafe_code)]

use telegram_draft_marks::{
    Kind::{Bold, Code, Pre},
    scan,
};

#[test]
fn fence_ranges_match_swift() {
    for (input, expected) in [
        ("```x```", vec![(Pre, 0..7, 3..4)]),
        ("```ab````", vec![(Pre, 0..9, 3..6)]),
        ("```abc`````", vec![(Pre, 0..11, 3..8)]),
        ("```abcd```", vec![(Pre, 0..10, 3..7)]),
        ("```a`b``c```", vec![(Pre, 0..12, 3..9)]),
        ("```x``", vec![(Code, 0..6, 1..5)]),
        ("🙂```a\n😀b`````z", vec![(Pre, 2..15, 5..12)]),
        ("```x```\n````a```b````", vec![(Pre, 0..7, 3..4), (Pre, 8..21, 12..17)]),
        ("````a```b````\n```c```", vec![(Pre, 0..13, 4..9), (Pre, 14..21, 17..18)]),
        ("```one```\n```two```", vec![(Pre, 0..9, 3..6), (Pre, 10..19, 13..16)]),
        ("**a ``` b** ```c```", vec![(Bold, 0..11, 2..9), (Pre, 12..19, 15..16)]),
        ("```", vec![(Code, 0..3, 1..2)]),
        ("```\n```", vec![(Pre, 0..7, 3..4)]),
        ("```a```\n````x```\n", vec![(Pre, 0..7, 3..4), (Pre, 8..16, 11..13)]),
    ] {
        let text: Vec<_> = input.encode_utf16().collect();
        let actual: Vec<_> = scan(&text).map(|m| (m.kind, m.full, m.body)).collect();
        assert_eq!(actual, expected, "{input:?}");
    }
}
