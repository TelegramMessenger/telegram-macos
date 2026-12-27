use crate::bit_writer::Writer;
use crate::block::Levels;
use crate::tables::{COEFFICIENT_UPDATES, COEFFICIENTS, ENTROPY_COSTS};
use std::array;
use std::sync::LazyLock;

const BANDS: [usize; 16] = [0, 1, 2, 3, 6, 4, 5, 6, 6, 6, 6, 6, 6, 6, 6, 7];
const EXTRA: [&[u8]; 4] = [
    &[173, 148, 140],
    &[176, 155, 140, 135],
    &[180, 157, 141, 134, 130],
    &[254, 254, 243, 230, 196, 177, 153, 140, 133, 130, 129],
];
const SETS: usize = 4 * 8 * 3;
const NODES: usize = SETS * 11;
const EMPTY: u8 = 0x40;
const NIBBLES: u8 = 0x80;
#[derive(Clone, Copy)]
struct Costs {
    single: [[u16; 15]; SETS],
    triples: [[[u16; 256]; 5]; 4],
    end_adjustment: [[[i32; 3]; 16]; 4],
}

#[derive(Clone, Copy)]
pub enum Kind {
    Details,
    Averages,
    Chroma,
    Luma,
}

impl Kind {
    fn start(self) -> usize {
        usize::from(matches!(self, Self::Details))
    }
    fn set(self, position: usize, context: usize) -> usize {
        (self as usize * 8 + BANDS[position]) * 3 + context
    }
}

#[inline]
pub fn cost(bit: bool, probability: u8) -> i64 {
    i64::from(ENTROPY_COSTS[if bit { 255 - probability } else { probability } as usize])
}

#[inline]
fn branches(level: usize, mut emit: impl FnMut(usize, bool)) {
    emit(2, level > 1);
    if level == 1 {
        return;
    }
    emit(3, level > 4);
    if level <= 4 {
        emit(4, level != 2);
        if level != 2 {
            emit(5, level == 4)
        }
        return;
    }
    emit(6, level > 10);
    if level <= 10 {
        emit(7, level > 6);
        return;
    }
    emit(8, level >= 35);
    if level >= 35 { emit(10, level >= 67) } else { emit(9, level >= 19) }
}

#[inline]
fn extra_bits(level: usize, mut emit: impl FnMut(bool, u8)) {
    match level {
        0..=4 => (),
        5 | 6 => emit(level == 6, 159),
        7..=10 => {
            emit(level >= 9, 165);
            emit(level & 1 == 0, 145)
        }
        _ => {
            let category = match level {
                11..=18 => 0,
                19..=34 => 1,
                35..=66 => 2,
                _ => 3,
            };
            let rest = level - 3 - (8 << category);
            let table = EXTRA[category];
            for (i, &probability) in table.iter().enumerate() {
                emit((rest >> (table.len() - 1 - i)) & 1 != 0, probability);
            }
        }
    }
}

static FIXED: LazyLock<[u16; 2048]> = LazyLock::new(|| {
    array::from_fn(|level| {
        if matches!(level, 9 | 10) {
            return 640;
        }
        let mut total = if level == 0 { 0 } else { cost(false, 128) };
        extra_bits(level, |bit, p| total += cost(bit, p));
        total as u16
    })
});

fn update(costs: &mut Costs, probabilities: &[u8; NODES]) {
    for (set, (row, p)) in costs.single.iter_mut().zip(probabilities.as_chunks::<11>().0.iter()).enumerate() {
        let more = if set % 3 == 0 { 0 } else { cost(true, p[0]) };
        row[0] = (cost(false, p[1]) + more) as u16;
        let base = cost(true, p[1]) + more;
        for (level, slot) in row.iter_mut().enumerate().skip(1) {
            let level = match level {
                12 => 19,
                13 => 35,
                14 => 67,
                _ => level,
            };
            let mut total = base + if level < 11 { i64::from(FIXED[level]) } else { 0 };
            branches(level, |node, bit| total += cost(bit, p[node]));
            *slot = total as u16;
        }
    }
    for (kind, groups) in costs.triples.iter_mut().enumerate() {
        let rows = &costs.single.as_chunks::<24>().0[kind];
        for (group, row) in groups.iter_mut().enumerate() {
            let pos = 1 + group * 3;
            for (code, price) in row.iter_mut().enumerate() {
                let (ctx, a, b, c) = ((code & 3).min(2), code >> 2 & 3, code >> 4 & 3, code >> 6);
                *price = rows[3 * BANDS[pos] + ctx][a]
                    + rows[3 * BANDS[pos + 1] + a.min(2)][b]
                    + rows[3 * BANDS[pos + 2] + b.min(2)][c];
            }
        }
        let mut zeros = 0;
        for (pos, &band) in BANDS.iter().enumerate().rev() {
            costs.end_adjustment[kind][pos] = array::from_fn(|ctx| {
                let start = probabilities[(kind * 24 + band * 3 + ctx) * 11];
                cost(false, start) as i32 - zeros - i32::from(rows[band * 3 + ctx][0])
            });
            zeros += i32::from(rows[band * 3][0]);
        }
    }
}

