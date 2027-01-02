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

// Notion's HTML export draws a task box as an empty `div` that only its class says is ticked.
pub(super) fn box_item(tag: &[u8]) -> Option<bool> {
    let classes = attribute(tag, b"class")?;
    let mut state = None;
    for class in classes.split(|byte| byte.is_ascii_whitespace()) {
        match class {
            b"checkbox-on" => state = Some(true),
            b"checkbox-off" => state = Some(false),
            _ => {}
        }
    }
    state
}

pub(super) fn is_to_do_list(tag: &[u8]) -> bool {
    let classes = attribute(tag, b"class").unwrap_or_default();
    classes.split(|byte| byte.is_ascii_whitespace()).any(|class| class == b"to-do-list")
}

pub(super) fn action_item(tag: &[u8]) -> Option<bool> {
    attribute(tag, b"data-task-local-id")?;
    match attribute(tag, b"data-task-state")? {
        b"DONE" => Some(true),
        b"TODO" => Some(false),
        _ => None,
    }
}
