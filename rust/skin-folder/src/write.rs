use crate::json::{Object, Value, string_mark};
use std::borrow::Cow;
use std::cmp::Ordering;
use std::fmt::Write;
use telegram_characters::{canonical, cluster_end, combining_class};

const MANIFEST: [&str; 8] = ["formatVersion", "id", "name", "author", "platform", "version", "extends", "abstract"];

const ASCII_WEIGHT: [u8; 128] = {
    const PUNCTUATION: &[u8] = b"\0\t\n\x0b\x0c\r _-,;:!?.'\"()[]{}@*/\\&#%\x60^+<=>|~";
    let mut table = [0u8; 128];
    let mut i = 0;
    while i < PUNCTUATION.len() {
        table[PUNCTUATION[i] as usize] = i as u8;
        i += 1;
    }
    table[b'$' as usize] = 80;
    let mut d = b'0';
    while d <= b'9' {
        table[d as usize] = 90;
        d += 1;
    }
    let mut c = b'a';
    while c <= b'z' {
        table[c as usize] = c;
        table[(c - b'a' + b'A') as usize] = c;
        c += 1;
    }
    table
};

fn weight(c: char) -> u32 {
    if c.is_ascii() {
        u32::from(ASCII_WEIGHT[c as usize])
    } else if !c.is_alphanumeric() {
        64
    } else {
        c.to_lowercase().next().unwrap_or(c) as u32
    }
}

fn digits_bytes<'a>(s: &mut &'a [u8]) -> (usize, usize, &'a [u8]) {
    let mut n = 0;
    while n < s.len() && s[n].is_ascii_digit() {
        n += 1;
    }
    let mut z = 0;
    while z < n && s[z] == b'0' {
        z += 1;
    }
    let part = &s[z..n];
    *s = &s[n..];
    (part.len(), n, part)
}

fn natural_ascii(a: &[u8], b: &[u8]) -> Ordering {
    let (mut ab, mut bb) = (a, b);
    let mut tie = Ordering::Equal;
    while let (Some(&x), Some(&y)) = (ab.first(), bb.first()) {
        if x.is_ascii_digit() && y.is_ascii_digit() {
            let (len, width, left) = digits_bytes(&mut ab);
            let (other, right_width, right) = digits_bytes(&mut bb);
            let order = (len, left).cmp(&(other, right));
            if order != Ordering::Equal {
                return order;
            }
            tie = tie.then(width.cmp(&right_width));
        } else {
            if x != y {
                let order = ASCII_WEIGHT[usize::from(x)].cmp(&ASCII_WEIGHT[usize::from(y)]);
                if order != Ordering::Equal {
                    return order;
                }
                tie = tie.then(x.is_ascii_uppercase().cmp(&y.is_ascii_uppercase())).then(x.cmp(&y));
            }
            ab = &ab[1..];
            bb = &bb[1..];
        }
    }
    ab.len().cmp(&bb.len()).then(tie)
}

fn natural(a: &str, b: &str) -> (Ordering, Ordering) {
    let (ab, bb) = (a.as_bytes(), b.as_bytes());
    let (mut ia, mut ib) = (0usize, 0usize);
    let mut tie = Ordering::Equal;
    while let (Some(&x), Some(&y)) = (ab.get(ia), bb.get(ib)) {
        if x < 128 && y < 128 {
            if x.is_ascii_digit() && y.is_ascii_digit() {
                let mut left_tail = &ab[ia..];
                let mut right_tail = &bb[ib..];
                let (len, width, left) = digits_bytes(&mut left_tail);
                let (other, right_width, right) = digits_bytes(&mut right_tail);
                let order = (len, left).cmp(&(other, right));
                if order != Ordering::Equal {
                    return (order, tie);
                }
                tie = tie.then(width.cmp(&right_width));
                ia = ab.len() - left_tail.len();
                ib = bb.len() - right_tail.len();
            } else {
                if x != y {
                    let order = ASCII_WEIGHT[usize::from(x)].cmp(&ASCII_WEIGHT[usize::from(y)]);
                    if order != Ordering::Equal {
                        return (order, tie);
                    }
                    tie = tie.then(x.is_ascii_uppercase().cmp(&y.is_ascii_uppercase())).then(x.cmp(&y));
                }
                ia += 1;
                ib += 1;
            }
        } else {
            let (Some(xc), Some(yc)) = (a[ia..].chars().next(), b[ib..].chars().next()) else {
                break;
            };
            if xc != yc {
                let order = weight(xc).cmp(&weight(yc));
                if order != Ordering::Equal {
                    return (order, tie);
                }
                tie = tie.then(xc.is_uppercase().cmp(&yc.is_uppercase())).then(xc.cmp(&yc));
            }
            ia += xc.len_utf8();
            ib += yc.len_utf8();
        }
    }
    ((ab.len() - ia).cmp(&(bb.len() - ib)), tie)
}

