use super::{Result, check};

const TABLE: [(u32, u8, u8, bool); 47] = [
    (0x5601, 1, 1, true),
    (0x3401, 2, 6, false),
    (0x1801, 3, 9, false),
    (0x0AC1, 4, 12, false),
    (0x0521, 5, 29, false),
    (0x0221, 38, 33, false),
    (0x5601, 7, 6, true),
    (0x5401, 8, 14, false),
    (0x4801, 9, 14, false),
    (0x3801, 10, 14, false),
    (0x3001, 11, 17, false),
    (0x2401, 12, 18, false),
    (0x1C01, 13, 20, false),
    (0x1601, 29, 21, false),
    (0x5601, 15, 14, true),
    (0x5401, 16, 14, false),
    (0x5101, 17, 15, false),
    (0x4801, 18, 16, false),
    (0x3801, 19, 17, false),
    (0x3401, 20, 18, false),
    (0x3001, 21, 19, false),
    (0x2801, 22, 19, false),
    (0x2401, 23, 20, false),
    (0x2201, 24, 21, false),
    (0x1C01, 25, 22, false),
    (0x1801, 26, 23, false),
    (0x1601, 27, 24, false),
    (0x1401, 28, 25, false),
    (0x1201, 29, 26, false),
    (0x1101, 30, 27, false),
    (0x0AC1, 31, 28, false),
    (0x09C1, 32, 29, false),
    (0x08A1, 33, 30, false),
    (0x0521, 34, 31, false),
    (0x0441, 35, 32, false),
    (0x02A1, 36, 33, false),
    (0x0221, 37, 34, false),
    (0x0141, 38, 35, false),
    (0x0111, 39, 36, false),
    (0x0085, 40, 37, false),
    (0x0049, 41, 38, false),
    (0x0025, 42, 39, false),
    (0x0015, 43, 40, false),
    (0x0009, 44, 41, false),
    (0x0005, 45, 42, false),
    (0x0001, 45, 43, false),
    (0x5601, 46, 46, false),
];

pub(super) struct Coder<'a> {
    bytes: &'a [u8],
    code: u32,
    range: u32,
    count: u32,
}

impl<'a> Coder<'a> {
    pub(super) fn new(bytes: &'a [u8]) -> Self {
        let first = u32::from(bytes.first().copied().unwrap_or(0xff));
        let mut coder = Self { bytes, code: first << 16, range: 0x8000, count: 0 };
        coder.read();
        coder.code <<= 7;
        coder.count -= 7;
        coder
    }

    fn read(&mut self) {
        let tagged = self.bytes.first().copied().unwrap_or(0xff) == 0xff;
        let next = self.bytes.get(1).copied().unwrap_or(0xff);
        if tagged && next > 0x8f {
            self.code = self.code.wrapping_add(0xff00);
            self.count = 8;
        } else {
            self.bytes = &self.bytes[1..];
            self.code = self.code.wrapping_add(u32::from(next) << (8 + u32::from(tagged)));
            self.count = 8 - u32::from(tagged);
        }
    }

    #[inline]
    pub(super) fn bit(&mut self, states: &mut [u8], index: usize) -> usize {
        let state = &mut states[index];
        let (size, more, less, turns) = TABLE[usize::from(*state >> 1)];
        let bit = *state & 1;
        self.range -= size;
        let switched = if self.code >> 16 < size {
            let switched = self.range >= size;
            self.range = size;
            switched
        } else {
            self.code -= size << 16;
            if self.range & 0x8000 != 0 {
                return usize::from(bit);
            }
            self.range < size
        };
        *state = if switched { (less << 1) | (bit ^ u8::from(turns)) } else { (more << 1) | bit };
        let mut shift = self.range.leading_zeros() - 16;
        self.range <<= shift;
        while shift > self.count {
            shift -= self.count;
            self.code <<= self.count;
            self.read();
        }
        self.code <<= shift;
        self.count -= shift;
        usize::from(bit ^ u8::from(switched))
    }

    pub(super) fn number(&mut self, states: &mut [u8]) -> Result<Option<i64>> {
        let mut path = 1;
        let mut next = || {
            let bit = self.bit(states, path);
            path = if path < 256 { path << 1 | bit } else { (path << 1 | bit) & 511 | 256 };
            bit as i64
        };
        let negative = next() != 0;
        let (size, base) =
            [(2, 0), (4, 4), (6, 20), (8, 84), (12, 340)].into_iter().find(|_| next() == 0).unwrap_or((32, 4436));
        let value = (0..size).fold(0, |v, _| (v << 1) | next()) + base;
        check(value < 1 << 31)?;
        Ok(if negative { (value != 0).then_some(-value) } else { Some(value) })
    }

    pub(super) fn symbol(&mut self, states: &mut [u8], size: usize) -> usize {
        let mut path = 1;
        for _ in 0..size {
            path = (path << 1) | self.bit(states, path);
        }
        path - (1 << size)
    }
}
