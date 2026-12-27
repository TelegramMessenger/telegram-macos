use crate::stream::{Writer, codes, segment};
use crate::transform::Block;
use std::cmp::Reverse;
use std::collections::BinaryHeap;

const RAW: u8 = 255;
const LONGEST_RUN: usize = 0x7fff;
const MOST_BITS: usize = 937;

#[derive(Clone, Copy)]
struct Run {
    length: usize,
    held: [u16; 64],
    bits: usize,
}

impl Run {
    const EMPTY: Self = Self { length: 0, held: [0; 64], bits: 0 };

    fn hold(&mut self, bits: u64, mut count: usize) {
        while count > 0 {
            let offset = self.bits % 16;
            let n = count.min(16 - offset);
            count -= n;
            let slot = &mut self.held[self.bits / 16];
            let old = if offset == 0 { 0 } else { u32::from(*slot) };
            *slot = ((old << n) | ((bits >> count) as u32 & ((1 << n) - 1))) as u16;
            self.bits += n;
        }
    }

    fn can_grow(&self, next: &Self) -> bool {
        self.length == 0 || self.length + next.length < LONGEST_RUN && self.bits + next.bits <= MOST_BITS
    }

    fn grow(&mut self, next: &Self) {
        self.length += next.length;
        for (held, start) in next.held.into_iter().zip((0..next.bits).step_by(16)) {
            self.hold(held.into(), (next.bits - start).min(16));
        }
    }
}

pub struct Scan {
    tokens: Vec<u16>,
    counts: [u32; 256],
    run: Run,
    first_run: Option<Run>,
}

impl Scan {
    pub fn new() -> Self {
        Self { tokens: Vec::new(), counts: [0; 256], run: Run::EMPTY, first_run: Some(Run::EMPTY) }
    }

    pub fn start_part(&mut self) {
        self.tokens.clear();
        self.counts.fill(0);
        self.run = Run::EMPTY;
        self.first_run = None;
    }

    fn part_start(&self) -> &Run {
        match &self.first_run {
            Some(run) => run,
            None if self.tokens.is_empty() => &self.run,
            None => &Run::EMPTY,
        }
    }

    pub fn can_join(&self, part: &Self) -> bool {
        self.run.can_grow(part.part_start())
    }

    pub fn join(&mut self, part: &Self) {
        self.run.grow(part.part_start());
        if part.first_run.is_some() || !part.tokens.is_empty() {
            self.finish_run();
            self.tokens.extend_from_slice(&part.tokens);
            self.counts.iter_mut().zip(&part.counts).for_each(|(count, more)| *count += more);
            self.run = part.run;
        }
    }

    #[inline]
    pub fn put(&mut self, symbol: u8, value: u32, length: u32) {
        debug_assert!(length <= 16 && value < (1 << length));
        self.counts[symbol as usize] += 1;
        let head = u16::from(symbol) << 8;
        if length <= 6 {
            self.tokens.push(head | (1 << length) | value as u16)
        } else {
            self.tokens.push(head | 128 | length as u16);
            self.tokens.push(value as u16)
        }
    }

    #[cold]
    fn raw(&mut self, bits: u64, mut count: usize) {
        while count != 0 {
            let n = count.min(16);
            count -= n;
            self.put(RAW, ((bits >> count) as u32) & ((1 << n) - 1), n as u32);
        }
    }

    fn finish_run(&mut self) {
        if self.run.length == 0 {
            return;
        }
        if self.first_run.is_none() && self.tokens.is_empty() {
            self.first_run = Some(self.run);
        } else {
            let n = self.run.length.ilog2();
            self.put((n << 4) as u8, self.run.length as u32 - (1 << n), n);
            for i in 0..self.run.bits.div_ceil(16) {
                self.put(RAW, self.run.held[i].into(), (self.run.bits - 16 * i).min(16) as u32)
            }
        }
        (self.run.length, self.run.bits) = (0, 0);
    }

    #[inline]
    fn skip(&mut self) {
        self.run.length += 1;
        if self.run.length == LONGEST_RUN {
            self.finish_run()
        }
    }

    fn end(&mut self, bits: u64, count: usize) {
        self.run.length += 1;
        self.run.hold(bits, count);
        if self.run.length == LONGEST_RUN || self.run.bits > MOST_BITS {
            self.finish_run()
        }
    }

    #[inline(always)]
    pub fn first(&mut self, block: &Block, first: usize, last: usize, shift: usize) {
        let mut rest = block.present[shift] & (u64::MAX << first) & (u64::MAX >> (63 - last));
        if rest != 0 && self.run.length != 0 {
            self.finish_run()
        }
        let mut previous = first - 1;
        while rest != 0 {
            let i = rest.trailing_zeros() as usize;
            rest &= rest - 1;
            let mut zeros = i - previous - 1;
            previous = i;
            while zeros >= 16 {
                self.put(0xf0, 0, 0);
                zeros -= 16
            }
            let packed = u32::from(block.packed(i));
            let level = packed >> (shift + 1);
            let length = 32 - level.leading_zeros();
            let bits = if packed & 1 != 0 { !level } else { level };
            self.put(((zeros << 4) as u8) | length as u8, bits & ((1 << length) - 1), length);
        }
        if previous < last {
            self.skip()
        }
    }

    #[cold]
    fn split_zeros(&mut self, zeros: &mut usize, bits: &mut u64, count: &mut usize) {
        while *zeros >= 16 {
            self.put(0xf0, 0, 0);
            self.raw(*bits, *count);
            *bits = 0;
            *count = 0;
            *zeros -= 16;
        }
    }

