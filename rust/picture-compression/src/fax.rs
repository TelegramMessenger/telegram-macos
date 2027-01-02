use std::mem;
use std::sync::LazyLock;

const CODE_BITS: usize = 13;
const PAIR_BITS: usize = 12;
const PAIR_FLAG: u32 = 1 << 31;
const POLL_STEPS: usize = 1 << 12;
const POLL_ROWS: usize = 64;
const WHITE: [&str; 2] = [
    "00110101 000111 0111 1000 1011 1100 1110 1111 10011 10100 00111 01000 001000 000011 110100 110101 101010 101011 \
     0100111 0001100 0001000 0010111 0000011 0000100 0101000 0101011 0010011 0100100 0011000 00000010 00000011 \
     00011010 00011011 00010010 00010011 00010100 00010101 00010110 00010111 00101000 00101001 00101010 00101011 \
     00101100 00101101 00000100 00000101 00001010 00001011 01010010 01010011 01010100 01010101 00100100 00100101 \
     01011000 01011001 01011010 01011011 01001010 01001011 00110010 00110011 00110100",
    "11011 10010 010111 0110111 00110110 00110111 01100100 01100101 01101000 01100111 011001100 011001101 011010010 \
     011010011 011010100 011010101 011010110 011010111 011011000 011011001 011011010 011011011 010011000 010011001 \
     010011010 011000 010011011",
];
const BLACK: [&str; 2] = [
    "0000110111 010 11 10 011 0011 0010 00011 000101 000100 0000100 0000101 0000111 00000100 00000111 000011000 \
     0000010111 0000011000 0000001000 00001100111 00001101000 00001101100 00000110111 00000101000 00000010111 \
     00000011000 000011001010 000011001011 000011001100 000011001101 000001101000 000001101001 000001101010 \
     000001101011 000011010010 000011010011 000011010100 000011010101 000011010110 000011010111 000001101100 \
     000001101101 000011011010 000011011011 000001010100 000001010101 000001010110 000001010111 000001100100 \
     000001100101 000001010010 000001010011 000000100100 000000110111 000000111000 000000100111 000000101000 \
     000001011000 000001011001 000000101011 000000101100 000001011010 000001100110 000001100111",
    "0000001111 000011001000 000011001001 000001011011 000000110011 000000110100 000000110101 0000001101100 \
     0000001101101 0000001001010 0000001001011 0000001001100 0000001001101 0000001110010 0000001110011 0000001110100 \
     0000001110101 0000001110110 0000001110111 0000001010010 0000001010011 0000001010100 0000001010101 0000001011010 \
     0000001011011 0000001100100 0000001100101",
];
const LONG: &str = "00000001000 00000001100 00000001101 000000010010 000000010011 000000010100 000000010101 000000010110 \
     000000010111 000000011100 000000011101 000000011110 000000011111";

type Codes = [u16; 1 << CODE_BITS];
type Pairs = [u32; 1 << PAIR_BITS];

struct RunTables {
    full: [Box<Codes>; 2],
    pairs: Box<Pairs>,
}

static RUNS: LazyLock<RunTables> = LazyLock::new(|| {
    let white = codes(WHITE);
    let black = codes(BLACK);
    let pairs = pairs(&white, &black);
    RunTables { full: [white, black], pairs }
});

fn codes([short, long]: [&str; 2]) -> Box<Codes> {
    let mut table = Box::new([0; 1 << CODE_BITS]);
    let short = short.split_whitespace().zip(0..);
    let long = long.split_whitespace().chain(LONG.split_whitespace()).zip((64..).step_by(64));
    for (code, run) in short.chain(long) {
        let start = code.bytes().fold(0, |value, bit| value << 1 | usize::from(bit == b'1'));
        let shift = CODE_BITS - code.len();
        table[start << shift..(start + 1) << shift].fill((run << 4 | code.len()) as u16);
    }
    table
}

fn pairs(white: &Codes, black: &Codes) -> Box<Pairs> {
    let mut table = Box::new([0u32; 1 << PAIR_BITS]);
    let shift = CODE_BITS - PAIR_BITS;
    for (index, slot) in table.iter_mut().enumerate() {
        let w = usize::from(white[index << shift]);
        if w == 0 {
            continue;
        }
        let wlen = w & 15;
        let wrun = w >> 4;
        if wrun >= 64 || wlen >= PAIR_BITS {
            *slot = w as u32;
            continue;
        }
        let rem = PAIR_BITS - wlen;
        let bidx = ((index << wlen) & ((1 << PAIR_BITS) - 1)) << shift;
        let b = usize::from(black[bidx]);
        let blen = b & 15;
        let brun = b >> 4;
        if b != 0 && brun < 64 && blen <= rem {
            *slot = PAIR_FLAG | ((wlen as u32) << 16) | ((brun as u32) << 10) | ((wrun as u32) << 4) | (wlen + blen) as u32;
        } else {
            *slot = w as u32;
        }
    }
    table
}

