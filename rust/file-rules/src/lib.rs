#![forbid(unsafe_code)]

use std::borrow::Cow;
use std::collections::HashSet;
use telegram_characters::{canonical, cluster_end};

const COMPONENT_LIMIT: usize = 255;
const SMALL_EXTENSION_LIMIT: usize = 16;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Rules {
    Linux,
    Windows,
}

pub const MEDIA: [(&str, &str, &str); 3] = [
    ("public.image", "Images", "image/*"),
    ("public.movie", "Videos", "video/*"),
    ("public.audio", "Audio", "audio/*"),
];

pub fn label(text: &str) -> Option<&str> {
    Some(text).filter(|text| !text.is_empty() && !text.contains('\0'))
}

pub fn media_kinds(types: &[&str]) -> Option<Vec<usize>> {
    let mut mask = 0u8;
    for &kind in types {
        let known = |value: &str| match value {
            "public.image" => Some(1),
            "public.movie" => Some(2),
            "public.audio" => Some(4),
            _ => None,
        };
        let bit = known(kind).or_else(|| known(&canonical(kind)))?;
        mask |= bit;
    }
    if mask == 0 {
        return None;
    }
    let mut kinds = Vec::with_capacity(mask.count_ones() as usize);
    for place in 0..MEDIA.len() {
        if mask & (1 << place) != 0 {
            kinds.push(place);
        }
    }
    Some(kinds)
}

fn clusters(text: &str) -> impl Iterator<Item = &str> {
    let mut start = 0;
    std::iter::from_fn(move || {
        let end = if start < text.len() { cluster_end(text, start) } else { return None };
        let cluster = &text[start..end];
        start = end;
        Some(cluster)
    })
}

fn is_bidi_control(letter: char) -> bool {
    matches!(letter, '\u{61c}' | '\u{200e}' | '\u{200f}' | '\u{202a}'..='\u{202e}' | '\u{2066}'..='\u{2069}')
}

fn is_control(letter: char) -> bool {
    let value = u32::from(letter);
    if value >> 16 == 0xe {
        return matches!(value & 0xff, 0x01 | 0x20..=0x7f);
    }
    letter.is_control()
        || matches!(letter, '\u{ad}' | '\u{600}'..='\u{605}' | '\u{61c}' | '\u{6dd}' | '\u{70f}' | '\u{890}'..='\u{891}'
            | '\u{8e2}' | '\u{180e}' | '\u{200b}'..='\u{200f}' | '\u{202a}'..='\u{202e}' | '\u{2060}'..='\u{2064}'
            | '\u{2066}'..='\u{206f}' | '\u{feff}' | '\u{fff9}'..='\u{fffb}' | '\u{110bd}' | '\u{110cd}'
            | '\u{13430}'..='\u{1343f}' | '\u{1bca0}'..='\u{1bca3}' | '\u{1d173}'..='\u{1d17a}')
}

fn is_unsafe_ascii(byte: u8) -> bool {
    byte <= b' '
        || byte == 0x7f
        || matches!(byte, b'<' | b'>' | b':' | b'"' | b'/' | b'\\' | b'|' | b'?' | b'*' | b';' | b'[' | b']')
}

fn is_illegal_windows_ascii(byte: u8) -> bool {
    byte < b' ' || byte == 0x7f || matches!(byte, b'<' | b'>' | b':' | b'"' | b'/' | b'\\' | b'|' | b'?' | b'*')
}

fn units(rules: Rules, text: &str) -> usize {
    match rules {
        Rules::Windows if !text.is_ascii() => text.encode_utf16().count(),
        _ => text.len(),
    }
}

fn folded(rules: Rules, text: &str) -> Cow<'_, str> {
    if rules == Rules::Linux || text.is_ascii() {
        return if text.as_bytes().iter().any(u8::is_ascii_uppercase) {
            text.to_ascii_lowercase().into()
        } else {
            text.into()
        };
    }
    let lower: String = text.chars().flat_map(char::to_lowercase).collect();
    canonical(&lower).into_owned().into()
}

fn ends_with_a_dot(item: &str) -> bool {
    let bytes = item.as_bytes();
    if bytes.last() != Some(&b'.') {
        return false;
    }
    if bytes.len() == 1 || (0x20..=0x7e).contains(&bytes[bytes.len() - 2]) {
        return true;
    }
    let start = clusters(item).last().map_or(0, |last| item.len() - last.len());
    &item[start..] == "."
}

