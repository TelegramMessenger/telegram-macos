#![forbid(unsafe_code)]

use telegram_draft_format::refresh::{Span, refresh};
use telegram_draft_format::{Command, Formatted, Kind, Mark, format};

fn text(hex: &str) -> String {
    String::from_utf8((0..hex.len()).step_by(2).map(|i| u8::from_str_radix(&hex[i..i + 2], 16).unwrap()).collect())
        .unwrap()
}

fn marks(field: &str) -> Vec<Mark> {
    use Kind::*;
    let kinds =
        [Bold, Italic, Pre, Code, Strike, Mention, Url, Spoiler, Underline, Animated, Date, Quote, AnalyticsExcluded];
    field
        .split_whitespace()
        .map(|s| {
            let mut values = s.split(',');
            Mark {
                kind: kinds[values.next().unwrap().parse::<usize>().unwrap()],
                start: values.next().unwrap().parse().unwrap(),
                end: values.next().unwrap().parse().unwrap(),
                payload: values.next().unwrap().parse().unwrap(),
            }
        })
        .collect()
}

#[test]
fn same_as_swift() {
    use Kind::*;
    let styles = [Bold, Italic, Pre, Code, Strike, Mention, Url, Spoiler, Underline, Date, Quote];
    let extra = std::env::var_os("FORMAT_CASES").map(|p| std::fs::read_to_string(p).unwrap());
    for (i, line) in extra.as_deref().unwrap_or(include_str!("swift.txt")).lines().enumerate() {
        let f: Vec<_> = line.split('\t').collect();
        let range = |i: usize| f[i].parse().unwrap()..f[i + 1].parse().unwrap();
        let op = f[0].parse::<usize>().unwrap();
        let command = match op {
            0..=10 => Command::Toggle(styles[op]),
            11..=21 => Command::Clear(Some(styles[op - 11])),
            22 => Command::Clear(None),
            _ => Command::Quote { range: range(1), collapsed: op % 2 == 1, keep_selection: op > 24 },
        };
        let got = format(&text(f[3]), &marks(f[4]), range(5), command);
        assert_eq!(
            got,
            Formatted { text: text(f[7]), marks: marks(f[8]), selection: range(9) },
            "Swift case {}: {line}",
            i + 1
        );
    }
}

#[test]
fn style_ranges_end_at_the_utf16_length_of_the_draft() {
    for sample in ["a", "я", "漢字", "e\u{301}", "😀\u{10ffff}", "👩‍💻 test я"] {
        let text = sample.repeat(17);
        let len = text.encode_utf16().count() as isize;
        let result = format(&text, &[], -1..isize::MAX, Command::Toggle(Kind::Bold));
        assert_eq!(result.marks, [Mark { kind: Kind::Bold, start: 0, end: len, payload: 0 }]);
        assert_eq!(result.text, text);
    }
}

#[test]
fn a_quote_taken_off_a_part_of_a_line_goes_and_the_rest_stays_quoted() {
    let len = |s: &str| s.encode_utf16().count();
    for (text, selection, want, selected, quotes) in [
        ("hello world", 6..11, "hello \nworld", 7..12, vec![(0, 6)]),
        ("hello world", 0..5, "hello\n world", 0..5, vec![(6, 12)]),
        ("one two three", 4..7, "one \ntwo\n three", 5..8, vec![(0, 4), (9, 15)]),
        ("one\ntwo three\nfour", 4..7, "one\ntwo\n three\nfour", 4..7, vec![(0, 3), (8, 19)]),
        ("one\ntwo\nthree", 4..7, "one\ntwo\nthree", 4..7, vec![(0, 3), (8, 13)]),
        ("one\rtwo\rthree", 4..7, "one\rtwo\rthree", 4..7, vec![(0, 3), (8, 13)]),
        ("one\u{2028}two\u{2029}three", 4..7, "one\u{2028}two\u{2029}three", 4..7, vec![(0, 3), (8, 13)]),
        ("hello world", 0..11, "hello world", 0..11, vec![]),
    ] {
        let marks = [Mark { kind: Kind::Quote, start: 0, end: len(text) as isize, payload: 1 }];
        let got = format(text, &marks, selection.clone(), Command::Toggle(Kind::Quote));
        assert_eq!(format(text, &marks, selection, Command::Clear(None)), got);
        assert_eq!((got.text.as_str(), got.selection), (want, selected));
        assert!(got.marks.iter().all(|m| m.kind == Kind::Quote && m.payload == 1));
        let spans: Vec<_> = (got.marks.iter().enumerate())
            .map(|(identity, m)| Span { range: m.start as usize..m.end as usize, identity })
            .collect();
        let units: Vec<u16> = got.text.encode_utf16().collect();
        let shown = refresh(&units, &spans, &[], &[]).unwrap().quotes;
        assert_eq!(shown.into_iter().map(|s| (s.range.start, s.range.end)).collect::<Vec<_>>(), quotes, "{want}");
    }
}

