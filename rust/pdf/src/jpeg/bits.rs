const FAST: usize = 9;
const PAIR: usize = 10;
const HIGH: u64 = 0x8080_8080_8080_8080;

pub(super) struct Codes {
    lookup: [u16; 1 << FAST],
    first: [usize; 16],
    offsets: [usize; 17],
    symbols: Vec<u8>,
    pairs: Box<[Pair; 1 << PAIR]>,
}

#[derive(Clone, Copy, Default)]
pub(super) struct Pair {
    pub(super) level: i16,
    pub(super) skip: u8,
    used: u8,
}

fn level(bits: usize, size: usize) -> i32 {
    let value = bits as i32;
    if value < 1 << (size - 1) { value + 1 - (1 << size) } else { value }
}

impl Codes {
    pub(super) fn new(counts: &[u8], symbols: &[u8]) -> Option<Self> {
        let mut codes = Self {
            lookup: [0; 1 << FAST],
            first: [0; 16],
            offsets: [0; 17],
            symbols: symbols.to_vec(),
            pairs: vec![Pair::default(); 1 << PAIR].try_into().ok()?,
        };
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
        for (bits, pair) in codes.pairs.iter_mut().enumerate() {
            let hit = codes.lookup[bits >> (PAIR - FAST)] as usize;
            let (length, size) = (hit >> 8, hit & 15);
            if length > 0 && size > 0 && length + size <= PAIR {
                let rest = bits >> (PAIR - length - size) & ((1 << size) - 1);
                *pair = Pair { level: level(rest, size) as i16, skip: hit as u8 >> 4, used: (length + size) as u8 };
            }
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
        if let Some(&next) = self.bytes.get(self.at..).and_then(<[u8]>::first_chunk) {
            let word = u64::from_be_bytes(next);
            if word & HIGH & (word & !HIGH).wrapping_add(HIGH >> 7) == 0 {
                let bytes = (56 - self.count) / 8;
                self.held = self.held << (bytes * 8) | word >> (64 - bytes * 8);
                self.at += bytes;
                self.count += bytes * 8;
                return;
            }
        }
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
        level(self.bits(size), size)
    }

    pub(super) fn pair(&mut self, codes: &Codes, room: usize) -> Option<Pair> {
        if self.count < 16 {
            self.fill()
        }
        let pair = codes.pairs[(self.held >> (self.count - PAIR)) as usize & ((1 << PAIR) - 1)];
        if pair.used == 0 || usize::from(pair.skip) > room {
            return None;
        }
        self.count -= usize::from(pair.used);
        Some(pair)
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

#[test]
fn a_coefficient_past_the_end_of_a_block_leaves_its_bits_unread() {
    let codes = Codes::new(&[0, 1], &[0x32]).unwrap();
    let bytes = [0b0011_0100, 0, 0, 0, 0, 0, 0, 0];
    let mut reader = Reader::new(&bytes, 0);
    assert!(reader.pair(&codes, 2).is_none());
    assert_eq!((reader.symbol(&codes), reader.signed(2)), (0x32, 3));
    let mut reader = Reader::new(&bytes, 0);
    let pair = reader.pair(&codes, 3).unwrap();
    assert_eq!((pair.skip, pair.level, reader.bits(4)), (3, 3, 0b0100));
}

#[test]
fn whole_words_of_a_stream_are_read_like_single_bytes() {
    let mut bytes: Vec<u8> = (0..400u32).map(|i| (i.wrapping_mul(0x9e37_79b1) >> 24) as u8).collect();
    for at in [9, 10, 31, 64, 150, 151, 152, 399] {
        bytes[at] = 255;
    }
    for at in [11, 32, 65] {
        bytes[at] = 0;
    }
    let plain: Vec<_> = (0..)
        .scan(0, |at, _| {
            let byte = match bytes.get(*at..) {
                Some([255, 0, ..]) => {
                    *at += 1;
                    255
                }
                Some(&[byte, ..]) if byte != 255 => byte,
                _ => return Some(0),
            };
            *at += 1;
            Some(byte)
        })
        .take(500)
        .collect();
    let mut reader = Reader::new(&bytes, 0);
    let mut at = 0;
    for i in 0..600 {
        let size = i * 7 % 15 + 1;
        let expected = (at..at + size).fold(0, |sum, bit| sum << 1 | usize::from(plain[bit / 8] >> (7 - bit % 8) & 1));
        assert_eq!(reader.bits(size), expected, "bit {at}");
        at += size;
        if at + 16 > plain.len() * 8 {
            break;
        }
    }
}
