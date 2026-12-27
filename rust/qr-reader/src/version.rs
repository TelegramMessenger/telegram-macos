use crate::correction::Correction;
use crate::message::QrMessage;

const CHECK_LENGTHS: [[usize; 40]; 4] = [
    [
        10, 16, 26, 18, 24, 16, 18, 22, 22, 26, 30, 22, 22, 24, 24, 28, 28, 26, 26, 26, 26, 28, 28, 28, 28, 28, 28, 28,
        28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28,
    ],
    [
        7, 10, 15, 20, 26, 18, 20, 24, 30, 18, 20, 24, 26, 30, 22, 24, 28, 30, 28, 28, 28, 28, 30, 30, 26, 28, 30, 30,
        30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30,
    ],
    [
        17, 28, 22, 16, 22, 28, 26, 26, 24, 28, 24, 28, 22, 24, 24, 30, 28, 28, 26, 28, 30, 24, 30, 30, 30, 30, 30, 30,
        30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30,
    ],
    [
        13, 22, 18, 26, 18, 24, 18, 22, 20, 24, 28, 26, 24, 20, 30, 24, 28, 28, 26, 30, 28, 30, 30, 30, 30, 28, 30, 30,
        30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30,
    ],
];

const BLOCK_COUNTS: [[usize; 40]; 4] = [
    [
        1, 1, 1, 2, 2, 4, 4, 4, 5, 5, 5, 8, 9, 9, 10, 10, 11, 13, 14, 16, 17, 17, 18, 20, 21, 23, 25, 26, 28, 29, 31,
        33, 35, 37, 38, 40, 43, 45, 47, 49,
    ],
    [
        1, 1, 1, 1, 1, 2, 2, 2, 2, 4, 4, 4, 4, 4, 6, 6, 6, 6, 7, 8, 8, 9, 9, 10, 12, 12, 12, 13, 14, 15, 16, 17, 18,
        19, 19, 20, 21, 22, 24, 25,
    ],
    [
        1, 1, 2, 4, 4, 4, 5, 6, 8, 8, 11, 11, 16, 16, 18, 16, 19, 21, 25, 25, 25, 34, 30, 32, 35, 37, 40, 42, 45, 48,
        51, 54, 57, 60, 63, 66, 70, 74, 77, 81,
    ],
    [
        1, 1, 2, 2, 4, 4, 6, 6, 8, 8, 8, 10, 12, 16, 12, 17, 16, 18, 21, 20, 23, 23, 25, 27, 29, 34, 34, 35, 38, 40,
        43, 45, 48, 51, 53, 56, 59, 62, 65, 68,
    ],
];

const MAXIMUM_DISTANCE: u32 = 3;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct QrVersion {
    number: usize,
    size: usize,
    centers: Vec<usize>,
}

impl QrVersion {
    pub const FORMATS: [u32; 32] = {
        let mut table = [0u32; 32];
        let mut format = 0u32;
        while format < 32 {
            let mut value = format << 10;
            let mut bit = 5u32;
            while bit > 0 {
                bit -= 1;
                if ((value >> (bit + 10)) & 1) == 1 {
                    value ^= 0x537 << bit;
                }
            }
            table[format as usize] = value ^ (format << 10) ^ 0x5412;
            format += 1;
        }
        table
    };

    pub fn new(number: usize) -> Option<Self> {
        if !(1..=40).contains(&number) {
            return None;
        }
        let size = number * 4 + 17;
        let count = if number == 1 { 0 } else { number / 7 + 2 };
        let denom = (count * 4).saturating_sub(4).max(1);
        let step = ((number * 8 + count * 3 + 5) / denom) * 2;
        let mut centers = Vec::with_capacity(count);
        for i in 0..count {
            centers.push(if i == 0 { 6 } else { size - 7 - (count - 1 - i) * step });
        }
        Some(Self { number, size, centers })
    }

    pub fn number(&self) -> usize {
        self.number
    }

    pub fn size(&self) -> usize {
        self.size
    }

    pub fn centers(&self) -> &[usize] {
        &self.centers
    }

    pub fn blocks(&self, level: usize) -> Option<(usize, usize)> {
        if level >= 4 {
            return None;
        }
        Some((BLOCK_COUNTS[level][self.number - 1], CHECK_LENGTHS[level][self.number - 1]))
    }

    pub(crate) fn is_corner(&self, x: usize, y: usize) -> bool {
        (x < 9 && y < 9) || (x < 9 && y >= self.size - 9) || (x >= self.size - 9 && y < 9)
    }

