use crate::{Coder, packets::Block, wavelet::Wave};

const AROUND: u32 = 0x1ef;
const NEAR: u32 = 0x3ffff;
const CENTERS: u32 = 0x2490;
const VISITED: u32 = 1 << 18;
const REFINED: u32 = 1 << 22;
const ALL_VISITED: u32 = 15 * VISITED;
const RUN: usize = 17;
const EVEN: usize = 18;
const MOST_PLANES: u32 = 30;

const RAW: u8 = 1;
const FORGET: u8 = 2;
const CAUSAL: u8 = 8;
const MARKED: u8 = 32;

const FIRST: [u8; 32] = {
    let mut states = [0; 32];
    states[0] = 4 << 1;
    states[RUN] = 3 << 1;
    states[EVEN] = 46 << 1;
    states
};

static ZEROS: [[u8; 512]; 3] = [zeros(0), zeros(1), zeros(2)];

const fn zeros(kind: usize) -> [u8; 512] {
    let mut table = [0; 512];
    let mut near = 0;
    while near < 512 {
        let bit = [
            near & 1,
            near >> 1 & 1,
            near >> 2 & 1,
            near >> 3 & 1,
            near >> 5 & 1,
            near >> 6 & 1,
            near >> 7 & 1,
            near >> 8 & 1,
        ];
        let corners = bit[0] + bit[2] + bit[5] + bit[7];
        let (mut across, mut down) = (bit[3] + bit[4], bit[1] + bit[6]);
        if kind == 1 {
            (across, down) = (down, across);
        }
        table[near] = if kind == 2 {
            let sides = across + down;
            match (corners, sides) {
                (0, 0) => 0,
                (0, 1) => 1,
                (0, _) => 2,
                (1, 0) => 3,
                (1, 1) => 4,
                (1, _) => 5,
                (2, 0) => 6,
                (2, _) => 7,
                _ => 8,
            }
        } else {
            match (across, down, corners) {
                (2, _, _) => 8,
                (1, 0, 0) => 5,
                (1, 0, _) => 6,
                (1, _, _) => 7,
                (_, 2, _) => 4,
                (_, 1, _) => 3,
                (_, _, 0) => 0,
                (_, _, 1) => 1,
                _ => 2,
            }
        };
        near += 1;
    }
    table
}

static SIGNS: [(u8, u8); 256] = {
    let mut table = [(0, 0); 256];
    let mut i = 0;
    while i < 256 {
        let mut sums = [0; 2];
        let mut side = 0;
        while side < 4 {
            if i >> side & 1 != 0 {
                sums[side / 2] += if i >> (side + 4) & 1 != 0 { -1 } else { 1 };
            }
            side += 1;
        }
        let turned = sums[0] < 0 || sums[0] == 0 && sums[1] < 0;
        let (across, down) = if turned { (-sums[0], -sums[1]) } else { (sums[0], sums[1]) };
        let context = match (across, down) {
            (0, 0) => 9,
            (0, _) => 10,
            (_, ..0) => 11,
            (_, 0) => 12,
            _ => 13,
        };
        table[i] = (context, turned as u8);
        i += 1;
    }
    table
};

trait Symbols: Clone {
    const CODED: bool;
    fn next(&mut self, state: &mut u8) -> usize;
}

impl Symbols for Coder<'_> {
    const CODED: bool = true;
    #[inline(always)]
    fn next(&mut self, state: &mut u8) -> usize {
        self.bit(state)
    }
}

#[derive(Clone)]
struct Plain<'a> {
    bytes: &'a [u8],
    last: u8,
    left: u32,
}

impl Symbols for Plain<'_> {
    const CODED: bool = false;
    fn next(&mut self, _: &mut u8) -> usize {
        if self.left == 0 {
            self.left = if self.last == 0xff { 7 } else { 8 };
            self.last = self.bytes.split_off_first().copied().unwrap_or(0xff);
        }
        self.left -= 1;
        usize::from(self.last >> self.left & 1)
    }
}

pub(crate) struct Field {
    width: usize,
    height: usize,
    line: usize,
    causal: bool,
    zeros: &'static [u8; 512],
    flags: Vec<u32>,
    signs: Vec<u8>,
    values: Vec<u32>,
    stripe_near: u64,
    stripe_sig: u64,
    stripes: usize,
}

