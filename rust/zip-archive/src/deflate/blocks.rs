pub const SYMBOLS_PER_BLOCK: usize = 16383;

const LITERAL_CODES: usize = 286;
const DISTANCE_CODES: usize = 30;
const LENGTHS: usize = 19;
const HEAP: usize = 2 * LITERAL_CODES + 1;
const END_OF_BLOCK: usize = 256;
const LENGTH_ORDER: [usize; LENGTHS] = [
    16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15,
];
const NOT_TEXT: u32 = 0xf3ff_c07f;

static LENGTH_CODES: [u8; 256] = length_codes();
static FIXED_LITERALS: [Code; 288] = fixed_literals();
static FIXED_DISTANCES: [Code; DISTANCE_CODES] = fixed_distances();

#[derive(Clone, Copy, Default)]
struct Code {
    bits: u16,
    length: u8,
}

const fn length_extra(code: usize) -> u32 {
    if code < 8 || code == 28 {
        0
    } else {
        code as u32 / 4 - 1
    }
}

const fn length_base(code: usize) -> u32 {
    match code {
        0..8 => code as u32,
        28 => 255,
        _ => (4 + code as u32 % 4) << length_extra(code),
    }
}

const fn distance_extra(code: usize) -> u32 {
    if code < 4 { 0 } else { code as u32 / 2 - 1 }
}

const fn length_codes() -> [u8; 256] {
    let mut codes = [0; 256];
    let mut code = 0;
    let mut length = 0;
    while length < 256 {
        while code < 28 && length as u32 >= length_base(code + 1) {
            code += 1;
        }
        codes[length] = code as u8;
        length += 1;
    }
    codes
}

const fn fixed_literals() -> [Code; 288] {
    let mut codes = [Code { bits: 0, length: 0 }; 288];
    let mut symbol = 0;
    while symbol < 288 {
        let (value, length) = match symbol as u16 {
            0..144 => (0x30 + symbol as u16, 8),
            144..256 => (0x190 + symbol as u16 - 144, 9),
            256..280 => (symbol as u16 - 256, 7),
            _ => (0xc0 + symbol as u16 - 280, 8),
        };
        codes[symbol] = Code {
            bits: value.reverse_bits() >> (16 - length),
            length: length as u8,
        };
        symbol += 1;
    }
    codes
}

const fn fixed_distances() -> [Code; DISTANCE_CODES] {
    let mut codes = [Code { bits: 0, length: 5 }; DISTANCE_CODES];
    let mut symbol = 0;
    while symbol < DISTANCE_CODES {
        codes[symbol].bits = (symbol as u16).reverse_bits() >> 11;
        symbol += 1;
    }
    codes
}

fn distance_code(distance: u32) -> usize {
    let distance = distance - 1;
    if distance < 4 {
        return distance as usize;
    }
    let extra = 30 - distance.leading_zeros();
    (2 * extra + (distance >> extra)) as usize
}

#[derive(Default)]
pub struct Bits {
    pub bytes: Vec<u8>,
    held: u64,
    count: u32,
}

impl Bits {
    #[inline(always)]
    fn put(&mut self, value: u32, count: u32) {
        self.held |= u64::from(value) << self.count;
        self.count += count;
        if self.count >= 32 {
            self.write_word();
            self.count -= 32;
        }
    }

    #[inline(always)]
    fn write_word(&mut self) {
        self.bytes
            .extend_from_slice(&(self.held as u32).to_le_bytes());
        self.held >>= 32;
    }

    #[inline(always)]
    fn put_code(&mut self, code: Code) {
        self.put(u32::from(code.bits), u32::from(code.length));
    }

    pub fn align(&mut self) {
        let count = self.count.div_ceil(8) as usize;
        self.bytes
            .extend_from_slice(&self.held.to_le_bytes()[..count]);
        self.held = 0;
        self.count = 0;
    }

