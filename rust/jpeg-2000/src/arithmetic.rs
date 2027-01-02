const STATES: [(u32, u8, u8, bool); 47] = [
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

const TABLE: [u32; 128] = {
    let mut table = [0; 128];
    let mut i = 0;
    while i < 94 {
        let (size, more, less, turns) = STATES[i / 2];
        let bit = (i % 2) as u32;
        let less = (less as u32) << 1 | bit ^ turns as u32;
        table[i] = size << 16 | ((more as u32) << 1 | bit) << 8 | less;
        i += 1;
    }
    table
};

#[derive(Clone)]
pub struct Coder<'a> {
    bytes: &'a [u8],
    code: u32,
    range: u32,
    count: u32,
}

impl<'a> Coder<'a> {
    pub fn new(bytes: &'a [u8]) -> Self {
        let first = u32::from(bytes.first().copied().unwrap_or(0xff));
        let mut coder = Self { bytes, code: first << 16, range: 0x8000, count: 0 };
        coder.read();
        coder.code <<= 7;
        coder.count -= 7;
        coder
    }

    #[inline(always)]
    fn read(&mut self) {
        if let &[b0, b1, ..] = self.bytes
            && b0 != 0xff
        {
            self.bytes = &self.bytes[1..];
            self.code = self.code.wrapping_add(u32::from(b1) << 8);
            self.count = 8;
            return;
        }
        self.read_slow();
    }

    #[inline(never)]
    fn read_slow(&mut self) {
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

    #[inline(always)]
    fn renew_code(&mut self, code: u32, shift: u32) {
        let count = self.count;
        if shift <= count {
            self.code = code << shift;
            self.count = count - shift;
        } else {
            self.renew_slow(code, shift);
        }
    }

    #[inline(never)]
    fn renew_slow(&mut self, code: u32, mut shift: u32) {
        self.code = code;
        while shift > self.count {
            shift -= self.count;
            self.code <<= self.count;
            self.read();
        }
        self.code <<= shift;
        self.count -= shift;
    }

    #[inline(always)]
    pub fn bit(&mut self, state: &mut u8) -> usize {
        let s = *state;
        let entry = TABLE[usize::from(s & 127)];
        let size = entry >> 16;
        let size_shifted = size << 16;
        let bit = usize::from(s & 1);
        let range = self.range - size;
        let code = self.code;
        let lps_sub = code < size_shifted;
        if range & 0x8000 != 0 && !lps_sub {
            self.range = range;
            self.code = code - size_shifted;
            return bit;
        }
        let switched = lps_sub ^ (range < size);
        let new_range = std::hint::select_unpredictable(lps_sub, size, range);
        let new_code = std::hint::select_unpredictable(lps_sub, code, code.wrapping_sub(size_shifted));
        *state = std::hint::select_unpredictable(switched, entry as u8, (entry >> 8) as u8);
        let shift = new_range.leading_zeros() - 16;
        self.range = new_range << shift;
        self.renew_code(new_code, shift);
        bit ^ usize::from(switched)
    }

    #[inline(always)]
    pub(crate) fn uniform(&mut self) -> usize {
        const SIZE: u32 = 0x5601;
        const SIZE_SHIFTED: u32 = SIZE << 16;
        let range = self.range - SIZE;
        let code = self.code;
        let lps_sub = code < SIZE_SHIFTED;
        if range & 0x8000 != 0 && !lps_sub {
            self.range = range;
            self.code = code - SIZE_SHIFTED;
            return 0;
        }
        let switched = lps_sub ^ (range < SIZE);
        let new_range = std::hint::select_unpredictable(lps_sub, SIZE, range);
        let new_code = std::hint::select_unpredictable(lps_sub, code, code.wrapping_sub(SIZE_SHIFTED));
        let shift = new_range.leading_zeros() - 16;
        self.range = new_range << shift;
        self.renew_code(new_code, shift);
        usize::from(switched)
    }
}
