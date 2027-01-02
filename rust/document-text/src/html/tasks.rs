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

/// ARIA checkbox widgets written as plain elements (`<div role="checkbox" aria-checked="true">`), as drawn by
/// Google Keep and many web editors. `mixed` (partly checked) is shown as an open box.
pub(super) fn aria_box(tag: &[u8]) -> Option<bool> {
    let role = attribute(tag, b"role")?.split(|byte| byte.is_ascii_whitespace()).find(|part| !part.is_empty())?;
    if !["checkbox", "menuitemcheckbox", "switch"].iter().any(|known| role.eq_ignore_ascii_case(known.as_bytes())) {
        return None;
    }
    let state = attribute(tag, b"aria-checked")?.trim_ascii();
    match state {
        _ if state.eq_ignore_ascii_case(b"true") => Some(true),
        _ if state.eq_ignore_ascii_case(b"false") || state.eq_ignore_ascii_case(b"mixed") => Some(false),
        _ => None,
    }
}