impl Field {
    pub(crate) fn new() -> Self {
        Self {
            width: 0,
            height: 0,
            line: 0,
            causal: false,
            zeros: &ZEROS[0],
            flags: Vec::new(),
            signs: Vec::new(),
            values: Vec::new(),
            stripe_near: 0,
            stripe_sig: 0,
            stripes: 0,
        }
    }

    fn reset(&mut self, width: usize, height: usize, kind: usize, causal: bool) {
        let line = width + 2;
        let stripes = height.div_ceil(4);
        let grid = line * (stripes + 2);
        let values = width * stripes * 4;
        self.width = width;
        self.height = height;
        self.line = line;
        self.causal = causal;
        self.zeros = &ZEROS[kind];
        self.stripes = stripes;
        if stripes <= 64 {
            self.stripe_near = 0;
            self.stripe_sig = 0;
        } else {
            self.stripe_near = u64::MAX;
            self.stripe_sig = u64::MAX;
        }
        if self.flags.len() < grid {
            self.flags.resize(grid, 0);
        }
        self.flags[..grid].fill(0);
        if self.signs.len() < grid {
            self.signs.resize(grid, 0);
        }
        self.signs[..grid].fill(0);
        if self.values.len() < values {
            self.values.resize(values, 0);
        }
        self.values[..values].fill(0);
    }

    #[inline(always)]
    fn turn_on<Source: Symbols>(
        &mut self,
        source: &mut Source,
        states: &mut [u8; 32],
        (stripe, at, place, row): (usize, usize, usize, u32),
        flags: &mut u32,
        value: u32,
    ) {
        let near = *flags >> (3 * row);
        let negative = if Source::CODED {
            let sign = |at: usize, row: u32| usize::from(self.signs[at] >> row & 1);
            let on = |bit: u32| (near >> bit & 1) as usize;
            let index = on(3)
                | on(5) << 1
                | on(1) << 2
                | on(7) << 3
                | sign(at - 1, row + 1) << 4
                | sign(at + 1, row + 1) << 5
                | sign(at, row) << 6
                | sign(at, row + 2) << 7;
            let (context, turned) = SIGNS[index & 255];
            source.next(&mut states[usize::from(context & 31)]) as u8 ^ turned
        } else {
            source.next(&mut 0) as u8
        };
        *flags |= 1 << (3 * row + 4);
        self.flags[at - 1] |= 1 << (3 * row + 5);
        self.flags[at + 1] |= 1 << (3 * row + 3);
        self.signs[at] |= negative << (row + 1);
        if self.stripes <= 64 {
            let bit = 1u64 << stripe;
            self.stripe_sig |= bit;
            self.stripe_near |= bit;
        }
        if row == 0 && !self.causal {
            let above = at - self.line;
            self.flags[above - 1] |= 1 << 17;
            self.flags[above] |= 1 << 16;
            self.flags[above + 1] |= 1 << 15;
            self.signs[above] |= negative << 5;
            if self.stripes <= 64 && stripe > 0 {
                self.stripe_near |= 1u64 << (stripe - 1);
            }
        }
        if row == 3 {
            let below = at + self.line;
            self.flags[below - 1] |= 1 << 2;
            self.flags[below] |= 1 << 1;
            self.flags[below + 1] |= 1;
            self.signs[below] |= negative;
            if self.stripes <= 64 && stripe + 1 < self.stripes {
                self.stripe_near |= 1u64 << (stripe + 1);
            }
        }
        self.values[place + row as usize] = value | u32::from(negative) << 31;
    }