#[derive(Clone, Copy)]
pub struct Layout {
    pub scheme: Scheme,
    pub alignment: usize,
}

#[derive(Clone, Copy, PartialEq)]
pub enum Scheme {
    Plain,
    Lines { is_compared: bool },
    Compared,
}

enum Mode {
    Pass,
    Horizontal,
    Vertical(isize),
}

const MAXIMUM_OUTPUT: usize = 256 << 20;

pub struct FaxReader<S, Stop> {
    source: S,
    width: usize,
    layout: Layout,
    end: usize,
    position: usize,
    has_line_ends: bool,
    eol_count: usize,
    above: Vec<usize>,
    edges: Vec<usize>,
    is_finished: bool,
    is_stopped: Stop,
}

struct Bits<'a> {
    bytes: &'a [u8],
    position: usize,
    end: usize,
    held: u64,
    valid: usize,
}

impl<'a> Bits<'a> {
    #[inline(always)]
    fn new(source: &'a [u8], position: usize, end: usize) -> Self {
        let limit = (end / 8).min(source.len());
        Self { bytes: &source[..limit], position, end, held: 0, valid: 0 }
    }

    #[inline(always)]
    fn refill(&mut self) {
        let byte = self.position >> 3;
        let shift = self.position & 7;
        if let Some(chunk) = self.bytes.get(byte..).and_then(|rest| rest.first_chunk::<8>()) {
            self.held = u64::from_be_bytes(*chunk) << shift;
            self.valid = 64 - shift;
        } else {
            self.refill_tail(byte, shift);
        }
    }

    #[inline(never)]
    fn refill_tail(&mut self, byte: usize, shift: usize) {
        let rest = self.bytes.get(byte..).unwrap_or(&[]);
        let mut word = 0u64;
        for (index, &value) in rest.iter().take(8).enumerate() {
            word |= u64::from(value) << (56 - index * 8);
        }
        self.held = word << shift;
        self.valid = 64;
    }

    #[inline(always)]
    fn peek(&mut self, count: usize) -> usize {
        if self.valid < count {
            self.refill();
        }
        (self.held >> (64 - count)) as usize
    }

    #[inline(always)]
    fn consume(&mut self, count: usize) {
        self.position += count;
        self.held <<= count;
        self.valid = self.valid.saturating_sub(count);
    }

    #[inline(always)]
    fn run(&mut self, codes: &Codes, width: usize) -> Option<usize> {
        let mut total = 0;
        while self.position < self.end {
            if self.valid < CODE_BITS {
                self.refill();
            }
            let entry = usize::from(codes[(self.held >> (64 - CODE_BITS)) as usize]);
            if entry == 0 {
                return None;
            }
            let len = entry & 15;
            self.position += len;
            self.held <<= len;
            self.valid -= len;
            total = (total + (entry >> 4)).min(width + 1);
            if entry < 64 << 4 {
                return Some(total);
            }
        }
        None
    }

    #[inline(always)]
    fn mode(&mut self) -> Option<Mode> {
        let (mode, length) = match self.peek(7) {
            64.. => (Mode::Vertical(0), 1),
            48.. => (Mode::Vertical(1), 3),
            32.. => (Mode::Vertical(-1), 3),
            16.. => (Mode::Horizontal, 3),
            8.. => (Mode::Pass, 4),
            6.. => (Mode::Vertical(2), 6),
            4.. => (Mode::Vertical(-2), 6),
            3 => (Mode::Vertical(3), 7),
            2 => (Mode::Vertical(-3), 7),
            _ => return None,
        };
        if self.position + length > self.end {
            return None;
        }
        self.consume(length);
        Some(mode)
    }
}

impl<S: AsRef<[u8]>, Stop: FnMut() -> bool> FaxReader<S, Stop> {
    pub fn new(source: S, width: usize, layout: Layout, is_stopped: Stop) -> Self {
        let end = source.as_ref().len().saturating_mul(8);
        Self {
            source,
            width,
            layout,
            end,
            position: 0,
            has_line_ends: false,
            eol_count: 0,
            above: Vec::new(),
            edges: Vec::new(),
            is_finished: false,
            is_stopped,
        }
    }