    pub fn message(&self, modules: &[bool]) -> Option<QrMessage> {
        if modules.len() < self.size * self.size {
            return None;
        }
        let mut copy0 = 0u32;
        let mut copy1 = 0u32;
        for bit in 0..15 {
            let (x0, y0) = if bit < 8 {
                (8, if bit < 6 { bit } else { bit + 1 })
            } else {
                (if bit == 8 { 7 } else { 14 - bit }, 8)
            };
            let (x1, y1) = if bit < 8 { (self.size - 1 - bit, 8) } else { (8, self.size - 15 + bit) };
            if modules[y0 * self.size + x0] {
                copy0 |= 1 << bit;
            }
            if modules[y1 * self.size + x1] {
                copy1 |= 1 << bit;
            }
        }
        let mut scored: [(usize, u32); 32] = std::array::from_fn(|idx| {
            let expected = Self::FORMATS[idx];
            let d0 = (expected ^ copy0).count_ones();
            let d1 = (expected ^ copy1).count_ones();
            (idx, d0.min(d1))
        });
        scored.sort_by_key(|&(_, dist)| dist);
        for &(format, distance) in scored.iter().take(2) {
            if distance > MAXIMUM_DISTANCE {
                continue;
            }
            if let Some(data) = self.data(modules, format >> 3, format & 7)
                && let Some(message) = QrMessage::decode(&data, self.number)
            {
                return Some(message);
            }
        }
        None
    }

    fn data(&self, modules: &[bool], level: usize, mask: usize) -> Option<Vec<u8>> {
        let codewords = self.codewords(modules, mask);
        let (count, check_length) = self.blocks(level)?;
        let short_len = codewords.len() / count;
        let shared = short_len.checked_sub(check_length)? * count;
        let long = codewords.len() % count;
        let mut blocks: Vec<Vec<u8>> = (0..count).map(|_| Vec::with_capacity(short_len + 1)).collect();
        for (index, &codeword) in codewords.iter().enumerate() {
            let block = if index < shared {
                index % count
            } else if index < shared + long {
                count - long + index - shared
            } else {
                (index - shared - long) % count
            };
            blocks[block].push(codeword);
        }
        let mut result = Vec::with_capacity(codewords.len().saturating_sub(count * check_length));
        let maximum_errors = check_length / 2 - usize::from(check_length <= 10);
        for block in &blocks {
            let corrected = Correction::corrected(block, check_length, maximum_errors)?;
            result.extend_from_slice(&corrected[..corrected.len() - check_length]);
        }
        Some(result)
    }

    fn codewords(&self, modules: &[bool], mask: usize) -> Vec<u8> {
        let size = self.size;
        let mut near = [false; 177];
        for place in 0..size {
            near[place] = self.centers.iter().any(|&c| c.abs_diff(place) <= 2);
        }
        let mut result = Vec::with_capacity((size * size) / 8);
        let mut codeword = 0u8;
        let mut count = 0usize;
        let mut pair = size - 1;
        while pair > 0 {
            let right = if pair > 6 { pair } else { pair - 1 };
            let upward = ((right + 1) & 2) == 0;
            for step in 0..size {
                let y = if upward { size - 1 - step } else { step };
                for x in [right, right - 1] {
                    if self.is_fixed(x, y, &near) {
                        continue;
                    }
                    let bit = u8::from(modules[y * size + x] != Self::is_masked(x, y, mask));
                    codeword = (codeword << 1) | bit;
                    count += 1;
                    if (count & 7) == 0 {
                        result.push(codeword);
                        codeword = 0;
                    }
                }
            }
            if pair < 2 {
                break;
            }
            pair -= 2;
        }
        result
    }

    #[inline(always)]
    fn is_fixed(&self, x: usize, y: usize, near: &[bool; 177]) -> bool {
        if x == 6 || y == 6 || (x < 9 && y < 9) || (x < 9 && y >= self.size - 8) || (x >= self.size - 8 && y < 9) {
            return true;
        }
        if self.number >= 7 && ((x < 6 && y >= self.size - 11) || (y < 6 && x >= self.size - 11)) {
            return true;
        }
        near[x] && near[y] && !self.is_corner(x, y)
    }

    #[inline(always)]
    pub fn is_masked(x: usize, y: usize, mask: usize) -> bool {
        match mask {
            0 => (x + y) % 2 == 0,
            1 => y % 2 == 0,
            2 => x % 3 == 0,
            3 => (x + y) % 3 == 0,
            4 => (x / 3 + y / 2) % 2 == 0,
            5 => (x * y) % 2 + (x * y) % 3 == 0,
            6 => ((x * y) % 2 + (x * y) % 3) % 2 == 0,
            _ => ((x + y) % 2 + (x * y) % 3) % 2 == 0,
        }
    }
}
