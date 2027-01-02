use telegram_draft_edits::{fence_blocks, Mark, Kind};
use telegram_message_parts::split_range;

fn assert_roundtrip(text: &str, marks: &[Mark], languages: &[&str]) {
    let draft = fence_blocks(text, marks, languages);
    let result = split_range(&draft.text, 0..draft.text.encode_utf16().count(), &draft.marks, languages).unwrap();
    assert_eq!(String::from_utf16_lossy(&result.text), text, "draft {:?}", draft.text);
    let expected: Vec<_> = marks.iter().map(|m| (m.kind, m.start, m.end, languages[m.payload])).collect();
    let actual: Vec<_> = result.marks.iter().map(|m| (m.kind, m.start, m.end, result.languages[m.payload].as_ref())).collect();
    assert_eq!(actual, expected);
}

#[test]
fn literal_backticks_beside_a_code_block_survive_edit_and_resend() {
    for (text, start) in [("`print(1)", 1), ("print(1)`", 0), ("`print(1)`", 1)] {
        let marks = [Mark { kind: Kind::Pre, start, end: start + 8, payload: 0 }];
        assert_roundtrip(text, &marks, &["python"]);
    }
}

#[test]
fn adjacent_different_code_languages_survive_edit_and_resend() {
    for (text, cut, languages) in [("ab", 1, ["swift", "js"]), ("one two", 4, ["", "python"]),
        ("xy", 1, ["", "c"]), ("a`b", 2, ["js", "c"]), ("a😀b", 3, ["swift", "js"])] {
        let marks = [Mark { kind: Kind::Pre, start: 0, end: cut, payload: 0 },
            Mark { kind: Kind::Pre, start: cut, end: text.encode_utf16().count() as isize, payload: 1 }];
        assert_roundtrip(text, &marks, &languages);
    }
}

#[test]
fn isolated_fences_and_adjacent_code_can_share_one_draft() {
    let text = "a bc d";
    let marks = [Mark {kind: Kind::Pre, start: 0, end: 1, payload: 0},
                 Mark {kind: Kind::Pre, start: 2, end: 3, payload: 1},
                 Mark {kind: Kind::Pre, start: 3, end: 4, payload: 2},
                 Mark {kind: Kind::Pre, start: 5, end: 6, payload: 0}];
    assert_roundtrip(text, &marks, &["swift", "js", "python"]);
}

#[test]
fn field_decoder_gets_original_attribute_positions_not_language_indices() {
    let source = [Mark { kind: Kind::Bold, start: 0, end: 2, payload: 0 },
        Mark { kind: Kind::Pre, start: 0, end: 1, payload: 0 },
        Mark { kind: Kind::Pre, start: 1, end: 2, payload: 1 }];
    let draft = telegram_draft_edits::fence_for_attributes("ab", &source, &["swift", "js"]);
    assert_eq!(draft.text, "ab");
    let pre: Vec<_> = draft.marks.iter().filter(|m| m.kind == Kind::Pre).collect();
    assert_eq!(pre.iter().map(|m| m.payload).collect::<Vec<_>>(), [1, 2]);
    assert!(pre.iter().all(|m| source[m.payload].kind == Kind::Pre));
    let restored: Vec<_> = draft.marks.iter().map(|m| {
        if m.kind == Kind::Pre { Mark { payload: source[m.payload].payload, ..*m } } else { *m }
    }).collect();
    let sent = split_range(&draft.text, 0..2, &restored, &["swift", "js"]).unwrap();
    assert_eq!(String::from_utf16_lossy(&sent.text), "ab");
    assert_eq!(sent.marks, vec![source[0], source[1], source[2]]);
}

#[test]
fn touching_code_blocks_with_unicode_and_backticks_round_trip_repeatedly() {
    let pieces = ["a", "😀", "👩‍💻", "`", "a```b", "x\ny", "x y", "**a**"];
    for first in pieces {
        for second in pieces {
            for third in pieces {
                let a = first.encode_utf16().count() as isize;
                let b = a + second.encode_utf16().count() as isize;
                let text = [first, second, third].concat();
                let marks = [Mark { kind: Kind::Pre, start: 0, end: a, payload: 0 },
                    Mark { kind: Kind::Pre, start: a, end: b, payload: 1 },
                    Mark { kind: Kind::Pre, start: b, end: text.encode_utf16().count() as isize, payload: 2 }];
                assert_roundtrip(&text, &marks, &["swift", "js", ""]);
            }
        }
    }
}

#[test]
fn same_language_touching_blocks_are_still_one_editable_fence() {
    let marks = [Mark { kind: Kind::Pre, start: 0, end: 1, payload: 0 },
        Mark { kind: Kind::Pre, start: 1, end: 2, payload: 0 }];
    let result = fence_blocks("ab", &marks, &["swift"]);
    assert_eq!(result.text, "```swift\nab```");
    assert!(result.marks.is_empty());
}

#[test]
fn a_language_that_a_fence_cannot_carry_stays_on_the_block() {
    let text = "see int a;\nint b; end";
    let marks = [Mark { kind: Kind::Pre, start: 4, end: 17, payload: 0 }];
    for language in ["c/c++", "plain text", "f*", "asp.net(c#)", "js "] {
        assert_eq!(fence_blocks(text, &marks, &[language]).text, text, "{language}");
        assert_roundtrip(text, &marks, &[language]);
    }
    for language in ["c++", "objective-c", "asp.net", "1с", ""] {
        assert!(fence_blocks(text, &marks, &[language]).text.starts_with("see ```"), "{language}");
        assert_roundtrip(text, &marks, &[language]);
    }
}

#[test]
fn literal_markdown_around_a_code_block_survives_edit_and_resend() {
    for delimiter in ["**", "__", "~~", "||"] {
        let text = format!("{delimiter}run echo here{delimiter}");
        let marks = [Mark { kind: Kind::Pre, start: 6, end: 10, payload: 0 }];
        assert_roundtrip(&text, &marks, &[""]);
        assert_roundtrip(&text, &marks, &["sh"]);
        let unmatched = format!("{delimiter}run echo here");
        assert_eq!(fence_blocks(&unmatched, &marks, &[""]).text, format!("{delimiter}run ```echo``` here"));
    }
}

#[test]
fn code_after_an_unmatched_backtick_survives_edit_and_resend() {
    for (text, language) in [("Type ` then echo", ""), ("```x then echo", "sh"), ("` then echo", "sh")] {
        let end = text.encode_utf16().count() as isize;
        assert_roundtrip(text, &[Mark { kind: Kind::Pre, start: end - 4, end, payload: 0 }], &[language]);
    }
}