    pub fn rows(&mut self, count: usize) -> Vec<u8> {
        let size = self.width.div_ceil(8);
        let Some(total) = size.checked_mul(count).filter(|&total| total <= MAXIMUM_OUTPUT) else {
            return Vec::new();
        };
        let mut rows = vec![0; total];
        let mut filled = 0;
        for index in 0..count {
            if index.is_multiple_of(POLL_ROWS) && (self.is_stopped)() {
                return Vec::new();
            }
            if filled > 0 && self.repeat_row() {
                rows.copy_within(filled - size..filled, filled);
                filled += size;
            } else {
                filled += self.read_row(&mut rows[filled..filled + size]);
            }
            if self.is_finished {
                break;
            }
        }
        rows.truncate(filled);
        rows
    }

    pub fn skip_end(&mut self) {
        self.end = self.source.as_ref().len().saturating_mul(8);
        for _ in 0..2 {
            if self.position.saturating_add(12) <= self.end && self.peek(12) == 1 {
                self.position += 12;
            }
        }
    }

    pub fn used_bytes(&self) -> usize {
        self.source.as_ref().len().min(self.position.div_ceil(8))
    }

    fn repeat_row(&mut self) -> bool {
        let count = self.edges.len();
        if self.layout.scheme != Scheme::Compared
            || self.layout.alignment > 1
            || self.is_finished
            || count < 9
            || self.edges.last() != Some(&self.width)
        {
            return false;
        }
        let end = self.position + count;
        let Some(bytes) = self.source.as_ref().get(self.position / 8..end.div_ceil(8)) else {
            return false;
        };
        let last = bytes.len() - 1;
        if bytes[0].trailing_ones() < 8 - (self.position % 8) as u32
            || bytes[last].leading_ones() < ((end - 1) % 8 + 1) as u32
            || bytes[1..last].iter().any(|&byte| byte != 255)
            || !self.edges.is_sorted_by(|a, b| a < b)
        {
            return false;
        }
        self.position = end;
        true
    }

    pub fn read(&mut self, row: &mut [u8]) -> usize {
        if self.repeat_row() {
            self.draw(row, true);
            return row.len();
        }
        self.read_row(row)
    }

    fn read_row(&mut self, row: &mut [u8]) -> usize {
        if self.is_finished {
            return 0;
        }
        let last = self.source.as_ref().len().saturating_mul(8);
        self.end = last;
        let mut is_plain = self.layout.scheme != Scheme::Compared;
        if let Scheme::Lines { is_compared } = self.layout.scheme {
            if !self.skip_line_ends() {
                self.is_finished = true;
                return 0;
            }
            if is_compared {
                is_plain = self.peek(1) == 1;
                self.position += 1;
            }
        }
        self.end = last.min(self.position.saturating_add(self.width.saturating_mul(32)).saturating_add(4096));
        if is_plain
            && self.layout.alignment <= 1
            && self.layout.scheme != (Scheme::Lines { is_compared: true })
            && row.len() >= self.width.div_ceil(8)
        {
            let is_whole = self.read_plain_row(row);
            self.is_finished = !is_whole && !self.has_line_ends;
            return row.len();
        }
        mem::swap(&mut self.above, &mut self.edges);
        self.edges.clear();
        let is_whole = if is_plain { self.read_plain() } else { self.read_compared() };
        if !self.finish_alignment() {
            return 0;
        }
        self.is_finished = !is_whole && !self.has_line_ends;
        self.draw(row, is_whole);
        row.len()
    }

    #[inline(always)]
    fn finish_alignment(&mut self) -> bool {
        if self.layout.alignment > 1 {
            if self.position > self.end {
                self.is_finished = true;
                return false;
            }
            let Some(aligned) = self.position.checked_next_multiple_of(self.layout.alignment) else {
                self.is_finished = true;
                return false;
            };
            self.position = aligned;
        }
        true
    }

    fn draw(&self, row: &mut [u8], is_whole: bool) {
        row.fill(0);
        for pair in self.edges.chunks(2) {
            let end = pair.get(1).copied().unwrap_or(if is_whole { self.width } else { 0 });
            blacken(row, pair[0], end);
        }
    }

