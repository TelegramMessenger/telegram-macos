use crate::json::{Object, Value, string_mark};
use std::cmp::Ordering;
use std::fmt::Write;
use telegram_characters::{canonical, cluster_end, combining_class};

const MANIFEST: [&str; 8] = ["formatVersion", "id", "name", "author", "platform", "version", "extends", "abstract"];

fn weight(c: char) -> u32 {
    const PUNCTUATION: &str = "\0\t\n\u{b}\u{c}\r _-,;:!?.'\"()[]{}@*/\\&#%\x60^+<=>|~";
    match c {
        '$' => 80,
        '0'..='9' => 90,
        'a'..='z' | 'A'..='Z' => c.to_ascii_lowercase() as u32,
        _ if c.is_ascii() => PUNCTUATION.find(c).unwrap_or(0) as u32,
        _ if !c.is_alphanumeric() => 64,
        _ => c.to_lowercase().next().unwrap_or(c) as u32,
    }
}

fn digits<'a>(s: &mut &'a str) -> (usize, usize, &'a str) {
    let n = s.bytes().take_while(u8::is_ascii_digit).count();
    let part = s[..n].trim_start_matches('0');
    *s = &s[n..];
    (part.len(), n, part)
}

fn natural(mut a: &str, mut b: &str) -> (Ordering, Ordering) {
    let mut tie = Ordering::Equal;
    while let (Some(x), Some(y)) = (a.chars().next(), b.chars().next()) {
        if x.is_ascii_digit() && y.is_ascii_digit() {
            let (len, width, left) = digits(&mut a);
            let (other, right_width, right) = digits(&mut b);
            let order = (len, left).cmp(&(other, right));
            if order != Ordering::Equal {
                return (order, tie);
            }
            tie = tie.then(width.cmp(&right_width));
        } else {
            if x != y {
                let order = weight(x).cmp(&weight(y));
                if order != Ordering::Equal {
                    return (order, tie);
                }
                tie = tie.then(x.is_uppercase().cmp(&y.is_uppercase())).then(x.cmp(&y));
            }
            a = &a[x.len_utf8()..];
            b = &b[y.len_utf8()..];
        }
    }
    (a.len().cmp(&b.len()), tie)
}

fn sorted_keys(a: &str, b: &str) -> Ordering {
    if a.is_ascii() && b.is_ascii() {
        let (primary, tie) = natural(a, b);
        return primary.then(tie);
    }
    let base = |s: &str| canonical(s).chars().filter(|c| combining_class(*c) == 0).collect::<String>();
    let (left, right) = (base(a), base(b));
    let accents = |s: &str| {
        let order = "\u{332}\u{313}\u{314}\u{301}\u{300}\u{306}\u{302}\u{30c}\u{30a}\u{342}\u{308}\u{30b}\u{303}\u{307}\u{338}\u{327}\u{328}\u{304}";
        canonical(s)
            .chars()
            .enumerate()
            .filter(|(_, c)| combining_class(*c) != 0)
            .map(|(i, c)| (std::cmp::Reverse(i), order.find(c).unwrap_or(usize::MAX), c))
            .collect::<Vec<_>>()
    };
    let (primary, tie) = natural(&left, &right);
    primary.then_with(|| accents(a).cmp(&accents(b))).then(tie).then(a.cmp(b))
}

fn quote(s: &str, out: &mut String, packed: bool) {
    out.push('"');
    let mut start = 0;
    while let Some(offset) = string_mark(&s.as_bytes()[start..], packed) {
        let i = start + offset;
        let b = s.as_bytes()[i];
        let escape = match b {
            b'"' => "\\\"",
            b'\\' => "\\\\",
            b'/' if packed => "\\/",
            b'\n' => "\\n",
            b'\r' => "\\r",
            b'\t' => "\\t",
            8 => "\\b",
            12 => "\\f",
            0..=31 => "",
            _ => unreachable!(),
        };
        out.push_str(&s[start..i]);
        if escape.is_empty() {
            let _ = write!(out, "\\u{b:04x}");
        } else {
            out.push_str(escape);
        }
        start = i + 1;
    }
    out.push_str(&s[start..]);
    out.push('"');
}

fn width(s: &str) -> usize {
    if s.is_ascii() {
        return s.len();
    }
    let mut count = 0;
    let mut i = 0;
    while i < s.len() && count <= 120 {
        i = cluster_end(s, i);
        count += 1;
    }
    count
}

pub fn packed(map: Object<'_>, capacity: usize) -> String {
    let mut out = String::with_capacity(capacity);
    write(&Value::Object(map), &mut out, true, false, 0, 0);
    out
}

pub fn dump(map: Object<'_>, manifest: bool) -> String {
    let mut out = String::new();
    write(&Value::Object(map), &mut out, false, manifest, 0, 0);
    out.push('\n');
    out
}

fn write(value: &Value<'_>, out: &mut String, packed: bool, manifest: bool, level: usize, prefix: usize) {
    let (open, close, entries) = match value {
        Value::Atom(s) => return out.push_str(s),
        Value::String(s) => return quote(s, out, packed),
        Value::Object(map) => {
            let mut entries: Vec<_> = map.iter().map(|(k, v)| (Some(k.as_str()), v)).collect();
            if packed {
                entries.sort_unstable_by(|a, b| sorted_keys(a.0.unwrap_or_default(), b.0.unwrap_or_default()));
            } else if manifest {
                entries
                    .sort_by_key(|(key, _)| MANIFEST.iter().position(|&x| Some(x) == *key).unwrap_or(MANIFEST.len()));
            }
            ('{', '}', entries)
        }
        Value::Array(items) => ('[', ']', items.iter().map(|v| (None, v)).collect()),
    };
    let start = out.len();
    let flat = entries.iter().all(|(_, v)| matches!(v, Value::String(_) | Value::Atom(_)));
    let mut inline = packed || flat;
    loop {
        out.push(open);
        for (i, (key, v)) in entries.iter().enumerate() {
            if i != 0 {
                out.push(',');
            }
            if !inline {
                out.push('\n');
                out.extend(std::iter::repeat_n(' ', level * 2 + 2));
            } else if i != 0 && !packed {
                out.push(' ');
            }
            let label = out.len();
            if let Some(k) = key {
                quote(k, out, packed);
                out.push_str(if packed { ":" } else { ": " });
            }
            let prefix = if inline { 0 } else { width(&out[label..]) };
            write(v, out, packed, false, level + 1, prefix);
        }
        if !inline {
            out.push('\n');
            out.extend(std::iter::repeat_n(' ', level * 2));
        }
        out.push(close);
        if packed || !inline || entries.is_empty() || 2 * level + prefix + width(&out[start..]) <= 120 {
            return;
        }
        inline = false;
        out.truncate(start);
    }
}
