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
type Costs = [[u16; 68]; SETS];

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
    for (set, (row, p)) in costs.iter_mut().zip(probabilities.as_chunks::<11>().0.iter()).enumerate() {
        let more = if set % 3 == 0 { 0 } else { cost(true, p[0]) };
        row[0] = (cost(false, p[1]) + more) as u16;
        let base = cost(true, p[1]) + more;
        for (level, slot) in row.iter_mut().enumerate().skip(1) {
            let mut total = base;
            branches(level, |node, bit| total += cost(bit, p[node]));
            *slot = total as u16;
        }
    }
}

static INITIAL: LazyLock<Costs> = LazyLock::new(|| {
    let mut costs = [[0; 68]; SETS];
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

    #[inline]
    pub fn rate(&self, levels: &Levels, kind: Kind, context: usize) -> i64 {
        let mut set = kind.set(kind.start(), context);
        let first = self.probabilities[set * 11];
        if levels.used == 0 {
            return cost(false, first);
        }
        let mut total = if context == 0 { cost(true, first) } else { 0 };
        let fixed = &*FIXED;
        let end = levels.len();
        for (position, &value) in levels.values[..end].iter().enumerate().skip(kind.start()) {
            let level = value.unsigned_abs() as usize;
            total += i64::from(fixed[level]) + i64::from(self.costs[set][level.min(67)]);
            if position < 15 {
                set = kind.set(position + 1, level.min(2))
            }
        }
        if end < 16 {
            total += cost(false, self.probabilities[set * 11])
        }
        total
    }

    pub fn record(&mut self, levels: &Levels, kind: Kind, context: usize) {
        self.blocks.push((kind as u8) * 3 + context as u8);
        self.blocks.extend_from_slice(&levels.used.to_le_bytes());
        let mut remaining = levels.used;
        while remaining != 0 {
            let value = levels.values[remaining.trailing_zeros() as usize];
            self.blocks.extend_from_slice(&value.to_le_bytes());
            remaining &= remaining - 1;
        }
        walk(levels, kind, context, |p, bit| {
            let Probability::Adaptive(node) = p else { return };
            let index = if node % 11 == 10 { node - 1 } else { node };
            let n = &mut self.counts[index];
            if *n >= 0xfffe_0000 {
                *n = ((*n + 1) >> 1) & 0x7fff_7fff
            }
            *n += 0x10000 + u32::from(bit);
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
        let mut bytes = &self.blocks[..];
        while !bytes.is_empty() {
            let kind = [Kind::Details, Kind::Averages, Kind::Chroma, Kind::Luma][bytes[0] as usize / 3];
            let context = bytes[0] as usize % 3;
            let used = u16::from_le_bytes([bytes[1], bytes[2]]);
            bytes = &bytes[3..];
            let mut levels = Levels { used, ..Levels::default() };
            let mut remaining = used;
            while remaining != 0 {
                levels.values[remaining.trailing_zeros() as usize] = i16::from_le_bytes([bytes[0], bytes[1]]);
                bytes = &bytes[2..];
                remaining &= remaining - 1;
            }
            walk(&levels, kind, context, |p, bit| {
                let probability = match p {
                    Probability::Adaptive(i) => self.probabilities[i],
                    Probability::Fixed(p) => p,
                };
                writer.put(bit, probability);
            });
        }
        writer.finish()
    }
}

enum Probability {
    Adaptive(usize),
    Fixed(u8),
}

fn walk(levels: &Levels, kind: Kind, context: usize, mut emit: impl FnMut(Probability, bool)) {
    use Probability::{Adaptive, Fixed};
    let mut context = context;
    let end = levels.len();
    let mut more = true;
    for (position, &value) in levels.values.iter().enumerate().skip(kind.start()) {
        let base = kind.set(position, context) * 11;
        if more {
            emit(Adaptive(base), position < end);
            if position >= end {
                return;
            }
        }
        let level = value.unsigned_abs() as usize;
        emit(Adaptive(base + 1), level != 0);
        context = level.min(2);
        more = level != 0;
        if more {
            branches(level, |node, bit| emit(Adaptive(base + node), bit));
            extra_bits(level, |bit, p| emit(Fixed(p), bit));
            emit(Fixed(128), value < 0);
        }
    }
}
