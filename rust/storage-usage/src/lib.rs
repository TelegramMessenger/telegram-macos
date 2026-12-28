#![forbid(unsafe_code)]

use std::collections::HashMap;

#[derive(Clone, Copy, Debug, Eq, Hash, Ord, PartialEq, PartialOrd)]
pub struct MessageId {
    pub namespace: i32,
    pub id: i32,
    pub peer_namespace: i32,
    pub peer_id: i64,
}

pub struct SelectedChat<'a> {
    pub total: i64,
    pub messages: &'a [(MessageId, i64)],
}

pub fn selected_bytes(chats: &[SelectedChat<'_>], selected: &[(MessageId, i64)]) -> Option<i64> {
    let mut messages = HashMap::with_capacity(selected.len());
    for &(id, size) in selected {
        if messages.insert(id, size).is_some() {
            return None;
        }
    }
    let mut total = 0i64;
    let mut large = HashMap::new();
    let mut small = HashMap::new();
    for chat in chats {
        total = total.checked_add(chat.total)?;
        if chat.messages.is_empty() {
            continue;
        }
        if let &[(id, size)] = chat.messages {
            if let Some(selected_size) = messages.get_mut(&id) {
                *selected_size = 0;
            } else {
                total = total.checked_sub(size)?;
            }
            continue;
        }
        let excluded = if chat.messages.len() < large.capacity() / 8 {
            if chat.messages.len() < small.capacity() / 8 {
                small = HashMap::new();
            }
            &mut small
        } else {
            &mut large
        };
        for &(id, size) in chat.messages {
            if let Some(selected_size) = messages.get_mut(&id) {
                *selected_size = 0;
            } else {
                excluded.insert(id, size);
            }
        }
        for (_, size) in excluded.drain() {
            total = total.checked_sub(size)?;
        }
    }
    messages.into_values().try_fold(total, i64::checked_add)
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Kind {
    Media,
    Files,
    Music,
    Voice,
}

#[derive(Clone, Copy, Debug)]
pub struct Message {
    pub id: MessageId,
    pub kind: Option<Kind>,
    pub bytes: Option<i64>,
    pub visible: bool,
}

#[derive(Debug, Default, PartialEq, Eq)]
pub struct Page {
    pub chats: bool,
    pub tabs: Vec<Kind>,
    pub rows: Vec<usize>,
}

pub fn page(messages: &[Message], tab: Kind, show_chats: bool, cleared: bool) -> Page {
    if cleared {
        return Page::default();
    }
    let mut present = [false; 4];
    let mut rows = Vec::new();
    for (i, message) in messages.iter().enumerate() {
        if message.visible
            && let Some(kind) = message.kind
        {
            present[kind as usize] = true;
            if kind == tab && message.bytes.is_some() {
                rows.push(i);
            }
        }
    }
    rows.sort_unstable_by(|&a, &b| {
        let (a, b) = (&messages[a], &messages[b]);
        b.bytes.cmp(&a.bytes).then_with(|| b.id.cmp(&a.id))
    });
    let tabs = [Kind::Media, Kind::Files, Kind::Music, Kind::Voice]
        .into_iter()
        .filter(|&kind| present[kind as usize])
        .collect();
    Page {
        chats: show_chats,
        tabs,
        rows,
    }
}
