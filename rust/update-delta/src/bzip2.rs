use crate::ahead::Ahead;
use crate::walk::Walk;
use Bzip2Error::{Damaged, Truncated};

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Bzip2Error {
    Damaged,
    Truncated,
}

type Result<T> = std::result::Result<T, Bzip2Error>;

struct Bits<'a> {
    bytes: &'a [u8],
    offset: usize,
    buffer: u64,
    available: u32,
}

impl Bits<'_> {
    fn fill(&mut self) {
        let rest = &self.bytes[self.offset..];
        if let Some(word) = rest.first_chunk() {
            self.buffer |= u64::from_be_bytes(*word) >> self.available;
            let count = (64 - self.available) / 8;
            self.available += count * 8;
            self.offset += count as usize;
            return;
        }
        while self.available <= 56 {
            let Some(&byte) = self.bytes.get(self.offset) else {
                break;
            };
            self.buffer |= u64::from(byte) << (56 - self.available);
            self.available += 8;
            self.offset += 1;
        }
    }

    fn skip(&mut self, count: u32) -> Result<()> {
        self.available = self.available.checked_sub(count).ok_or(Truncated)?;
        self.buffer <<= count;
        Ok(())
    }

    fn read(&mut self, count: u32) -> Result<u32> {
        if self.available < count {
            self.fill();
        }
        let value = (self.buffer >> (64 - count)) as u32;
        self.skip(count)?;
        Ok(value)
    }
}

pub(crate) struct Block {
    plain: Vec<u8>,
    checksum: u32,
    pub(crate) end: usize,
}

const FAST_BITS: usize = 10;
const MAX_BITS: usize = 20;
const MAX_SELECTORS: usize = 18002;
const FRONT: usize = 16;
const STEP: usize = 32;
const CRC_LANES: usize = 4;
const CRC_WORD: usize = 8;
const CRC_SHORT_LIMIT: usize = 128;

struct Code {
    fast: [u16; 1 << FAST_BITS],
    limit: [usize; MAX_BITS + 1],
    base: [i32; MAX_BITS + 1],
    symbols: [u16; 258],
}

impl Code {
    fn read(bits: &mut Bits, count: usize) -> Result<Self> {
        let mut lengths = [0; 258];
        let mut length = bits.read(5)? as usize;
        for slot in &mut lengths[..count] {
            loop {
                if !(1..=MAX_BITS).contains(&length) {
                    return Err(Damaged);
                }
                if bits.read(1)? == 0 {
                    break;
                }
                if bits.read(1)? == 0 {
                    length += 1
                } else {
                    length -= 1
                }
            }
            *slot = length;
        }
        let mut table = Self {
            fast: [0; 1 << FAST_BITS],
            limit: [0; MAX_BITS + 1],
            base: [0; MAX_BITS + 1],
            symbols: [0; 258],
        };
        let mut code = 0;
        let mut written = 0;
        for len in 1..=MAX_BITS {
            code <<= 1;
            table.base[len] = written as i32 - code as i32;
            for (symbol, &own) in lengths[..count].iter().enumerate() {
                if own != len {
                    continue;
                }
                if code >= 1 << len {
                    return Err(Damaged);
                }
                table.symbols[written] = symbol as u16;
                written += 1;
                if len <= FAST_BITS {
                    let width = 1 << (FAST_BITS - len);
                    table.fast[code * width..(code + 1) * width].fill(((symbol << 5) | len) as u16);
                }
                code += 1;
            }
            table.limit[len] = code << (MAX_BITS - len);
        }
        Ok(table)
    }

    fn next(&self, bits: &mut Bits) -> Result<usize> {
        if bits.available < MAX_BITS as u32 {
            bits.fill()
        }
        let fast = self.fast[(bits.buffer >> (64 - FAST_BITS)) as usize];
        if fast != 0 {
            bits.skip(u32::from(fast & 31))?;
            return Ok((fast >> 5) as usize);
        }
        let code = (bits.buffer >> (64 - MAX_BITS)) as usize;
        for len in FAST_BITS + 1..=MAX_BITS {
            if code < self.limit[len] {
                bits.skip(len as u32)?;
                let index = self.base[len] + (code >> (MAX_BITS - len)) as i32;
                return self
                    .symbols
                    .get(index as usize)
                    .map(|&v| v as usize)
                    .ok_or(Damaged);
            }
        }
        Err(Damaged)
    }
}

