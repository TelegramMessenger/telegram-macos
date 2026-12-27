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