    #[inline(always)]
    fn peek(&self, count: usize) -> usize {
        let source = self.source.as_ref();
        let place = self.position / 8;
        let word = match source.get(place..place + 4) {
            Some(bytes) if place + 4 <= self.end / 8 => u32::from_be_bytes([bytes[0], bytes[1], bytes[2], bytes[3]]),
            _ => self.last_word(place),
        };
        (word << (self.position % 8) >> (32 - count)) as usize
    }

    #[inline(never)]
    fn last_word(&self, place: usize) -> u32 {
        let bytes = self.source.as_ref().get(place..self.end / 8).unwrap_or(&[]);
        bytes.iter().chain([0; 4].iter()).take(4).fold(0, |word, byte| word << 8 | u32::from(*byte))
    }

    fn skip_line_ends(&mut self) -> bool {
        let mut count = self.eol_count;
        let mut steps = 0usize;
        let mut bits = Bits::new(self.source.as_ref(), self.position, self.end);
        while bits.position.saturating_add(12) <= bits.end {
            let top = bits.peek(12);
            if top > 1 && !(self.has_line_ends && count == 0) {
                break;
            }
            if top == 0 {
                let zeros = (bits.held.leading_zeros() as usize).min(bits.valid);
                if zeros >= 12 {
                    let room = bits.end - 12 - bits.position;
                    let poll_rem = POLL_STEPS - (steps % POLL_STEPS);
                    let skip = (zeros - 11).min(room.max(1)).min(poll_rem);
                    steps += skip;
                    bits.consume(skip);
                    if steps.is_multiple_of(POLL_STEPS) && (self.is_stopped)() {
                        self.position = bits.position;
                        self.eol_count = count;
                        return false;
                    }
                    continue;
                }
            }
            steps += 1;
            if steps.is_multiple_of(POLL_STEPS) && (self.is_stopped)() {
                self.position = bits.position;
                self.eol_count = count;
                return false;
            }
            if top == 1 {
                bits.consume(12);
                count += 1;
                self.has_line_ends = true;
                if count > 1 {
                    self.position = bits.position;
                    self.eol_count = 0;
                    return false;
                }
            } else {
                bits.consume(1);
            }
        }
        self.position = bits.position;
        self.eol_count = 0;
        self.position < self.end && (count > 0 || !self.has_line_ends)
    }

