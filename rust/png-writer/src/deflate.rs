use crate::filter;
use crate::huffman::{self, Code};
use std::sync::mpsc::{SyncSender, sync_channel};
use std::thread;

const WINDOW: usize = 32768;
const SEGMENT: usize = 65535;
const POSITION_BITS: u32 = 27;
const MISSING: u32 = u32::MAX - WINDOW as u32;
const SIZE_SAMPLE: usize = 16 * SEGMENT;

#[derive(Default)]
struct Block<Data = Vec<u8>> {
    data: Data,
    start: usize,
    dropped: u32,
    tokens: Vec<Token>,
    last: bool,
}

impl Block {
    fn new(count: usize, compressed: bool) -> Self {
        Self {
            data: Vec::with_capacity(count.min(SEGMENT + WINDOW)),
            tokens: Vec::with_capacity(if compressed { count.min(SEGMENT) / 4 + 1 } else { 0 }),
            ..Self::default()
        }
    }
}

fn blocks(bytes: &[u8], stride: usize, compressed: bool, mut send: impl FnMut(Block) -> Option<Block>) -> Option<()> {
    let mut part = Block::new(bytes.len() + bytes.len() / stride, compressed);
    let mut history = Vec::new();
    let mut dropped = 0;
    filter::rows(bytes, stride, compressed, |mut piece| {
        while !piece.is_empty() {
            if part.input().len() == SEGMENT {
                if compressed {
                    let begin = part.data.len() - WINDOW;
                    history.clear();
                    history.extend_from_slice(&part.data[begin..]);
                    dropped += begin as u32;
                }
                part = send(std::mem::take(&mut part))?;
                part.data.clear();
                part.data.extend_from_slice(&history);
                part.start = history.len();
                part.dropped = dropped;
            }
            let n = piece.len().min(SEGMENT - part.input().len());
            part.data.extend_from_slice(&piece[..n]);
            piece = &piece[n..];
        }
        Some(())
    })?;
    part.last = true;
    send(part)?;
    Some(())
}

#[derive(Default)]
struct Stream {
    pending: Pending,
    adler: Adler,
    raw: bool,
}

impl Stream {
    fn write(&mut self, file: &mut Vec<u8>, part: &Block<impl AsRef<[u8]>>, total: usize) {
        let bytes = part.input();
        if !self.raw {
            self.adler.update(bytes);
        }
        if part.tokens.is_empty() || !part.compressed(&mut self.pending, file) {
            self.pending.put(Code::new(u32::from(part.last), 3));
            self.pending.align(file);
            let n = bytes.len() as u16;
            file.extend_from_slice(&n.to_le_bytes());
            file.extend_from_slice(&(!n).to_le_bytes());
            file.extend_from_slice(bytes);
        }
        if part.last {
            self.pending.align(file);
            if !self.raw {
                file.extend_from_slice(&self.adler.value().to_be_bytes());
            }
        } else if part.dropped as usize + part.data.as_ref().len() == SIZE_SAMPLE && !part.tokens.is_empty() {
            let estimate = (file.len() as u64 * total as u64 / SIZE_SAMPLE as u64) as usize;
            let capacity = (estimate + estimate / 8).min(total);
            file.reserve_exact(capacity.saturating_sub(file.len()));
        }
    }
}

pub fn compress(bytes: &[u8], stores: bool, raw: bool) -> Option<Vec<u8>> {
    if bytes.len() > i32::MAX as usize {
        return None;
    }
    let capacity =
        if stores { bytes.len() + 5 * bytes.len().div_ceil(SEGMENT) + 6 } else { bytes.len().min(256 * 1024) };
    let mut file = Vec::with_capacity(capacity);
    if !raw {
        file.extend_from_slice(&[0x78, 1]);
    }
    let tagged = bytes.len() < (1 << POSITION_BITS) - WINDOW - 1;
    let mut stream = Stream { raw, ..Stream::default() };
    let mut heads = if stores { Vec::new() } else { vec![MISSING; WINDOW] };
    let mut part = Block::<&[u8]>::default();
    let mut start = 0;
    loop {
        let end = bytes.len().min(start + SEGMENT);
        let base = start.saturating_sub(WINDOW);
        part.data = &bytes[base..end];
        part.start = start - base;
        part.dropped = base as u32;
        part.last = end == bytes.len();
        if !stores && start < end {
            if tagged {
                part.matches::<true>(&mut heads);
            } else {
                part.matches::<false>(&mut heads);
            }
        }
        stream.write(&mut file, &part, bytes.len());
        if part.last {
            return Some(file);
        }
        start = end;
    }
}

