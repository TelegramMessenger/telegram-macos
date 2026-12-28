#![forbid(unsafe_code)]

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
