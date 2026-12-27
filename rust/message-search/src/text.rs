use std::borrow::Cow;
use telegram_characters::{canonical, cluster_end, combining_class, joins_the_last};

pub fn words(text: &str) -> impl Iterator<Item = &str> {
    let ascii = text.is_ascii();
    text.split(move |c: char| if ascii { !c.is_ascii_alphanumeric() } else { !is_word(c) })
        .filter(|word| !word.is_empty())
}

fn is_word(c: char) -> bool {
    match c as u32 {
        0..=127 => c.is_ascii_alphanumeric(),
        0x400..=0x481 => true,
        0x200c | 0x200d | 0x24b6..=0x24e9 | 0x1f130..=0x1f189 | 0x1f3fb..=0x1f3ff | 0xe0020..=0xe007f => false,
        _ => c.is_alphanumeric() || joins_the_last(c),
    }
}

pub fn lower(text: &str) -> String {
    if text.is_ascii() {
        return text.to_ascii_lowercase();
    }
    let mut result = String::with_capacity(text.len());
    result.extend(text.chars().flat_map(char::to_lowercase));
    result
}

fn simple(text: &str) -> bool {
    text.is_ascii() || text.chars().all(|c| matches!(c as u32, 0..=0x2ff | 0x400..=0x482))
}

pub(crate) fn normalized(text: &str) -> Cow<'_, str> {
    if simple(text) {
        return text.into();
    }
    let mut result = Vec::with_capacity(text.len());
    let mut starter = None;
    let mut last_class = 0;
    for c in canonical(text).chars() {
        let class = combining_class(c);
        if (last_class == 0 || last_class < class)
            && let Some(index) = starter
            && let Some(composed) = compose(result[index], c)
        {
            result[index] = composed;
            continue;
        }
        if class == 0 {
            starter = Some(result.len());
        }
        result.push(c);
        last_class = class;
    }
    Cow::Owned(result.into_iter().collect())
}

fn compose(left: char, right: char) -> Option<char> {
    static PAIRS: &[((char, char), char)] = include!(concat!(env!("OUT_DIR"), "/pairs.rs"));
    match (left as u32, right as u32) {
        (l @ 0x1100..=0x1112, v @ 0x1161..=0x1175) => char::from_u32(0xac00 + ((l - 0x1100) * 21 + v - 0x1161) * 28),
        (s @ 0xac00..=0xd7a3, t @ 0x11a8..=0x11c2) if (s - 0xac00).is_multiple_of(28) => char::from_u32(s + t - 0x11a7),
        _ => PAIRS.binary_search_by_key(&(left, right), |p| p.0).ok().map(|i| PAIRS[i].1),
    }
}

fn boundaries(text: &str) -> impl Iterator<Item = usize> {
    std::iter::successors(Some(0), move |&i| (i < text.len()).then(|| cluster_end(text, i))).skip(1)
}

pub(crate) fn count(text: &str) -> usize {
    if simple(text) && !text.contains('\r') { text.chars().count() } else { boundaries(text).count() }
}

pub(crate) fn long_enough(word: &str) -> bool {
    word.len() >= 3 && (word.is_ascii() || boundaries(word).nth(2).is_some())
}

pub(crate) fn position(lowercase: &str, key: &str, (term, spelling): (&str, &str)) -> Option<usize> {
    let ends_match = |after: &str| !after.starts_with(|c| c != '\u{200d}' && joins_the_last(c) && !spacing_mark(c));
    let literal = spelling.starts_with(joins_the_last);
    if literal && key.strip_prefix(term).is_some_and(ends_match) {
        return Some(0);
    }
    let (text, needle) = if literal { (lowercase, spelling) } else { (key, term) };
    let mut start = 0;
    while let Some(offset) = text[start..].find(needle) {
        let index = start + offset;
        let after = &text[index + needle.len()..];
        if ends_match(after) {
            return Some(if literal {
                boundaries(text).take_while(|&end| end <= index).count()
            } else {
                count(&text[..index])
            });
        }
        start = index + needle.chars().next()?.len_utf8();
    }
    None
}

pub(crate) fn snippet(text: &str, position: usize) -> Cow<'_, str> {
    if text.len() <= 140 || boundaries(text).nth(140).is_none() {
        return text.into();
    }
    let skip = position.saturating_sub(40);
    let start = if simple(text) && !text.contains('\r') {
        text.char_indices().nth(skip).map_or(text.len(), |(offset, _)| offset)
    } else {
        boundaries(text).take(skip).last().unwrap_or(0)
    };
    let rest = &text[start..];
    let end = boundaries(rest).nth(139).unwrap_or(rest.len());
    let prefix = if start == 0 { "" } else { "…" };
    let suffix = if end == rest.len() { "" } else { "…" };
    format!("{prefix}{}{suffix}", &rest[..end]).into()
}