    pub fn append(&mut self, block: &Block, bytes: &[u8], is_last: bool) {
        self.put(u32::from(is_last), 1);
        if block.is_stored {
            self.put(0, 2);
            self.align();
            let count = bytes.len() as u16;
            self.bytes.extend_from_slice(&count.to_le_bytes());
            self.bytes.extend_from_slice(&(!count).to_le_bytes());
            self.bytes.extend_from_slice(bytes);
            return;
        }
        let bits = &block.bits;
        self.bytes.reserve(bits.bytes.len() + 4);
        for word in bits.bytes.as_chunks().0 {
            self.held |= u64::from(u32::from_le_bytes(*word)) << self.count;
            self.write_word();
        }
        self.put(bits.held as u32, bits.count);
    }
}

pub struct Block {
    bits: Bits,
    is_stored: bool,
    pub is_text: bool,
}

impl Block {
    pub fn new(symbols: &[u32], size: usize, output: Vec<u8>) -> Self {
        let mut literals = [0u32; 256];
        let mut lengths = [0u32; 256];
        let mut distances = [0u32; DISTANCE_CODES];
        for symbol in symbols {
            let (value, distance) = (*symbol as u8, symbol >> 16);
            if distance == 0 {
                literals[usize::from(value)] += 1;
            } else {
                lengths[usize::from(value)] += 1;
                distances[distance_code(distance)] += 1;
            }
        }
        let is_text = (0..32).all(|byte| NOT_TEXT >> byte & 1 == 0 || literals[byte] == 0)
            && [9, 10, 13]
                .into_iter()
                .chain(32..256)
                .any(|byte| literals[byte] > 0);
        let mut counts = [0; LITERAL_CODES];
        counts[..256].copy_from_slice(&literals);
        counts[END_OF_BLOCK] = 1;
        for (length, count) in lengths.iter().enumerate() {
            counts[257 + usize::from(LENGTH_CODES[length])] += count;
        }

        let literal_tree = Tree::new(&counts, 15);
        let distance_tree = Tree::new(&distances, 15);
        let mut runs = Vec::with_capacity(LITERAL_CODES + DISTANCE_CODES);
        push_runs(&literal_tree.codes[..literal_tree.used], &mut runs);
        push_runs(&distance_tree.codes[..distance_tree.used], &mut runs);
        let mut run_counts = [0; LENGTHS];
        for (symbol, _) in &runs {
            run_counts[usize::from(*symbol)] += 1;
        }
        let run_tree = Tree::new(&run_counts, 7);
        let run_codes = LENGTH_ORDER
            .iter()
            .rposition(|symbol| run_tree.codes[*symbol].length > 0)
            .map_or(4, |last| (last + 1).max(4));

        let price = |literal_codes: &[Code], distance_codes: &[Code]| {
            price(&counts, literal_codes, |code| {
                code.checked_sub(257).map_or(0, length_extra)
            }) + price(&distances, distance_codes, distance_extra)
        };
        let own_bits = price(&literal_tree.codes, &distance_tree.codes)
            + self::price(&run_counts, &run_tree.codes, run_extra)
            + 3 * run_codes as u32
            + 14;
        let own_size = (own_bits + 10) / 8;
        let fixed_size = (price(&FIXED_LITERALS, &FIXED_DISTANCES) + 10) / 8;
        let mut bits = Bits {
            bytes: output,
            ..Bits::default()
        };
        if size + 4 <= own_size.min(fixed_size) as usize {
            return Self {
                bits,
                is_stored: true,
                is_text,
            };
        }
        bits.bytes.reserve(own_size.min(fixed_size) as usize + 4);
        if fixed_size <= own_size {
            bits.put(1, 2);
            put_symbols(&mut bits, symbols, &FIXED_LITERALS[..], &FIXED_DISTANCES);
        } else {
            bits.put(2, 2);
            bits.put(literal_tree.used as u32 - 257, 5);
            bits.put(distance_tree.used as u32 - 1, 5);
            bits.put(run_codes as u32 - 4, 4);
            for symbol in &LENGTH_ORDER[..run_codes] {
                bits.put(u32::from(run_tree.codes[*symbol].length), 3);
            }
            for (symbol, extra) in &runs {
                bits.put_code(run_tree.codes[usize::from(*symbol)]);
                bits.put(u32::from(*extra), run_extra(usize::from(*symbol)));
            }
            put_symbols(
                &mut bits,
                symbols,
                &literal_tree.codes,
                &distance_tree.codes,
            );
        }
        Self {
            bits,
            is_stored: false,
            is_text,
        }
    }