fn take_front(order: &mut [u8], index: usize) -> u8 {
    let byte = order[index];
    if index < FRONT
        && let Some(front) = order.first_chunk_mut::<FRONT>()
    {
        let moved = u128::MAX >> (8 * (FRONT - 1 - index));
        let old = u128::from_le_bytes(*front);
        *front = (((old << 8) | u128::from(byte)) & moved | old & !moved).to_le_bytes();
        return byte;
    }
    order.copy_within(..index, 1);
    order[0] = byte;
    byte
}

pub struct Bzip2Decoder<'a> {
    bits: Bits<'a>,
    capacity: usize,
    walk: Walk,
    block: Vec<u8>,
    codes: Vec<Code>,
    selectors: Vec<u8>,
    position: usize,
    run_end: usize,
    last: u8,
    pending: usize,
    expected: u32,
    stream_crc: u32,
    crc: u32,
    ended: bool,
    failed: bool,
    is_checked: bool,
    pub(crate) ahead: Option<&'a Ahead<'a>>,
}

impl<'a> Bzip2Decoder<'a> {
    pub fn new(bytes: &'a [u8]) -> Result<Self> {
        let mut bits = Bits {
            bytes,
            offset: 0,
            buffer: 0,
            available: 0,
        };
        if bits.read(24)? != 0x425a68 {
            return Err(Damaged);
        }
        let level = bits.read(8)? as u8;
        if !(b'1'..=b'9').contains(&level) {
            return Err(Damaged);
        }
        Ok(Self {
            bits,
            capacity: usize::from(level - b'0') * 100_000,
            walk: Walk::default(),
            block: Vec::new(),
            codes: Vec::new(),
            selectors: Vec::new(),
            position: 0,
            run_end: 0,
            last: 0,
            pending: 0,
            expected: 0,
            stream_crc: 0,
            crc: u32::MAX,
            ended: false,
            failed: false,
            is_checked: false,
            ahead: None,
        })
    }

    pub fn is_at_end(&self) -> bool {
        self.ended
    }

    fn block_is_read(&self) -> bool {
        self.position == self.block.len() && self.pending == 0
    }

    pub fn read_exact(&mut self, mut output: &mut [u8]) -> Result<()> {
        if self.failed {
            return Err(Damaged);
        }
        self.failed = true;
        while !output.is_empty() {
            if self.block_is_read() && !self.ended {
                self.open_block()?;
            }
            if self.ended {
                return Err(Truncated);
            }
            let n = self.expand(output);
            if !self.is_checked {
                self.crc = update_crc(self.crc, &output[..n]);
            }
            output = &mut output[n..];
            if self.block_is_read() {
                if !self.is_checked && !self.crc != self.expected {
                    return Err(Damaged);
                }
                self.stream_crc = self.stream_crc.rotate_left(1) ^ self.expected;
                self.open_block()?;
            }
        }
        self.failed = false;
        Ok(())
    }

    pub fn finish(mut self) -> Result<()> {
        if self.failed || !self.block_is_read() {
            return Err(Damaged);
        }
        if !self.ended {
            self.open_block()?
        }
        if self.ended { Ok(()) } else { Err(Damaged) }
    }

    fn find_run(&mut self) {
        let block = &self.block[self.position..];
        let blocks = block.windows(STEP + 3).step_by(STEP);
        let has_run = |bytes: &[u8]| {
            let pairs = bytes
                .iter()
                .zip(&bytes[1..])
                .zip(bytes[2..].iter().zip(&bytes[3..]));
            pairs.fold(false, |found, ((a, b), (c, d))| {
                found | ((a == b) & (b == c) & (c == d))
            })
        };
        let start = blocks.take_while(|bytes| !has_run(bytes)).count() * STEP;
        let run = block[start..].windows(4).position(|bytes| {
            let word = u32::from_ne_bytes([bytes[0], bytes[1], bytes[2], bytes[3]]);
            word == word.rotate_left(8)
        });
        self.run_end = run.map_or(self.block.len(), |run| self.position + start + run + 4);
    }

    fn expand(&mut self, output: &mut [u8]) -> usize {
        let mut offset = 0;
        loop {
            let count = self.pending.min(output.len() - offset);
            output[offset..offset + count].fill(self.last);
            self.pending -= count;
            offset += count;
            let count = (self.run_end - self.position).min(output.len() - offset);
            output[offset..offset + count]
                .copy_from_slice(&self.block[self.position..self.position + count]);
            self.position += count;
            offset += count;
            if self.position != self.run_end || self.position == self.block.len() {
                return offset;
            }
            self.last = self.block[self.position - 1];
            self.pending = usize::from(self.block[self.position]);
            self.position += 1;
            self.find_run();
        }
    }