    #[inline]
    pub fn refine(&mut self, block: &Block, shift: usize) {
        let all = block.present[shift];
        if all == 0 {
            self.skip();
            return;
        }
        let mut older = block.present[shift + 1];
        let mut fresh = all & !older;
        if fresh != 0 && self.run.length != 0 {
            self.finish_run()
        }
        let mut previous = 0;
        let mut bits = 0u64;
        let mut count = 0;
        while fresh != 0 {
            let i = fresh.trailing_zeros() as usize;
            let mut zeros = 0;
            let mut between = older & (fresh ^ (fresh - 1));
            older ^= between;
            while between != 0 {
                let index = between.trailing_zeros() as usize;
                between &= between - 1;
                zeros += index - previous - 1;
                previous = index;
                if zeros >= 16 {
                    self.split_zeros(&mut zeros, &mut bits, &mut count);
                }
                bits = (bits << 1) | u64::from((block.packed(index) >> (shift + 1)) & 1);
                count += 1;
            }
            zeros += i - previous - 1;
            if zeros >= 16 {
                self.split_zeros(&mut zeros, &mut bits, &mut count);
            }
            let sign = u32::from(!block.packed(i) & 1);
            let symbol = (zeros * 16 + 1) as u8;
            if count < 16 {
                self.put(symbol, (sign << count) | bits as u32, count as u32 + 1);
            } else {
                self.put(symbol, sign, 1);
                self.raw(bits, count);
            }
            bits = 0;
            count = 0;
            previous = i;
            fresh &= fresh - 1;
        }
        while older != 0 {
            let index = older.trailing_zeros() as usize;
            older &= older - 1;
            bits = (bits << 1) | u64::from((block.packed(index) >> (shift + 1)) & 1);
            count += 1;
        }
        if count != 0 {
            self.end(bits, count)
        } else if previous < 63 {
            self.skip()
        }
    }

    pub fn write(mut self, file: &mut Vec<u8>, header: &[u8], id: u8) {
        self.finish_run();
        let mut table = [0u32; 256];
        if id == 0 {
            for i in 0..2 {
                let offset = i * 16;
                let definition = huffman(&self.counts[offset..offset + 16], i as u8);
                segment(file, 0xc4, &definition);
                table[offset..offset + 16].copy_from_slice(&codes(&definition)[..16]);
            }
        } else {
            self.counts[RAW as usize] = 0;
            let definition = huffman(&self.counts, id);
            segment(file, 0xc4, &definition);
            table = codes(&definition);
        }
        segment(file, 0xda, header);
        file.reserve(self.tokens.len() / 2);
        let mut writer = Writer::default();
        let mut index = 0;
        while index < self.tokens.len() {
            let head = self.tokens[index];
            index += 1;
            let payload = u32::from(head & 255);
            let (length, value) = if payload < 128 {
                let n = 31 - payload.leading_zeros();
                (n, payload ^ (1 << n))
            } else {
                index += 1;
                (payload & 31, u32::from(self.tokens[index - 1]))
            };
            writer.put(file, table[(head >> 8) as usize], value, length);
        }
        writer.finish(file);
    }
}

pub fn huffman<T: Copy + Into<u64>>(counts: &[T], id: u8) -> Vec<u8> {
    let mut heap = BinaryHeap::with_capacity(257);
    let mut parents = [0usize; 514];
    for (symbol, &n) in counts.iter().enumerate() {
        let n = n.into();
        if n > 0 {
            heap.push((Reverse(n), symbol, symbol))
        }
    }
    heap.push((Reverse(1), 256, 256));
    let mut next = 257;
    while let (Some((Reverse(first), key, a)), Some((Reverse(second), _, b))) = (heap.pop(), heap.pop()) {
        parents[a] = next;
        parents[b] = next;
        heap.push((Reverse(first + second), key, next));
        next += 1;
    }
    let mut lengths = [0usize; 514];
    let mut amounts = [0usize; 258];
    for i in (0..next - 1).rev() {
        if parents[i] != 0 {
            lengths[i] = lengths[parents[i]] + 1;
            if i <= 256 {
                amounts[lengths[i]] += 1
            }
        }
    }
    for length in (17..=257).rev() {
        while amounts[length] > 0 {
            let mut shorter = length - 2;
            while amounts[shorter] == 0 {
                shorter -= 1
            }
            amounts[length] -= 2;
            amounts[length - 1] += 1;
            amounts[shorter + 1] += 2;
            amounts[shorter] -= 1;
        }
    }
    if let Some(n) = (1..=16).rfind(|&i| amounts[i] > 0) {
        amounts[n] -= 1
    }
    let mut symbols: Vec<_> = (0..counts.len()).filter(|&i| lengths[i] > 0).map(|i| (lengths[i], i as u8)).collect();
    symbols.sort_unstable();
    let mut definition = Vec::with_capacity(17 + symbols.len());
    definition.push(id);
    definition.extend(amounts[1..=16].iter().map(|&n| n as u8));
    definition.extend(symbols.into_iter().map(|(_, s)| s));
    definition
}

#[cfg(test)]
mod tests {
    use super::{RAW, Scan, Writer};
    #[test]
    fn packed_and_extended_tokens() {
        let mut scan = Scan::new();
        let mut writer = Writer::default();
        let mut expected = Vec::new();
        for length in 0..=16 {
            let ones = (1 << length) - 1;
            for value in [0, ones, ones & 0xaa55] {
                scan.put(RAW, value, length);
                writer.put(&mut expected, 0, value, length);
            }
        }
        writer.finish(&mut expected);
        let mut file = Vec::new();
        scan.write(&mut file, &[], 0x10);
        let table_length = usize::from(u16::from_be_bytes([file[2], file[3]]));
        assert_eq!(&file[2 + table_length + 4..], expected);
    }
}