pub fn usable<'a>(rules: Rules, extensions: &[&'a str]) -> Vec<&'a str> {
    let is_unsafe = |letter: char| {
        letter == ' ' || is_control(letter) || "<>:\"/\\|?*;[]".contains(letter) || is_bidi_control(letter)
    };
    let mut small: Vec<Cow<'a, str>> = Vec::new();
    let mut large: Option<HashSet<Cow<'a, str>>> = None;
    let mut kept: Vec<&str> = Vec::with_capacity(extensions.len().min(SMALL_EXTENSION_LIMIT));
    let compare_directly = rules == Rules::Linux && extensions.len() <= SMALL_EXTENSION_LIMIT;
    for &raw in extensions {
        let item = raw.trim_start_matches('.');
        if item.is_empty() || ends_with_a_dot(item) {
            continue;
        }
        let unsafe_char = if item.is_ascii() {
            item.as_bytes().iter().copied().any(is_unsafe_ascii)
        } else {
            item.chars().any(is_unsafe)
        };
        if unsafe_char {
            continue;
        }
        if compare_directly {
            if !kept.iter().any(|existing| existing.eq_ignore_ascii_case(item)) {
                kept.push(item);
            }
            continue;
        }
        let key = folded(rules, item);
        if let Some(seen) = &mut large {
            if seen.insert(key) {
                kept.push(item);
            }
        } else if !small.iter().any(|existing| existing == &key) {
            if small.len() == SMALL_EXTENSION_LIMIT {
                let mut seen = HashSet::with_capacity(extensions.len());
                seen.extend(small.drain(..));
                seen.insert(key);
                large = Some(seen);
            } else {
                small.push(key);
            }
            kept.push(item);
        }
    }
    kept
}

pub fn filter<'a>(rules: Rules, extensions: &[&'a str]) -> Option<(String, Vec<&'a str>)> {
    let extensions = usable(rules, extensions);
    if extensions.is_empty() {
        return None;
    }
    let capacity = extensions.iter().map(|ext| ext.len() + 2).sum::<usize>() + (extensions.len() - 1) * 2;
    let mut label = String::with_capacity(capacity);
    for (place, &extension) in extensions.iter().enumerate() {
        if place != 0 {
            label.push_str(", ");
        }
        label.push_str("*.");
        label.push_str(extension);
    }
    Some((label, extensions))
}

fn is_reserved_on_windows(name: &str) -> bool {
    let stem = name.split('.').next().unwrap_or("").trim_end_matches(' ');
    if stem.is_ascii() {
        return match stem.len() {
            3 => {
                stem.eq_ignore_ascii_case("CON")
                    || stem.eq_ignore_ascii_case("PRN")
                    || stem.eq_ignore_ascii_case("AUX")
                    || stem.eq_ignore_ascii_case("NUL")
            }
            4 => {
                let last = stem.as_bytes()[3];
                matches!(last, b'1'..=b'9')
                    && (stem[..3].eq_ignore_ascii_case("COM") || stem[..3].eq_ignore_ascii_case("LPT"))
            }
            6 => stem.eq_ignore_ascii_case("CONIN$"),
            7 => stem.eq_ignore_ascii_case("CONOUT$"),
            _ => false,
        };
    }
    let upper: String = stem.chars().flat_map(char::to_uppercase).collect();
    match upper.as_str() {
        "CON" | "PRN" | "AUX" | "NUL" | "CONIN$" | "CONOUT$" => true,
        _ => upper.strip_prefix("COM").or_else(|| upper.strip_prefix("LPT")).is_some_and(|number| {
            matches!(number, "1" | "2" | "3" | "4" | "5" | "6" | "7" | "8" | "9" | "¹" | "²" | "³")
        }),
    }
}

fn windows_component(raw: &str) -> Option<String> {
    if raw.is_ascii() && !raw.as_bytes().contains(&b'\r') {
        let mut bytes = Vec::with_capacity(raw.len());
        let mut kept = 0;
        for &byte in raw.as_bytes() {
            let clean = if is_illegal_windows_ascii(byte) { b'_' } else { byte };
            bytes.push(clean);
            if clean != b' ' && clean != b'.' {
                kept = bytes.len();
            }
        }
        if kept == 0 {
            return None;
        }
        bytes.truncate(kept);
        let cleaned = String::from_utf8(bytes).expect("ascii");
        if is_reserved_on_windows(&cleaned) {
            let mut out = String::with_capacity(cleaned.len() + 1);
            out.push('_');
            out.push_str(&cleaned);
            return Some(out);
        }
        return Some(cleaned);
    }
    let is_illegal =
        |letter: char| letter < ' ' || letter == '\u{7f}' || "<>:\"/\\|?*".contains(letter) || is_bidi_control(letter);
    let mut cleaned = String::with_capacity(raw.len());
    for cluster in clusters(raw) {
        if cluster.chars().any(is_illegal) {
            cleaned.push('_');
        } else {
            cleaned.push_str(cluster);
        }
    }
    let mut kept = 0;
    let mut end = 0;
    for cluster in clusters(&cleaned) {
        end += cluster.len();
        if cluster != " " && cluster != "." {
            kept = end;
        }
    }
    if kept == 0 {
        return None;
    }
    cleaned.truncate(kept);
    if is_reserved_on_windows(&cleaned) {
        let mut out = String::with_capacity(cleaned.len() + 1);
        out.push('_');
        out.push_str(&cleaned);
        return Some(out);
    }
    Some(cleaned)
}