fn accent_rank(c: char) -> u8 {
    match c {
        '\u{332}' => 0,
        '\u{313}' => 1,
        '\u{314}' => 2,
        '\u{301}' => 3,
        '\u{300}' => 4,
        '\u{306}' => 5,
        '\u{302}' => 6,
        '\u{30c}' => 7,
        '\u{30a}' => 8,
        '\u{342}' => 9,
        '\u{308}' => 10,
        '\u{30b}' => 11,
        '\u{303}' => 12,
        '\u{307}' => 13,
        '\u{338}' => 14,
        '\u{327}' => 15,
        '\u{328}' => 16,
        '\u{304}' => 17,
        _ => u8::MAX,
    }
}

type Accent = (std::cmp::Reverse<usize>, u8, char);

enum SortKey<'a> {
    Ascii(&'a str),
    Unicode {
        raw: &'a str,
        base: Cow<'a, str>,
        accents: Vec<Accent>,
    },
}

impl<'a> SortKey<'a> {
    fn new(raw: &'a str) -> Self {
        if raw.is_ascii() {
            return Self::Ascii(raw);
        }
        let canon = canonical(raw);
        let first_mark = canon.char_indices().find(|&(_, c)| combining_class(c) != 0);
        let Some((split_at, _)) = first_mark else {
            return Self::Unicode { raw, base: canon, accents: Vec::new() };
        };
        let mut base = String::with_capacity(canon.len());
        base.push_str(&canon[..split_at]);
        let mut accents = Vec::new();
        let prefix_chars = canon[..split_at].chars().count();
        for (offset, c) in canon[split_at..].chars().enumerate() {
            if combining_class(c) == 0 {
                base.push(c);
            } else {
                accents.push((std::cmp::Reverse(prefix_chars + offset), accent_rank(c), c));
            }
        }
        Self::Unicode { raw, base: Cow::Owned(base), accents }
    }

    fn raw(&self) -> &'a str {
        match self {
            Self::Ascii(s) | Self::Unicode { raw: s, .. } => s,
        }
    }

    fn base(&self) -> &str {
        match self {
            Self::Ascii(s) => s,
            Self::Unicode { base, .. } => base,
        }
    }

    fn accents(&self) -> &[Accent] {
        match self {
            Self::Ascii(_) => &[],
            Self::Unicode { accents, .. } => accents,
        }
    }

    fn cmp_key(&self, other: &Self) -> Ordering {
        if let (Self::Ascii(a), Self::Ascii(b)) = (self, other) {
            return natural_ascii(a.as_bytes(), b.as_bytes());
        }
        let (primary, tie) = natural(self.base(), other.base());
        primary
            .then_with(|| self.accents().cmp(other.accents()))
            .then(tie)
            .then(self.raw().cmp(other.raw()))
    }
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
    if packed && let Value::Object(map) = value {
        out.push('{');
        if map.is_empty() {
            out.push('}');
            return;
        }
        if map.len() == 1 {
            if let Some((k, v)) = map.iter().next() {
                quote(k, out, true);
                out.push(':');
                write(v, out, true, false, level + 1, 0);
            }
            out.push('}');
            return;
        }
        if map.keys().all(|k| k.is_ascii()) {
            let mut entries: Vec<(&str, &Value<'_>)> = map.iter().map(|(k, v)| (k.as_str(), v)).collect();
            entries.sort_unstable_by(|a, b| natural_ascii(a.0.as_bytes(), b.0.as_bytes()));
            for (i, (k, v)) in entries.iter().enumerate() {
                if i != 0 {
                    out.push(',');
                }
                quote(k, out, true);
                out.push(':');
                write(v, out, true, false, level + 1, 0);
            }
        } else {
            let mut entries: Vec<(SortKey<'_>, &Value<'_>)> =
                map.iter().map(|(k, v)| (SortKey::new(k), v)).collect();
            entries.sort_unstable_by(|a, b| a.0.cmp_key(&b.0));
            for (i, (k, v)) in entries.iter().enumerate() {
                if i != 0 {
                    out.push(',');
                }
                quote(k.raw(), out, true);
                out.push(':');
                write(v, out, true, false, level + 1, 0);
            }
        }
        out.push('}');
        return;
    }
    let (open, close, entries) = match value {
        Value::Atom(s) => return out.push_str(s),
        Value::String(s) => return quote(s, out, packed),
        Value::Object(map) => {
            let mut entries: Vec<_> = map.iter().map(|(k, v)| (Some(k.as_str()), v)).collect();
            if manifest {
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