    fn spread<Source: Symbols>(&mut self, coder: &mut Source, states: &mut [u8; 32], value: u32) {
        if self.stripe_near == 0 {
            return;
        }
        let mut source = coder.clone();
        let zeros = self.zeros;
        let (width, height, line, stripes) = (self.width, self.height, self.line, self.stripes);
        let mut stripe = 0;
        while stripe < stripes {
            if stripes <= 64 {
                let remaining = self.stripe_near & (!0u64 << stripe);
                if remaining == 0 {
                    break;
                }
                stripe = remaining.trailing_zeros() as usize;
                if stripe >= stripes {
                    break;
                }
            }
            let start = (stripe + 1) * line + 1;
            let first = stripe * width * 4;
            let rows = (height - stripe * 4).min(4) as u32;
            if rows == 4 {
                for x in 0..width {
                    let at = start + x;
                    let old = self.flags[at];
                    if old & NEAR == 0 {
                        continue;
                    }
                    let mut flags = old;
                    let place = first + x * 4;
                    let near = flags;
                    if near & 0x10 == 0 && near & AROUND != 0 {
                        let context = zeros[(near & 511) as usize];
                        if source.next(&mut states[usize::from(context & 31)]) != 0 {
                            self.turn_on(&mut source, states, (stripe, at, place, 0), &mut flags, value);
                        }
                        flags |= VISITED;
                    }
                    let near = flags >> 3;
                    if near & 0x10 == 0 && near & AROUND != 0 {
                        let context = zeros[(near & 511) as usize];
                        if source.next(&mut states[usize::from(context & 31)]) != 0 {
                            self.turn_on(&mut source, states, (stripe, at, place, 1), &mut flags, value);
                        }
                        flags |= VISITED << 1;
                    }
                    let near = flags >> 6;
                    if near & 0x10 == 0 && near & AROUND != 0 {
                        let context = zeros[(near & 511) as usize];
                        if source.next(&mut states[usize::from(context & 31)]) != 0 {
                            self.turn_on(&mut source, states, (stripe, at, place, 2), &mut flags, value);
                        }
                        flags |= VISITED << 2;
                    }
                    let near = flags >> 9;
                    if near & 0x10 == 0 && near & AROUND != 0 {
                        let context = zeros[(near & 511) as usize];
                        if source.next(&mut states[usize::from(context & 31)]) != 0 {
                            self.turn_on(&mut source, states, (stripe, at, place, 3), &mut flags, value);
                        }
                        flags |= VISITED << 3;
                    }
                    if flags != old {
                        self.flags[at] = flags;
                    }
                }
            } else {
                for x in 0..width {
                    let at = start + x;
                    let old = self.flags[at];
                    if old & NEAR == 0 {
                        continue;
                    }
                    let mut flags = old;
                    for row in 0..rows {
                        let near = flags >> (3 * row);
                        if near & 0x10 != 0 || near & AROUND == 0 {
                            continue;
                        }
                        let context = zeros[(near & 511) as usize];
                        if source.next(&mut states[usize::from(context & 31)]) != 0 {
                            self.turn_on(&mut source, states, (stripe, at, first + x * 4, row), &mut flags, value);
                        }
                        flags |= VISITED << row;
                    }
                    if flags != old {
                        self.flags[at] = flags;
                    }
                }
            }
            stripe += 1;
        }
        *coder = source;
    }

    fn refine<Source: Symbols>(&mut self, coder: &mut Source, states: &mut [u8; 32], half: u32) {
        if self.stripe_sig == 0 {
            return;
        }
        let mut source = coder.clone();
        let (width, height, line, stripes) = (self.width, self.height, self.line, self.stripes);
        let neg_half = half.wrapping_neg();
        let mut mask = if stripes <= 64 { self.stripe_sig } else { 0 };
        let mut next_stripe = 0;
        loop {
            let stripe = if stripes <= 64 {
                if mask == 0 {
                    break;
                }
                let s = mask.trailing_zeros() as usize;
                mask &= mask - 1;
                if s >= stripes {
                    break;
                }
                s
            } else {
                if next_stripe >= stripes {
                    break;
                }
                let s = next_stripe;
                next_stripe += 1;
                s
            };
            let start = (stripe + 1) * line + 1;
            let first = stripe * width * 4;
            let rows = (height - stripe * 4).min(4) as u32;
            let flag_row = &mut self.flags[start..start + width];
            let values_row = self.values[first..first + width * 4].as_chunks_mut::<4>().0;
            if rows == 4 {
                for (flag, values) in flag_row.iter_mut().zip(values_row) {
                    let old = *flag;
                    if old & CENTERS == 0 {
                        continue;
                    }
                    let mut flags = old;
                    let mut check = |row: usize, shift: u32| {
                        let near = flags >> shift;
                        if near & 0x10 != 0 && flags & (VISITED << row) == 0 {
                            let context =
                                if flags & (REFINED << row) != 0 { 16 } else { 14 + usize::from(near & AROUND != 0) };
                            let more = source.next(&mut states[context]);
                            let delta = if more != 0 { half } else { neg_half };
                            values[row] = values[row].wrapping_add(delta);
                            flags |= REFINED << row;
                        }
                    };
                    check(0, 0);
                    check(1, 3);
                    check(2, 6);
                    check(3, 9);
                    if flags != old {
                        *flag = flags;
                    }
                }
            } else {
                for (flag, values) in flag_row.iter_mut().zip(values_row) {
                    let old = *flag;
                    if old & CENTERS == 0 {
                        continue;
                    }
                    let mut flags = old;
                    for row in 0..rows {
                        let near = flags >> (3 * row);
                        if near & 0x10 == 0 || flags & VISITED << row != 0 {
                            continue;
                        }
                        let context =
                            if flags & REFINED << row != 0 { 16 } else { 14 + usize::from(near & AROUND != 0) };
                        let more = source.next(&mut states[context]);
                        let delta = if more != 0 { half } else { neg_half };
                        values[row as usize] = values[row as usize].wrapping_add(delta);
                        flags |= REFINED << row;
                    }
                    if flags != old {
                        *flag = flags;
                    }
                }
            }
        }
        *coder = source;
    }

