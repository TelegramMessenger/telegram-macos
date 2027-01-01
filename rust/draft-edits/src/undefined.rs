const RULES: &str = include_str!("undefined.txt");

const SYMBOLS: [(&str, &str); 24] = [
    ("\u{270c}", "\u{270c}\u{fe0f}"),
    ("\u{263a}", "\u{263a}\u{fe0f}"),
    ("\u{261d}", "\u{261d}\u{fe0f}"),
    ("1\u{20e3}", "1\u{fe0f}\u{20e3}"),
    ("2\u{20e3}", "2\u{fe0f}\u{20e3}"),
    ("3\u{20e3}", "3\u{fe0f}\u{20e3}"),
    ("4\u{20e3}", "4\u{fe0f}\u{20e3}"),
    ("5\u{20e3}", "5\u{fe0f}\u{20e3}"),
    ("6\u{20e3}", "6\u{fe0f}\u{20e3}"),
    ("7\u{20e3}", "7\u{fe0f}\u{20e3}"),
    ("8\u{20e3}", "8\u{fe0f}\u{20e3}"),
    ("9\u{20e3}", "9\u{fe0f}\u{20e3}"),
    ("0\u{20e3}", "0\u{fe0f}\u{20e3}"),
    ("\u{2764}", "\u{2764}\u{fe0f}"),
    ("\u{2601}", "\u{2601}\u{fe0f}"),
    ("\u{2139}", "\u{2139}\u{fe0f}"),
    ("\u{270d}", "\u{270d}\u{fe0f}"),
    ("\u{2665}", "\u{2764}\u{fe0f}"),
    ("\u{2049}", "\u{2049}\u{fe0f}"),
    ("\u{2763}", "\u{2763}\u{fe0f}"),
    ("\u{2b05}", "\u{2b05}\u{fe0f}"),
    ("\u{25fb}", "\u{25fb}\u{fe0f}"),
    ("\u{27a1}", "\u{27a1}\u{fe0f}"),
    ("\u{25fc}", "\u{25fc}\u{fe0f}"),
];

fn listed(ranges: &str, scalar: Option<char>) -> bool {
    let Some(value) = scalar.map(u32::from) else {
        return false;
    };
    let hex = |part| u32::from_str_radix(part, 16).unwrap_or_default();
    ranges.split(' ').any(|range| {
        range
            .split_once('-')
            .is_some_and(|(first, last)| (hex(first)..=hex(last)).contains(&value))
    })
}

fn rules(symbol: &str) -> (&'static str, &'static str) {
    let mut lines = RULES.lines();
    let mut next = || lines.next().unwrap_or_default();
    let single = (next(), next());
    let keycap = (next(), next());
    if symbol.ends_with('\u{20e3}') {
        keycap
    } else {
        single
    }
}

fn units(text: &str) -> i64 {
    text.encode_utf16().count() as i64
}

pub fn fix_undefined_emoji(text: &str, ranges: &mut [(i64, i64)]) -> String {
    let mut text = text.to_owned();
    for (from, to) in SYMBOLS {
        if !text.contains(from) {
            continue;
        }
        let (after, before) = rules(from);
        let mut out = String::with_capacity(text.len());
        let mut copied = 0;
        let mut length = 0;
        for (at, found) in text.match_indices(from) {
            let previous = text[copied..at]
                .chars()
                .next_back()
                .or_else(|| out.chars().next_back());
            if listed(after, text[at + found.len()..].chars().next()) || listed(before, previous) {
                continue;
            }
            out.push_str(&text[copied..at]);
            let location = length + units(&text[copied..at]);
            let end = location + units(from);
            let replaced = location + units(to);
            out.push_str(to);
            length = replaced;
            copied = at + found.len();
            for (lower, upper) in ranges.iter_mut() {
                if *upper <= location {
                    continue;
                }
                let delta = replaced - end;
                if *lower >= end {
                    *lower += delta;
                    *upper += delta;
                } else {
                    let start = if *lower <= location { *lower } else { replaced };
                    let stop = if *upper >= end { *upper + delta } else { replaced };
                    (*lower, *upper) = (start, stop.max(start));
                }
            }
        }
        if length > 0 {
            out.push_str(&text[copied..]);
            text = out;
        }
    }
    text
}