    fn read_plain_row(&mut self, row: &mut [u8]) -> bool {
        let tables = &*RUNS;
        let pairs = &*tables.pairs;
        let [white, black] = &tables.full;
        let width = self.width;
        let mut bits = Bits::new(self.source.as_ref(), self.position, self.end);
        let mut place = 0usize;
        let mut ok = true;
        let (out_words, out_tail) = row.as_chunks_mut::<8>();
        let mut out_idx = 0usize;
        let mut word = 0u64;
        let safe_end = bits.end.saturating_sub(CODE_BITS);
        let safe_width = width.saturating_sub(128);
        let words_len = out_words.len();
        let word_limit = words_len * 64;
        let fast_width = if bits.bytes.len() >= 8 { safe_width.min(word_limit.saturating_sub(128)) } else { 0 };
        let safe_bytes = bits.bytes.len().saturating_sub(8);
        let mut tail_zeroed = false;
        while place < fast_width && bits.position < safe_end {
            if bits.valid < CODE_BITS {
                let byte = bits.position >> 3;
                if byte <= safe_bytes {
                    let shift = bits.position & 7;
                    let raw = u64::from_be_bytes(*bits.bytes[byte..].first_chunk::<8>().unwrap());
                    bits.held = raw << shift;
                    bits.valid = 64 - shift;
                } else {
                    bits.refill();
                }
            }
            let entry = pairs[(bits.held >> (64 - PAIR_BITS)) as usize];
            if entry & PAIR_FLAG != 0 {
                let total_len = (entry & 15) as usize;
                let wrun = ((entry >> 4) & 63) as usize;
                let brun = ((entry >> 10) & 63) as usize;
                bits.position += total_len;
                bits.held <<= total_len;
                bits.valid -= total_len;
                let wend = place + wrun;
                place = wend + brun;
                if brun > 0 {
                    let mut rem = wend - out_idx * 64;
                    if rem + brun < 64 {
                        word |= (!0u64 >> (64 - brun)) << (64 - rem - brun);
                    } else {
                        while rem >= 64 {
                            out_words[out_idx] = word.to_be_bytes();
                            out_idx += 1;
                            word = 0;
                            rem -= 64;
                        }
                        let mut left = brun;
                        while left > 0 {
                            let take = left.min(64 - rem);
                            word |= (!0u64 >> (64 - take)) << (64 - rem - take);
                            rem += take;
                            left -= take;
                            if rem == 64 {
                                out_words[out_idx] = word.to_be_bytes();
                                out_idx += 1;
                                word = 0;
                                rem = 0;
                            }
                        }
                    }
                }
                continue;
            }
            let wrun = if entry != 0 && entry < 64 << 4 {
                let len = (entry & 15) as usize;
                bits.position += len;
                bits.held <<= len;
                bits.valid -= len;
                (entry >> 4) as usize
            } else {
                let Some(wrun) = bits.run(white, width) else {
                    ok = false;
                    break;
                };
                wrun
            };
            if place + wrun > width {
                ok = false;
                break;
            }
            place += wrun;
            if place >= width {
                break;
            }
            let brun = if bits.position < bits.end {
                if bits.valid < CODE_BITS {
                    let byte = bits.position >> 3;
                    if byte <= safe_bytes {
                        let shift = bits.position & 7;
                        let raw = u64::from_be_bytes(*bits.bytes[byte..].first_chunk::<8>().unwrap());
                        bits.held = raw << shift;
                        bits.valid = 64 - shift;
                    } else {
                        bits.refill();
                    }
                }
                let bentry = usize::from(black[(bits.held >> (64 - CODE_BITS)) as usize]);
                if bentry != 0 && bentry < 64 << 4 {
                    let blen = bentry & 15;
                    bits.position += blen;
                    bits.held <<= blen;
                    bits.valid -= blen;
                    bentry >> 4
                } else {
                    let Some(brun) = bits.run(black, width) else {
                        ok = false;
                        break;
                    };
                    brun
                }
            } else {
                ok = false;
                break;
            };
            if place + brun > width {
                ok = false;
                break;
            }
            let start = place;
            place += brun;
            if brun > 0 {
                let mut rem = start - out_idx * 64;
                if rem + brun < 64 && place <= word_limit {
                    word |= (!0u64 >> (64 - brun)) << (64 - rem - brun);
                } else {
                    while rem >= 64 && out_idx < words_len {
                        out_words[out_idx] = word.to_be_bytes();
                        out_idx += 1;
                        word = 0;
                        rem -= 64;
                    }
                    let mut left = brun;
                    let mut cursor = start;
                    while left > 0 && out_idx < words_len {
                        let take = left.min(64 - rem);
                        word |= (!0u64 >> (64 - take)) << (64 - rem - take);
                        rem += take;
                        left -= take;
                        cursor += take;
                        if rem == 64 {
                            out_words[out_idx] = word.to_be_bytes();
                            out_idx += 1;
                            word = 0;
                            rem = 0;
                        }
                    }
                    if left > 0 {
                        if !tail_zeroed {
                            out_tail.fill(0);
                            tail_zeroed = true;
                        }
                        let tail_start = cursor - words_len * 64;
                        let tail_end = tail_start + left;
                        blacken(out_tail, tail_start, tail_end);
                    }
                }
            }
        }
        if ok && place < width {
            let mut writer_word = word;
            let mut writer_idx = out_idx;
            while place < width {
                let Some(wrun) = bits.run(white, width) else {
                    ok = false;
                    break;
                };
                if place + wrun > width {
                    ok = false;
                    break;
                }
                place += wrun;
                if place >= width {
                    break;
                }
                let Some(brun) = bits.run(black, width) else {
                    ok = false;
                    break;
                };
                if place + brun > width {
                    ok = false;
                    break;
                }
                let start = place;
                place += brun;
                if brun > 0 {
                    let mut left = brun;
                    let mut cursor = start;
                    while left > 0 && writer_idx < words_len {
                        let mut rem = cursor - writer_idx * 64;
                        while rem >= 64 && writer_idx < words_len {
                            out_words[writer_idx] = writer_word.to_be_bytes();
                            writer_idx += 1;
                            writer_word = 0;
                            rem -= 64;
                        }
                        if writer_idx >= words_len {
                            break;
                        }
                        let take = left.min(64 - rem);
                        writer_word |= (!0u64 >> (64 - take)) << (64 - rem - take);
                        rem += take;
                        left -= take;
                        cursor += take;
                        if rem == 64 {
                            out_words[writer_idx] = writer_word.to_be_bytes();
                            writer_idx += 1;
                            writer_word = 0;
                        }
                    }
                    if left > 0 {
                        if !tail_zeroed {
                            out_tail.fill(0);
                            tail_zeroed = true;
                        }
                        let tail_start = cursor - words_len * 64;
                        blacken(out_tail, tail_start, tail_start + left);
                    }
                }
            }
            word = writer_word;
            out_idx = writer_idx;
        }
        if out_idx < words_len {
            out_words[out_idx] = word.to_be_bytes();
            out_words[out_idx + 1..].fill([0; 8]);
        }
        if !tail_zeroed {
            out_tail.fill(0);
        }
        self.position = bits.position;
        ok
    }