    pub fn take_buffer(&mut self) -> Vec<u8> {
        self.bits.bytes.clear();
        std::mem::take(&mut self.bits.bytes)
    }
}

fn put_symbols(
    bits: &mut Bits,
    symbols: &[u32],
    literals: &[Code],
    distances: &[Code; DISTANCE_CODES],
) {
    let mut table = [(0u32, 0u32); 512];
    for (entry, code) in table.iter_mut().zip(&literals[..256]) {
        *entry = (u32::from(code.bits), u32::from(code.length));
    }
    for (length, entry) in table[256..].iter_mut().enumerate() {
        let group = usize::from(LENGTH_CODES[length]);
        let code = literals[257 + group];
        *entry = (
            u32::from(code.bits) | (length as u32 - length_base(group)) << code.length,
            u32::from(code.length) + length_extra(group),
        );
    }
    for symbol in symbols {
        let distance = symbol >> 16;
        let (value, count) = table[(*symbol & 0x1ff) as usize];
        bits.put(value, count);
        if distance > 0 {
            let group = distance_code(distance);
            let code = distances[group];
            let extra = distance_extra(group);
            let rest = (distance - 1) & ((1 << extra) - 1);
            bits.put(
                u32::from(code.bits) | rest << code.length,
                u32::from(code.length) + extra,
            );
        }
    }
    bits.put_code(literals[END_OF_BLOCK]);
}

fn price(counts: &[u32], codes: &[Code], extra: impl Fn(usize) -> u32) -> u32 {
    counts
        .iter()
        .zip(codes)
        .enumerate()
        .map(|(symbol, (count, code))| count * (u32::from(code.length) + extra(symbol)))
        .sum()
}

fn run_extra(symbol: usize) -> u32 {
    match symbol {
        16 => 2,
        17 => 3,
        18 => 7,
        _ => 0,
    }
}

fn push_runs(codes: &[Code], runs: &mut Vec<(u8, u8)>) {
    let mut before = None;
    for run in codes.chunk_by(|first, second| first.length == second.length) {
        let length = run[0].length;
        let mut left = run.len();
        while left > 0 {
            let is_repeated = before == Some(length);
            let (most, least) = match length {
                0 => (138, 3),
                _ if is_repeated => (6, 3),
                _ => (7, 4),
            };
            let count = left.min(most);
            left -= count;
            before = Some(length);
            if count < least {
                runs.extend((0..count).map(|_| (length, 0)));
            } else if length > 0 {
                if !is_repeated {
                    runs.push((length, 0));
                }
                runs.push((16, (count - 3 - usize::from(!is_repeated)) as u8));
            } else if count <= 10 {
                runs.push((17, count as u8 - 3));
            } else {
                runs.push((18, count as u8 - 11));
            }
        }
    }
}

struct Tree<const SYMBOLS: usize> {
    codes: [Code; SYMBOLS],
    used: usize,
}

