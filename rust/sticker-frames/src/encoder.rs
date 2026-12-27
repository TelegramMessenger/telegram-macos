use std::hint::select_unpredictable as pick;

use crate::PADDING;
use crate::color::classify;

type Pixel = [u8; 4];

const SLOTS: usize = 4096;
const BLOCK: usize = 16;

pub fn encode(pixels: &[Pixel]) -> Option<Vec<u8>> {
    encode_with_limit(pixels, true)
}

pub fn encode_all(pixels: &[Pixel]) -> Vec<u8> {
    if pixels.is_empty() {
        return Vec::new();
    }
    encode_with_limit(pixels, false).unwrap_or_default()
}

fn encode_with_limit(pixels: &[Pixel], bounded: bool) -> Option<Vec<u8>> {
    let (total, first) = (pixels.len(), word(pixels, 0));
    let mut recent: Box<[u64; SLOTS]> = vec![0; SLOTS].try_into().ok()?;
    let mut out = Writer::new(first, total);
    let (mut at, mut last, mut start) = (1, 1, 1);
    while at < total {
        let is_last = at + 1 == total;
        let places = &mut recent[if is_last { 0 } else { slot(pixels, at) }];
        let known = if is_last { u64::MAX } else { *places };
        let Match { length, distance, kind, .. } = find(pixels, known, at, last);
        if length == 0 || length <= kind.max(1) && out.is_cheaper(pixels, at, length, kind) {
            if !is_last {
                *places = *places << 32 | at as u64;
            }
            at += 1;
            continue;
        }
        let code = match (kind, distance) {
            (3, _) => distance,
            (2, 1..) => distance + 128 - last,
            _ => 0,
        };
        out.literals(&pixels[start - 1..at], kind << 6 | (length - 1).min(15));
        out.copy(length, kind, code);
        let stop = (at + length).min(total - 1);
        let step = if length > 64 { 7 } else { 1 };
        let mut from = at;
        if distance > 1 {
            last = distance;
        } else {
            from += (stop - at).div_ceil(step).saturating_sub(3) * step;
        }
        remember(&mut recent, pixels, from, stop, step);
        at += length;
        start = at;
        out.seen = at;
        if bounded && out.bytes.len() + PADDING > total * 4 {
            return None;
        }
    }
    if start < total {
        out.literals(&pixels[start - 1..], 0);
    }
    out.bytes.extend_from_slice(&[0; PADDING]);
    out.bytes.shrink_to_fit();
    (!bounded || out.bytes.len() < total * 4).then_some(out.bytes)
}

struct Match {
    gain: isize,
    length: usize,
    distance: usize,
    kind: usize,
}

#[inline(always)]
fn find(pixels: &[Pixel], places: u64, at: usize, last: usize) -> Match {
    let (pixel, left, before) = (word(pixels, at), word(pixels, at - 1), &pixels[..at]);
    let mut best = Match { gain: 0, length: 0, distance: 1, kind: 0 };
    if pixel == left {
        best.length = repeated(pixels, at, 1);
        best.gain = best.length as isize * 5 - 2;
    } else if pixel == 0 {
        best = Match { length: 1 + repeated(pixels, at + 1, 1), gain: 0, distance: 0, kind: 2 };
        best.gain = best.length as isize * 5 - 4;
    }
    if best.length >= 64 {
        return best;
    }
    let far = |place: u64| {
        let distance = at.wrapping_sub(place as u32 as usize);
        pick(distance < 65536, distance, 1)
    };
    let distances = [last, (last - 1).max(1), pick(at > last, last + 1, 1), far(places), far(places >> 32)];
    let mut equal = 0;
    for (index, distance) in distances.into_iter().enumerate() {
        equal |= u32::from(word(before, at - distance) == pixel) << index;
    }
    while equal != 0 {
        let index = equal.trailing_zeros() as usize;
        equal &= equal - 1;
        let distance = distances[index];
        let kind = if index == 0 { 1 } else { pick(distance.abs_diff(last) < 128, 2, 3) };
        let cost = kind as isize * 2;
        let needed = at + ((best.gain + cost) as usize) / 5;
        if needed >= pixels.len() || pixels[needed] != pixels[needed - distance] {
            continue;
        }
        let length = repeated(pixels, at, distance);
        let gain = length as isize * 5 - cost;
        if gain > best.gain {
            best = Match { gain, length, distance, kind };
        }
    }
    best
}

#[inline(always)]
fn hash(pair: u64) -> usize {
    (pair.wrapping_mul(0x9E37_79B9_7F4A_7C15) >> 52) as usize
}

#[inline(always)]
fn slot(pixels: &[Pixel], at: usize) -> usize {
    hash(u64::from(word(pixels, at)) | u64::from(word(pixels, at + 1)) << 32)
}

