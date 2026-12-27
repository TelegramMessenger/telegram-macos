#![forbid(unsafe_code)]

use std::borrow::Cow;
use std::collections::HashSet;
use telegram_characters::{canonical, cluster_end};

const COMPONENT_LIMIT: usize = 255;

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
    let types: HashSet<Cow<str>> = types.iter().map(|kind| canonical(kind)).collect();
    let kinds: Vec<usize> = (0..MEDIA.len()).filter(|&place| types.contains(MEDIA[place].0)).collect();
    Some(kinds).filter(|kinds| !kinds.is_empty() && kinds.len() == types.len())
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

fn units(rules: Rules, text: &str) -> usize {
    match rules {
        Rules::Windows => text.encode_utf16().count(),
        Rules::Linux => text.len(),
    }
}

fn folded(rules: Rules, text: &str) -> Cow<'_, str> {
    match rules {
        Rules::Windows => {
            let lower: String = text.chars().flat_map(char::to_lowercase).collect();
            canonical(&lower).into_owned().into()
        }
        Rules::Linux => text.to_ascii_lowercase().into(),
    }
}

fn ends_with_a_dot(item: &str) -> bool {
    let start = clusters(item).last().map_or(0, |last| item.len() - last.len());
    &item[start..] == "."
}

pub fn usable<'a>(rules: Rules, extensions: &[&'a str]) -> Vec<&'a str> {
    let mut seen = HashSet::new();
    let usable = |item: &&'a str| {
        let is_unsafe = |letter: char| {
            letter == ' ' || is_control(letter) || "<>:\"/\\|?*;[]".contains(letter) || is_bidi_control(letter)
        };
        !item.is_empty()
            && !ends_with_a_dot(item)
            && !item.chars().any(is_unsafe)
            && seen.insert(folded(rules, item).into_owned())
    };
    extensions.iter().map(|item| item.trim_start_matches('.')).filter(usable).collect()
}

pub fn filter<'a>(rules: Rules, extensions: &[&'a str]) -> Option<(String, Vec<&'a str>)> {
    let extensions = usable(rules, extensions);
    let patterns: Vec<String> = extensions.iter().map(|extension| format!("*.{extension}")).collect();
    Some((patterns.join(", "), extensions)).filter(|(_, extensions)| !extensions.is_empty())
}

fn is_reserved_on_windows(name: &str) -> bool {
    let stem = name.split('.').next().unwrap_or("").trim_end_matches(' ');
    let upper: String = stem.chars().flat_map(char::to_uppercase).collect();
    match upper.as_str() {
        "CON" | "PRN" | "AUX" | "NUL" | "CONIN$" | "CONOUT$" => true,
        _ => upper.strip_prefix("COM").or_else(|| upper.strip_prefix("LPT")).is_some_and(|number| {
            matches!(number, "1" | "2" | "3" | "4" | "5" | "6" | "7" | "8" | "9" | "¹" | "²" | "³")
        }),
    }
}

fn windows_component(raw: &str) -> Option<String> {
    let is_illegal =
        |letter: char| letter < ' ' || letter == '\u{7f}' || "<>:\"/\\|?*".contains(letter) || is_bidi_control(letter);
    let cleaned: String =
        clusters(raw).map(|cluster| if cluster.chars().any(is_illegal) { "_" } else { cluster }).collect();
    let mut kept = 0;
    let mut end = 0;
    for cluster in clusters(&cleaned) {
        end += cluster.len();
        if cluster != " " && cluster != "." {
            kept = end;
        }
    }
    let cleaned = &cleaned[..kept];
    let prefix = if is_reserved_on_windows(cleaned) { "_" } else { "" };
    (!cleaned.is_empty()).then(|| format!("{prefix}{cleaned}"))
}

fn component(rules: Rules, name: &str) -> Option<String> {
    if rules == Rules::Windows {
        return windows_component(name);
    }
    let is_illegal = |letter: char| letter == '/' || letter == '\0' || is_bidi_control(letter);
    let name = name.replace(is_illegal, "_");
    Some(name).filter(|name| !matches!(name.as_str(), "" | "." | ".."))
}

fn ending(rules: Rules, name: &str, extensions: &[&str]) -> Option<usize> {
    let endings: HashSet<String> =
        extensions.iter().map(|extension| folded(rules, &format!(".{extension}")).into_owned()).collect();
    let lengths: HashSet<usize> = endings.iter().map(String::len).collect();
    let longest = lengths.iter().copied().max().unwrap_or(0);
    let (mut length, mut found) = (0, None);
    for (place, letter) in name.char_indices().rev() {
        length += folded(rules, &name[place..place + letter.len_utf8()]).len();
        if length > longest {
            break;
        }
        if lengths.contains(&length) && endings.contains(folded(rules, &name[place..]).as_ref()) {
            found = Some(place);
        }
    }
    found
}

fn shortened(rules: Rules, name: &str, extensions: &[&str]) -> Option<String> {
    let dot = || name.char_indices().skip(1).filter(|&(_, letter)| letter == '.').last().map(|(place, _)| place);
    let start = ending(rules, name, extensions).or_else(dot).unwrap_or(name.len());
    let (stem, suffix) = name.split_at(start);
    let mut room = COMPONENT_LIMIT.checked_sub(units(rules, suffix))?;
    let mut end = 0;
    for cluster in clusters(stem) {
        let Some(left) = room.checked_sub(units(rules, cluster)) else { break };
        (room, end) = (left, end + cluster.len());
    }
    (end != 0).then(|| format!("{}{suffix}", &stem[..end]))
}

pub fn suggested_name(rules: Rules, wished: &str, extensions: &[&str]) -> Option<String> {
    let extensions = usable(rules, extensions);
    let complete = |name: &str| {
        let name = component(rules, name)?;
        match extensions.first() {
            Some(first) if ending(rules, &name, &extensions).is_none() => Some(format!("{name}.{first}")),
            _ => Some(name),
        }
    };
    let name = complete(wished)?;
    if units(rules, &name) <= COMPONENT_LIMIT {
        return Some(name);
    }
    let name = complete(&shortened(rules, &name, &extensions)?)?;
    Some(name).filter(|name| units(rules, name) <= COMPONENT_LIMIT)
}
