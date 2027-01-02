#![forbid(unsafe_code)]

use telegram_draft_format::refresh::{Refreshed, Span, refresh};

fn spans(field: &str) -> Vec<Span> {
    let values: Vec<usize> = field.split_whitespace().map(|s| s.parse().unwrap()).collect();
    let (records, rest) = values.as_chunks::<3>();
    assert!(rest.is_empty());
    records.iter().map(|&[start, end, identity]| Span { range: start..end, identity }).collect()
}

#[test]
fn matches_swift_refresh_except_for_lone_carriage_returns() {
    for line in include_str!("refresh.txt").lines() {
        let fields: Vec<_> = line.split('|').collect();
        let text: Vec<u16> = fields[0].split_whitespace().map(|s| s.parse().unwrap()).collect();
        assert_eq!(
            refresh(&text, &spans(fields[1]), &spans(fields[2]), &[7, 7, 0, -1, 7]),
            Some(Refreshed { quotes: spans(fields[3]), mentions: spans(fields[4]) }),
            "{line}"
        );
    }
}

#[test]
fn rejects_invalid_ranges_and_unknown_mentions() {
    for input in ["0 4 0", "2 1 1", "2 3 0 0 1 1"] {
        assert_eq!(refresh(&[97, 98, 99], &spans(input), &[], &[]), None);
        assert_eq!(refresh(&[97, 98, 99], &[], &spans(input), &[1, 2]), None);
    }
    for input in ["0 2 0 1 3 1", "0 1 2"] {
        assert_eq!(refresh(&[97, 98, 99], &[], &spans(input), &[1, 2]), None);
    }
}

#[test]
fn unicode_17_marks_extend_a_mention_but_surrogates_stop_it() {
    let text = [0xdc00, 0x1acf, 97, 0xc5c, 0xd800];
    let result = refresh(&text, &[], &spans("2 3 0"), &[1]).unwrap();
    assert_eq!(result.mentions, spans("1 4 0"));
}

#[test]
fn overlapping_quotes_reach_past_a_long_run_of_line_breaks() {
    let mut text = vec![10; 50_000];
    text[0] = 97;
    text[49_999] = 98;
    let quotes: Vec<_> = (0..4000).map(|identity| Span { range: 0..49_999, identity }).collect();
    let result = refresh(&text, &quotes, &[], &[]).unwrap();
    assert_eq!(result.quotes, spans("0 1 0"));
    let result = refresh(&text, &spans("0 49999 0 0 50000 1"), &[], &[]).unwrap();
    assert_eq!(result.quotes, spans("0 50000 0"));
}