fn spacing_mark(c: char) -> bool {
    matches!(c as u32,
        0x903 | 0x93b | 0x93e..=0x940 | 0x949..=0x94c | 0x94e..=0x94f | 0x982..=0x983 | 0x9bf..=0x9c0
            | 0x9c7..=0x9c8 | 0x9cb..=0x9cc | 0xa03 | 0xa3e..=0xa40 | 0xa83 | 0xabe..=0xac0 | 0xac9
            | 0xacb..=0xacc | 0xb02..=0xb03 | 0xb40 | 0xb47..=0xb48 | 0xb4b..=0xb4c | 0xbbf | 0xbc1..=0xbc2
            | 0xbc6..=0xbc8 | 0xbca..=0xbcc | 0xc01..=0xc03 | 0xc41..=0xc44 | 0xc82..=0xc83 | 0xcbe
            | 0xcc0..=0xcc1 | 0xcc3..=0xcc4 | 0xcc7..=0xcc8 | 0xcca..=0xccb | 0xcf3 | 0xd02..=0xd03
            | 0xd3f..=0xd40 | 0xd46..=0xd48 | 0xd4a..=0xd4c | 0xd82..=0xd83 | 0xdd0..=0xdd1 | 0xdd8..=0xdde
            | 0xdf2..=0xdf3 | 0xf3e..=0xf3f | 0xf7f | 0x102b..=0x102c | 0x1031 | 0x1038 | 0x103b..=0x103c
            | 0x1056..=0x1057 | 0x1062..=0x1064 | 0x1067..=0x106d | 0x1083..=0x1084 | 0x1087..=0x108c | 0x108f
            | 0x109a..=0x109c | 0x1715 | 0x1734 | 0x17b6 | 0x17be..=0x17c5 | 0x17c7..=0x17c8 | 0x1923..=0x1926
            | 0x1929..=0x192b | 0x1930..=0x1931 | 0x1933..=0x1938 | 0x1a19..=0x1a1a | 0x1a55 | 0x1a57 | 0x1a61
            | 0x1a63..=0x1a64 | 0x1a6d..=0x1a72 | 0x1b04 | 0x1b3b | 0x1b3d..=0x1b41 | 0x1b43..=0x1b44 | 0x1b82
            | 0x1ba1 | 0x1ba6..=0x1ba7 | 0x1baa | 0x1be7 | 0x1bea..=0x1bec | 0x1bee | 0x1bf2..=0x1bf3
            | 0x1c24..=0x1c2b | 0x1c34..=0x1c35 | 0x1ce1 | 0x1cf7 | 0xa823..=0xa824 | 0xa827 | 0xa880..=0xa881
            | 0xa8b4..=0xa8c3 | 0xa952..=0xa953 | 0xa983 | 0xa9b4..=0xa9b5 | 0xa9ba..=0xa9bb | 0xa9be..=0xa9c0
            | 0xaa2f..=0xaa30 | 0xaa33..=0xaa34 | 0xaa4d | 0xaa7b | 0xaa7d | 0xaaeb | 0xaaee..=0xaaef | 0xaaf5
            | 0xabe3..=0xabe4 | 0xabe6..=0xabe7 | 0xabe9..=0xabea | 0xabec | 0x11000 | 0x11002 | 0x11082
            | 0x110b0..=0x110b2 | 0x110b7..=0x110b8 | 0x1112c | 0x11145..=0x11146 | 0x11182 | 0x111b3..=0x111b5
            | 0x111bf..=0x111c0 | 0x111ce | 0x1122c..=0x1122e | 0x11232..=0x11233 | 0x11235 | 0x112e0..=0x112e2
            | 0x11302..=0x11303 | 0x1133f | 0x11341..=0x11344 | 0x11347..=0x11348 | 0x1134b..=0x1134d
            | 0x11362..=0x11363 | 0x11435..=0x11437 | 0x11440..=0x11441 | 0x11445 | 0x114b1..=0x114b2 | 0x114b9
            | 0x114bb..=0x114bc | 0x114be | 0x114c1 | 0x115b0..=0x115b1 | 0x115b8..=0x115bb | 0x115be
            | 0x11630..=0x11632 | 0x1163b..=0x1163c | 0x1163e | 0x116ac | 0x116ae..=0x116af | 0x116b6
            | 0x11720..=0x11721 | 0x11726 | 0x1182c..=0x1182e | 0x11838 | 0x11931..=0x11935 | 0x11937..=0x11938
            | 0x1193d | 0x11940 | 0x11942 | 0x119d1..=0x119d3 | 0x119dc..=0x119df | 0x119e4 | 0x11a39
            | 0x11a57..=0x11a58 | 0x11a97 | 0x11c2f | 0x11c3e | 0x11ca9 | 0x11cb1 | 0x11cb4 | 0x11d8a..=0x11d8e
            | 0x11d93..=0x11d94 | 0x11d96 | 0x11ef5..=0x11ef6 | 0x11f03 | 0x11f34..=0x11f35 | 0x11f3e..=0x11f3f
            | 0x11f41 | 0x16f51..=0x16f87 | 0x16ff0..=0x16ff1 | 0x1d166 | 0x1d16d)
}