#[inline(always)]
fn remember(recent: &mut [u64; SLOTS], pixels: &[Pixel], from: usize, stop: usize, step: usize) {
    let mut put = |place: usize, pair: &[u8]| {
        let places = &mut recent[pair.first_chunk().map_or(0, |&pair| hash(u64::from_le_bytes(pair)))];
        *places = *places << 32 | place as u64;
    };
    let pairs = pixels[from..stop + 1].as_flattened().windows(8);
    if step == 1 {
        (from..).zip(pairs.step_by(4)).for_each(|(place, pair)| put(place, pair));
    } else {
        (from..).step_by(step).zip(pairs.step_by(step * 4)).for_each(|(place, pair)| put(place, pair));
    }
}

struct Writer {
    bytes: Vec<u8>,
    opaque: u32,
    ahead: u32,
    seen: usize,
}

impl Writer {
    fn new(first: u32, total: usize) -> Self {
        let mut bytes = Vec::with_capacity((total / 4).max(256));
        bytes.extend_from_slice(&first.to_le_bytes());
        let opaque = if first >> 24 == 255 { first } else { u32::MAX };
        Self { bytes, opaque, ahead: opaque, seen: 1 }
    }

    #[inline(never)]
    fn is_cheaper(&mut self, pixels: &[Pixel], at: usize, length: usize, kind: usize) -> bool {
        for place in self.seen..at {
            classify(word(pixels, place), word(pixels, place - 1), &mut self.ahead);
        }
        self.seen = at;
        let (mut quarters, mut opaque) = (0, self.ahead);
        for place in at..at + length {
            quarters += classify(word(pixels, place), word(pixels, place - 1), &mut opaque).0 * 4 + 5;
        }
        quarters <= kind.max(1) * 4 + 4
    }

    #[inline(never)]
    fn literals(&mut self, pixels: &[Pixel], low: usize) {
        let count = pixels.len() - 1;
        self.bytes.push((count.min(3) << 4 | low) as u8);
        if count >= 3 {
            self.length(count - 3);
        }
        let mut place = 1;
        while place <= count {
            let mut group = [0; 20];
            let (mut end, mut kinds) = (1, 0);
            for phase in 0..(count + 1 - place).min(4) {
                let (kind, code) = classify(word(pixels, place), word(pixels, place - 1), &mut self.opaque);
                kinds |= kind << (phase * 2);
                group[end..end + 4].copy_from_slice(&code.to_le_bytes());
                end += kind + 1;
                place += 1;
            }
            group[0] = kinds as u8;
            let size = self.bytes.len() + end;
            self.bytes.extend_from_slice(&group);
            self.bytes.truncate(size);
        }
        self.ahead = self.opaque;
    }

    #[inline(always)]
    fn copy(&mut self, length: usize, kind: usize, code: usize) {
        let size = self.bytes.len() + kind.saturating_sub(1);
        self.bytes.extend_from_slice(&(code as u16).to_le_bytes());
        self.bytes.truncate(size);
        if length > 15 {
            self.length(length - 16);
        }
    }

    #[inline(always)]
    fn length(&mut self, rest: usize) {
        self.bytes.extend(std::iter::repeat_n(255, rest / 255));
        self.bytes.push((rest % 255) as u8);
    }
}

#[inline(always)]
fn word(pixels: &[Pixel], at: usize) -> u32 {
    u32::from_le_bytes(pixels[at])
}

#[inline(always)]
fn repeated(pixels: &[Pixel], at: usize, distance: usize) -> usize {
    let (new, old) = (&pixels[at..], &pixels[at - distance..pixels.len() - distance]);
    same(new, old, 0, BLOCK).unwrap_or_else(|length| many(new, old, length))
}

#[inline(never)]
fn many(new: &[Pixel], old: &[Pixel], mut length: usize) -> usize {
    while let (Some(new), Some(old)) = (new[length..].first_chunk(), old[length..].first_chunk()) {
        if differences(new, old) != 0 {
            break;
        }
        length += BLOCK;
    }
    same(new, old, length, new.len()).unwrap_or_else(|length| {
        length + new[length..].iter().zip(&old[length..]).take_while(|(new, old)| new == old).count()
    })
}

#[inline(always)]
fn same(new: &[Pixel], old: &[Pixel], mut length: usize, stop: usize) -> Result<usize, usize> {
    while length < stop {
        let (Some(new), Some(old)) = (new.get(length..length + 4), old.get(length..length + 4)) else { break };
        let difference = wide(new) ^ wide(old);
        if difference != 0 {
            return Ok(length + difference.trailing_zeros() as usize / 32);
        }
        length += 4;
    }
    Err(length)
}

#[inline(always)]
fn differences(new: &[Pixel; BLOCK], old: &[Pixel; BLOCK]) -> u32 {
    new.iter().zip(old).fold(0, |all, (&new, &old)| all | u32::from_le_bytes(new) ^ u32::from_le_bytes(old))
}

#[inline(always)]
fn wide(pixels: &[Pixel]) -> u128 {
    pixels.as_flattened().first_chunk().map_or(0, |&bytes| u128::from_le_bytes(bytes))
}
