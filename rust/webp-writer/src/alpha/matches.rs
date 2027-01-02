use super::{Frequencies, Token, distance_code, prefix};
use std::array;

const LONGEST: usize = 4096;
const RING: usize = (LONGEST + 1).next_power_of_two();
const RING_MASK: usize = RING - 1;
const INDEX_MASK: u32 = (1 << 23) - 1;
const TAG_MASK: u32 = !INDEX_MASK;
const WINDOW: usize = 1 << 20;

fn common(left: &[u8], right: &[u8]) -> usize {
    let (a, tail) = left.as_chunks::<8>();
    let (b, other) = right.as_chunks::<8>();
    for (i, (&a, &b)) in a.iter().zip(b).enumerate() {
        let diff = u64::from_le_bytes(a) ^ u64::from_le_bytes(b);
        if diff != 0 {
            return 8 * i + diff.trailing_zeros() as usize / 8;
        }
    }
    8 * a.len() + tail.iter().zip(other).take_while(|(a, b)| a == b).count()
}

fn distances(width: usize) -> [usize; 4] {
    let mut distances = [1, width, width + 1, width.saturating_sub(1).max(1)];
    for i in 1..4 {
        if distances[..i].contains(&distances[i]) {
            distances[i] = 0;
        }
    }
    distances
}

fn runs(values: &[u8], distances: [usize; 4], mut visit: impl FnMut(usize, u8, [u16; 4])) {
    for (chunk, bytes) in values.chunks(1024).enumerate() {
        let start = chunk * 1024;
        let end = start + bytes.len();
        let mut lengths = [[0u16; 1024]; 4];
        for (column, d) in lengths.iter_mut().zip(distances) {
            if d == 0 || end <= d {
                continue;
            }
            let from = start.max(d);
            let limit = (end + LONGEST).min(values.len());
            let mut n = if values[end - 1] == values[end - 1 - d] {
                common(&values[end..limit], &values[end - d..limit - d]) as u16
            } else {
                0
            };
            let mut left = &values[from..end];
            let mut right = &values[from - d..end - d];
            let mut slots = &mut column[from - start..bytes.len()];
            while let (Some(a), Some(b), Some(out)) =
                (left.last_chunk::<8>(), right.last_chunk::<8>(), slots.last_chunk_mut::<8>())
            {
                const LOW_BITS: u64 = 0x0101_0101_0101_0101;
                const HIGH_BITS: u64 = 0x8080_8080_8080_8080;
                let diff = u64::from_ne_bytes(*a) ^ u64::from_ne_bytes(*b);
                if diff == 0 {
                    if n >= LONGEST as u16 {
                        *out = [LONGEST as u16; 8];
                    } else {
                        *out = array::from_fn(|i| (n + 8 - i as u16).min(LONGEST as u16));
                        n = (n + 8).min(LONGEST as u16);
                    }
                } else if diff.wrapping_sub(LOW_BITS) & !diff & HIGH_BITS == 0 {
                    n = 0;
                } else {
                    for j in (0..8).rev() {
                        n = if a[j] == b[j] { n + 1 } else { 0 };
                        out[j] = n.min(LONGEST as u16);
                    }
                }
                let rest = left.len() - 8;
                left = &left[..rest];
                right = &right[..rest];
                slots = &mut slots[..rest];
            }
            for (slot, (a, b)) in slots.iter_mut().zip(left.iter().zip(right)).rev() {
                n = if a == b { n + 1 } else { 0 };
                *slot = n.min(LONGEST as u16);
            }
        }
        for (index, &byte) in bytes.iter().enumerate() {
            visit(start + index, byte, array::from_fn(|i| lengths[i][index]));
        }
    }
}

const BUCKETS: usize = 1 << 14;
const PROBES: usize = 8;

struct History<const DEPTH: usize> {
    heads: Vec<[u32; DEPTH]>,
    previous: Vec<u32>,
    flat: usize,
    packed: bool,
}

impl<const DEPTH: usize> History<DEPTH> {
    fn new(len: usize) -> Self {
        Self {
            heads: vec![[u32::MAX; DEPTH]; BUCKETS],
            previous: if DEPTH == 1 { vec![u32::MAX; len] } else { Vec::new() },
            flat: 0,
            packed: len < INDEX_MASK as usize,
        }
    }

