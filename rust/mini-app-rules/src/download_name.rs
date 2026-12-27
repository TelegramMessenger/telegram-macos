use crate::text::{clusters, ends_with};
use telegram_characters::joins_the_last;

const COMPONENT_LIMIT: usize = 255;
const LAST_INDEX_ENDING: &str = "_ (9999)";

const DEVICE_NAMES: [&str; 30] = [
    "CON",
    "PRN",
    "AUX",
    "NUL",
    "CONIN$",
    "CONOUT$",
    "COM1",
    "COM2",
    "COM3",
    "COM4",
    "COM5",
    "COM6",
    "COM7",
    "COM8",
    "COM9",
    "COM\u{b9}",
    "COM\u{b2}",
    "COM\u{b3}",
    "LPT1",
    "LPT2",
    "LPT3",
    "LPT4",
    "LPT5",
    "LPT6",
    "LPT7",
    "LPT8",
    "LPT9",
    "LPT\u{b9}",
    "LPT\u{b2}",
    "LPT\u{b3}",
];

fn is_bidi_control(character: char) -> bool {
    matches!(character, '\u{61c}' | '\u{200e}' | '\u{200f}' | '\u{202a}'..='\u{202e}' | '\u{2066}'..='\u{2069}')
}

fn joins_slash(character: char) -> bool {
    joins_the_last(character) && !matches!(character, '\u{1acf}'..='\u{1aeb}')
}

fn windows_component(raw: &str) -> Option<String> {
    let illegal = |c: char| u32::from(c) < 32 || c == '\u{7f}' || "<>:\"/\\|?*".contains(c) || is_bidi_control(c);
    let mut parts: Vec<&str> = clusters(raw).map(|part| if part.contains(illegal) { "_" } else { part }).collect();
    while parts.last().is_some_and(|last| *last == " " || *last == ".") {
        parts.pop();
    }
    let cleaned = parts.concat();
    if cleaned.is_empty() {
        return None;
    }
    let stem = cleaned.split('.').next().unwrap_or("").trim_end_matches(' ').to_uppercase();
    Some(if DEVICE_NAMES.contains(&stem.as_str()) { format!("_{cleaned}") } else { cleaned })
}

pub fn file_name(raw: &str, windows: bool) -> Option<String> {
    let units = |text: &str| if windows { text.encode_utf16().count() } else { text.len() };
    let mut name = String::with_capacity(raw.len());
    for character in raw.chars() {
        let replaced = character == '/'
            || character == '\0'
            || is_bidi_control(character)
            || (name.is_empty() && (character == '.' || joins_slash(character)));
        name.push(if replaced { '_' } else { character });
    }
    if windows {
        name = windows_component(&name).unwrap_or_else(|| "_".to_owned());
    }
    if ends_with(&name, ".") {
        name.pop();
    }
    if name.is_empty() {
        name.push('_');
    }
    let mut at = 0;
    let mut dot = None;
    for part in clusters(&name) {
        if part == "." && at > 0 {
            dot = Some(at);
        }
        at += part.len();
    }
    let (stem, suffix) = name.split_at(dot.unwrap_or(name.len()));
    if units(suffix) + units(LAST_INDEX_ENDING) > COMPONENT_LIMIT {
        return None;
    }
    let mut remaining = COMPONENT_LIMIT - units(suffix);
    let mut prefix = String::new();
    for part in clusters(stem) {
        let Some(left) = remaining.checked_sub(units(part)) else {
            break;
        };
        remaining = left;
        prefix.push_str(part);
    }
    if prefix.is_empty() {
        prefix.push('_');
    }
    let name = prefix + suffix;
    if !windows {
        return Some(name);
    }
    let cleaned = windows_component(&name).unwrap_or_else(|| "_".to_owned());
    Some(if units(&cleaned) > COMPONENT_LIMIT { format!("_{suffix}") } else { cleaned })
}
