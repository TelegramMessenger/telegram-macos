use std::mem;
use std::sync::LazyLock;

const CODE_BITS: usize = 13;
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

static RUNS: LazyLock<[Box<Codes>; 2]> = LazyLock::new(|| [codes(WHITE), codes(BLACK)]);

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

pub const MAXIMUM_OUTPUT: usize = 256 << 20;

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

    pub fn bit_position(&self) -> usize {
        self.position
    }

    pub fn set_bit_position(&mut self, position: usize) {
        self.position = position.min(self.source.as_ref().len().saturating_mul(8));
    }

    pub fn resume(&mut self) {
        self.is_finished = false;
    }

    pub fn is_finished(&self) -> bool {
        self.is_finished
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
        mem::swap(&mut self.above, &mut self.edges);
        self.edges.clear();
        let is_whole = if is_plain { self.read_plain() } else { self.read_compared() };
        if self.layout.alignment > 1 {
            if self.position > self.end {
                self.is_finished = true;
                return 0;
            }
            let Some(aligned) = self.position.checked_next_multiple_of(self.layout.alignment) else {
                self.is_finished = true;
                return 0;
            };
            self.position = aligned;
        }
        self.is_finished = !is_whole && !self.has_line_ends;
        self.draw(row, is_whole);
        row.len()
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

    #[inline(always)]
    fn run(&mut self, codes: &Codes) -> Option<usize> {
        let mut total = 0;
        while self.position < self.end {
            let entry = usize::from(codes[self.peek(CODE_BITS) & ((1 << CODE_BITS) - 1)]);
            if entry == 0 {
                return None;
            }
            self.position += entry & 15;
            total = (total + (entry >> 4)).min(self.width + 1);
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
        self.position += length;
        Some(mode)
    }

    fn skip_line_ends(&mut self) -> bool {
        let mut count = self.eol_count;
        let mut steps = 0usize;
        while self.position.saturating_add(12) <= self.end && (self.peek(11) == 0 || self.has_line_ends && count == 0) {
            steps += 1;
            if steps.is_multiple_of(POLL_STEPS) && (self.is_stopped)() {
                self.eol_count = count;
                return false;
            }
            if self.peek(12) == 1 {
                self.position += 12;
                count += 1;
                self.has_line_ends = true;
                if count > 1 {
                    self.eol_count = 0;
                    return false;
                }
            } else {
                self.position += 1;
            }
        }
        self.eol_count = 0;
        self.position < self.end && (count > 0 || !self.has_line_ends)
    }

    fn read_plain(&mut self) -> bool {
        let codes = &*RUNS;
        let mut place = 0;
        let mut pair = 0;
        let mut is_black = false;
        while place < self.width {
            let Some(run) = self.run(&codes[usize::from(is_black)]).filter(|run| place + run <= self.width) else {
                return false;
            };
            place += run;
            self.edges.push(place);
            if is_black {
                if place == pair {
                    self.edges.truncate(self.edges.len() - 2);
                }
                pair = place;
            }
            is_black = !is_black;
        }
        true
    }

    fn read_compared(&mut self) -> bool {
        let codes = &*RUNS;
        let most_edges = self.width.div_ceil(32) * 64;
        let mut place = 0;
        let mut is_black = false;
        let mut index = 0usize;
        while place < self.width {
            let Some(mode) = self.mode() else {
                return false;
            };
            index = index.saturating_sub(2);
            if index & 1 != usize::from(is_black) {
                index = if index > 0 { index - 1 } else { index + 1 };
            }
            while let Some(above) = self.above.get(index)
                && (*above < place || *above == place && place > 0 || *above == 0 && !self.edges.is_empty())
            {
                index += 2;
            }
            match mode {
                Mode::Pass => place = self.above.get(index + 1).copied().unwrap_or(self.width),
                Mode::Horizontal => {
                    for _ in 0..2 {
                        let Some(run) = self.run(&codes[usize::from(is_black)]) else {
                            return false;
                        };
                        place = self.width.min(place + run);
                        self.edges.push(place);
                        if self.edges.len() > most_edges {
                            return false;
                        }
                        is_black = !is_black;
                    }
                }
                Mode::Vertical(offset) => {
                    if offset == 0 && index < self.above.len() {
                        let same = 1 + ((self.peek(24) as u32) << 8).leading_ones() as usize;
                        let edges = &self.above[index..self.above.len().min(index + same)];
                        if edges.len() > 1
                            && edges.is_sorted_by(|a, b| a < b)
                            && self.edges.len() + edges.len() <= most_edges
                        {
                            self.edges.extend_from_slice(edges);
                            self.position += edges.len() - 1;
                            index += edges.len() - 1;
                            place = self.above[index];
                            is_black ^= edges.len() % 2 == 1;
                            continue;
                        }
                    }
                    let edge = self.above.get(index).copied().unwrap_or(self.width);
                    let Some(edge) = edge.checked_add_signed(offset).filter(|edge| *edge >= place) else {
                        return false;
                    };
                    place = self.width.min(edge);
                    self.edges.push(place);
                    if self.edges.len() > most_edges {
                        return false;
                    }
                    is_black = !is_black;
                }
            }
        }
        true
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
