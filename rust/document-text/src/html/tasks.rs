use super::tags::attribute;

const DEEPEST_LEVEL: u8 = 9;

pub(super) fn list_item(tag: &[u8]) -> Option<(bool, u8)> {
    if attribute(tag, b"role") != Some(b"checkbox") {
        return None;
    }
    let is_checked = match attribute(tag, b"aria-checked")? {
        b"true" => true,
        b"false" => false,
        _ => return None,
    };
    let level = attribute(tag, b"aria-level").and_then(|value| str::from_utf8(value).ok()?.parse::<u8>().ok());
    Some((is_checked, level.unwrap_or(1).min(DEEPEST_LEVEL)))
}

pub(super) fn action_item(tag: &[u8]) -> Option<bool> {
    attribute(tag, b"data-task-local-id")?;
    match attribute(tag, b"data-task-state")? {
        b"DONE" => Some(true),
        b"TODO" => Some(false),
        _ => None,
    }
}
