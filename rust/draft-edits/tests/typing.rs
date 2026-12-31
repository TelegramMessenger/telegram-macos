#![forbid(unsafe_code)]

use telegram_draft_edits::typing_in_code;
use telegram_draft_marks::{LIMIT, scan};

#[test]
fn same_typing_decisions_as_swift() {
    for line in include_str!("typing.txt").lines() {
        let (fields, units) = line.split_once('|').unwrap();
        let (marker, answer) = fields.split_once(' ').unwrap();
        let marker = (marker != "-1").then(|| marker.parse().unwrap());
        let units: Vec<u16> = units.split_whitespace().map(|s| s.parse().unwrap()).collect();
        assert_eq!(typing_in_code(&units, marker), Some(answer == "1"), "{line}");
    }
}

#[test]
fn typing_checks_the_whole_draft_but_sending_keeps_its_limit() {
    let mut text = vec![32; LIMIT];
    text.extend("`x` `code --".encode_utf16());
    assert!(scan(&text).next().is_none());
    assert_eq!(typing_in_code(&text, None), Some(true));
    assert_eq!(typing_in_code(&text, Some(text.len())), None);
    assert_eq!(typing_in_code(&text, Some(usize::MAX)), None);
}

#[test]
fn typing_keeps_shell_flags_inside_bracketed_code() {
    for (prefix, inside) in [("Run (`curl --", true), ("Run (`curl --help`) and --", false), ("Run (curl --", false)] {
        let units: Vec<_> = prefix.encode_utf16().collect();
        assert_eq!(typing_in_code(&units, None), Some(inside), "{prefix:?}");
    }
}

#[test]
fn shortcuts_end_at_the_whitespace_of_foundation() {
    let table: telegram_draft_edits::Shortcuts = [(":smile:", "😄"), (":joy:", "😂")].into_iter().collect();
    let expand = |text: &str| {
        let mark =
            [telegram_draft_edits::Mark { start: 0, end: 2, kind: telegram_draft_edits::Kind::Bold, payload: 0 }];
        telegram_draft_edits::expand_shortcuts(text, &mark, 0..0, &table).text
    };
    for value in (0..=127).chain([0x85, 0xa0, 0x1680, 0x200b, 0x2028, 0x2029, 0x3000, 0x1f680]) {
        let separator = char::from_u32(value).unwrap();
        let input = format!("👩🏾\u{200d}🚀 :smile:{separator}:joy:");
        let splits = matches!(value, 9..=13 | 32 | 0x85 | 0xa0 | 0x1680 | 0x200b | 0x2028 | 0x2029 | 0x3000);
        let expected = if splits { format!("👩🏾\u{200d}🚀 😄{separator}😂") } else { input.clone() };
        assert_eq!(expand(&input), expected, "{value:#x}");
    }
}

#[test]
fn typing_keeps_shell_flags_inside_quoted_code() {
    for (prefix, inside) in [
        ("Type \"`git --", true),
        ("Try “`git --", true),
        ("Введите «`git --", true),
        ("Type \"`git --version`\" then --", false),
        ("Try “`git --version`” then --", false),
        ("Type \"git --", false),
    ] {
        let units: Vec<_> = prefix.encode_utf16().collect();
        assert_eq!(typing_in_code(&units, None), Some(inside), "{prefix:?}");
    }
}