static INITIAL: LazyLock<Costs> = LazyLock::new(|| {
    let mut costs = Costs { single: [[0; 15]; SETS], triples: [[[0; 256]; 5]; 4], end_adjustment: [[[0; 3]; 16]; 4] };
    update(&mut costs, &COEFFICIENTS);
    costs
});

pub struct Coefficients {
    probabilities: [u8; NODES],
    counts: [u32; NODES],
    costs: Box<Costs>,
    blocks: Vec<u8>,
}

impl Coefficients {
    pub fn new() -> Self {
        Self { probabilities: COEFFICIENTS, counts: [0; NODES], costs: Box::new(*INITIAL), blocks: Vec::new() }
    }

    pub fn reset(&mut self) {
        self.counts.fill(0);
        self.blocks.clear();
    }

    #[inline(always)]
    pub fn rate(&self, levels: &Levels, kind: Kind, context: usize, keys: Option<[u8; 5]>) -> i64 {
        let start = kind.start();
        let first = self.probabilities[kind.set(start, context) * 11];
        if levels.used == 0 {
            return cost(false, first);
        }
        let mut total = if context == 0 { cost(true, first) } else { 0 };
        let end = levels.len();
        let rows = &self.costs.single.as_chunks::<24>().0[kind as usize];
        let price = |row: &[u16; 15], level: usize| -> i64 {
            if level < 11 {
                i64::from(row[level])
            } else {
                let category = match level {
                    11..=18 => 11,
                    19..=34 => 12,
                    35..=66 => 13,
                    _ => 14,
                };
                i64::from(row[category]) + i64::from(FIXED[level])
            }
        };
        let v = &levels.values;
        let mut previous = context;
        if start == 0 {
            let dc = v[0].unsigned_abs() as usize;
            total += price(&rows[previous], dc);
            previous = dc.min(2);
        }
        if let Some(mut keys) = keys
            && end > 1
        {
            if start == 1 {
                keys[0] = (keys[0] & !3) | context as u8;
            }
            for (row, key) in self.costs.triples[kind as usize].iter().zip(keys) {
                total += i64::from(row[key as usize]);
            }
            if end < 16 {
                previous = (v[end - 1].unsigned_abs() as usize).min(2);
                total += i64::from(self.costs.end_adjustment[kind as usize][end][previous]);
            }
            return total;
        }
        for (&value, &band) in v[1..end].iter().zip(&BANDS[1..]) {
            let level = value.unsigned_abs() as usize;
            total += price(&rows[band * 3 + previous], level);
            previous = level.min(2);
        }
        if end < 16 {
            total += cost(false, self.probabilities[kind.set(end, previous) * 11])
        }
        total
    }

    pub fn append(&mut self, tokens: &Tokens) {
        self.blocks.extend_from_slice(&tokens.blocks);
        let totals = |(&count, &new): (&u32, &u64)| u64::from(count >> 16) + (new >> 32) < 0xfffe;
        if self.counts.iter().zip(tokens.counts.iter()).all(totals) {
            for (count, &new) in self.counts.iter_mut().zip(tokens.counts.iter()) {
                *count += (new >> 32 << 16) as u32 + new as u32;
            }
            return;
        }
        for_blocks(&tokens.blocks, |levels, kind, context| {
            walk(levels, kind, context, |p, bit| {
                let Probability::Adaptive(set, node) = p else { return };
                let n = &mut self.counts.as_chunks_mut::<11>().0[set][node.min(9)];
                if *n >= 0xfffe_0000 {
                    *n = ((*n + 1) >> 1) & 0x7fff_7fff
                }
                *n += 0x10000 + u32::from(bit);
            });
        });
    }