    fn find(&mut self, values: &[u8], index: usize, lengths: [u16; 4], previous: Token) -> Token {
        let mut found = Token::default();
        let limit = (values.len() - index).min(256);
        let Some(&bytes) = values[index..].first_chunk() else { return found };
        let word = u32::from_le_bytes(bytes);
        let hash = word.wrapping_mul(0x9e37_79b1);
        let slot = (hash >> 18) as usize;
        let tag = if self.packed { (hash << 14) & TAG_MASK } else { 0 };
        let index_mask = if self.packed { INDEX_MASK } else { u32::MAX };
        let tag_mask = if self.packed { TAG_MASK } else { 0 };
        let entries = &mut self.heads[slot];
        let recent = *entries;
        let mut entry = recent[0];
        let candidate = (entry & index_mask) as usize;
        if DEPTH == 1 {
            self.previous[index] = entry;
        } else {
            entries.rotate_right(1);
        }
        entries[0] = tag | index as u32;
        let inside = self.flat >= 8 && lengths[0] >= 4;
        self.flat = if index > 0 && values[index] == values[index - 1] { self.flat + 1 } else { 1 };
        let mut best = lengths.into_iter().max().unwrap_or(0).max(3) as usize;
        if best >= limit || inside {
            return found;
        }
        if previous.len() == 256
            && candidate == index - previous.distance()
            && (limit == 255 || values[candidate + 255] == values[index + 255])
        {
            return Token::copy(limit, previous.distance());
        }
        if DEPTH > 1 && self.packed {
            let mut matches = 0u32;
            for (k, &item) in recent.iter().enumerate() {
                matches |= u32::from((item & TAG_MASK) == tag) << k;
            }
            while matches != 0 {
                let k = matches.trailing_zeros() as usize;
                matches &= matches - 1;
                let candidate = (recent[k] & INDEX_MASK) as usize;
                if candidate >= index || index - candidate > WINDOW - 120 {
                    break;
                }
                if values[candidate + best] == values[index + best] && values[candidate] == values[index] {
                    let known = if previous.distance() == index - candidate { previous.len() - 1 } else { 0 };
                    let length = known
                        + common(&values[index + known..index + limit], &values[candidate + known..candidate + limit]);
                    if length > best {
                        best = length;
                        found = Token::copy(length, index - candidate);
                        if best == limit {
                            break;
                        }
                    }
                }
            }
        } else {
            for &position in recent.iter().cycle().take(PROBES) {
                if DEPTH > 1 {
                    entry = position;
                }
                let candidate = (entry & index_mask) as usize;
                if candidate >= index || index - candidate > WINDOW - 120 {
                    break;
                }
                if (entry & tag_mask) == tag
                    && values[candidate + best] == values[index + best]
                    && values[candidate] == values[index]
                {
                    let known = if previous.distance() == index - candidate { previous.len() - 1 } else { 0 };
                    let length = known
                        + common(&values[index + known..index + limit], &values[candidate + known..candidate + limit]);
                    if length > best {
                        best = length;
                        found = Token::copy(length, index - candidate);
                        if best == limit {
                            break;
                        }
                    }
                }
                if DEPTH == 1 {
                    entry = self.previous[candidate];
                }
            }
        }
        found
    }
}

fn greedy<const DEPTH: usize>(values: &[u8], width: usize) -> (Vec<Token>, Frequencies) {
    let mut counts = Frequencies::new();
    let distances = distances(width);
    let mut history = History::<DEPTH>::new(values.len());
    let mut far = Vec::with_capacity(values.len());
    let mut next = 0;
    let mut previous = Token::default();
    runs(values, distances, |i, byte, lengths| {
        let copy = history.find(values, i, lengths, previous);
        previous = copy;
        far.push(copy);
        if i == next {
            let mut token = Token::literal(byte);
            for (length, distance) in lengths.into_iter().map(usize::from).zip(distances) {
                if length > 2 && length > token.len() {
                    token = Token::copy(length, distance)
                }
            }
            if copy.len() > token.len() {
                token = copy
            }
            counts.add(token, width);
            next += token.len();
        }
    });
    (far, counts)
}

fn prices<const N: usize>(counts: [u32; N]) -> [f32; N] {
    let total = (counts.iter().sum::<u32>().max(1) as f32).log2();
    counts.map(|n| if n == 0 { total + 2. } else { total - (n as f32).log2() })
}

struct Path {
    distance: [f32; 40],
    lengths: Vec<f32>,
    parts: [usize; 23],
    costs: Box<[f32; RING]>,
    pending: Box<[Token; RING]>,
}

impl Path {
    fn new(len: usize, literals: &[f32; 280], distance: [f32; 40]) -> Self {
        let lengths = (0..=len.min(LONGEST))
            .map(|n| {
                let (code, bits, _) = prefix(n.max(1));
                literals[256 + code] + bits as f32
            })
            .collect();
        let parts = array::from_fn(|i| {
            let code = i + 1;
            if code < 4 { code + 1 } else { (3 + code % 2) << ((code - 2) / 2) }
        });
        let mut costs: Box<[f32; RING]> =
            vec![f32::INFINITY; RING].into_boxed_slice().try_into().unwrap_or_else(|_| unreachable!());
        let pending: Box<[Token; RING]> =
            vec![Token::default(); RING].into_boxed_slice().try_into().unwrap_or_else(|_| unreachable!());
        costs[0] = 0.;
        Self { distance, lengths, parts, costs, pending }
    }

