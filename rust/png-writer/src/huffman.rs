const ORDER: [usize; 19] = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15];

pub fn lengths<const N: usize>(frequencies: &[u32; N], limit: usize) -> [u8; N] {
    let mut order = [0usize; N];
    let mut count = 0;
    for (i, &value) in frequencies.iter().enumerate() {
        if value != 0 {
            order[count] = i;
            count += 1
        }
    }
    let order = &mut order[..count];
    order.sort_unstable_by_key(|&index| (frequencies[index], index));
    let mut weights = [0u32; 572];
    let mut parents = [0usize; 572];
    for (i, &symbol) in order.iter().enumerate() {
        weights[i] = frequencies[symbol];
    }
    let mut leaf = 0;
    let mut node = count;
    for next in count..2 * count - 1 {
        for _ in 0..2 {
            let part = if leaf < count && (node >= next || weights[leaf] <= weights[node]) {
                leaf += 1;
                leaf - 1
            } else {
                node += 1;
                node - 1
            };
            weights[next] += weights[part];
            parents[part] = next;
        }
    }
    let mut depth = [0usize; 572];
    let mut counts = [0usize; 16];
    for i in (0..2 * count - 2).rev() {
        depth[i] = depth[parents[i]] + 1;
        if i < count {
            counts[depth[i].min(limit)] += 1;
        }
    }
    let mut total: usize = (1..=limit).map(|n| counts[n] << (limit - n)).sum();
    while total > 1 << limit {
        counts[limit] -= 1;
        if let Some(shorter) = (1..limit).rfind(|&n| counts[n] > 0) {
            counts[shorter] -= 1;
            counts[shorter + 1] += 2;
        }
        total -= 1;
    }
    let mut result = [0; N];
    let mut next = 0;
    for n in (1..=limit).rev() {
        for &symbol in &order[next..next + counts[n]] {
            result[symbol] = n as u8
        }
        next += counts[n];
    }
    result
}

#[derive(Clone, Copy, Default)]
pub struct Code(u64);

impl Code {
    #[inline]
    pub fn new(value: u32, length: u32) -> Self {
        Self((u64::from(value) << 8) | u64::from(length))
    }

    #[inline]
    pub fn append(self, value: u32, length: u32) -> Self {
        Self((self.0 | ((u64::from(value) << 8) << self.len())) + u64::from(length))
    }

    #[inline]
    pub fn len(self) -> u32 {
        (self.0 & 255) as u32
    }

    #[inline]
    pub fn value(self) -> u64 {
        self.0 >> 8
    }
}

pub fn codes<const N: usize>(lengths: &[u8; N]) -> [Code; N] {
    let mut counts = [0u32; 16];
    for &n in lengths {
        counts[n as usize] += 1;
    }
    let mut first = [0u32; 16];
    for n in 2..=15 {
        first[n] = (first[n - 1] + counts[n - 1]) << 1;
    }
    let mut result = [Code::default(); N];
    for (slot, &n) in result.iter_mut().zip(lengths) {
        if n != 0 {
            let next = &mut first[n as usize];
            *slot = Code::new(next.reverse_bits() >> (32 - n), u32::from(n));
            *next += 1;
        }
    }
    result
}

fn used(lengths: &[u8]) -> usize {
    lengths.iter().rposition(|&n| n != 0).map_or(0, |i| i + 1)
}

pub fn header(literals: &[u8; 286], distances: &[u8; 30]) -> Vec<Code> {
    let nl = used(literals).max(257);
    let nd = used(distances);
    let mut sequence = [0u8; 316];
    sequence[..nl].copy_from_slice(&literals[..nl]);
    sequence[nl..nl + nd].copy_from_slice(&distances[..nd]);
    let mut frequency = [0u32; 19];
    let mut runs = Vec::with_capacity(nl + nd);
    let mut push = |symbol: usize, value: usize, bits: u32| {
        frequency[symbol] += 1;
        runs.push((symbol as u8, value as u8, bits as u8));
    };
    let mut i = 0;
    while i < nl + nd {
        let n = sequence[i];
        let mut count = 1;
        while i + count < nl + nd && sequence[i + count] == n {
            count += 1;
        }
        i += count;
        if n != 0 {
            push(n as usize, 0, 0);
            count -= 1;
        }
        while count >= 3 {
            let take = count.min(if n == 0 { 138 } else { 6 });
            if n != 0 {
                push(16, take - 3, 2)
            } else if take < 11 {
                push(17, take - 3, 3)
            } else {
                push(18, take - 11, 7)
            }
            count -= take;
        }
        for _ in 0..count {
            push(n as usize, 0, 0)
        }
    }
    let sizes = lengths(&frequency, 7);
    let encoded = codes(&sizes);
    let n = used(&ORDER.map(|i| sizes[i])).max(4);
    let mut fields = Vec::with_capacity(3 + n + runs.len());
    fields.push(Code::new((nl - 257) as u32, 5));
    fields.push(Code::new((nd - 1) as u32, 5));
    fields.push(Code::new((n - 4) as u32, 4));
    for &index in &ORDER[..n] {
        fields.push(Code::new(u32::from(sizes[index]), 3));
    }
    for (symbol, value, count) in runs {
        fields.push(encoded[symbol as usize].append(u32::from(value), u32::from(count)));
    }
    fields
}

#[cfg(test)]
mod tests {
    use super::*;
    fn check<const N: usize>(limit: usize) {
        let mut freq = [1; N];
        for i in 2..N {
            freq[i] = freq[i - 1] + freq[i - 2]
        }
        let sizes = lengths(&freq, limit);
        assert_eq!(sizes.iter().map(|&n| 1usize << (limit - n as usize)).sum::<usize>(), 1 << limit);
        assert!(sizes.iter().all(|&n| n >= 1 && n <= limit as u8));
        assert!(sizes.windows(2).all(|p| p[0] >= p[1]));
    }

    #[test]
    fn limited_code_lengths() {
        check::<19>(7);
        check::<40>(15);
        check::<2>(15);
    }
}