    fn finish(&mut self, coder: &mut Coder<'_>, states: &mut [u8; 32], value: u32) {
        let mut source = coder.clone();
        let zeros = self.zeros;
        let (width, height, line, stripes) = (self.width, self.height, self.line, self.stripes);
        for stripe in 0..stripes {
            let start = (stripe + 1) * line + 1;
            let first = stripe * width * 4;
            let rows = (height - stripe * 4).min(4) as u32;
            if rows == 4 {
                for x in 0..width {
                    let at = start + x;
                    let place = first + x * 4;
                    let old_flags = self.flags[at];
                    let mut flags = old_flags;
                    let mut row = 0;
                    if flags & (NEAR | ALL_VISITED) == 0 {
                        if source.bit(&mut states[RUN]) == 0 {
                            continue;
                        }
                        row = (source.uniform() << 1) as u32 | source.uniform() as u32;
                        self.turn_on(&mut source, states, (stripe, at, place, row), &mut flags, value);
                        row += 1;
                    }
                    if row == 0 {
                        let near = flags;
                        if near & 0x10 == 0 && flags & VISITED == 0 {
                            let context = zeros[(near & 511) as usize];
                            if source.bit(&mut states[usize::from(context & 31)]) != 0 {
                                self.turn_on(&mut source, states, (stripe, at, place, 0), &mut flags, value);
                            }
                        }
                    }
                    if row <= 1 {
                        let near = flags >> 3;
                        if near & 0x10 == 0 && flags & (VISITED << 1) == 0 {
                            let context = zeros[(near & 511) as usize];
                            if source.bit(&mut states[usize::from(context & 31)]) != 0 {
                                self.turn_on(&mut source, states, (stripe, at, place, 1), &mut flags, value);
                            }
                        }
                    }
                    if row <= 2 {
                        let near = flags >> 6;
                        if near & 0x10 == 0 && flags & (VISITED << 2) == 0 {
                            let context = zeros[(near & 511) as usize];
                            if source.bit(&mut states[usize::from(context & 31)]) != 0 {
                                self.turn_on(&mut source, states, (stripe, at, place, 2), &mut flags, value);
                            }
                        }
                    }
                    if row <= 3 {
                        let near = flags >> 9;
                        if near & 0x10 == 0 && flags & (VISITED << 3) == 0 {
                            let context = zeros[(near & 511) as usize];
                            if source.bit(&mut states[usize::from(context & 31)]) != 0 {
                                self.turn_on(&mut source, states, (stripe, at, place, 3), &mut flags, value);
                            }
                        }
                    }
                    let cleared = flags & !ALL_VISITED;
                    if cleared != old_flags {
                        self.flags[at] = cleared;
                    }
                }
            } else {
                for x in 0..width {
                    let at = start + x;
                    let place = first + x * 4;
                    let mut flags = self.flags[at];
                    for row in 0..rows {
                        let near = flags >> (3 * row);
                        if near & 0x10 == 0 && flags & VISITED << row == 0 {
                            let context = zeros[(near & 511) as usize];
                            if source.bit(&mut states[usize::from(context & 31)]) != 0 {
                                self.turn_on(&mut source, states, (stripe, at, place, row), &mut flags, value);
                            }
                        }
                    }
                    self.flags[at] = flags & !ALL_VISITED;
                }
            }
        }
        *coder = source;
    }
}