    fn price(&self, distance: usize, width: usize) -> f32 {
        let (code, bits, _) = prefix(distance_code(distance, width));
        self.distance[code] + bits as f32
    }

    #[inline(always)]
    fn improve(&mut self, index: usize, cost: f32, token: Token) {
        let slot = index & RING_MASK;
        if cost < self.costs[slot] {
            self.costs[slot] = cost;
            self.pending[slot] = token;
        }
    }

    #[inline(always)]
    fn copy(&mut self, i: usize, start: f32, token: Token, previous: usize, covered: &mut (usize, f32)) {
        let length = token.len();
        self.improve(i + length, start + self.lengths[length], token);
        if previous < length {
            if covered.0 >= length && covered.1 <= start {
                return;
            }
            *covered = (length, start);
            for part in self.parts {
                if part >= length {
                    break;
                }
                self.improve(i + part, start + self.lengths[part], Token::copy(part, token.distance()));
            }
        }
    }

    #[inline(always)]
    fn take(&mut self, index: usize) -> (f32, Token) {
        let slot = index & RING_MASK;
        let total = self.costs[slot];
        self.costs[slot] = f32::INFINITY;
        (total, self.pending[slot])
    }
}

fn finish(mut steps: Vec<Token>) -> Vec<Token> {
    let mut index = steps.len();
    let mut start = index;
    while index > 0 {
        let token = steps[index - 1];
        index -= token.len();
        start -= 1;
        steps[start] = token;
    }
    steps.drain(..start);
    steps
}

pub(super) fn tokens(values: &[u8], width: usize) -> Vec<Token> {
    let (mut steps, counts) = if values.len() < BUCKETS * (PROBES - 1) {
        greedy::<1>(values, width)
    } else {
        greedy::<PROBES>(values, width)
    };
    let literals = prices(counts.literals);
    let mut path = Path::new(values.len(), &literals, prices(counts.distances));
    let distances = distances(width);
    let distance_prices = distances.map(|d| path.price(d.max(1), width));
    let mut previous_far = 0;
    let mut previous = [0; 4];
    runs(values, distances, |i, value, lengths| {
        let copy = steps[i];
        let (total, previous_step) = path.take(i);
        if i > 0 {
            steps[i - 1] = previous_step
        }
        path.improve(i + 1, total + literals[value as usize], Token::literal(value));
        let mut covered = (0, f32::INFINITY);
        for place in 0..4 {
            let length = usize::from(lengths[place]);
            if length > 1 {
                let token = Token::copy(length, distances[place]);
                path.copy(i, total + distance_prices[place], token, usize::from(previous[place]), &mut covered);
            }
        }
        if copy.len() > 1 {
            let price = path.price(copy.distance(), width);
            path.copy(i, total + price, copy, previous_far, &mut covered);
        }
        previous_far = copy.len();
        previous = lengths;
    });
    let end = values.len();
    steps[end - 1] = path.take(end).1;
    finish(steps)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn recent_matches_follow_the_chain_in_order() {
        let mut state = 713u32;
        let mut values = vec![0u8; BUCKETS * PROBES];
        for i in 0..values.len() {
            state = state.wrapping_mul(1664525).wrapping_add(1013904223);
            values[i] = if i >= 523 && i % 17 != 0 { values[i - 523] } else { (state >> 29) as u8 };
        }
        let (a, counts) = greedy::<1>(&values, 257);
        let (b, other) = greedy::<PROBES>(&values, 257);
        assert!(a.iter().zip(&b).all(|(x, y)| x.0 == y.0));
        assert_eq!(counts.literals, other.literals);
        assert_eq!(counts.distances, other.distances);
    }

    #[test]
    fn lengths_cross_chunk_and_copy_boundaries() {
        let mut bytes = vec![0; 6241];
        for i in (0..2060).step_by(13) {
            bytes[i] = (i % 29) as u8;
        }
        for width in [1, 2, 1023, 1025] {
            let ds = distances(width);
            runs(&bytes, ds, |i, _, lengths| {
                if i % 127 == 0 || i % 1024 < 2 || i % 1024 >= 1022 {
                    for (d, n) in ds.into_iter().zip(lengths) {
                        let expected = if d == 0 || d > i {
                            0
                        } else {
                            bytes[i..].iter().zip(&bytes[i - d..]).take(LONGEST).take_while(|(a, b)| a == b).count()
                        };
                        assert_eq!(usize::from(n), expected);
                    }
                }
            });
        }
    }
}