pub fn write(file: &mut Vec<u8>, bytes: &[u8], stride: usize, compressed: bool, workers: usize) {
    file.extend_from_slice(&[0x78, 1]);
    let start = file.len();
    if compressed && workers > 1 && bytes.len() >= 1 << 20 {
        if parallel(file, bytes, stride, workers).is_some() {
            return;
        }
        file.truncate(start);
    }
    let mut stream = Stream::default();
    let total = bytes.len() + bytes.len() / stride;
    let mut heads = if compressed { vec![MISSING; WINDOW] } else { Vec::new() };
    blocks(bytes, stride, compressed, |mut part| {
        if compressed {
            part.matches::<true>(&mut heads);
        }
        stream.write(file, &part, total);
        Some(part)
    });
}

fn parallel(file: &mut Vec<u8>, bytes: &[u8], stride: usize, workers: usize) -> Option<()> {
    thread::scope(|scope| {
        let (to_writer, ready) = sync_channel::<Block>(1);
        let (recycle, spare) = sync_channel(4);
        for _ in 0..4 {
            recycle.send(Block::new(SEGMENT + WINDOW, true)).ok()?;
        }
        let output = thread::Builder::new()
            .spawn_scoped(scope, move || {
                let mut stream = Stream::default();
                let total = bytes.len() + bytes.len() / stride;
                for part in ready {
                    stream.write(file, &part, total);
                    if part.last {
                        return Some(());
                    }
                    recycle.send(part).ok()?;
                }
                None
            })
            .ok()?;
        let mut heads = vec![MISSING; WINDOW];
        let produce = |sender: SyncSender<Block>, mut dictionary: Option<&mut [u32]>| {
            blocks(bytes, stride, true, |mut part| {
                if let Some(heads) = dictionary.as_deref_mut() {
                    part.matches::<true>(heads);
                }
                let last = part.last;
                sender.send(part).ok()?;
                if last { Some(Block::default()) } else { spare.recv().ok() }
            })
        };
        if workers >= 3 {
            let (filtered, parts) = sync_channel::<Block>(1);
            let search = thread::Builder::new()
                .spawn_scoped(scope, move || {
                    for mut part in parts {
                        part.matches::<true>(&mut heads);
                        to_writer.send(part).ok()?;
                    }
                    Some(())
                })
                .ok()?;
            produce(filtered, None)?;
            search.join().ok()??;
        } else {
            produce(to_writer, Some(&mut heads))?;
        }
        output.join().ok()?
    })
}

struct Adler {
    low: u32,
    high: u32,
}

impl Default for Adler {
    fn default() -> Self {
        Self { low: 1, high: 0 }
    }
}

impl Adler {
    #[inline(never)]
    fn word_sums(words: &[[u8; 16]]) -> ([u16; 16], [u32; 16]) {
        let mut sums = [0u16; 16];
        let mut prefix = [0u32; 16];
        for word in words {
            for i in 0..16 {
                prefix[i] += u32::from(sums[i]);
                sums[i] += u16::from(word[i]);
            }
        }
        (sums, prefix)
    }

    fn update(&mut self, bytes: &[u8]) {
        for chunk in bytes.chunks(4096) {
            let (words, tail) = chunk.as_chunks::<16>();
            let (sums, prefix) = Self::word_sums(words);
            self.high += self.low * words.len() as u32 * 16;
            for i in 0..16 {
                let n = u32::from(sums[i]);
                self.high += prefix[i] * 16 + n * (16 - i as u32);
                self.low += n;
            }
            for &v in tail {
                self.low += u32::from(v);
                self.high += self.low;
            }
            self.high %= 65521;
            self.low %= 65521;
        }
    }
    fn value(&self) -> u32 {
        self.high << 16 | self.low
    }
}

#[derive(Default)]
struct Pending {
    bits: u64,
    count: u32,
}

impl Pending {
    #[inline]
    fn put(&mut self, code: Code) {
        self.bits |= code.value() << self.count;
        self.count += code.len();
    }

    fn align(&mut self, file: &mut Vec<u8>) {
        file.extend_from_slice(&self.bits.to_le_bytes()[..self.count.div_ceil(8) as usize]);
        self.bits = 0;
        self.count = 0;
    }

    #[inline]
    fn drain(&mut self, out: &mut [u8], pos: &mut usize) {
        out[*pos..*pos + 8].copy_from_slice(&self.bits.to_le_bytes());
        *pos += (self.count / 8) as usize;
        self.bits >>= self.count & 56;
        self.count &= 7;
    }
}