#[test]
fn clearing_across_a_quote_boundary_keeps_the_selection_plain_after_refresh() {
    for (text, quote, selection, expected, selected, kept) in [
        ("one two\nplain", 0..7, 4..10, "one \ntwo\nplain", 5..11, 0..4),
        ("plain\n😀 end", 6..12, 0..8, "plain\n😀\n end", 0..8, 9..13),
    ] {
        let marks = [Mark { kind: Kind::Quote, start: quote.start, end: quote.end, payload: 1 }];
        let got = format(text, &marks, selection, Command::Clear(None));
        assert_eq!((got.text.as_str(), got.selection), (expected, selected));
        assert_eq!(got.marks, [Mark { start: kept.start, end: kept.end, ..marks[0] }]);
        let span = Span { range: kept.start as usize..kept.end as usize, identity: 0 };
        let units: Vec<_> = got.text.encode_utf16().collect();
        let shown = refresh(&units, std::slice::from_ref(&span), &[], &[]).unwrap().quotes;
        assert_eq!(shown, [span]);
    }
}

#[test]
fn clearing_inline_styles_does_not_split_a_line_at_a_nearby_quote() {
    let quote = Mark { kind: Kind::Quote, start: 0, end: 3, payload: 0 };
    let bold = Mark { kind: Kind::Bold, start: 3, end: 6, payload: 0 };
    let result = format("abcdef", &[quote, bold], 3..6, Command::Clear(None));
    assert_eq!(result.text, "abcdef");
    assert_eq!(result.selection, 3..6);
    assert_eq!(result.marks, [quote]);
}

#[test]
fn quoting_a_pasted_line_keeps_its_windows_line_break() {
    let text = "one\r\ntwo";
    let quote = Mark { kind: Kind::Quote, start: 0, end: 3, payload: 0 };
    let added = format(text, &[], 0..3, Command::Toggle(Kind::Quote));
    assert_eq!(added.text, text);
    assert_eq!(added.selection, 0..3);
    assert_eq!(added.marks, [quote]);
    let units: Vec<_> = text.encode_utf16().collect();
    let span = Span { range: 0..3, identity: 0 };
    assert_eq!(refresh(&units, &[span], &[], &[]).unwrap().quotes, [Span { range: 0..4, identity: 0 }]);

    let both = Mark { end: 8, ..quote };
    for command in [Command::Toggle(Kind::Quote), Command::Clear(None), Command::Clear(Some(Kind::Quote))] {
        let removed = format(text, &[both], 0..3, command);
        assert_eq!(removed.text, text);
        assert_eq!(removed.selection, 0..3);
        assert_eq!(removed.marks, [Mark { start: 5, ..both }]);
    }
}

#[test]
fn toggling_two_quoted_windows_lines_removes_both_quotes() {
    for (text, start) in [("one\r\n\r\ntwo", 7), ("one\n\ntwo", 5), ("one\r\ntwo", 5)] {
        let first = Mark { kind: Kind::Quote, start: 0, end: 3, payload: 0 };
        let second = Mark { start, end: start + 3, ..first };
        let added = format(text, &[first], start..second.end, Command::Toggle(Kind::Quote));
        assert_eq!(added.marks, [first, second]);
        let units: Vec<_> = text.encode_utf16().collect();
        let quotes = [Span { range: 0..3, identity: 0 }, Span { range: start as usize..units.len(), identity: 1 }];
        let refreshed = refresh(&units, &quotes, &[], &[]).unwrap().quotes;
        let shown = [Mark { end: refreshed[0].range.end as isize, ..first }, second];
        for marks in [&shown[..], &added.marks] {
            let removed = format(text, marks, 0..second.end, Command::Toggle(Kind::Quote));
            assert_eq!(removed.text, text);
            assert!(removed.marks.is_empty(), "{:?}", removed.marks);
        }
    }
}

#[test]
fn quoting_either_side_of_a_pasted_separator_keeps_both_lines() {
    for text in ["one\rtwo", "one\u{2028}two", "one\u{2029}two"] {
        let units: Vec<_> = text.encode_utf16().collect();
        let first = Mark { kind: Kind::Quote, start: 0, end: 3, payload: 0 };
        let second = Mark { start: 4, end: 7, ..first };
        for quote in [first, second] {
            let selection = quote.start..quote.end;
            let added = format(text, &[], selection.clone(), Command::Toggle(Kind::Quote));
            assert_eq!(added.text, text);
            assert_eq!(added.selection, selection);
            assert_eq!(added.marks, [quote]);
            let span = Span { range: quote.start as usize..quote.end as usize, identity: 0 };
            assert_eq!(refresh(&units, std::slice::from_ref(&span), &[], &[]).unwrap().quotes, [span]);
        }
        let removed = format(text, &[first, second], 0..7, Command::Toggle(Kind::Quote));
        assert_eq!(removed.text, text);
        assert!(removed.marks.is_empty());
    }
}

#[test]
fn quoting_only_a_carriage_return_leaves_the_draft_unstyled() {
    let text = "one\rtwo";
    let result = format(text, &[], 3..4, Command::Toggle(Kind::Quote));
    assert_eq!(result.text, text);
    assert_eq!(result.selection, 3..4);
    assert!(result.marks.is_empty());
}

#[test]
fn removing_a_quote_does_not_split_a_surrogate_pair() {
    let marks = [Mark { kind: Kind::Quote, start: 0, end: 4, payload: 0 }];
    for selection in [2..4, 0..2] {
        for command in [Command::Clear(None), Command::Toggle(Kind::Quote)] {
            let got = format("A😀B", &marks, selection.clone(), command);
            assert_eq!(got.text, "A😀B");
            assert_eq!(got.selection, selection);
        }
    }
}
