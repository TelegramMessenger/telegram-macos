#![forbid(unsafe_code)]

use std::ops::Range;
use telegram_agent_markup::{decode, encode};

fn text(field: &str) -> Option<String> {
    (field != "-").then(|| {
        String::from_utf8(
            field
                .split_whitespace()
                .map(|b| b.parse().unwrap())
                .collect(),
        )
        .unwrap()
    })
}

fn ranges(field: &str) -> Vec<Range<usize>> {
    let offsets: Vec<_> = field
        .split_whitespace()
        .map(|n| n.parse::<isize>().unwrap() as usize)
        .collect();
    offsets.chunks(2).map(|p| p[0]..p[1]).collect()
}

#[test]
fn same_markup_as_swift() {
    for line in include_str!("swift.txt").lines() {
        let f: Vec<_> = line.split('|').collect();
        let marks = ranges(f[1]);
        assert_eq!(encode(&text(f[0]).unwrap(), &marks), text(f[2]), "{line}");
        let expected = text(f[4]).map(|t| (t, ranges(f[5])));
        assert_eq!(
            decode(&text(f[3]).unwrap(), marks.len()),
            expected,
            "{line}"
        );
    }
}

#[test]
fn three_digit_tag_limit() {
    let marks = vec![0..1; 1000];
    let encoded = encode("a", &marks).unwrap();
    assert_eq!(decode(&encoded, 1000), Some(("a".into(), marks)));
    assert_eq!(decode("<f1000>x</f1000>", 0).unwrap().0, "<f1000>x</f1000>");
    assert_eq!(decode(&encoded, usize::MAX), None);
}