#[derive(Clone, Copy)]
struct Token {
    run: u16,
    length: u16,
    offset: u16,
    slot: u8,
}

impl<Data: AsRef<[u8]>> Block<Data> {
    fn input(&self) -> &[u8] {
        &self.data.as_ref()[self.start..]
    }

    fn compressed(&self, pending: &mut Pending, file: &mut Vec<u8>) -> bool {
        let bytes = self.input();
        let last = self.last;
        let (literals, distances) = self.frequencies(bytes);
        let lit = huffman::lengths(&literals, 15);
        let dist = huffman::lengths(&distances, 15);
        let header = huffman::header(&lit, &dist);
        let mut size: usize = header.iter().map(|code| code.len() as usize).sum();
        for (i, &frequency) in literals.iter().enumerate() {
            let extra = if (265..285).contains(&i) { (i - 261) / 4 } else { 0 };
            size += frequency as usize * (lit[i] as usize + extra);
        }
        for (i, &frequency) in distances.iter().enumerate() {
            size += frequency as usize * (dist[i] as usize + (i / 2).saturating_sub(1));
        }
        if size >= (bytes.len() + 5) * 8 {
            return false;
        }
        let start = file.len();
        file.resize(start + size / 8 + 16, 0);
        let mut pos = start;
        pending.put(Code::new(4 + u32::from(last), 3));
        for field in header {
            pending.put(field);
            if pending.count >= 32 {
                pending.drain(file, &mut pos)
            }
        }
        pending.drain(file, &mut pos);
        let literals = huffman::codes(&lit);
        let distances = huffman::codes(&dist);
        let mut lengths = [Code::default(); 259];
        for (n, slot) in lengths.iter_mut().enumerate().skip(4) {
            let (symbol, bits, value) = length_code(n);
            *slot = literals[symbol].append(value, bits);
        }
        let mut cursor = 0;
        for token in &self.tokens {
            let end = cursor + token.run as usize;
            for group in bytes[cursor..end].chunks(3) {
                for &byte in group {
                    pending.put(literals[byte as usize]);
                }
                pending.drain(file, &mut pos);
            }
            if token.length == 0 {
                break;
            }
            pending.put(lengths[token.length as usize]);
            let slot = token.slot as usize;
            let bits = (slot as u32 / 2).saturating_sub(1);
            let extra = u32::from(token.offset) & ((1 << bits) - 1);
            pending.put(distances[slot].append(extra, bits));
            pending.drain(file, &mut pos);
            cursor = end + token.length as usize;
        }
        pending.put(literals[256]);
        pending.drain(file, &mut pos);
        file.truncate(pos);
        true
    }

    fn frequencies(&self, bytes: &[u8]) -> ([u32; 286], [u32; 30]) {
        let mut literals = [0u32; 286];
        let mut distances = [0u32; 30];
        let mut sizes = [0u32; 259];
        let mut cursor = 0;
        for token in &self.tokens {
            let end = cursor + token.run as usize;
            for &v in &bytes[cursor..end] {
                literals[v as usize] += 1;
            }
            if token.length == 0 {
                break;
            }
            sizes[token.length as usize] += 1;
            distances[token.slot as usize] += 1;
            cursor = end + token.length as usize;
        }
        for (n, &count) in sizes.iter().enumerate().skip(4) {
            literals[length_code(n).0] += count;
        }
        literals[256] = 1;
        distances[0] = distances[0].max(1);
        distances[1] = distances[1].max(1);
        (literals, distances)
    }

    fn matches<const TAGGED: bool>(&mut self, heads: &mut [u32]) {
        let input = self.data.as_ref();
        let start = self.start;
        let dropped = self.dropped;
        let end = input.len();
        debug_assert!(!TAGGED || dropped + (end as u32) < (1 << POSITION_BITS) - WINDOW as u32 - 1);
        let entry = |hash: u32, i: usize| {
            let position = dropped + i as u32;
            if TAGGED { (hash << POSITION_BITS) | position } else { position }
        };
        self.tokens.clear();
        let mut i = start;
        let mut first = start;
        let mut misses = 0;
        while i + 4 <= end {
            let next = word(input, i);
            let hash = match_hash(next);
            let head = &mut heads[(hash >> 17) as usize];
            let current = entry(hash, i);
            let distance = current.wrapping_sub(*head) as usize;
            *head = current;
            if distance <= WINDOW && word(input, i - distance) == next {
                let candidate = i - distance;
                let length = match_length(input, candidate, i);
                let offset = (distance - 1) as u16;
                self.tokens.push(Token {
                    run: (i - first) as u16,
                    length: length as u16,
                    offset,
                    slot: distance_code(offset),
                });
                i += length;
                if length > 4 && i + 2 < end {
                    let hash = match_hash(word(input, i - 1));
                    heads[(hash >> 17) as usize] = entry(hash, i - 1);
                }
                first = i;
                misses = 0;
            } else {
                misses += 1;
                i += 1 + (misses >> 6);
            }
        }
        self.tokens.push(Token { run: (end - first) as u16, length: 0, offset: 0, slot: 0 });
    }
}