    fn place(&self) -> usize {
        self.bits.offset * 8 - self.bits.available as usize
    }

    fn seek(&mut self, place: usize) -> Result<()> {
        let byte_offset = place / 8;
        if byte_offset > self.bits.bytes.len() {
            return Err(Truncated);
        }
        self.bits.offset = byte_offset;
        self.bits.buffer = 0;
        self.bits.available = 0;
        self.bits.fill();
        self.bits.skip(place as u32 % 8)
    }

    pub(crate) fn block_at(&mut self, start: usize) -> Option<Block> {
        self.seek(start).ok()?;
        self.ended = false;
        self.open_block().ok()?;
        if self.ended {
            return None;
        }
        let end = self.place();
        let mut output = [0; 1 << 14];
        while !self.block_is_read() {
            let written = self.expand(&mut output);
            self.crc = update_crc(self.crc, &output[..written]);
        }
        (!self.crc == self.expected).then(|| Block {
            plain: self.block.clone(),
            checksum: self.expected,
            end,
        })
    }

    fn load(&mut self, block: Block) -> Result<()> {
        self.block = block.plain;
        self.is_checked = true;
        self.expected = block.checksum;
        self.position = 0;
        self.find_run();
        self.seek(block.end)
    }

    fn open_block(&mut self) -> Result<()> {
        if let Some(block) = self.ahead.and_then(|ahead| ahead.take(self.place())) {
            return self.load(block);
        }
        self.is_checked = false;
        let magic = (u64::from(self.bits.read(24)?) << 24) | u64::from(self.bits.read(24)?);
        self.expected = self.bits.read(32)?;
        if magic == 0x177245385090 {
            if self.expected != self.stream_crc {
                return Err(Damaged);
            }
            self.ended = true;
            return Ok(());
        }
        if magic != 0x314159265359 || self.bits.read(1)? != 0 {
            return Err(Damaged);
        }
        let origin = self.bits.read(24)? as usize;
        let mut symbols = [0; 256];
        let mut count = 0;
        let used = self.bits.read(16)?;
        for high in 0..16 {
            if used & (0x8000 >> high) == 0 {
                continue;
            }
            let row = self.bits.read(16)?;
            for low in 0..16 {
                if row & (0x8000 >> low) != 0 {
                    symbols[count] = high * 16 + low;
                    count += 1;
                }
            }
        }
        if count == 0 {
            return Err(Damaged);
        }
        self.read_codes(count + 2)?;
        let mut starts = self.decode_symbols(&mut symbols[..count])?;
        if origin >= self.block.len() {
            return Err(Damaged);
        }
        let mut start = 0;
        for item in &mut starts {
            let frequency = *item;
            *item = start;
            start += frequency;
        }
        self.walk.restore(&mut self.block, starts, origin);
        self.position = 0;
        self.find_run();
        self.crc = u32::MAX;
        Ok(())
    }

    fn read_codes(&mut self, alphabet: usize) -> Result<()> {
        let groups = self.bits.read(3)? as usize;
        let count = self.bits.read(15)? as usize;
        if !(2..=6).contains(&groups) || count == 0 {
            return Err(Damaged);
        }
        let mut order = [0, 1, 2, 3, 4, 5];
        self.selectors.clear();
        for index in 0..count {
            let mut place = 0;
            while self.bits.read(1)? != 0 {
                place += 1;
                if place >= groups {
                    return Err(Damaged);
                }
            }
            let group = take_front(&mut order, place);
            if index < MAX_SELECTORS {
                self.selectors.push(group)
            }
        }
        self.codes.clear();
        for _ in 0..groups {
            self.codes.push(Code::read(&mut self.bits, alphabet)?);
        }
        Ok(())
    }

    fn decode_symbols(&mut self, order: &mut [u8]) -> Result<[usize; 256]> {
        let mut counts = [0; 256];
        let mut run = 0;
        let mut weight = 1;
        self.block.clear();
        for &selector in &self.selectors {
            let code = &self.codes[selector as usize];
            for _ in 0..50 {
                let symbol = code.next(&mut self.bits)?;
                if symbol < 2 {
                    run += weight << symbol;
                    if run > self.capacity - self.block.len() {
                        return Err(Damaged);
                    }
                    weight <<= 1;
                    continue;
                }
                if run > 0 {
                    let byte = order[0];
                    counts[byte as usize] += run;
                    self.block.resize(self.block.len() + run, byte);
                    run = 0;
                    weight = 1;
                }
                if symbol == order.len() + 1 {
                    return Ok(counts);
                }
                if self.block.len() == self.capacity {
                    return Err(Damaged);
                }
                let byte = take_front(order, symbol - 1);
                counts[byte as usize] += 1;
                self.block.push(byte);
            }
        }
        Err(Damaged)
    }
}