    fn read_plain(&mut self) -> bool {
        let [white, black] = &RUNS.full;
        let width = self.width;
        let mut bits = Bits::new(self.source.as_ref(), self.position, self.end);
        let mut edges = mem::take(&mut self.edges);
        let mut place = 0;
        let mut pair = 0;
        let mut ok = true;
        while place < width {
            let Some(wrun) = bits.run(white, width) else {
                ok = false;
                break;
            };
            if place + wrun > width {
                ok = false;
                break;
            }
            place += wrun;
            edges.push(place);
            if place >= width {
                break;
            }
            let Some(brun) = bits.run(black, width) else {
                ok = false;
                break;
            };
            if place + brun > width {
                ok = false;
                break;
            }
            place += brun;
            if place == pair {
                edges.pop();
            } else {
                edges.push(place);
            }
            pair = place;
        }
        self.edges = edges;
        self.position = bits.position;
        ok
    }

    fn read_compared(&mut self) -> bool {
        let codes = &RUNS.full;
        let width = self.width;
        let most_edges = width.div_ceil(32) * 64;
        let above = &self.above;
        let above_len = above.len();
        let mut edges = mem::take(&mut self.edges);
        let mut bits = Bits::new(self.source.as_ref(), self.position, self.end);
        let mut place = 0;
        let mut is_black = false;
        let mut index = 0usize;
        let mut ok = true;
        while place < width {
            let Some(mode) = bits.mode() else {
                ok = false;
                break;
            };
            index = index.saturating_sub(2);
            if index & 1 != usize::from(is_black) {
                index = if index > 0 { index - 1 } else { index + 1 };
            }
            while index < above_len {
                let value = above[index];
                if value < place || value == place && place > 0 || value == 0 && !edges.is_empty() {
                    index += 2;
                } else {
                    break;
                }
            }
            match mode {
                Mode::Pass => place = above.get(index + 1).copied().unwrap_or(width),
                Mode::Horizontal => {
                    let mut failed = false;
                    for _ in 0..2 {
                        let Some(run) = bits.run(&codes[usize::from(is_black)], width) else {
                            failed = true;
                            break;
                        };
                        place = width.min(place + run);
                        edges.push(place);
                        if edges.len() > most_edges {
                            failed = true;
                            break;
                        }
                        is_black = !is_black;
                    }
                    if failed {
                        ok = false;
                        break;
                    }
                }
                Mode::Vertical(offset) => {
                    if offset == 0 && index < above_len {
                        let same = 1 + ((bits.peek(24) as u32) << 8).leading_ones() as usize;
                        let run = &above[index..above_len.min(index + same)];
                        if run.len() > 1
                            && run.is_sorted_by(|a, b| a < b)
                            && edges.len() + run.len() <= most_edges
                        {
                            edges.extend_from_slice(run);
                            bits.consume(run.len() - 1);
                            index += run.len() - 1;
                            place = above[index];
                            is_black ^= run.len() % 2 == 1;
                            continue;
                        }
                    }
                    let edge = if index < above_len { above[index] } else { width };
                    let Some(edge) = edge.checked_add_signed(offset).filter(|edge| *edge >= place) else {
                        ok = false;
                        break;
                    };
                    place = width.min(edge);
                    edges.push(place);
                    if edges.len() > most_edges {
                        ok = false;
                        break;
                    }
                    is_black = !is_black;
                }
            }
        }
        self.edges = edges;
        self.position = bits.position;
        ok
    }
}

fn blacken(row: &mut [u8], start: usize, end: usize) {
    if start >= end {
        return;
    }
    let (first, last) = (start / 8, (end - 1) / 8);
    let (head, tail) = (0xffu8 >> (start % 8), 0xffu8 << (7 - (end - 1) % 8));
    if first == last {
        row[first] |= head & tail;
        return;
    }
    row[first] |= head;
    row[first + 1..last].fill(0xff);
    row[last] |= tail;
}
