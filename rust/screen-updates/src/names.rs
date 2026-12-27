use crate::{MAX_SCREEN_ID, MAX_SOURCE_PATH};
use telegram_characters::cluster_end;

pub const MANIFEST: &str = "manifest.json";
pub const SOURCES_PREFIX: &str = "sources/";
pub const SKINS_PREFIX: &str = "skins/";
pub const PROTECTED_PREFIXES: [&str; 4] = ["auth.", "passcode.", "proxy.", "recovery."];
pub const PROTECTED_IDS: [&str; 1] = ["settings.appupdate"];

const SCREEN_SUFFIX: &str = ".loomb";
const SKIN_SUFFIX: &str = ".tgskin";
const SKIN_SIGNATURE_SUFFIX: &str = ".tgskin.sig";

fn is_name_byte(byte: u8) -> bool {
    byte.is_ascii_alphanumeric() || byte == b'_' || byte == b'-'
}

pub fn is_valid_screen_id(id: &str) -> bool {
    if id.is_empty() || id.len() > MAX_SCREEN_ID {
        return false;
    }
    let mut allows_dot = false;
    for byte in id.bytes() {
        if !is_name_byte(byte) && !(byte == b'.' && allows_dot) {
            return false;
        }
        allows_dot = byte != b'.';
    }
    id != "components" && !id.ends_with(".default")
}

pub fn is_safe_source_path(path: &str) -> bool {
    if path.is_empty() || path.len() > MAX_SOURCE_PATH {
        return false;
    }
    let mut is_at_start = true;
    for byte in path.bytes() {
        let is_allowed = is_name_byte(byte) || byte == b'+' || (!is_at_start && matches!(byte, b'.' | b'/'));
        if !is_allowed {
            return false;
        }
        is_at_start = byte == b'/';
    }
    !is_at_start
}

pub fn is_protected(id: &str) -> bool {
    let starts_with = |prefix: &str| id.starts_with(prefix) && cluster_end(id, prefix.len() - 1) == prefix.len();
    PROTECTED_IDS.contains(&id) || PROTECTED_PREFIXES.into_iter().any(starts_with)
}

pub fn index_name(flavour: &str) -> String {
    format!("loom-index-{flavour}.json")
}

pub fn index_tag(flavour: &str) -> String {
    format!("#loomindex_{flavour}")
}

pub fn skin_name(id: &str) -> String {
    format!("{SKINS_PREFIX}{id}{SKIN_SUFFIX}")
}

pub fn skin_signature_name(id: &str) -> String {
    format!("{SKINS_PREFIX}{id}{SKIN_SIGNATURE_SUFFIX}")
}

pub fn is_allowed_update_name(name: &str) -> bool {
    let id = match name.strip_prefix(SKINS_PREFIX) {
        Some(file) => file.strip_suffix(SKIN_SUFFIX).or_else(|| file.strip_suffix(SKIN_SIGNATURE_SUFFIX)),
        None => name.strip_suffix(SCREEN_SUFFIX),
    };
    name == MANIFEST || id.is_some_and(is_valid_screen_id)
}

pub fn is_allowed_source_name(name: &str) -> bool {
    name == MANIFEST || name.strip_prefix(SOURCES_PREFIX).is_some_and(is_safe_source_path)
}
