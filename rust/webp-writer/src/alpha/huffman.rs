use super::{Frequencies, Token, distance_code, prefix};

#[derive(Default)]
pub(super) struct Writer {
    bytes: Vec<u8>,
    pending: usize,
    count: usize,
}

impl Writer {
    pub(super) fn put(&mut self, value: usize, bits: usize) {
        self.pending |= value << self.count;
        self.count += bits;
        while self.count >= 8 {
            self.bytes.push(self.pending as u8);
            self.pending >>= 8;
            self.count -= 8;
        }
    }

    pub(super) fn finish(mut self) -> Vec<u8> {
        if self.count > 0 {
            self.bytes.push(self.pending as u8)
        }
        self.bytes
    }

    pub(super) fn stream(&mut self, tokens: &[Token], width: usize, whole: bool) {
        let mut frequencies = Frequencies::new();
        for &token in tokens {
            frequencies.add(token, width)
        }
        self.put(0, if whole { 2 } else { 1 });
        let literals = self.tree(&frequencies.literals);
        for _ in 0..3 {
            self.put(1, 4)
        }
        let distances = self.tree(&frequencies.distances);
        for &token in tokens {
            if token.len() == 1 {
                literals.write(self, token.0 as usize)
            } else {
                let (symbol, bits, extra) = prefix(token.len());
                literals.write(self, 256 + symbol);
                self.put(extra, bits);
                let (symbol, bits, extra) = prefix(distance_code(token.distance(), width));
                distances.write(self, symbol);
                self.put(extra, bits);
            }
        }
    }

    fn tree<const N: usize>(&mut self, counts: &[u32; N]) -> Code<N> {
        let code = Code::new(counts, 15);
        let used: Vec<_> = (0..N).filter(|&i| counts[i] > 0).collect();
        if used.len() <= 2 && used.iter().all(|&i| i < 256) {
            self.put(1, 1);
            self.put(usize::from(used.len() == 2), 1);
            let first = used.first().copied().unwrap_or(0);
            self.put(usize::from(first >= 2), 1);
            self.put(first, if first < 2 { 1 } else { 8 });
            if used.len() == 2 {
                self.put(used[1], 8)
            }
            return code;
        }
        let runs = runs(&code.lengths);
        let mut frequencies = [0; 19];
        for &(symbol, _, _) in &runs {
            frequencies[symbol] += 1
        }
        let lengths = Code::new(&frequencies, 7);
        let order = [17, 18, 0, 1, 2, 3, 4, 5, 16, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15];
        let single = frequencies.iter().filter(|&&n| n != 0).count() == 1;
        let sizes = order.map(|i| if single { usize::from(frequencies[i] > 0) } else { lengths.lengths[i] as usize });
        let written = (sizes.iter().rposition(|&n| n > 0).unwrap_or(0) + 1).max(4);
        self.put(0, 1);
        self.put(written - 4, 4);
        for &size in &sizes[..written] {
            self.put(size, 3)
        }
        self.put(0, 1);
        for (symbol, extra, bits) in runs {
            lengths.write(self, symbol);
            self.put(extra, bits);
        }
        code
    }
}

struct Code<const N: usize> {
    lengths: [u8; N],
    codes: [u16; N],
}

impl<const N: usize> Code<N> {
    fn new(frequencies: &[u32; N], limit: usize) -> Self {
        let mut code = Self { lengths: [0; N], codes: [0; N] };
        let mut order: Vec<_> = (0..N).filter(|&i| frequencies[i] > 0).collect();
        if order.len() <= 1 {
            return code;
        }
        order.sort_unstable_by_key(|&i| (frequencies[i], i));
        let counts = length_counts(&order, frequencies, limit);
        let mut next = 0;
        for length in (1..=limit).rev() {
            for &symbol in &order[next..next + counts[length]] {
                code.lengths[symbol] = length as u8
            }
            next += counts[length];
        }
        let mut value = 0u32;
        for length in 1..=limit {
            for (symbol, &size) in code.lengths.iter().enumerate() {
                if size as usize == length {
                    code.codes[symbol] = (value.reverse_bits() >> (32 - length)) as u16;
                    value += 1;
                }
            }
            value <<= 1;
        }
        code
    }

    fn write(&self, writer: &mut Writer, symbol: usize) {
        writer.put(self.codes[symbol].into(), self.lengths[symbol].into())
    }
}

fn length_counts(order: &[usize], frequencies: &[u32], limit: usize) -> [usize; 16] {
    let count = order.len();
    let mut weights = Vec::with_capacity(2 * count - 1);
    weights.extend(order.iter().map(|&i| frequencies[i]));
    let mut parents = vec![0; 2 * count - 1];
    let (mut leaf, mut node) = (0, count);
    for next in count..2 * count - 1 {
        let mut weight = 0;
        for _ in 0..2 {
            let index =
                if leaf < count && (node >= next || weights[leaf] <= weights[node]) { &mut leaf } else { &mut node };
            weight += weights[*index];
            parents[*index] = next;
            *index += 1;
        }
        weights.push(weight);
    }
    let mut counts = [0; 16];
    for i in (0..2 * count - 2).rev() {
        parents[i] = parents[parents[i]] + 1;
        if i < count {
            counts[parents[i].min(limit)] += 1
        }
    }
    let total: usize = (1..=limit).map(|i| counts[i] << (limit - i)).sum();
    for _ in (1 << limit)..total {
        counts[limit] -= 1;
        if let Some(shorter) = (1..limit).rfind(|&i| counts[i] > 0) {
            counts[shorter] -= 1;
            counts[shorter + 1] += 2;
        }
    }
    counts
}

fn runs(lengths: &[u8]) -> Vec<(usize, usize, usize)> {
    let mut runs = Vec::new();
    let mut start = 0;
    while start < lengths.len() {
        let length = lengths[start] as usize;
        let mut end = start + 1;
        while end < lengths.len() && lengths[end] as usize == length {
            end += 1
        }
        if length > 0 {
            runs.push((length, 0, 0));
            start += 1
        }
        while start < end {
            let count = end - start;
            let repeat = if count < 3 {
                1
            } else if length > 0 {
                count.min(6)
            } else {
                count.min(138)
            };
            runs.push(match (repeat, length) {
                (1, _) => (length, 0, 0),
                (_, 1..) => (16, repeat - 3, 2),
                (3..=10, 0) => (17, repeat - 3, 3),
                _ => (18, repeat - 11, 7),
            });
            start += repeat;
        }
    }
    runs
}
