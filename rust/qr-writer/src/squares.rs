use crate::Correction;
use crate::version::Version;

pub type Marks<const W: usize> = [[u64; W]; 2];
pub type Lanes = [u64; 8];

pub const PATTERNS: [[[Lanes; 3]; 12]; 2] = {
    let mut patterns = [[[[0; 8]; 3]; 12]; 2];
    let mut index = 0;
    while index < 2 * 12 * 192 * 8 {
        let (side, line, place, mask) = (index / (12 * 192 * 8), index / (192 * 8) % 12, index / 8 % 192, index % 8);
        let (x, y) = if side == 0 { (place, line) } else { (line, place) };
        if is_masked(x, y, mask) {
            patterns[side][line][place / 64][mask] |= 1 << (place % 64);
        }
        index += 1;
    }
    patterns
};

const fn is_masked(x: usize, y: usize, mask: usize) -> bool {
    match mask {
        0 => (x + y).is_multiple_of(2),
        1 => y.is_multiple_of(2),
        2 => x.is_multiple_of(3),
        3 => (x + y).is_multiple_of(3),
        4 => (x / 3 + y / 2).is_multiple_of(2),
        5 => x * y % 2 + x * y % 3 == 0,
        6 => (x * y % 2 + x * y % 3).is_multiple_of(2),
        _ => ((x + y) % 2 + x * y % 3).is_multiple_of(2),
    }
}

pub fn format_marks<const W: usize>(size: usize, correction: Correction) -> [Marks<W>; 8] {
    let level = match correction {
        Correction::Low => 1,
        Correction::Medium => 0,
        Correction::Quartile => 3,
        Correction::High => 2,
    };
    std::array::from_fn(|mask| {
        let format = level << 3 | mask;
        let check = (0..5).rev().fold(format << 10, |rest, bit| rest ^ ((rest >> (bit + 10) & 1) * (0x537 << bit)));
        let bits = (format << 10 | check) ^ 0x5412;
        let [mut row, mut column] = [[0; W]; 2];
        let set = |line: &mut [u64; W], place: usize, bit: usize| {
            line[place / 64] |= (bits as u64 >> bit & 1) << (place % 64);
        };
        for bit in 0..8 {
            set(&mut row, size - 1 - bit, bit);
            set(&mut column, if bit < 6 { bit } else { bit + 1 }, bit);
        }
        for bit in 8..15 {
            set(&mut row, if bit == 8 { 7 } else { 14 - bit }, bit);
            set(&mut column, size - 15 + bit, bit);
        }
        set(&mut row, 8, 7);
        column[(size - 8) / 64] |= 1 << ((size - 8) % 64);
        [row, column]
    })
}

pub struct Canvas<const W: usize> {
    pub free: Vec<[u64; W]>,
    pub lines: [Vec<[u64; W]>; 2],
}

fn fill<const W: usize>(line: &mut [u64; W], place: usize, bits: u64) {
    line[place / 64] |= bits << (place % 64);
    if place / 64 + 1 < W {
        line[place / 64 + 1] |= bits >> 1 >> (63 - place % 64);
    }
}

fn inside(size: usize, word: usize) -> u64 {
    u64::MAX >> (64 - (size - word * 64).min(64))
}

impl<const W: usize> Canvas<W> {
    pub fn new(version: Version, codewords: &[u8]) -> Canvas<W> {
        let size = version.size();
        let mut taken = vec![[0; W]; size];
        let mut columns = vec![[0; W]; size];
        draw_patterns(version, &mut taken, &mut columns);
        let mut free = taken;
        for line in &mut free {
            for (word, bits) in line.iter_mut().enumerate() {
                *bits = !*bits & inside(size, word);
            }
        }
        let mut rows = columns.clone();
        place(codewords, &free, &mut columns);
        add_transposed(&columns, &mut rows);
        for line in rows.iter_mut().skip(1).step_by(2).chain(columns.iter_mut().skip(1).step_by(2)) {
            line[W - 1] |= u64::MAX << (size % 64);
        }
        Canvas { free, lines: [rows, columns] }
    }

    pub fn masked_rows(&self, mask: usize, [row, column]: &Marks<W>) -> Vec<u64> {
        let mut result = Vec::with_capacity(self.free.len() * W);
        for (y, (line, free)) in self.lines[0].iter().zip(&self.free).enumerate() {
            let mut line: [u64; W] =
                std::array::from_fn(|word| line[word] ^ PATTERNS[0][y % 12][word][mask] & free[word]);
            line[0] |= (column[y / 64] >> (y % 64) & 1) << 8;
            if y == 8 {
                (0..W).for_each(|word| line[word] |= row[word]);
            }
            result.extend(line);
        }
        result
    }
}

