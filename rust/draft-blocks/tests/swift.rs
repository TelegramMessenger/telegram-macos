#![forbid(unsafe_code)]

mod common;

use telegram_draft_blocks::{Format::*, Mark, Style::*, convert};

fn compare(line: &str) {
    let mut fields = line.split('|');
    let bytes = fields.next().unwrap();
    let bytes = (0..bytes.len()).step_by(2).map(|i| u8::from_str_radix(&bytes[i..i + 2], 16).unwrap()).collect();
    let text: Vec<_> = String::from_utf8(bytes).unwrap().encode_utf16().collect();
    let mut marks = Vec::new();
    let mut payloads = Vec::new();
    for input in fields.next().unwrap().split_whitespace() {
        let mut parts = input.split(',');
        let kind = parts.next().unwrap().parse::<usize>().unwrap();
        let lower = parts.next().unwrap().parse().unwrap();
        let upper = parts.next().unwrap().parse().unwrap();
        let (format, payload) = match kind {
            0..=5 => (Style([Bold, Italic, Underline, Strikethrough, InlineCode, Spoiler][kind]), ""),
            6 => (Link { equality_key: 6 }, "a"),
            7 => (Link { equality_key: 7 }, "b"),
            8 => (Emoji, "42"),
            9 => (Quote, "0"),
            10 => (Quote, "1"),
            11 => (Pre, "rs"),
            12 => (Pre, "-"),
            13 => (Link { equality_key: 13 }, "tg://user?id=3"),
            14 | 18 => (Ignored, ""),
            15 => (Link { equality_key: 15 }, "tg://timestamp?t=9"),
            16 => (Link { equality_key: 16 }, "é"),
            17 => (Link { equality_key: 16 }, "e\u{301}"),
            _ => panic!("unknown fixture"),
        };
        marks.push(Mark { range: lower..upper, format });
        payloads.push(payload.to_owned());
    }
    let draft = convert(&text, &marks);
    assert_eq!(common::describe(&draft, &text, &payloads), fields.next().unwrap(), "{line}");
}

#[test]
fn matches_swift() {
    for line in include_str!("swift.txt").lines() {
        compare(line);
    }
}

#[test]
fn code_crossing_many_quotes_keeps_input_priority_after_clipping() {
    use telegram_draft_blocks::Block;
    let text = vec![97; 50_000];
    let mut marks = vec![Mark { range: 1..49_999, format: Pre }; 10_000];
    marks.push(Mark { range: isize::MIN..isize::MAX, format: Pre });
    for start in (1..49_999).step_by(2) {
        marks.push(Mark { range: start..start + 1, format: Quote });
    }
    let draft = convert(&text, &marks);
    assert_eq!(draft.blocks.len(), 74_999);
    assert_eq!(draft.blocks[0], Block::Code { text: 0..1, mark: 10_000 });
    assert_eq!(draft.blocks[1], Block::Quote { text: 1..2, mark: 10_001, children: 2..3 });
    assert_eq!(draft.blocks[2], Block::Code { text: 1..2, mark: 0 });
    assert_eq!(draft.blocks[74_997], Block::Code { text: 49_998..49_999, mark: 0 });
    assert_eq!(draft.blocks[74_998], Block::Paragraph { text: 49_999..50_000, runs: 0..1 });
}

#[test]
fn long_line_feed_edges_and_reversed_ranges() {
    use telegram_draft_blocks::Block;
    let mut text = vec![10; 50_000];
    text[25_000] = 97;
    let mut marks = vec![Mark { range: isize::MIN..isize::MAX, format: Quote }; 10_000];
    marks.push(Mark { range: std::ops::Range { start: isize::MAX, end: isize::MIN }, format: Style(Bold) });
    let draft = convert(&text, &marks);
    assert_eq!(draft.blocks[25_000], Block::Quote { text: 25_000..25_001, mark: 0, children: 25_001..25_002 });
    assert_eq!(draft.blocks.len(), 50_001);
    assert_eq!(draft.runs.len(), 1);
    assert_eq!(draft.runs[0].text, 25_000..25_001);
    assert!(!draft.runs[0].has(Bold));
}
