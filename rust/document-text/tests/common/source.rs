use std::{collections::HashMap, fs, path::Path};

use crate::common::Random;

pub struct Source {
    pub random: Random,
    pieces: HashMap<&'static str, Vec<&'static str>>,
}

impl Source {
    pub fn new(seed: u64) -> Self {
        Self { random: Random::new(seed), pieces: HashMap::new() }
    }

    pub fn pick(&mut self, list: &'static str) -> &'static str {
        let pieces = self.pieces.entry(list);
        self.random.pick(pieces.or_insert_with(|| list.split('¦').collect()))
    }

    pub fn damaged(&mut self, text: String) -> Vec<u8> {
        let mut bytes = text.into_bytes();
        for _ in 0..=self.random.below(3) {
            let place = self.random.below(bytes.len() + 1);
            let end = bytes.len().min(place + 1 + self.random.below(8));
            match self.random.below(3) {
                0 => bytes.insert(place, self.random.below(256) as u8),
                1 => drop(bytes.drain(place..end)),
                _ => bytes.extend_from_within(place..end),
            }
        }
        bytes
    }
}

pub fn addresses(name: &str) -> HashMap<Vec<u8>, Vec<u8>> {
    let path = Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/answers").join(name);
    let bytes = fs::read(path).unwrap();
    let mut rest = &bytes[..];
    let mut parts = Vec::new();
    while let Some((length, after)) = rest.split_first_chunk::<4>() {
        let (part, after) = after.split_at(u32::from_le_bytes(*length) as usize);
        parts.push(part.to_vec());
        rest = after;
    }
    let (pairs, _) = parts.as_chunks::<2>();
    pairs.iter().cloned().map(Into::into).collect()
}