static CRC: [[u32; 256]; CRC_WORD * CRC_LANES] = {
    let mut tables = [[0; 256]; CRC_WORD * CRC_LANES];
    let mut lane = 0;
    while lane < CRC_WORD * CRC_LANES {
        let mut i = 0;
        while i < 256 {
            let mut v = if lane == 0 {
                (i as u32) << 24
            } else {
                tables[lane - 1][i]
            };
            let mut step = 0;
            while step < 8 {
                v = (v << 1) ^ if v >> 31 != 0 { 0x04c11db7 } else { 0 };
                step += 1;
            }
            tables[lane][i] = v;
            i += 1;
        }
        lane += 1;
    }
    tables
};

#[inline(always)]
fn crc_step(before: u32, word: [u8; CRC_WORD], farthest: usize) -> u32 {
    let [a, b, c, d, e, f, g, h] = word;
    let [h0, h1, h2, h3] = (before ^ u32::from_be_bytes([a, b, c, d])).to_be_bytes();
    CRC[farthest][usize::from(h0)]
        ^ CRC[farthest - 1][usize::from(h1)]
        ^ CRC[farthest - 2][usize::from(h2)]
        ^ CRC[farthest - 3][usize::from(h3)]
        ^ CRC[farthest - 4][usize::from(e)]
        ^ CRC[farthest - 5][usize::from(f)]
        ^ CRC[farthest - 6][usize::from(g)]
        ^ CRC[farthest - 7][usize::from(h)]
}

fn update_crc(mut state: u32, bytes: &[u8]) -> u32 {
    if bytes.len() >= CRC_SHORT_LIMIT {
        return update_crc_lanes(state, bytes);
    }
    let (blocks, rest) = bytes.as_chunks::<16>();
    for &[a, b, c, d, ref tail @ ..] in blocks {
        let head = (state ^ u32::from_be_bytes([a, b, c, d])).to_be_bytes();
        state = 0;
        for (byte, table) in head.iter().chain(tail).zip(CRC[..16].iter().rev()) {
            state ^= table[usize::from(*byte)];
        }
    }
    for &byte in rest {
        state = (state << 8) ^ CRC[0][((state >> 24) as u8 ^ byte) as usize];
    }
    state
}

#[inline(never)]
fn update_crc_lanes(state: u32, bytes: &[u8]) -> u32 {
    let (words, rest) = bytes.as_chunks::<CRC_WORD>();
    let (groups, _) = words.as_chunks::<CRC_LANES>();
    let groups = &groups[..groups.len().saturating_sub(1)];
    let mut lanes = [state, 0, 0, 0];
    for group in groups {
        for (lane, word) in lanes.iter_mut().zip(group) {
            *lane = crc_step(*lane, *word, CRC_WORD * CRC_LANES - 1);
        }
    }
    let mut lanes = lanes.into_iter();
    let mut value = 0;
    for word in &words[groups.len() * CRC_LANES..] {
        value = crc_step(value ^ lanes.next().unwrap_or(0), *word, CRC_WORD - 1);
    }
    value ^= lanes.next().unwrap_or(0);
    for &byte in rest {
        value = (value << 8) ^ CRC[0][((value >> 24) as u8 ^ byte) as usize];
    }
    value
}

#[cfg(test)]
mod tests {
    use super::*;

    fn selectors(groups: usize, count: usize, length: usize) -> Result<usize> {
        let mut stream = b"BZh1".to_vec();
        let mut bits = format!("{groups:03b}{count:015b}");
        bits.push_str(&"0".repeat(count));
        bits.push_str(&format!("{length:05b}000").repeat(groups));
        bits.push_str("0000000");
        for byte in bits.as_bytes().as_chunks::<8>().0 {
            stream.push(byte.iter().fold(0u8, |n, &b| (n << 1) | (b - b'0')));
        }
        let mut decoder = Bzip2Decoder::new(&stream)?;
        decoder.read_codes(3)?;
        Ok(decoder.selectors.len())
    }