    pub fn adapt(&mut self, final_pass: bool) {
        let mut changed = false;
        for (i, &n) in self.counts.iter().enumerate() {
            let ones = i64::from(n & 0xffff);
            let total = i64::from(n >> 16);
            let old = COEFFICIENTS[i];
            let new = if ones == 0 { 255 } else { (255 - ones * 255 / total) as u8 };
            let price = |p, update| {
                ones * cost(true, p) + (total - ones) * cost(false, p) + cost(update, COEFFICIENT_UPDATES[i])
            };
            self.probabilities[i] = if price(old, false) > price(new, true) + 8 * 256 { new } else { old };
            changed |= self.probabilities[i] != old;
        }
        if !final_pass && changed {
            update(&mut self.costs, &self.probabilities)
        }
    }

    pub fn header(&self, writer: &mut Writer) {
        for (i, &p) in self.probabilities.iter().enumerate() {
            if writer.put(p != COEFFICIENTS[i], COEFFICIENT_UPDATES[i]) {
                writer.bits(p.into(), 8)
            }
        }
    }

    pub fn tokens(&self) -> Vec<u8> {
        let mut writer = Writer::new();
        for_blocks(&self.blocks, |levels, kind, context| {
            if levels.used == 0 {
                writer.put(false, self.probabilities[kind.set(kind.start(), context) * 11]);
                return;
            }
            walk(levels, kind, context, |p, bit| {
                let probability = match p {
                    Probability::Adaptive(set, node) => self.probabilities.as_chunks::<11>().0[set][node],
                    Probability::Fixed(p) => p,
                };
                writer.put(bit, probability);
            });
        });
        writer.finish()
    }
}

pub struct Tokens {
    counts: Box<[u64; NODES]>,
    blocks: Vec<u8>,
}

impl Tokens {
    pub fn new() -> Self {
        Self { counts: Box::new([0; NODES]), blocks: Vec::new() }
    }

    pub fn record(&mut self, levels: &Levels, kind: Kind, context: usize) {
        let tag = (kind as u8) * 3 + context as u8;
        let used = levels.used;
        if used == 0 {
            self.blocks.push(tag | EMPTY);
        } else if used.count_ones() >= 4 && levels.values.iter().all(|&v| (-8..8).contains(&v)) {
            let packed: [u8; 8] =
                array::from_fn(|i| (levels.values[i] as u8 & 15) | ((levels.values[i + 8] as u8) << 4));
            self.blocks.push(tag | NIBBLES);
            self.blocks.extend_from_slice(&used.to_le_bytes());
            self.blocks.extend_from_slice(&packed);
        } else {
            self.blocks.push(tag);
            self.blocks.extend_from_slice(&used.to_le_bytes());
            let mut remaining = used;
            while remaining != 0 {
                let value = levels.values[remaining.trailing_zeros() as usize];
                self.blocks.extend_from_slice(&value.to_le_bytes());
                remaining &= remaining - 1;
            }
        }
        walk(levels, kind, context, |p, bit| {
            let Probability::Adaptive(set, node) = p else { return };
            let n = &mut self.counts.as_chunks_mut::<11>().0[set][node.min(9)];
            *n += (1 << 32) + u64::from(bit);
        });
    }
}

fn for_blocks(mut bytes: &[u8], mut visit: impl FnMut(&Levels, Kind, usize)) {
    while !bytes.is_empty() {
        let tag = bytes[0];
        let id = (tag & 15) as usize;
        let kind = [Kind::Details, Kind::Averages, Kind::Chroma, Kind::Luma][id / 3];
        let context = id % 3;
        bytes = &bytes[1..];
        if tag & EMPTY != 0 {
            visit(&Levels::default(), kind, context);
            continue;
        }
        let used = u16::from_le_bytes([bytes[0], bytes[1]]);
        bytes = &bytes[2..];
        let mut levels = Levels { used, ..Levels::default() };
        if tag & NIBBLES != 0 {
            for (i, &pair) in bytes[..8].iter().enumerate() {
                levels.values[i] = i16::from((pair << 4) as i8 >> 4);
                levels.values[i + 8] = i16::from(pair as i8 >> 4);
            }
            bytes = &bytes[8..];
        } else {
            let mut remaining = used;
            while remaining != 0 {
                levels.values[remaining.trailing_zeros() as usize] = i16::from_le_bytes([bytes[0], bytes[1]]);
                bytes = &bytes[2..];
                remaining &= remaining - 1;
            }
        }
        visit(&levels, kind, context);
    }
}

enum Probability {
    Adaptive(usize, usize),
    Fixed(u8),
}