fn component(rules: Rules, name: &str) -> Option<Cow<'_, str>> {
    if rules == Rules::Windows {
        return windows_component(name).map(Cow::Owned);
    }
    let is_illegal = |letter: char| letter == '/' || letter == '\0' || is_bidi_control(letter);
    let has_illegal = if name.is_ascii() {
        name.contains('/') || name.contains('\0')
    } else {
        name.chars().any(is_illegal)
    };
    let name: Cow<'_, str> = if has_illegal { name.replace(is_illegal, "_").into() } else { name.into() };
    Some(name).filter(|name| !matches!(name.as_ref(), "" | "." | ".."))
}

fn ending(rules: Rules, name: &str, extensions: &[&str]) -> Option<usize> {
    if extensions.is_empty() {
        return None;
    }
    if rules == Rules::Linux || extensions.iter().all(|ext| ext.is_ascii()) {
        let max_len = extensions.iter().map(|ext| ext.len() + 1).max().unwrap_or(0);
        let bytes = name.as_bytes();
        let tail_start = bytes.len().saturating_sub(max_len);
        if rules == Rules::Linux || bytes[tail_start..].is_ascii() {
            let mut found = None;
            let mut best_len = 0;
            for &extension in extensions {
                let need = extension.len() + 1;
                if need <= best_len || need > bytes.len() {
                    continue;
                }
                let start = bytes.len() - need;
                if bytes[start] == b'.' && bytes[start + 1..].eq_ignore_ascii_case(extension.as_bytes()) {
                    best_len = need;
                    found = Some(start);
                }
            }
            return found;
        }
    }
    let mut endings = HashSet::with_capacity(extensions.len());
    let mut length_mask = 0u64;
    let mut long_lengths: HashSet<usize> = HashSet::new();
    let mut longest = 0;
    for &extension in extensions {
        let folded_ext = folded(rules, extension);
        let mut entry = String::with_capacity(folded_ext.len() + 1);
        entry.push('.');
        entry.push_str(&folded_ext);
        let len = entry.len();
        longest = longest.max(len);
        if len < 64 {
            length_mask |= 1u64 << len;
        } else {
            long_lengths.insert(len);
        }
        endings.insert(entry);
    }
    let matches_length = |len: usize| {
        if len < 64 { (length_mask >> len) & 1 != 0 } else { !long_lengths.is_empty() && long_lengths.contains(&len) }
    };
    let (mut length, mut found) = (0, None);
    for (place, letter) in name.char_indices().rev() {
        length += if rules == Rules::Linux || letter.is_ascii() {
            letter.len_utf8()
        } else {
            folded(rules, &name[place..place + letter.len_utf8()]).len()
        };
        if length > longest {
            break;
        }
        if matches_length(length) && endings.contains(folded(rules, &name[place..]).as_ref()) {
            found = Some(place);
        }
    }
    found
}

fn shortened(rules: Rules, name: &str, extensions: &[&str]) -> Option<String> {
    let dot = || name.rfind('.').filter(|&place| place > 0);
    let start = ending(rules, name, extensions).or_else(dot).unwrap_or(name.len());
    let (stem, suffix) = name.split_at(start);
    let mut room = COMPONENT_LIMIT.checked_sub(units(rules, suffix))?;
    let end = if stem.is_ascii() && !stem.as_bytes().contains(&b'\r') {
        room.min(stem.len())
    } else {
        let mut kept = 0;
        for cluster in clusters(stem) {
            let Some(left) = room.checked_sub(units(rules, cluster)) else { break };
            (room, kept) = (left, kept + cluster.len());
        }
        kept
    };
    if end == 0 {
        return None;
    }
    let mut out = String::with_capacity(end + suffix.len());
    out.push_str(&stem[..end]);
    out.push_str(suffix);
    Some(out)
}

fn complete<'a>(rules: Rules, name: &'a str, extensions: &[&str]) -> Option<Cow<'a, str>> {
    let name = component(rules, name)?;
    match extensions.first() {
        Some(first) if ending(rules, &name, extensions).is_none() => {
            let mut out = String::with_capacity(name.len() + 1 + first.len());
            out.push_str(&name);
            out.push('.');
            out.push_str(first);
            Some(Cow::Owned(out))
        }
        _ => Some(name),
    }
}

pub fn suggested_name(rules: Rules, wished: &str, extensions: &[&str]) -> Option<String> {
    let extensions = usable(rules, extensions);
    let name = complete(rules, wished, &extensions)?;
    if units(rules, &name) <= COMPONENT_LIMIT {
        return Some(name.into_owned());
    }
    let trimmed = shortened(rules, &name, &extensions)?;
    let name = complete(rules, &trimmed, &extensions)?;
    Some(name.into_owned()).filter(|name| units(rules, name) <= COMPONENT_LIMIT)
}
