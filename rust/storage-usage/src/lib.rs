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
    if let Some(ordered) = order_rows(rows.iter().copied(), |i| messages[i].bytes.unwrap(), |i| messages[i].id) {
        rows = ordered.into_iter().map(|key| key as u32 as usize).collect();
    } else {
        rows.sort_by(|&a, &b| messages[b].bytes.cmp(&messages[a].bytes).then_with(|| messages[b].id.cmp(&messages[a].id)));
    }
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


fn order_rows(
    indices: impl Iterator<Item = usize>,
    bytes: impl Fn(usize) -> i64,
    id: impl Fn(usize) -> MessageId,
) -> Option<Vec<u128>> {
    let mut keys: Vec<u128> = indices.map(|i| {
        let index = u32::try_from(i).ok()?;
        let key = (i64::MAX as u64).wrapping_sub(bytes(i) as u64);
        Some((u128::from(key) << 32) | u128::from(index))
    }).collect::<Option<_>>()?;
    if keys.len() < 1024 {
        keys.sort_unstable();
    } else {
        let first = keys[0] >> 32;
        let diff = keys.iter().fold(0, |diff, key| diff | ((key >> 32) ^ first));
        let mut scratch = vec![0; keys.len()];
        for byte in 0..8 {
            let shift = 32 + 8 * byte;
            if (diff >> (8 * byte)) & 255 == 0 { continue; }
            let mut offsets = [0usize; 256];
            for key in &keys { offsets[((key >> shift) & 255) as usize] += 1; }
            let mut offset = 0;
            for count in &mut offsets { let next = offset + *count; *count = offset; offset = next; }
            for &key in &keys {
                let bucket = ((key >> shift) & 255) as usize;
                scratch[offsets[bucket]] = key;
                offsets[bucket] += 1;
            }
            std::mem::swap(&mut keys, &mut scratch);
        }
    }
    let mut i = 0;
    while i < keys.len() {
        let start = i;
        let key = keys[i] >> 32;
        i += 1;
        while i < keys.len() && keys[i] >> 32 == key { i += 1; }
        if i - start > 1 {
            keys[start..i].sort_unstable_by_key(|&key| {
                let index = key as u32 as usize;
                (std::cmp::Reverse(id(index)), index)
            });
        }
    }
    Some(keys)
}

pub fn row_order_wire(input: &[u8], output: &mut [u8]) -> bool {
    if input.len() % 24 != 0 || output.len() != input.len() / 24 * 4 { return false; }
    let count = input.len() / 24;
    let read = |row: usize, column: usize| {
        let start = row * 24 + column * 8;
        u64::from_le_bytes(input[start..start + 8].try_into().unwrap())
    };
    const ID_MASK: u64 = (1 << 57) - 1;
    const BIAS: i64 = 1 << 55;
    if (0..count).any(|i| {
        let peer = read(i, 2);
        peer >> 57 > 7 || peer & ID_MASK == 0 || peer & ID_MASK > ((1 << 56) - 1 + BIAS as u64)
    }) { return false; }
    let Some(rows) = order_rows(0..count, |i| read(i, 0) as i64, |i| {
        let msg = read(i, 1);
        let peer = read(i, 2);
        MessageId { namespace: (msg >> 32) as i32, id: msg as i32,
            peer_namespace: (peer >> 57) as i32, peer_id: (peer & ID_MASK) as i64 - BIAS }
    }) else { return false; };
    for (out, i) in output.chunks_exact_mut(4).zip(rows) { out.copy_from_slice(&(i as u32).to_le_bytes()); }
    true
}
