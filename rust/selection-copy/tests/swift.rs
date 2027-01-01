#![forbid(unsafe_code)]

use std::fmt::Write;
use telegram_selection_copy::{Kind::*, Mark, copy};

#[test]
fn recorded_selections() {
    let values = ["", "a", "b", "⭐️", "🧑‍💻", "é", "�"];
    let units = values.map(|s| s.encode_utf16().collect::<Vec<_>>());
    let replacements = units.each_ref().map(Vec::as_slice);
    let kinds = [
        Bold,
        Italic,
        Strike,
        Underline,
        Spoiler,
        Code,
        Url,
        Mention,
        Pre,
        Quote,
        Link,
        Boundary,
        Replacement,
        Emoji,
        Boundary,
        Boundary,
    ];
    let data = std::env::var("SELECTION_CASES")
        .map(|path| std::fs::read_to_string(path).unwrap())
        .unwrap_or_else(|_| include_str!("swift.tsv").to_owned());
    for line in data.lines() {
        let [text, a, b, input, expected]: [&str; 5] =
            line.split('\t').collect::<Vec<_>>().try_into().unwrap();
        let source: Vec<_> = text.encode_utf16().collect();
        let window = a.parse().unwrap()..b.parse().unwrap();
        let marks: Vec<_> = input
            .split_whitespace()
            .map(|record| {
                let mut fields = record.split(',').map(|v| v.parse::<usize>().unwrap());
                let k = fields.next().unwrap();
                let range = fields.next().unwrap()..fields.next().unwrap();
                let v = fields.next().unwrap();
                Mark {
                    range,
                    kind: kinds[k],
                    payload: match k {
                        0..=5 => 0,
                        9 => usize::from(v != 0),
                        _ => v,
                    },
                }
            })
            .collect();
        let result = copy(
            &source,
            window.start,
            &source[window],
            &marks,
            &values,
            &replacements,
        );
        let mut actual = String::from("=");
        if let Some(c) = result {
            actual.push_str(
                &c.text
                    .encode_utf16()
                    .map(|u| u.to_string())
                    .collect::<Vec<_>>()
                    .join(","),
            );
            for m in c.attributes {
                let k = if m.kind == Emoji {
                    12
                } else {
                    kinds.iter().position(|k| *k == m.kind).unwrap()
                };
                write!(
                    actual,
                    " {k},{},{},{}",
                    m.range.start, m.range.end, m.payload
                )
                .unwrap();
            }
        } else {
            actual.push('-');
        }
        assert_eq!(actual, expected, "{line}");
    }
}

#[test]
fn link_payloads_outside_the_window() {
    let source = [97, 98];
    let mut link = Mark {
        kind: Link,
        range: 0..1,
        payload: 1,
    };
    let selected = |m| copy(&source, 1, &source[1..], &[m], &["a"], &[]);
    assert_eq!(selected(link.clone()), None);
    link.range = 0..0;
    assert_eq!(selected(link.clone()).unwrap().text, "b");
    link.range = 0..3;
    assert_eq!(selected(link).unwrap().text, "b");
}

#[test]
fn canonically_equal_link_text() {
    let link = Mark {
        kind: Link,
        range: 0..1,
        payload: 0,
    };
    for (unit, url) in [(0x212a, "K"), (0x4b, "K")] {
        let selection = copy(
            &[unit],
            0,
            &[unit],
            std::slice::from_ref(&link),
            &[url],
            &[],
        )
        .unwrap();
        assert!(selection.attributes.is_empty());
    }
}

#[test]
fn a_styled_address_is_copied_without_a_target() {
    let url = "https://example.org";
    let targets = |label: &str, start: usize, end: usize, styled: std::ops::Range<usize>| {
        let source: Vec<_> = label.encode_utf16().collect();
        let mark = |kind, range| Mark {
            kind,
            range,
            payload: 0,
        };
        let marks = [mark(Link, 0..source.len()), mark(Bold, styled)];
        copy(&source, start, &source[start..end], &marks, &[url], &[])
            .unwrap()
            .attributes
            .into_iter()
            .filter(|mark| mark.kind == Url)
            .map(|mark| mark.range)
            .collect::<Vec<_>>()
    };
    for styled in [0..8, 8..15, 8..19] {
        assert!(targets(url, 0, 19, styled).is_empty());
    }
    assert_eq!(targets("the example website", 0, 19, 4..11), [0..19]);
    assert_eq!(targets(url, 0, 15, 8..15), [0..15]);
    let two = format!("{url} and here");
    let source: Vec<_> = two.encode_utf16().collect();
    let link = |range, payload| Mark {
        kind: Link,
        range,
        payload,
    };
    let bold = Mark {
        kind: Bold,
        range: 8..26,
        payload: 0,
    };
    let marks = [link(0..19, 0), link(24..28, 0), bold];
    let copied = copy(&source, 0, &source, &marks, &[url], &[]).unwrap();
    let found: Vec<_> = copied
        .attributes
        .iter()
        .filter(|mark| mark.kind == Url)
        .map(|mark| mark.range.clone())
        .collect();
    assert_eq!(found, [24..28]);
}

#[test]
fn an_address_covered_by_two_links_and_styled_is_copied_without_a_target() {
    let url = "https://example.org";
    let other = "https://example.com";
    let source: Vec<_> = url.encode_utf16().collect();
    let mark = |kind, range, payload| Mark {
        kind,
        range,
        payload,
    };
    let urls = [url, other];
    let targets = |marks: &[Mark], urls: &[&str]| {
        copy(&source, 0, &source, marks, urls, &[])
            .unwrap()
            .attributes
            .into_iter()
            .filter(|mark| mark.kind == Url)
            .map(|mark| mark.range)
            .collect::<Vec<_>>()
    };
    for styled in [0..8, 8..15, 8..19] {
        let marks = [
            mark(Link, 0..19, 0),
            mark(Link, 0..19, 0),
            mark(Bold, styled.clone(), 0),
        ];
        assert_eq!(
            targets(&marks, &urls),
            Vec::<std::ops::Range<usize>>::new(),
            "{styled:?}"
        );
    }
    let marks = [
        mark(Link, 0..19, 0),
        mark(Link, 4..15, 0),
        mark(Bold, 8..15, 0),
    ];
    assert_eq!(targets(&marks, &urls), [4..15]);
    let marks = [
        mark(Link, 0..19, 0),
        mark(Link, 0..19, 1),
        mark(Bold, 8..15, 0),
    ];
    assert!(!targets(&marks, &urls).is_empty());
}
