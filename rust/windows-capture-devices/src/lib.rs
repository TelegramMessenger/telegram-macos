#![forbid(unsafe_code)]

mod audio;
mod camera;
mod properties;

pub use audio::{AudioDevice, AudioFlow, Endpoints, endpoints_for_calls, normalized_guid, output_guid};
pub use camera::{DirectShow, PhysicalCamera, Reference, cameras, cameras_split};
pub use properties::{role_timestamp, sample_rate};

use telegram_characters::cluster_end;

#[derive(Debug, PartialEq, Eq)]
pub struct Device {
    pub id: String,
    pub name: String,
}

fn fold_case(text: &str) -> String {
    let mut folded = String::new();
    for character in text.chars() {
        match character {
            'ı' => folded.push(character),
            'ẞ' => folded.push_str("ss"),
            _ => folded.extend(character.to_uppercase().flat_map(char::to_lowercase)),
        }
    }
    telegram_characters::composed(&folded).into_owned()
}

pub fn contains_ignoring_case(text: &str, needle: &str) -> bool {
    let text = fold_case(text);
    let needle = fold_case(needle);
    text.contains(needle.as_str())
}

fn trim(text: &str) -> &str {
    text.trim_matches(|c: char| c.is_whitespace() || c == '\u{200b}')
}

fn clean(raw: Option<&str>) -> Option<String> {
    let mut value = raw?.to_owned();
    value.retain(|c| c >= ' ' && c != '\u{7f}');
    let trimmed = trim(&value);
    if trimmed.is_empty() {
        None
    } else if trimmed.len() == value.len() {
        Some(value)
    } else {
        Some(trimmed.to_owned())
    }
}

fn description(raw: Option<&str>) -> Option<String> {
    let text = clean(raw)?;
    if text.starts_with('@') && cluster_end(&text, 0) == 1 {
        let mut separator = None;
        let mut at = 1;
        while at < text.len() {
            let end = cluster_end(&text, at);
            if &text[at..end] == ";" {
                separator = Some(end);
            }
            at = end;
        }
        if let Some(value) = separator.and_then(|i| clean(Some(&text[i..]))) {
            return Some(value);
        }
    }
    Some(text)
}