#[inline]
fn word(input: &[u8], i: usize) -> u32 {
    u32::from_le_bytes(input[i..i + 4].try_into().expect("four-byte match"))
}

#[inline]
fn match_hash(word: u32) -> u32 {
    word.wrapping_mul(0x9e37_79b1)
}

#[inline]
fn match_length(input: &[u8], a: usize, b: usize) -> usize {
    let limit = 258.min(input.len() - b);
    if limit == 4 || input[a + 4] != input[b + 4] {
        return 4;
    }
    let (left, _) = input[a + 4..a + limit].as_chunks::<8>();
    let (right, _) = input[b + 4..b + limit].as_chunks::<8>();
    for (i, (&x, &y)) in left.iter().zip(right).enumerate() {
        let difference = u64::from_le_bytes(x) ^ u64::from_le_bytes(y);
        if difference != 0 {
            return 4 + 8 * i + (difference.trailing_zeros() / 8) as usize;
        }
    }
    let mut n = 4 + left.len() * 8;
    while n < limit && input[a + n] == input[b + n] {
        n += 1;
    }
    n
}

#[inline]
fn length_code(n: usize) -> (usize, u32, u32) {
    if n == 258 {
        return (285, 0, 0);
    }
    let x = n - 3;
    if x < 8 {
        return (257 + x, 0, 0);
    }
    let bits = x.ilog2() - 2;
    (257 + 4 * bits as usize + (x >> bits), bits, x as u32 & ((1 << bits) - 1))
}

#[inline]
fn distance_code(offset: u16) -> u8 {
    let bits = offset.max(2).ilog2() - 1;
    (2 * bits + u32::from(offset >> bits)) as u8
}

#[cfg(test)]
mod tests {
    use super::*;

    fn token_tuples<const TAGGED: bool>(data: &[u8], dropped: u32) -> Vec<(u16, u16, u16, u8)> {
        let mut heads = vec![MISSING; WINDOW];
        let mut block = Block { data, start: 0, dropped, tokens: Vec::new(), last: true };
        block.matches::<TAGGED>(&mut heads);
        block.tokens.into_iter().map(|t| (t.run, t.length, t.offset, t.slot)).collect()
    }

    #[test]
    fn tagged_matches_untagged_including_high_boundary() {
        let mut seed = 1u32;
        let data: Vec<u8> = (0..70_000)
            .map(|i| {
                if i % 4 == 3 {
                    0
                } else {
                    seed = seed.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
                    (seed >> 24) as u8 & 63
                }
            })
            .collect();
        assert_eq!(token_tuples::<true>(&data, 0), token_tuples::<false>(&data, 0));
        let limit = (1 << POSITION_BITS) - WINDOW - 2;
        let dropped = (limit - data.len()) as u32;
        assert_eq!(token_tuples::<true>(&data, dropped), token_tuples::<false>(&data, dropped));
    }

    #[test]
    fn tagged_matches_avoid_missing_sentinel() {
        let mut seed = 7u32;
        let data: Vec<u8> = (0..512)
            .map(|_| {
                seed = seed.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
                (seed >> 24) as u8
            })
            .collect();
        let mut word_bytes = [0u8; 4];
        for candidate in 0u32..256 {
            let w = candidate | 0x1234_0000;
            if match_hash(w) & 31 == 31 {
                word_bytes = w.to_le_bytes();
                break;
            }
        }
        assert_eq!(match_hash(u32::from_le_bytes(word_bytes)) & 31, 31);
        let mut input = data;
        input.extend_from_slice(&word_bytes);
        input.extend_from_slice(&word_bytes);
        let limit = (1 << POSITION_BITS) - WINDOW - 2;
        let dropped = (limit - input.len()) as u32;
        assert_eq!(token_tuples::<true>(&input, dropped), token_tuples::<false>(&input, dropped));
    }
}
