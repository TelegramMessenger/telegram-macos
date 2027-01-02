#![forbid(unsafe_code)]

use std::cmp::Ordering;
use std::collections::HashMap;
use std::hash::{BuildHasherDefault, Hasher};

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

const FX_SEED: u64 = 0x517c_c1b7_2722_0a95;
const RADIX_THRESHOLD: usize = 1024;
const TIE_CACHE_THRESHOLD: usize = 64;

#[derive(Default)]
struct IdHasher(u64);

impl IdHasher {
    #[inline]
    fn mix(&mut self, value: u64) {
        self.0 = (self.0.rotate_left(5) ^ value).wrapping_mul(FX_SEED);
    }
}

impl Hasher for IdHasher {
    #[inline]
    fn write(&mut self, bytes: &[u8]) {
        let (chunks, rest) = bytes.as_chunks::<8>();
        for &chunk in chunks {
            self.mix(u64::from_ne_bytes(chunk));
        }
        for &byte in rest {
            self.mix(u64::from(byte));
        }
    }

    #[inline]
    fn write_i32(&mut self, value: i32) {
        self.mix(value as u32 as u64);
    }

    #[inline]
    fn write_i64(&mut self, value: i64) {
        self.mix(value as u64);
    }

    #[inline]
    fn finish(&self) -> u64 {
        self.0 ^ (self.0 >> 32)
    }
}

type IdMap<V> = HashMap<MessageId, V, BuildHasherDefault<IdHasher>>;

