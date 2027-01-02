#![forbid(unsafe_code)]

pub mod viewed;

use std::collections::HashMap;
use std::hash::{BuildHasherDefault, Hasher};
use std::num::NonZeroUsize;

pub mod rows;

#[derive(Clone, Copy, Debug, Eq, Hash, PartialEq)]
pub enum Identity {
    Post { peer: i64, namespace: i32, id: i32 },
    Album { peer: i64, key: i64 },
    Interests,
    Loading,
    Empty,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct Row {
    pub identity: Identity,
    pub feedback: bool,
}

#[derive(Debug, Eq, PartialEq)]
pub struct Changes {
    pub deleted: Vec<usize>,
    pub inserted: Vec<usize>,
    pub retained: Vec<(usize, usize)>,
    pub save_visible: bool,
}

/// Multiply-rotate hasher for the small integer keys of `Identity`; the index is local to one call.
#[derive(Default)]
struct IdentityHasher(u64);

const MULTIPLIER: u64 = 0x517c_c1b7_2722_0a95;

impl IdentityHasher {
    #[inline(always)]
    fn add(&mut self, word: u64) {
        self.0 = (self.0.rotate_left(5) ^ word).wrapping_mul(MULTIPLIER);
    }
}

impl Hasher for IdentityHasher {
    #[inline]
    fn write(&mut self, bytes: &[u8]) {
        for &byte in bytes {
            self.add(u64::from(byte));
        }
    }

    #[inline]
    fn write_u8(&mut self, value: u8) {
        self.add(u64::from(value));
    }

    #[inline]
    fn write_u32(&mut self, value: u32) {
        self.add(u64::from(value));
    }

    #[inline]
    fn write_u64(&mut self, value: u64) {
        self.add(value);
    }

    #[inline]
    fn write_usize(&mut self, value: usize) {
        self.add(value as u64);
    }

    #[inline]
    fn finish(&self) -> u64 {
        (self.0 ^ (self.0 >> 29)).wrapping_mul(MULTIPLIER)
    }
}

#[derive(Default)]
struct Positions {
    last: [Option<NonZeroUsize>; 2],
    shared: bool,
}

fn increasing_matches(matches: Vec<(usize, usize)>) -> Vec<(usize, usize)> {
    if matches.is_sorted_by(|a, b| a.0 < b.0) {
        return matches;
    }
    let mut tails: Vec<(usize, usize)> = Vec::new();
    let mut previous = Vec::with_capacity(matches.len());
    for (p, &(i, _)) in matches.iter().enumerate() {
        if tails.last().is_none_or(|&(old, _)| old < i) {
            previous.push(tails.last().map(|&(_, q)| q));
            tails.push((i, p));
        } else {
            let k = tails.partition_point(|&(old, _)| old < i);
            previous.push(k.checked_sub(1).map(|k| tails[k].1));
            tails[k] = (i, p);
        }
    }
    let mut retained = Vec::with_capacity(tails.len());
    let mut cursor = tails.last().map(|&(_, p)| p);
    while let Some(p) = cursor {
        retained.push(matches[p]);
        cursor = previous[p];
    }
    retained.reverse();
    retained
}

pub fn changes(left: &[Row], right: &[Row], preserves_prepends: bool) -> Changes {
    if right.is_empty() || left.is_empty() {
        return Changes {
            deleted: (0..left.len()).collect(),
            inserted: (0..right.len()).collect(),
            retained: Vec::new(),
            save_visible: false,
        };
    }
    let mut index = HashMap::<&Identity, Positions, BuildHasherDefault<IdentityHasher>>::with_capacity_and_hasher(
        left.len(),
        BuildHasherDefault::default(),
    );
    for (i, row) in left.iter().enumerate() {
        index.entry(&row.identity).or_default().last[row.feedback as usize] =
            NonZeroUsize::new(i + 1);
    }

    if !left.is_empty() && left.len() == index.len() && left.len() <= right.len() {
        let start = if left[0].identity == right[0].identity {
            0
        } else {
            right.len() - left.len()
        };
        let end = start + left.len();
        let same = &right[start..end];
        let extra = if start == 0 {
            &right[end..]
        } else {
            &right[..start]
        };
        if left.iter().zip(same).all(|(a, b)| a.identity == b.identity)
            && extra.iter().all(|row| !index.contains_key(&row.identity))
        {
            let mut deleted = Vec::new();
            let mut inserted: Vec<_> = (0..start).collect();
            let mut retained = Vec::with_capacity(left.len());
            for (i, (a, b)) in left.iter().zip(same).enumerate() {
                if a.feedback == b.feedback {
                    retained.push((i, start + i));
                } else {
                    deleted.push(i);
                    inserted.push(start + i);
                }
            }
            inserted.extend(end..right.len());
            return Changes {
                deleted,
                inserted,
                retained,
                save_visible: preserves_prepends && start != 0,
            };
        }
    }

    let mut shared = Vec::new();
    let mut prepended = false;
    let mut matches = Vec::new();
    for (j, row) in right.iter().enumerate() {
        let Some(positions) = index.get_mut(&row.identity) else {
            continue;
        };
        if preserves_prepends && !prepended {
            if shared.is_empty() && j > 0 {
                prepended = true;
            } else {
                positions.shared = true;
                shared.push(j);
            }
        }
        if let Some(i) = positions.last[row.feedback as usize] {
            matches.push((i.get() - 1, j));
        }
    }
    let save_visible = if shared.is_empty() {
        prepended
    } else {
        let mut ids = shared.into_iter().map(|j| right[j].identity).peekable();
        let skipped = left
            .iter()
            .any(|row| ids.next_if_eq(&row.identity).is_none() && index[&row.identity].shared);
        skipped || ids.next().is_some()
    };
    let retained = increasing_matches(matches);

    let mut deleted = Vec::with_capacity(left.len() - retained.len());
    let mut inserted = Vec::with_capacity(right.len() - retained.len());
    let (mut old, mut new) = (0, 0);
    for &(i, j) in &retained {
        deleted.extend(old..i);
        inserted.extend(new..j);
        old = i + 1;
        new = j + 1;
    }
    deleted.extend(old..left.len());
    inserted.extend(new..right.len());
    Changes {
        deleted,
        inserted,
        retained,
        save_visible,
    }
}