    #[test]
    fn selector_and_code_limits() {
        assert_eq!(selectors(2, 1, 2), Ok(1));
        assert_eq!(selectors(6, 18002, 20), Ok(18002));
        assert_eq!(selectors(2, 32767, 3), Ok(18002));
        for (groups, count, length) in [
            (1, 1, 2),
            (7, 1, 2),
            (2, 0, 2),
            (2, 1, 0),
            (2, 1, 21),
            (2, 1, 1),
        ] {
            assert_eq!(selectors(groups, count, length), Err(Damaged));
        }
    }

    #[test]
    fn block_capacity_and_truncation() {
        for level in 1..=9 {
            let header = [b'B', b'Z', b'h', b'0' + level];
            let mut decoder = Bzip2Decoder::new(&header).unwrap();
            assert_eq!(decoder.capacity, usize::from(level) * 100000);
            assert_eq!(decoder.read_exact(&mut [0]), Err(Truncated));
            assert_eq!(decoder.read_exact(&mut [0]), Err(Damaged));
            assert_eq!(decoder.finish(), Err(Damaged));
        }
    }

    #[test]
    fn runs_are_the_same_in_any_pieces() {
        let mut seed = 1u32;
        let mut below = |limit: u32| {
            seed = seed.wrapping_mul(1_103_515_245).wrapping_add(12345);
            (seed >> 16) % limit
        };
        for round in 0..3000_usize {
            let kinds = [1, 2, 3, 6][round % 4];
            let size = 1 + below(if round % 8 > 5 { 300 } else { 60 });
            let block: Vec<u8> = (0..size).map(|_| below(kinds) as u8).collect();
            let mut expected: Vec<u8> = Vec::new();
            let mut same = 0;
            for &byte in &block {
                let last = expected.last().copied();
                if same == 4 {
                    expected.extend(vec![last.unwrap(); usize::from(byte)]);
                    same = 0;
                } else {
                    same = if same > 0 && last == Some(byte) {
                        same + 1
                    } else {
                        1
                    };
                    expected.push(byte);
                }
            }
            let mut decoder = Bzip2Decoder::new(b"BZh1").unwrap();
            decoder.block = block;
            decoder.find_run();
            let mut output: Vec<u8> = Vec::new();
            while !decoder.block_is_read() {
                let mut piece = vec![0; 1 + below(7) as usize];
                let count = decoder.expand(&mut piece);
                output.extend(&piece[..count]);
                assert!(count == piece.len() || decoder.block_is_read());
            }
            assert_eq!(output, expected);
        }
    }

    #[test]
    fn checksum_of_every_length() {
        let bytes: Vec<u8> = (0..100).map(|i| (i * i) as u8).collect();
        for start in 0..20 {
            for end in start..bytes.len() {
                let plain = bytes[start..end].iter().fold(u32::MAX, |state, &byte| {
                    (0..8).fold(state ^ (u32::from(byte) << 24), |v, _| {
                        (v << 1) ^ if v >> 31 != 0 { 0x04c11db7 } else { 0 }
                    })
                });
                assert_eq!(update_crc(u32::MAX, &bytes[start..end]), plain);
            }
        }
    }

    #[test]
    fn crc_lanes_match_bitwise_reference() {
        let data: Vec<u8> = (0..320usize)
            .map(|i| i.wrapping_mul(73).wrapping_add(19) as u8)
            .collect();
        let bitwise = |start: u32, bytes: &[u8]| {
            bytes.iter().fold(start, |state, &byte| {
                (0..8).fold(state ^ (u32::from(byte) << 24), |v, _| {
                    (v << 1) ^ if v >> 31 != 0 { 0x04c11db7 } else { 0 }
                })
            })
        };
        for start in [0, 0x1234_5678, u32::MAX] {
            for len in 0..=data.len() {
                assert_eq!(update_crc(start, &data[..len]), bitwise(start, &data[..len]));
            }
            for split in [CRC_SHORT_LIMIT - 5, CRC_SHORT_LIMIT, CRC_SHORT_LIMIT + 13] {
                let combined = update_crc(update_crc(start, &data[..split]), &data[split..]);
                assert_eq!(combined, bitwise(start, &data));
            }
        }
        let large: Vec<u8> = (0..16_384usize)
            .map(|i| i.wrapping_mul(131).wrapping_add(7) as u8)
            .collect();
        assert_eq!(update_crc(u32::MAX, &large), bitwise(u32::MAX, &large));
    }
}