fn draw_patterns<const W: usize>(version: Version, taken: &mut [[u64; W]], dark: &mut [[u64; W]]) {
    const FINDER: [u64; 8] = [0x7F, 0x41, 0x5D, 0x5D, 0x5D, 0x41, 0x7F, 0];
    const ALIGNMENT: [u64; 5] = [0x1F, 0x11, 0x15, 0x11, 0x1F];
    let size = version.size();
    taken[6] = std::array::from_fn(|word| inside(size, word));
    dark[6] = taken[6].map(|bits| bits & 0x5555_5555_5555_5555);
    for y in 0..size {
        fill(&mut taken[y], 6, 1);
        dark[y][0] |= (y as u64 + 1) % 2 * 0x40;
        if y < 9 {
            fill(&mut taken[y], size - 8, 0xFF);
        }
        if y < 9 || y >= size - 8 {
            fill(&mut taken[y], 0, 0x1FF);
        }
    }
    let mut stamp = |x: usize, y: usize, width: usize, bits: u64| {
        let mut covered = [0; W];
        fill(&mut covered, x, (1 << width) - 1);
        for word in 0..W {
            taken[y][word] |= covered[word];
            dark[y][word] &= !covered[word];
        }
        fill(&mut dark[y], x, bits);
    };
    for (y, bits) in FINDER.into_iter().enumerate() {
        stamp(0, y, 8, bits);
        stamp(size - 8, y, 8, bits << 1);
        stamp(0, size - 1 - y, 8, bits);
    }
    let last = version.centers().last();
    for center_y in version.centers() {
        for center_x in version.centers() {
            let (near, far) = (center_x.min(center_y), center_x.max(center_y));
            if near > 6 || far > 6 && Some(far) != last {
                for (line, bits) in ALIGNMENT.into_iter().enumerate() {
                    stamp(center_x - 2, center_y - 2 + line, 5, bits);
                }
            }
        }
    }
    if version.0 >= 7 {
        let check = (0..12).fold(version.0, |check, _| (check << 1) ^ ((check >> 11) * 0x1F25));
        let bits = (version.0 << 12 | check) as u64;
        for index in 0..18 {
            let (near, far) = (index / 3, size - 11 + index % 3);
            stamp(far, near, 1, bits >> index & 1);
            stamp(near, far, 1, bits >> index & 1);
        }
    }
}

fn every_second(bits: u64) -> u64 {
    let bits = bits & 0x5555_5555_5555_5555;
    let bits = (bits | bits >> 1) & 0x3333_3333_3333_3333;
    let bits = (bits | bits >> 2) & 0x0F0F_0F0F_0F0F_0F0F;
    let bits = (bits | bits >> 4) & 0x00FF_00FF_00FF_00FF;
    let bits = (bits | bits >> 8) & 0x0000_FFFF_0000_FFFF;
    (bits | bits >> 16) & 0xFFFF_FFFF
}

fn place<const W: usize>(codewords: &[u8], free: &[[u64; W]], columns: &mut [[u64; W]]) {
    let mut streams = vec![[0; 2]; codewords.len() / 16 + 2];
    for (index, part) in codewords.as_chunks::<8>().0.iter().enumerate() {
        let bits = u64::from_be_bytes(*part).reverse_bits();
        for (side, stream) in streams[index / 2].iter_mut().enumerate() {
            *stream |= every_second(bits >> side) << (index % 2 * 32);
        }
    }
    let read = |at: usize| {
        let (side, word, shift) = (at % 2, at / 128, at / 2 % 64);
        streams[word][side] >> shift | streams[word + 1][side] << 1 << (63 - shift)
    };
    let mut at = 0;
    for (pair, right) in (8..free.len()).rev().step_by(2).chain([5, 3, 1]).enumerate() {
        let upward = pair % 2 == 0;
        let turned = |bits: u64| if upward { bits.reverse_bits() } else { bits };
        for step in 0..W {
            let word = if upward { W - 1 - step } else { step };
            let mut open = [right, right - 1].map(|x| turned(free[x][word]));
            let mut bits = [0; 2];
            while open[0] | open[1] != 0 {
                let low = (open[0] | open[1]).trailing_zeros();
                let run = (open[0] & open[1]) >> low;
                if run & 1 == 1 {
                    let taken = (u64::MAX >> (64 - run.trailing_ones())) << low;
                    for side in 0..2 {
                        bits[side] |= read(at + side) << low & taken;
                        open[side] &= !taken;
                    }
                    at += run.trailing_ones() as usize * 2;
                } else {
                    let side = usize::from(open[0] >> low & 1 == 0);
                    bits[side] |= (read(at) & 1) << low;
                    open[side] &= !(1 << low);
                    at += 1;
                }
            }
            for side in 0..2 {
                columns[right - side][word] |= turned(bits[side]);
            }
        }
    }
}

fn add_transposed<const W: usize>(lines: &[[u64; W]], result: &mut [[u64; W]]) {
    for (group, part) in lines.chunks(64).enumerate() {
        for word in 0..W {
            let mut block = [0; 64];
            for (bits, line) in block.iter_mut().zip(part) {
                *bits = line[word];
            }
            let (mut half, mut mask) = (32, u64::MAX >> 32);
            while half > 0 {
                for pair in block.chunks_exact_mut(half * 2) {
                    let (first, second) = pair.split_at_mut(half);
                    for (first, second) in first.iter_mut().zip(second) {
                        let swapped = (*first >> half ^ *second) & mask;
                        *first ^= swapped << half;
                        *second ^= swapped;
                    }
                }
                half /= 2;
                mask ^= mask << half;
            }
            for (line, bits) in result[word * 64..].iter_mut().zip(block) {
                line[group] |= bits;
            }
        }
    }
}
