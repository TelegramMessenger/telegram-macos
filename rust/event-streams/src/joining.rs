use crate::Kind;
use std::collections::HashSet;
use std::hash::{BuildHasherDefault, Hasher};
use telegram_characters::canonical;

const MAX_IDS: usize = 200;

pub fn joined_field(kind: Kind) -> Option<&'static str> {
    match kind {
        Kind::Delete => Some("messageIds"),
        Kind::ChatListChange => Some("peerIds"),
        _ => None,
    }
}

/// Word-at-a-time multiplicative hasher for the short id strings, in place of the SipHash default.
#[derive(Default)]
struct Words(u64);

impl Words {
    fn add(&mut self, word: u64) {
        self.0 = (self.0.rotate_left(5) ^ word).wrapping_mul(0x517c_c1b7_2722_0a95);
    }
}

impl Hasher for Words {
    fn finish(&self) -> u64 {
        self.0.rotate_left(26)
    }
    fn write(&mut self, bytes: &[u8]) {
        let (words, rest) = bytes.as_chunks::<8>();
        for word in words {
            self.add(u64::from_le_bytes(*word));
        }
        if !rest.is_empty() {
            let mut last = [0; 8];
            last[..rest.len()].copy_from_slice(rest);
            self.add(u64::from_le_bytes(last) ^ (rest.len() as u64) << 56);
        }
    }
    fn write_u8(&mut self, byte: u8) {
        self.add(u64::from(byte));
    }
}

pub fn joined_ids<'a>(
    waiting: impl IntoIterator<Item = &'a str>,
    incoming: impl IntoIterator<Item = &'a str>,
) -> Vec<&'a str> {
    let mut seen: HashSet<_, BuildHasherDefault<Words>> =
        HashSet::with_capacity_and_hasher(MAX_IDS, Default::default());
    waiting.into_iter().chain(incoming).filter(|id| seen.insert(canonical(id))).take(MAX_IDS).collect()
}
