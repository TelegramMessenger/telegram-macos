const FAST: usize = 10;
const PAIR: usize = 13;
const HIGH: u64 = 0x8080_8080_8080_8080;
pub(super) const EOB_SKIP: u8 = 16;
pub(super) const ZRL_SKIP: u8 = 17;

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
    pub(super) used: u8,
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
            let syms = &symbols[codes.offsets[i]..codes.offsets[size]];
            if size <= FAST {
                let start = next << (FAST - size);
                let stop = end << (FAST - size);
                let slots = codes.lookup[start..stop].chunks_exact_mut(1 << (FAST - size));
                for (chunk, &symbol) in slots.zip(syms) {
                    chunk.fill((size as u16) << 8 | symbol as u16);
                }
            }
            if size <= PAIR {
                for (offset, &symbol) in syms.iter().enumerate() {
                    let code = next + offset;
                    let skip = symbol >> 4;
                    let val_size = usize::from(symbol & 15);
                    if val_size == 0 {
                        if skip == 0 || skip == 15 {
                            let shift = PAIR - size;
                            let start = code << shift;
                            let span = 1 << shift;
                            let kind = if skip == 0 { EOB_SKIP } else { ZRL_SKIP };
                            codes.pairs[start..start + span].fill(Pair { level: 0, skip: kind, used: size as u8 });
                        }
                    } else if size + val_size <= PAIR {
                        let total = size + val_size;
                        let shift = PAIR - total;
                        let span = 1 << shift;
                        let base = code << (val_size + shift);
                        let count = 1 << val_size;
                        for bits in 0..count {
                            let start = base | (bits << shift);
                            let pair = Pair { level: level(bits, val_size) as i16, skip, used: total as u8 };
                            codes.pairs[start..start + span].fill(pair);
                        }
                    }
                }
            }
            next = end * 2;
        }
        Some(codes)
    }

    #[inline(always)]
    fn lookup_symbol(&self, prefix: usize) -> (usize, u8) {
        let hit = self.lookup[prefix >> (16 - FAST)];
        if hit == 0 { self.long_code(prefix) } else { ((hit >> 8) as usize, hit as u8) }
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

    #[inline(always)]
    fn fill_regs(&self, held: &mut u64, count: &mut usize, at: &mut usize) {
        if let Some(&next) = self.bytes.get(*at..).and_then(<[u8]>::first_chunk) {
            let word = u64::from_be_bytes(next);
            if word & HIGH & (word & !HIGH).wrapping_add(HIGH >> 7) == 0 {
                let bytes = (63 - *count) >> 3;
                *held = *held << (bytes * 8) | word >> (64 - bytes * 8);
                *at += bytes;
                *count += bytes * 8;
                return;
            }
        }
        while *count <= 55 {
            let byte = match self.bytes.get(*at..) {
                Some([255, 0, ..]) => {
                    *at += 2;
                    255
                }
                Some([255, ..]) | Some([]) | None => 0,
                Some(&[byte, ..]) => {
                    *at += 1;
                    byte
                }
            };
            *held = (*held << 8) | byte as u64;
            *count += 8;
        }
    }

    fn fill(&mut self) {
        let (mut held, mut count, mut at) = (self.held, self.count, self.at);
        self.fill_regs(&mut held, &mut count, &mut at);
        (self.held, self.count, self.at) = (held, count, at);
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
        if pair.used == 0 || pair.skip >= EOB_SKIP || usize::from(pair.skip) > room {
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
        let (used, value) = codes.lookup_symbol(prefix);
        self.count -= used;
        value as usize
    }

    #[inline(always)]
    pub(super) fn read_baseline_block(
        &mut self,
        dc: &Codes,
        ac: &Codes,
        prediction: &mut i32,
        block: &mut [i16; 64],
        order: &[usize; 64],
    ) {
        let (mut held, mut count, mut at) = (self.held, self.count, self.at);
        if count < 16 {
            self.fill_regs(&mut held, &mut count, &mut at);
        }
        let prefix = ((held >> (count - 16)) & 0xffff) as usize;
        let (used, raw_dc) = dc.lookup_symbol(prefix);
        count -= used;
        let dc_size = usize::from(raw_dc).min(15);
        if dc_size > 0 {
            if count < dc_size {
                self.fill_regs(&mut held, &mut count, &mut at);
            }
            count -= dc_size;
            let bits = (held >> count) as usize & ((1 << dc_size) - 1);
            *prediction = prediction.wrapping_add(level(bits, dc_size));
        }
        block[0] = *prediction as i16;
        let mut place = 1usize;
        let pair_mask = (1 << PAIR) - 1;
        while place <= 63 {
            if count < 16 {
                self.fill_regs(&mut held, &mut count, &mut at);
            }
            let pair = ac.pairs[(held >> (count - PAIR)) as usize & pair_mask];
            if pair.used != 0 {
                let skip = pair.skip;
                if skip < EOB_SKIP {
                    let target = place + usize::from(skip);
                    if target <= 63 {
                        count -= usize::from(pair.used);
                        block[order[target]] = pair.level;
                        place = target + 1;
                        continue;
                    }
                } else if skip == EOB_SKIP {
                    count -= usize::from(pair.used);
                    break;
                } else {
                    count -= usize::from(pair.used);
                    place += 16;
                    continue;
                }
            }
            let prefix = ((held >> (count - 16)) & 0xffff) as usize;
            let (used, raw_ac) = ac.lookup_symbol(prefix);
            count -= used;
            let symbol = usize::from(raw_ac);
            let size = symbol & 15;
            let skip = symbol >> 4;
            if size == 0 {
                if skip == 15 {
                    place += 16;
                    continue;
                }
                break;
            }
            place += skip;
            if place > 63 {
                break;
            }
            if count < size {
                self.fill_regs(&mut held, &mut count, &mut at);
            }
            count -= size;
            let bits = (held >> count) as usize & ((1 << size) - 1);
            block[order[place]] = level(bits, size) as i16;
            place += 1;
        }
        (self.held, self.count, self.at) = (held, count, at);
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
