use crate::Correction;

const CHECK_LENGTHS: [[u8; 40]; 4] = [
    [
        7, 10, 15, 20, 26, 18, 20, 24, 30, 18, 20, 24, 26, 30, 22, 24, 28, 30, 28, 28, 28, 28, 30, 30, 26, 28, 30, 30,
        30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30,
    ],
    [
        10, 16, 26, 18, 24, 16, 18, 22, 22, 26, 30, 22, 22, 24, 24, 28, 28, 26, 26, 26, 26, 28, 28, 28, 28, 28, 28, 28,
        28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28,
    ],
    [
        13, 22, 18, 26, 18, 24, 18, 22, 20, 24, 28, 26, 24, 20, 30, 24, 28, 28, 26, 30, 28, 30, 30, 30, 30, 28, 30, 30,
        30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30,
    ],
    [
        17, 28, 22, 16, 22, 28, 26, 26, 24, 28, 24, 28, 22, 24, 24, 30, 28, 28, 26, 28, 30, 24, 30, 30, 30, 30, 30, 30,
        30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30,
    ],
];
const BLOCK_COUNTS: [[u8; 40]; 4] = [
    [
        1, 1, 1, 1, 1, 2, 2, 2, 2, 4, 4, 4, 4, 4, 6, 6, 6, 6, 7, 8, 8, 9, 9, 10, 12, 12, 12, 13, 14, 15, 16, 17, 18,
        19, 19, 20, 21, 22, 24, 25,
    ],
    [
        1, 1, 1, 2, 2, 4, 4, 4, 5, 5, 5, 8, 9, 9, 10, 10, 11, 13, 14, 16, 17, 17, 18, 20, 21, 23, 25, 26, 28, 29, 31,
        33, 35, 37, 38, 40, 43, 45, 47, 49,
    ],
    [
        1, 1, 2, 2, 4, 4, 6, 6, 8, 8, 8, 10, 12, 16, 12, 17, 16, 18, 21, 20, 23, 23, 25, 27, 29, 34, 34, 35, 38, 40,
        43, 45, 48, 51, 53, 56, 59, 62, 65, 68,
    ],
    [
        1, 1, 2, 4, 4, 4, 5, 6, 8, 8, 11, 11, 16, 16, 18, 16, 19, 21, 25, 25, 25, 34, 30, 32, 35, 37, 40, 42, 45, 48,
        51, 54, 57, 60, 63, 66, 70, 74, 77, 81,
    ],
];

#[derive(Clone, Copy)]
pub struct Version(pub usize);

impl Version {
    pub fn size(self) -> usize {
        self.0 * 4 + 17
    }

    pub fn centers(self) -> impl Iterator<Item = usize> + Clone {
        let count = if self.0 == 1 { 0 } else { self.0 / 7 + 2 };
        let step = (self.0 * 8 + count * 3 + 5) / (count * 4).saturating_sub(4).max(1) * 2;
        let last = self.size() - 7;
        (0..count).map(move |index| if index == 0 { 6 } else { last - (count - 1 - index) * step })
    }

    pub fn blocks(self, correction: Correction) -> (usize, usize) {
        let (level, index) = (correction as usize, self.0 - 1);
        (usize::from(BLOCK_COUNTS[level][index]), usize::from(CHECK_LENGTHS[level][index]))
    }

    pub fn codeword_count(self) -> usize {
        let mut count = (16 * self.0 + 128) * self.0 + 64;
        if self.0 >= 2 {
            let alignments = self.0 / 7 + 2;
            count -= (25 * alignments - 10) * alignments - 55;
        }
        if self.0 >= 7 {
            count -= 36;
        }
        count / 8
    }

    pub fn data_length(self, correction: Correction) -> usize {
        let (count, check_length) = self.blocks(correction);
        self.codeword_count() - count * check_length
    }
}