impl<const SYMBOLS: usize> Tree<SYMBOLS> {
    fn new(counts: &[u32; SYMBOLS], longest: usize) -> Self {
        let mut parents = [0u16; HEAP];
        let mut heap = [u64::MAX; HEAP];
        let mut sorted = [0u16; HEAP];
        let mut heap_length = 0;
        let mut used = 0;
        for (symbol, count) in counts.iter().enumerate().filter(|(_, count)| **count > 0) {
            heap_length += 1;
            heap[heap_length] = node(*count, 0, symbol);
            used = symbol + 1;
        }
        while heap_length < 2 {
            let symbol = if used < 3 { used } else { 0 };
            used = used.max(symbol + 1);
            heap_length += 1;
            heap[heap_length] = node(1, 0, symbol);
        }
        for place in (1..=heap_length / 2).rev() {
            sink(&mut heap, heap_length, place);
        }
        let mut first = HEAP;
        let mut parent = SYMBOLS;
        while heap_length >= 2 {
            let least = heap[1];
            heap[1] = heap[heap_length];
            heap[heap_length] = u64::MAX;
            heap_length -= 1;
            sink(&mut heap, heap_length, 1);
            let next = heap[1];
            first -= 2;
            sorted[first + 1] = least as u16;
            sorted[first] = next as u16;
            parents[usize::from(least as u16)] = parent as u16;
            parents[usize::from(next as u16)] = parent as u16;
            let weight = (least >> 32) + (next >> 32);
            let depth = (least as u32 >> 16).max(next as u32 >> 16) + 1;
            heap[1] = node(weight as u32, depth, parent);
            parent += 1;
            sink(&mut heap, heap_length, 1);
        }
        let mut lengths = [0u8; HEAP];
        let uses = set_lengths(&sorted[first..], &parents, SYMBOLS, longest, &mut lengths);
        let mut next = [0u16; 17];
        for length in 1..16 {
            next[length + 1] = (next[length] + uses[length]) << 1;
        }
        let mut codes = [Code::default(); SYMBOLS];
        for (code, length) in codes.iter_mut().zip(&lengths) {
            if *length > 0 {
                let value = &mut next[usize::from(*length)];
                *code = Code {
                    bits: value.reverse_bits() >> (16 - length),
                    length: *length,
                };
                *value += 1;
            }
        }
        Self { codes, used }
    }
}

fn set_lengths(
    sorted: &[u16],
    parents: &[u16; HEAP],
    symbols: usize,
    longest: usize,
    lengths: &mut [u8; HEAP],
) -> [u16; 17] {
    let mut uses = [0; 17];
    let mut overflow = 0;
    for symbol in sorted.iter().map(|symbol| usize::from(*symbol)) {
        let mut length = usize::from(lengths[usize::from(parents[symbol])]) + 1;
        if length > longest {
            length = longest;
            overflow += 1;
        }
        lengths[symbol] = length as u8;
        if symbol < symbols {
            uses[length] += 1;
        }
    }
    if overflow == 0 {
        return uses;
    }
    while overflow > 0 {
        let mut length = longest - 1;
        while uses[length] == 0 {
            length -= 1;
        }
        uses[length] -= 1;
        uses[length + 1] += 2;
        uses[longest] -= 1;
        overflow -= 2;
    }
    let mut leaves = sorted
        .iter()
        .rev()
        .map(|symbol| usize::from(*symbol))
        .filter(|symbol| *symbol < symbols);
    for length in (1..=longest).rev() {
        for symbol in leaves.by_ref().take(usize::from(uses[length])) {
            lengths[symbol] = length as u8;
        }
    }
    uses
}

fn node(weight: u32, depth: u32, symbol: usize) -> u64 {
    u64::from(weight) << 32 | u64::from(depth << 16) | symbol as u64
}

fn sink(heap: &mut [u64; HEAP], length: usize, mut place: usize) {
    let value = heap[place];
    let mut child = place * 2;
    while child <= length {
        child += usize::from(heap[child + 1] >> 16 <= heap[child] >> 16);
        if value >> 16 <= heap[child] >> 16 {
            break;
        }
        heap[place] = heap[child];
        place = child;
        child *= 2;
    }
    heap[place] = value;
}