fn walk(levels: &Levels, kind: Kind, context: usize, mut emit: impl FnMut(Probability, bool)) {
    use Probability::{Adaptive, Fixed};
    let mut context = context;
    let end = levels.len();
    let mut more = true;
    for (position, &value) in levels.values.iter().enumerate().skip(kind.start()) {
        let set = kind.set(position, context);
        if more {
            emit(Adaptive(set, 0), position < end);
            if position >= end {
                return;
            }
        }
        let level = value.unsigned_abs() as usize;
        emit(Adaptive(set, 1), level != 0);
        context = level.min(2);
        more = level != 0;
        if more {
            branches(level, |node, bit| emit(Adaptive(set, node), bit));
            extra_bits(level, |bit, p| emit(Fixed(p), bit));
            emit(Fixed(128), value < 0);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn counts_of_parts_equal_counts_one_by_one() {
        let mut state = 77u32;
        let mut next = |limit: u32| {
            state = state.wrapping_mul(1664525).wrapping_add(1013904223);
            (state >> 8) % limit
        };
        let (mut coefficients, mut expected) = (Coefficients::new(), [0u32; NODES]);
        for part in 0..60 {
            let mut tokens = Tokens::new();
            for _ in 0..if part % 7 == 3 { 9000 } else { 700 } {
                let kind = [Kind::Details, Kind::Averages, Kind::Chroma, Kind::Luma][next(4) as usize];
                let (largest, end) = ([1, 2, 9, 2000][next(4) as usize], next(17) as usize);
                let mut levels = Levels::default();
                for i in kind.start()..end.max(kind.start()) {
                    levels.values[i] = next(2 * largest + 1) as i16 - largest as i16;
                    levels.used |= u16::from(levels.values[i] != 0) << i;
                }
                let context = next(3) as usize;
                tokens.record(&levels, kind, context);
                walk(&levels, kind, context, |p, bit| {
                    let Probability::Adaptive(set, node) = p else { return };
                    let count = &mut expected[set * 11 + node.min(9)];
                    if *count >= 0xfffe_0000 {
                        *count = ((*count + 1) >> 1) & 0x7fff_7fff
                    }
                    *count += 0x10000 + u32::from(bit);
                });
            }
            coefficients.append(&tokens);
            assert!(coefficients.counts == expected, "part {part}");
        }
        assert!(expected.iter().any(|count| count & 0xffff > 0x7fff));
    }

    #[test]
    fn grouped_rates_match_individual_branches() {
        let mut coefficients = Coefficients::new();
        coefficients.probabilities = array::from_fn(|i| (i * 73 + 41) as u8);
        update(&mut coefficients.costs, &coefficients.probabilities);
        for kind in [Kind::Details, Kind::Averages, Kind::Chroma, Kind::Luma] {
            for context in 0..3 {
                for end in kind.start()..=16 {
                    for seed in 0..68 {
                        let mut levels = Levels::default();
                        let mut expected = 0;
                        let mut previous = context;
                        for i in kind.start()..end {
                            let level =
                                if seed < 64 { (seed >> (2 * ((i + 2) % 3))) & 3 } else { [11, 19, 35, 67][seed - 64] };
                            let level = if i + 1 == end { level.max(1) } else { level };
                            levels.values[i] = -(level as i16);
                            levels.used |= u16::from(level != 0) << i;
                            let p = &coefficients.probabilities[kind.set(i, previous) * 11..];
                            if previous != 0 || i == kind.start() {
                                expected += cost(true, p[0]);
                            }
                            expected += cost(level != 0, p[1]);
                            if level != 0 {
                                branches(level, |node, bit| expected += cost(bit, p[node]));
                                expected += i64::from(FIXED[level]);
                            }
                            previous = level.min(2);
                        }
                        if end < 16 {
                            expected += cost(false, coefficients.probabilities[kind.set(end, previous) * 11]);
                        }
                        assert_eq!(coefficients.rate(&levels, kind, context, None), expected);
                        if levels.values[1..].iter().all(|v| v.unsigned_abs() < 4) {
                            let keys = array::from_fn(|i| {
                                let values = &levels.values[3 * i..];
                                (values[0].unsigned_abs().min(2)
                                    | values[1].unsigned_abs() << 2
                                    | values[2].unsigned_abs() << 4
                                    | values[3].unsigned_abs() << 6) as u8
                            });
                            assert_eq!(coefficients.rate(&levels, kind, context, Some(keys)), expected);
                        }
                    }
                }
            }
        }
    }
}
