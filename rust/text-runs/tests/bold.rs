#![forbid(unsafe_code)]

use std::ops::Range;
use telegram_text_runs::bold::{Piece, bold};
use telegram_text_runs::replacements::Mark;

fn string(field: &str) -> String {
    let letter = |code: &str| char::from_u32(u32::from_str_radix(code, 16).unwrap()).unwrap();
    field.split(',').filter(|code| !code.is_empty()).map(letter).collect()
}

fn numbers(field: &str) -> Vec<i64> {
    field.split_whitespace().map(|n| n.parse().unwrap()).collect()
}

fn letters(text: &str, range: Range<usize>) -> String {
    String::from_utf16(&text.encode_utf16().collect::<Vec<_>>()[range]).unwrap()
}

fn marks(field: &str) -> Vec<Mark> {
    numbers(field).chunks(3).map(|n| Mark { source: n[0] as usize, range: n[1]..n[2] }).collect()
}

fn check(line: &str) {
    let f: Vec<_> = line.split('|').collect();
    let spans: Vec<_> = f[0].split(';').map(string).collect();
    let ranges: Vec<_> = numbers(f[1]).chunks(2).map(|n| n[0]..n[1]).collect();
    let text = spans.concat();
    let lengths: Vec<_> = spans.iter().map(|s| s.encode_utf16().count()).collect();

    let result = bold(&text, &lengths, &ranges).unwrap();
    assert_eq!(result.text, string(f[2]), "{line}");
    assert_eq!(result.ranges, marks(f[3]), "{line}");
    let expected: Vec<_> = f[4].split(';').filter(|piece| !piece.is_empty()).collect();
    assert_eq!(result.pieces.len(), expected.len(), "{line}");
    let mut end = 0;
    for (piece, expected) in result.pieces.iter().zip(expected) {
        let (head, piece_text) = expected.split_once(':').unwrap();
        assert_eq!(numbers(head), [piece.span as i64, piece.bold.into()], "{line}");
        assert_eq!(letters(&result.text, piece.lower..piece.upper), string(piece_text), "{line}");
        let source = piece.source..piece.source + piece.upper - piece.lower;
        assert_eq!(letters(&text, source), string(piece_text), "{line}");
        assert_eq!(piece.lower, end, "{line}");
        end = piece.upper;
    }

    let whole = bold(&text, &[lengths.iter().sum()], &[]).unwrap();
    let pieces = whole.pieces.iter().filter(|p| p.lower < p.upper);
    let styled = pieces.clone().filter(|p| p.bold).flat_map(|p| [p.lower as i64, p.upper as i64]);
    assert_eq!(styled.collect::<Vec<_>>(), numbers(f[5]), "{line}");
    let cells = pieces.flat_map(|p| [p.source as i64, (p.upper - p.lower) as i64, p.bold.into()]);
    assert_eq!(cells.collect::<Vec<_>>(), numbers(f[6]), "{line}");
}

#[test]
fn same_bold_text_as_swift() {
    match std::env::var("BOLD_CASES") {
        Ok(path) => std::fs::read_to_string(path).unwrap().lines().for_each(check),
        Err(_) => include_str!("bold.txt").lines().for_each(check),
    }
}

#[test]
fn a_text_without_markers_is_not_copied() {
    let result = bold("a * b*", &[1, 0, 5], &[0..2, 2..2, Range { start: 3, end: 1 }]).unwrap();
    assert!(matches!(result.text, std::borrow::Cow::Borrowed(_)));
    assert_eq!(result.ranges, [Mark { source: 0, range: 0..2 }]);
    let piece = |span, lower, upper| Piece { span, source: lower, lower, upper, bold: false };
    assert_eq!(result.pieces, [piece(0, 0, 1), piece(1, 1, 1), piece(2, 1, 6)]);
}

#[test]
fn spans_have_to_add_up_to_the_text() {
    for spans in [&[][..], &[6], &[8], &[usize::MAX, 8]] {
        assert_eq!(bold("**a** b", spans, &[]), None);
    }
    assert_eq!(bold("", &[], &[]).unwrap().pieces, []);
}