pub fn selected_bytes(chats: &[SelectedChat<'_>], selected: &[(MessageId, i64)]) -> Option<i64> {
    let mut messages = IdMap::with_capacity_and_hasher(selected.len(), BuildHasherDefault::default());
    for &(id, size) in selected {
        if messages.insert(id, size).is_some() {
            return None;
        }
    }
    let has_selected = !messages.is_empty();
    let mut total = 0i64;
    let mut large: IdMap<i64> = HashMap::with_hasher(BuildHasherDefault::default());
    let mut small: IdMap<i64> = HashMap::with_hasher(BuildHasherDefault::default());
    for chat in chats {
        total = total.checked_add(chat.total)?;
        if chat.messages.is_empty() {
            continue;
        }
        if let &[(id, size)] = chat.messages {
            if has_selected && let Some(selected_size) = messages.get_mut(&id) {
                *selected_size = 0;
            } else {
                total = total.checked_sub(size)?;
            }
            continue;
        }
        let excluded = if chat.messages.len() < large.capacity() / 8 {
            if chat.messages.len() < small.capacity() / 8 {
                small = HashMap::with_hasher(BuildHasherDefault::default());
            }
            &mut small
        } else {
            &mut large
        };
        if has_selected {
            for &(id, size) in chat.messages {
                if let Some(selected_size) = messages.get_mut(&id) {
                    *selected_size = 0;
                } else {
                    excluded.insert(id, size);
                }
            }
        } else {
            for &(id, size) in chat.messages {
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

#[inline]
fn bytes_key(bytes: i64) -> u64 {
    (i64::MAX as u64).wrapping_sub(bytes as u64)
}

#[inline]
fn prefix_offsets(mut counts: [usize; 256]) -> [usize; 256] {
    let mut offset = 0usize;
    for count in &mut counts {
        let next = offset + *count;
        *count = offset;
        offset = next;
    }
    counts
}

fn count_u64_bytes(values: &[u64], diff: u64) -> [[usize; 256]; 8] {
    let mut counts = [[0usize; 256]; 8];
    let active = diff.to_le_bytes();
    if active.iter().filter(|&&byte| byte != 0).count() <= 4 {
        for &value in values {
            for byte in 0..8 {
                if active[byte] != 0 {
                    counts[byte][((value >> (byte * 8)) & 255) as usize] += 1;
                }
            }
        }
    } else {
        for &value in values {
            for (byte, table) in counts.iter_mut().enumerate() {
                table[((value >> (byte * 8)) & 255) as usize] += 1;
            }
        }
    }
    counts
}

fn radix_pass_u64_pair(
    keys: &mut Vec<u64>,
    ids: &mut Vec<u32>,
    scratch_keys: &mut Vec<u64>,
    scratch_ids: &mut Vec<u32>,
    counts: [usize; 256],
    shift: usize,
) {
    let mut offsets = prefix_offsets(counts);
    for (&key, &id) in keys.iter().zip(ids.iter()) {
        let bucket = ((key >> shift) & 255) as usize;
        let dst = offsets[bucket];
        scratch_keys[dst] = key;
        scratch_ids[dst] = id;
        offsets[bucket] = dst + 1;
    }
    std::mem::swap(keys, scratch_keys);
    std::mem::swap(ids, scratch_ids);
}

fn sort_tie_run<K: Copy + Ord>(ids: &mut [u32], cache: &mut Vec<(K, u32)>, key_of: impl Fn(usize) -> K) {
    let len = ids.len();
    if len <= 1 {
        return;
    }
    if len == 2 {
        if key_of(ids[0] as usize) > key_of(ids[1] as usize) {
            ids.swap(0, 1);
        }
        return;
    }
    if len < TIE_CACHE_THRESHOLD {
        ids.sort_unstable_by(|&a, &b| key_of(a as usize).cmp(&key_of(b as usize)).then_with(|| a.cmp(&b)));
        return;
    }
    cache.clear();
    cache.reserve(len.saturating_sub(cache.capacity()));
    for &id in ids.iter() {
        cache.push((key_of(id as usize), id));
    }
    cache.sort_unstable();
    for (slot, &(_, id)) in ids.iter_mut().zip(cache.iter()) {
        *slot = id;
    }
}

fn sort_small(packed: &mut [u128], cmp_tie: impl Fn(usize, usize) -> Ordering) {
    packed.sort_unstable();
    let mut i = 0;
    while i < packed.len() {
        let start = i;
        let key = packed[i] >> 32;
        i += 1;
        while i < packed.len() && packed[i] >> 32 == key {
            i += 1;
        }
        let run = i - start;
        if run == 2 {
            if cmp_tie(packed[start] as u32 as usize, packed[start + 1] as u32 as usize) == Ordering::Greater {
                packed.swap(start, start + 1);
            }
        } else if run > 2 {
            packed[start..i].sort_unstable_by(|&a, &b| cmp_tie(a as u32 as usize, b as u32 as usize));
        }
    }
}

fn radix_sort_keys_ids<K: Copy + Ord>(keys: &mut Vec<u64>, ids: &mut Vec<u32>, diff: u64, key_of: impl Fn(usize) -> K) {
    let len = keys.len();
    let mut cache: Vec<(K, u32)> = Vec::new();
    if diff == 0 {
        sort_tie_run(ids, &mut cache, &key_of);
        return;
    }
    let counts = count_u64_bytes(keys, diff);
    let active = diff.to_le_bytes();
    let mut scratch_keys = vec![0u64; len];
    let mut scratch_ids = vec![0u32; len];
    for (byte, table) in counts.into_iter().enumerate() {
        if active[byte] == 0 {
            continue;
        }
        radix_pass_u64_pair(keys, ids, &mut scratch_keys, &mut scratch_ids, table, byte * 8);
    }
    let mut i = 0;
    while i < len {
        let start = i;
        let key = keys[i];
        i += 1;
        while i < len && keys[i] == key {
            i += 1;
        }
        if i - start > 1 {
            sort_tie_run(&mut ids[start..i], &mut cache, &key_of);
        }
    }
}

#[inline]
fn page_id_desc(id: MessageId) -> (u64, u32, u64) {
    let msg = ((u64::from(id.namespace as u32) << 32) | u64::from(id.id as u32)) ^ 0x7fff_ffff_7fff_ffff;
    let pns = (id.peer_namespace as u32) ^ 0x7fff_ffff;
    let pid = (id.peer_id as u64) ^ 0x7fff_ffff_ffff_ffff;
    (msg, pns, pid)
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
    let tabs = [Kind::Media, Kind::Files, Kind::Music, Kind::Voice]
        .into_iter()
        .filter(|&kind| present[kind as usize])
        .collect();
    if u32::try_from(messages.len()).is_err() {
        rows.sort_by(|&a, &b| messages[b].bytes.cmp(&messages[a].bytes).then_with(|| messages[b].id.cmp(&messages[a].id)));
    } else if rows.len() < RADIX_THRESHOLD {
        let mut packed: Vec<u128> = rows
            .iter()
            .map(|&i| (u128::from(bytes_key(messages[i].bytes.unwrap())) << 32) | u128::from(i as u32))
            .collect();
        sort_small(&mut packed, |a, b| messages[b].id.cmp(&messages[a].id).then_with(|| a.cmp(&b)));
        for (slot, key) in rows.iter_mut().zip(packed) {
            *slot = key as u32 as usize;
        }
    } else {
        let mut keys = Vec::with_capacity(rows.len());
        let mut ids = Vec::with_capacity(rows.len());
        let first = bytes_key(messages[rows[0]].bytes.unwrap());
        let mut diff = 0u64;
        for &i in &rows {
            let key = bytes_key(messages[i].bytes.unwrap());
            diff |= key ^ first;
            keys.push(key);
            ids.push(i as u32);
        }
        radix_sort_keys_ids(&mut keys, &mut ids, diff, |i| page_id_desc(messages[i].id));
        for (slot, id) in rows.iter_mut().zip(ids) {
            *slot = id as usize;
        }
    }
    Page {
        chats: show_chats,
        tabs,
        rows,
    }
}

pub fn row_order_wire(input: &[u8], output: &mut [u8]) -> bool {
    let (rows, tail) = input.as_chunks::<24>();
    if !tail.is_empty() || output.len() != rows.len() * 4 || u32::try_from(rows.len()).is_err() {
        return false;
    }
    const ID_MASK: u64 = (1 << 57) - 1;
    const BIAS: u64 = 1 << 55;
    let id_key = |i: usize| -> u128 {
        let words = rows[i].as_chunks::<8>().0;
        let msg = u64::from_le_bytes(words[1]) ^ 0x7fff_ffff_7fff_ffff;
        let peer = !u64::from_le_bytes(words[2]);
        (u128::from(msg) << 64) | u128::from(peer)
    };
    if rows.len() < RADIX_THRESHOLD {
        let mut packed = Vec::with_capacity(rows.len());
        for (i, row) in rows.iter().enumerate() {
            let words = row.as_chunks::<8>().0;
            let peer = u64::from_le_bytes(words[2]);
            let masked = peer & ID_MASK;
            if peer >> 57 > 7 || masked == 0 || masked > ((1 << 56) - 1 + BIAS) {
                return false;
            }
            let key = (i64::MAX as u64).wrapping_sub(u64::from_le_bytes(words[0]));
            packed.push((u128::from(key) << 32) | u128::from(i as u32));
        }
        sort_small(&mut packed, |a, b| id_key(a).cmp(&id_key(b)).then_with(|| a.cmp(&b)));
        for (out, key) in output.as_chunks_mut::<4>().0.iter_mut().zip(packed) {
            *out = (key as u32).to_le_bytes();
        }
        return true;
    }
    let mut keys = Vec::with_capacity(rows.len());
    let mut ids = Vec::with_capacity(rows.len());
    let mut diff = 0u64;
    let mut first = 0u64;
    for (i, row) in rows.iter().enumerate() {
        let words = row.as_chunks::<8>().0;
        let peer = u64::from_le_bytes(words[2]);
        let masked = peer & ID_MASK;
        if peer >> 57 > 7 || masked == 0 || masked > ((1 << 56) - 1 + BIAS) {
            return false;
        }
        let key = (i64::MAX as u64).wrapping_sub(u64::from_le_bytes(words[0]));
        if i == 0 {
            first = key;
        } else {
            diff |= key ^ first;
        }
        keys.push(key);
        ids.push(i as u32);
    }
    radix_sort_keys_ids(&mut keys, &mut ids, diff, id_key);
    for (out, i) in output.as_chunks_mut::<4>().0.iter_mut().zip(ids) {
        *out = i.to_le_bytes();
    }
    true
}
