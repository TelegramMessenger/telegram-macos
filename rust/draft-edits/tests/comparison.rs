#![forbid(unsafe_code)]

use telegram_draft_edits::{Draft, Kind, Mark, Shortcuts, expand_shortcuts, fence_blocks};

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

fn compare(line: &str, shortcuts: &Shortcuts) -> (Draft, Draft) {
    let v: Vec<_> = line.split('\t').collect();
    let input = text(v[1]);
    let attrs = marks(v[2]);
    let got = match v[0] {
        "s" => expand_shortcuts(&input, &attrs, 0..0, shortcuts),
        "f" => fence_blocks(&input, &attrs, &["", "swift", "c++", "🐍"]),
        _ => unreachable!(),
    };
    (got, Draft { text: text(v[3]), marks: marks(v[4]), selection: v[5].parse().unwrap()..v[6].parse().unwrap() })
}

#[test]
fn same_drafts_as_swift() {
    let shortcuts =
        [(":grin:", "😁"), (":P", "😛"), (":joy:", "😂"), ("XD", "😆"), ("<3", "❤️"), (":)", "🙂"), (":heart:", "❤️")]
            .into_iter()
            .collect();
    for (i, line) in include_str!("swift.tsv").lines().enumerate() {
        let (got, want) = compare(line, &shortcuts);
        assert_eq!(got, want, "Swift case {}", i + 1);
    }

    if let Some(dir) = std::env::var_os("DRAFT_SWIFT_CASES") {
        let path = std::path::Path::new(&dir);
        let table = std::fs::read_to_string(path.join("table")).unwrap();
        let shortcuts = table.lines().map(|line| line.split_once('\t').unwrap()).collect();
        for file in ["extra", "all"] {
            let data = std::fs::read_to_string(path.join(file)).unwrap();
            for (i, line) in data.lines().enumerate() {
                let (got, want) = compare(line, &shortcuts);
                assert_eq!(got, want, "{file} Swift case {}", i + 1);
            }
        }
    }
}

#[test]
fn markdown_limit_counts_utf16_units() {
    let shortcuts = [(":P", "😛")].into_iter().collect();
    let mut text = format!("` :P ` x{}", "🙂".repeat(8188));
    assert_eq!(expand_shortcuts(&text, &[], 0..0, &shortcuts).text, text);
    text.push('x');
    assert_eq!(expand_shortcuts(&text, &[], 0..0, &shortcuts).text, text.replace(":P", "😛"));
}