pub(crate) struct Job<'a, T> {
    pub data: &'a [u8],
    pub block: &'a Block,
    pub rows: Vec<&'a mut [T]>,
    pub kind: usize,
    pub planes: u32,
    pub shift: u32,
    pub step: f32,
    pub modes: u8,
}

impl<T: Wave> Job<'_, T> {
    pub fn cost(&self) -> usize {
        let passes: usize = self.block.pieces.iter().map(|piece| usize::from(piece.passes)).sum();
        self.block.area.count() * passes.div_ceil(2)
    }

    pub fn run(mut self, field: &mut Field, joined: &mut Vec<u8>) {
        let Some(mut plane) = (self.planes + self.shift).checked_sub(self.block.empty.into()) else { return };
        if plane == 0 || plane > MOST_PLANES {
            return;
        }
        let modes = self.modes;
        let (width, height) = (self.block.area.width(), self.block.area.height());
        field.reset(width, height, self.kind, modes & CAUSAL != 0);
        let mut states = FIRST;
        let mut done = 0;
        for pieces in self.block.pieces.chunk_by(|_, next| !next.first) {
            let part = |at: usize, size: u32| &self.data[at..at + size as usize];
            let bytes = if let [piece] = pieces {
                part(piece.at, piece.size)
            } else {
                joined.clear();
                pieces.iter().for_each(|piece| joined.extend_from_slice(part(piece.at, piece.size)));
                &joined[..]
            };
            let passes: u32 = pieces.iter().map(|piece| u32::from(piece.passes)).sum();
            let mut coder = Coder::new(bytes);
            let mut plain = Plain { bytes, last: 0, left: 0 };
            for _ in 0..passes {
                let (one, half) = (1 << plane, 1 << (plane - 1));
                let raw = modes & RAW != 0 && done >= 10;
                match (done % 3, raw) {
                    (1, false) => field.spread(&mut coder, &mut states, one | half),
                    (1, true) => field.spread(&mut plain, &mut states, one | half),
                    (2, false) => field.refine(&mut coder, &mut states, half),
                    (2, true) => field.refine(&mut plain, &mut states, half),
                    _ => {
                        field.finish(&mut coder, &mut states, one | half);
                        if modes & MARKED != 0 {
                            (0..4).for_each(|_| _ = coder.uniform());
                        }
                        plane -= 1;
                    }
                }
                done += 1;
                if modes & FORGET != 0 {
                    states = FIRST;
                }
                if plane == 0 {
                    break;
                }
            }
            if plane == 0 {
                break;
            }
        }
        self.write(field);
    }

    fn write(&mut self, field: &Field) {
        let shift = self.shift.min(31);
        let width = field.width;
        if shift == 0 {
            for (stripe, rows) in self.rows.chunks_mut(4).enumerate() {
                let line = field.values[stripe * width * 4..][..width * 4].as_chunks::<4>().0;
                for (ry, output) in rows.iter_mut().enumerate() {
                    for (output, values) in output.iter_mut().zip(line) {
                        let value = values[ry];
                        *output = T::value(value & !(1 << 31), value >> 31 != 0, self.step);
                    }
                }
            }
        } else {
            for (stripe, rows) in self.rows.chunks_mut(4).enumerate() {
                let line = field.values[stripe * width * 4..][..width * 4].as_chunks::<4>().0;
                for (ry, output) in rows.iter_mut().enumerate() {
                    for (output, values) in output.iter_mut().zip(line) {
                        let value = values[ry];
                        let mut size = value & !(1 << 31);
                        if size >> shift > 1 {
                            size >>= shift;
                        }
                        *output = T::value(size, value >> 31 != 0, self.step);
                    }
                }
            }
        }
    }
}
