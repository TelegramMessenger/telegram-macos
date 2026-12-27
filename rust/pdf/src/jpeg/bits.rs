const FAST: usize = 9;

pub(super) struct Codes {
    lookup: [u16; 1 << FAST],
    first: [usize; 16],
    offsets: [usize; 17],
    symbols: Vec<u8>,
}

impl Codes {
    pub(super) fn new(counts: &[u8], symbols: &[u8]) -> Option<Self> {
        let mut codes = Self { lookup: [0; 1 << FAST], first: [0; 16], offsets: [0; 17], symbols: symbols.to_vec() };
        let mut next = 0;
        for (i, &count) in counts.iter().enumerate() {
            let size = i + 1;
            let end = next + count as usize;
            if end > 1 << size {
                return None;
            }
            codes.first[i] = next;
            codes.offsets[size] = codes.offsets[i] + count as usize;
            if size <= FAST {
                let start = next << (FAST - size);
                let stop = end << (FAST - size);
                let slots = codes.lookup[start..stop].chunks_exact_mut(1 << (FAST - size));
                for (chunk, &symbol) in slots.zip(&symbols[codes.offsets[i]..]) {
                    chunk.fill((size as u16) << 8 | symbol as u16);
                }
            }
            next = end * 2;
        }
        Some(codes)
    }

    fn long_code(&self, bits: usize) -> (usize, u8) {
        for i in FAST..16 {
            let index = (bits >> (15 - i)).wrapping_sub(self.first[i]);
            if index < self.offsets[i + 1] - self.offsets[i] {
                return (i + 1, self.symbols[self.offsets[i] + index]);
            }
        }
        (1, 0)
    }
}

pub(super) struct Reader<'a> {
    bytes: &'a [u8],
    pub(super) at: usize,
    held: u64,
    count: usize,
}

impl<'a> Reader<'a> {
    pub(super) fn new(bytes: &'a [u8], at: usize) -> Self {
        Self { bytes, at, held: 0, count: 0 }
    }

    pub(super) fn finished(&self) -> bool {
        self.at >= self.bytes.len() && self.held == 0
    }

    fn fill(&mut self) {
        while self.count <= 48 {
            let byte = match self.bytes.get(self.at..) {
                Some([255, 0, ..]) => {
                    self.at += 2;
                    255
                }
                Some([255, ..]) | Some([]) | None => 0,
                Some(&[byte, ..]) => {
                    self.at += 1;
                    byte
                }
            };
            self.held = (self.held << 8) | byte as u64;
            self.count += 8;
        }
    }

    pub(super) fn bits(&mut self, size: usize) -> usize {
        if self.count < size {
            self.fill()
        }
        self.count -= size;
        (self.held >> self.count) as usize & ((1 << size) - 1)
    }

    pub(super) fn signed(&mut self, size: usize) -> i32 {
        if size == 0 {
            return 0;
        }
        let value = self.bits(size) as i32;
        if value < 1 << (size - 1) { value + 1 - (1 << size) } else { value }
    }

    pub(super) fn symbol(&mut self, codes: &Codes) -> usize {
        if self.count < 16 {
            self.fill()
        }
        let prefix = ((self.held >> (self.count - 16)) & 0xffff) as usize;
        let hit = codes.lookup[prefix >> (16 - FAST)];
        let (used, value) = if hit == 0 { codes.long_code(prefix) } else { ((hit >> 8) as usize, hit as u8) };
        self.count -= used;
        value as usize
    }

    pub(super) fn restart(&mut self) -> bool {
        self.held = 0;
        self.count = 0;
        while let [first, next, ..] = self.bytes[self.at..] {
            if first == 255 && next != 0 && next != 255 {
                if !(0xd0..=0xd7).contains(&next) {
                    return false;
                }
                self.at += 2;
                return true;
            }
            self.at += 1;
        }
        false
    }
}
