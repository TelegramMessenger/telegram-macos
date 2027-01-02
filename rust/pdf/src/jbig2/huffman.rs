use super::{Budget, Input, Invalid, Result, Segment, check};
use std::sync::LazyLock;

const FAST_BITS: usize = 9;
const MAX_CODE_BITS: usize = 32;

const END: i64 = i64::MIN;
const STANDARD: &[&[(i64, usize, i8)]] = &[
    &[(0, 1, 4), (16, 2, 8), (272, 3, 16), (65808, 3, 32)],
    &[(0, 1, 0), (1, 2, 0), (2, 3, 0), (3, 4, 3), (11, 5, 6), (75, 6, 32), (END, 6, 0)],
    &[(-256, 8, 8), (0, 1, 0), (1, 2, 0), (2, 3, 0), (3, 4, 3), (11, 5, 6), (-257, 8, -32), (75, 7, 32), (END, 6, 0)],
    &[(1, 1, 0), (2, 2, 0), (3, 3, 0), (4, 4, 3), (12, 5, 6), (76, 5, 32)],
    &[(-255, 7, 8), (1, 1, 0), (2, 2, 0), (3, 3, 0), (4, 4, 3), (12, 5, 6), (-256, 7, -32), (76, 6, 32)],
    &[
        (-2048, 5, 10),
        (-1024, 4, 9),
        (-512, 4, 8),
        (-256, 4, 7),
        (-128, 5, 6),
        (-64, 5, 5),
        (-32, 4, 5),
        (0, 2, 7),
        (128, 3, 7),
        (256, 3, 8),
        (512, 4, 9),
        (1024, 4, 10),
        (-2049, 6, -32),
        (2048, 6, 32),
    ],
    &[
        (-1024, 4, 9),
        (-512, 3, 8),
        (-256, 4, 7),
        (-128, 5, 6),
        (-64, 5, 5),
        (-32, 4, 5),
        (0, 4, 5),
        (32, 5, 5),
        (64, 5, 6),
        (128, 4, 7),
        (256, 3, 8),
        (512, 3, 9),
        (1024, 3, 10),
        (-1025, 5, -32),
        (2048, 5, 32),
    ],
    &[
        (-15, 8, 3),
        (-7, 9, 1),
        (-5, 8, 1),
        (-3, 9, 0),
        (-2, 7, 0),
        (-1, 4, 0),
        (0, 2, 1),
        (2, 5, 0),
        (3, 6, 0),
        (4, 3, 4),
        (20, 6, 1),
        (22, 4, 4),
        (38, 4, 5),
        (70, 5, 6),
        (134, 5, 7),
        (262, 6, 7),
        (390, 7, 8),
        (646, 6, 10),
        (-16, 9, -32),
        (1670, 9, 32),
        (END, 2, 0),
    ],
    &[
        (-31, 8, 4),
        (-15, 9, 2),
        (-11, 8, 2),
        (-7, 9, 1),
        (-5, 7, 1),
        (-3, 4, 1),
        (-1, 3, 1),
        (1, 3, 1),
        (3, 5, 1),
        (5, 6, 1),
        (7, 3, 5),
        (39, 6, 2),
        (43, 4, 5),
        (75, 4, 6),
        (139, 5, 7),
        (267, 5, 8),
        (523, 6, 8),
        (779, 7, 9),
        (1291, 6, 11),
        (-32, 9, -32),
        (3339, 9, 32),
        (END, 2, 0),
    ],
    &[
        (-21, 7, 4),
        (-5, 8, 0),
        (-4, 7, 0),
        (-3, 5, 0),
        (-2, 2, 2),
        (2, 5, 0),
        (3, 6, 0),
        (4, 7, 0),
        (5, 8, 0),
        (6, 2, 6),
        (70, 5, 5),
        (102, 6, 5),
        (134, 6, 6),
        (198, 6, 7),
        (326, 6, 8),
        (582, 6, 9),
        (1094, 6, 10),
        (2118, 7, 11),
        (-22, 8, -32),
        (4166, 8, 32),
        (END, 2, 0),
    ],
    &[
        (1, 1, 0),
        (2, 2, 1),
        (4, 4, 0),
        (5, 4, 1),
        (7, 5, 1),
        (9, 5, 2),
        (13, 6, 2),
        (17, 7, 2),
        (21, 7, 3),
        (29, 7, 4),
        (45, 7, 5),
        (77, 7, 6),
        (141, 7, 32),
    ],
    &[
        (1, 1, 0),
        (2, 2, 0),
        (3, 3, 1),
        (5, 5, 0),
        (6, 5, 1),
        (8, 6, 1),
        (10, 7, 0),
        (11, 7, 1),
        (13, 7, 2),
        (17, 7, 3),
        (25, 7, 4),
        (41, 8, 5),
        (73, 8, 32),
    ],
    &[
        (1, 1, 0),
        (2, 3, 0),
        (3, 4, 0),
        (4, 5, 0),
        (5, 4, 1),
        (7, 3, 3),
        (15, 6, 1),
        (17, 6, 2),
        (21, 6, 3),
        (29, 6, 4),
        (45, 6, 5),
        (77, 7, 6),
        (141, 7, 32),
    ],
    &[(-2, 3, 0), (-1, 3, 0), (0, 1, 0), (1, 3, 0), (2, 3, 0)],
    &[
        (-24, 7, 4),
        (-8, 6, 2),
        (-4, 5, 1),
        (-2, 4, 0),
        (-1, 3, 0),
        (0, 1, 0),
        (1, 3, 0),
        (2, 4, 0),
        (3, 5, 1),
        (5, 6, 2),
        (9, 7, 4),
        (-25, 7, -32),
        (25, 7, 32),
    ],
];

static TABLES: LazyLock<Vec<Table>> = LazyLock::new(|| STANDARD.iter().map(|spec| Table::new(spec)).collect());

#[derive(Clone, Copy)]
struct Entry {
    low: i64,
    range: i8,
}

#[derive(Clone, Copy)]
struct Level {
    first: u64,
    count: u64,
    offset: usize,
}

pub(super) struct Table {
    fast: Vec<u32>,
    entries: Vec<Entry>,
    levels: Vec<Level>,
    fast_bits: usize,
}

impl Table {
    pub(super) fn standard(index: usize) -> &'static Self {
        &TABLES[index - 1]
    }

    pub(super) fn select<'a, const N: usize>(
        flags: usize,
        choices: [(usize, usize, &[usize]); N],
        others: &[&'a Segment],
    ) -> Result<Vec<&'a Self>> {
        let mut own = others.iter().filter_map(|segment| match *segment {
            Segment::Table(table) => Some(table),
            _ => None,
        });
        choices
            .into_iter()
            .map(|(shift, mask, standard)| match standard.get((flags >> shift) & mask) {
                Some(&index) => Ok(Self::standard(index)),
                None => own.next().ok_or(Invalid),
            })
            .collect()
    }

    pub(super) fn new(lines: &[(i64, usize, i8)]) -> Self {
        let mut counts = [0usize; MAX_CODE_BITS + 1];
        let mut longest = 0usize;
        for &(_, size, _) in lines {
            if (1..=MAX_CODE_BITS).contains(&size) {
                counts[size] += 1;
                longest = longest.max(size);
            }
        }
        if longest == 0 {
            return Self { fast: Vec::new(), entries: Vec::new(), levels: Vec::new(), fast_bits: 0 };
        }
        let fast_bits = longest.min(FAST_BITS);
        let mut offsets = [0usize; MAX_CODE_BITS + 1];
        let mut total = 0usize;
        for size in 1..=longest {
            offsets[size] = total;
            total += counts[size];
        }
        let mut entries = vec![Entry { low: 0, range: 0 }; total];
        let mut cursors = offsets;
        for &(low, size, range) in lines {
            if (1..=MAX_CODE_BITS).contains(&size) {
                let at = cursors[size];
                cursors[size] += 1;
                entries[at] = Entry { low, range };
            }
        }
        let mut fast = vec![0u32; 1 << fast_bits];
        let mut levels = Vec::with_capacity(longest.saturating_sub(fast_bits));
        let mut code = 0u64;
        for size in 1..=longest {
            code <<= 1;
            let limit = 1u64 << size;
            if code >= limit {
                break;
            }
            let count = counts[size];
            let offset = offsets[size];
            let kept = (count as u64).min(limit - code);
            if size <= fast_bits {
                let shift = fast_bits - size;
                for i in 0..kept as usize {
                    let start = (code as usize) << shift;
                    let end = start + (1 << shift);
                    fast[start..end].fill(((offset + i) as u32) << 4 | size as u32);
                    code += 1;
                }
                if kept < count as u64 {
                    break;
                }
            } else {
                levels.push(Level { first: code, count: kept, offset });
                code += kept;
            }
        }
        Self { fast, entries, levels, fast_bits }
    }

    pub(super) fn read(input: &mut Input<'_>, budget: &mut Budget<'_>) -> Result<Self> {
        let flags = input.unsigned(1)?;
        let low = input.signed()?;
        let high = input.signed()?;
        let sizes = ((flags >> 1) & 7) + 1;
        let ranges = ((flags >> 4) & 7) + 1;
        let mut lines = Vec::new();
        let mut place = low;
        while place < high {
            check(lines.len() < 1 << 16)?;
            let size = input.bits(sizes)?;
            let range = input.bits(ranges)?;
            check(range <= 32)?;
            lines.push((place, size, range as i8));
            place += 1 << range;
        }
        lines.push((low - 1, input.bits(sizes)?, -32));
        lines.push((place, input.bits(sizes)?, 32));
        if flags & 1 != 0 {
            lines.push((END, input.bits(sizes)?, 0));
        }
        check(lines.iter().all(|&(_, size, _)| size <= 32) && budget.charge(lines.len(), 64))?;
        Ok(Self::new(&lines))
    }

    #[inline]
    fn finish(entry: Entry, input: &mut Input<'_>) -> Result<Option<i64>> {
        if entry.low == END {
            return Ok(None);
        }
        if entry.range == 0 {
            return Ok(Some(entry.low));
        }
        let step = input.bits(usize::from(entry.range.unsigned_abs()))? as i64;
        Ok(Some(if entry.range < 0 { entry.low - step } else { entry.low + step }))
    }

    pub(super) fn number(&self, input: &mut Input<'_>) -> Result<Option<i64>> {
        if self.fast_bits == 0 {
            return Err(Invalid);
        }
        let (peek, available) = input.peek(self.fast_bits);
        if available == 0 {
            return Err(Invalid);
        }
        let packed = self.fast[peek];
        if packed != 0 {
            let size = (packed & 0xf) as usize;
            if size > available {
                return Err(Invalid);
            }
            input.skip(size);
            return Self::finish(self.entries[(packed >> 4) as usize], input);
        }
        if self.levels.is_empty() || available < self.fast_bits {
            return Err(Invalid);
        }
        let mut code = peek as u64;
        input.skip(self.fast_bits);
        for level in &self.levels {
            code = (code << 1) | input.bits(1)? as u64;
            if let Some(pos) = code.checked_sub(level.first)
                && pos < level.count
            {
                return Self::finish(self.entries[level.offset + pos as usize], input);
            }
        }
        Err(Invalid)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::HashMap;

    struct Reference {
        codes: HashMap<u64, (i64, i8)>,
        longest: usize,
    }

    impl Reference {
        fn new(lines: &[(i64, usize, i8)]) -> Self {
            let longest = lines.iter().map(|&(_, size, _)| size).max().unwrap_or(0);
            let mut code = 0u64;
            let mut codes = HashMap::new();
            for size in 1..=longest {
                code <<= 1;
                for &(low, n, range) in lines {
                    if n == size {
                        codes.insert(1 << size | code, (low, range));
                        code += 1;
                    }
                }
            }
            Self { codes, longest }
        }

        fn number(&self, input: &mut Input<'_>) -> Result<Option<i64>> {
            let mut code = 1u64;
            for _ in 0..self.longest {
                code = (code << 1) | input.bits(1)? as u64;
                if let Some(&(low, range)) = self.codes.get(&code) {
                    if low == END {
                        return Ok(None);
                    }
                    let step = input.bits(usize::from(range.unsigned_abs()))? as i64;
                    return Ok(Some(if range < 0 { low - step } else { low + step }));
                }
            }
            Err(Invalid)
        }
    }

    fn check_matches(lines: &[(i64, usize, i8)], samples: &[&[u8]]) {
        let fast = Table::new(lines);
        let reference = Reference::new(lines);
        for &data in samples {
            for bit in 0..8 {
                if data.is_empty() && bit > 0 {
                    continue;
                }
                let mut a = Input { rest: data, bit };
                let mut b = Input { rest: data, bit };
                let r1 = fast.number(&mut a).ok();
                let r2 = reference.number(&mut b).ok();
                assert_eq!(r1, r2, "value mismatch at bit {bit} for {data:?}");
                if r1.is_some() {
                    assert_eq!((a.rest.len(), a.bit), (b.rest.len(), b.bit), "cursor mismatch at bit {bit}");
                }
            }
        }
    }

    #[test]
    fn all_standard_tables_match_reference_across_offsets_and_eof() {
        let mut data = Vec::with_capacity(256);
        let mut state = 0x9E37_79B9_7F4A_7C15u64;
        for _ in 0..256 {
            state ^= state << 13;
            state ^= state >> 7;
            state ^= state << 17;
            data.push(state as u8);
        }
        let slices: Vec<&[u8]> = (0..data.len()).map(|i| &data[i..i.min(data.len())]).collect();
        let tails: Vec<&[u8]> = (0..=12.min(data.len())).map(|n| &data[data.len() - n..]).collect();
        let bytes: Vec<u8> = (0u8..=255).collect();
        let all_bytes: Vec<&[u8]> = bytes.chunks_exact(1).collect();
        for &spec in STANDARD {
            check_matches(spec, &slices);
            check_matches(spec, &tails);
            check_matches(spec, &all_bytes);
        }
    }

    #[test]
    fn deep_and_sparse_and_edge_tables_match_reference() {
        let deep: Vec<(i64, usize, i8)> = vec![
            (1, 1, 0),
            (2, 2, 0),
            (3, 3, 2),
            (7, 8, -4),
            (10, 9, 0),
            (11, 10, 5),
            (43, 12, 0),
            (44, 15, -8),
            (45, 20, 16),
            (END, 32, 0),
            (999, 32, 32),
        ];
        let only_deep: Vec<(i64, usize, i8)> = vec![(7, 12, 0), (8, 12, 3), (END, 12, 0)];
        let data: [&[u8]; 7] = [
            &[],
            &[0xff],
            &[0xff, 0xff],
            &[0xff, 0xff, 0xff, 0xff, 0x00, 0x12, 0x34, 0x56, 0x78],
            &[0xff, 0xfe, 0x00, 0x01, 0x02],
            &[0x80, 0x00, 0x00, 0x00],
            &[0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00],
        ];
        check_matches(&deep, &data);
        check_matches(&only_deep, &data);
        for spec in [&[][..], &[(0, 0, 0)][..]] {
            let empty = Table::new(spec);
            assert!(empty.number(&mut Input::new(&[0xff, 0xff])).is_err());
        }
        let oversubscribed = Table::new(&[(1, 1, 0), (2, 1, 0), (3, 1, 0), (4, 2, 0)]);
        assert_eq!(oversubscribed.number(&mut Input::new(&[0x00])).ok(), Some(Some(1)));
        assert_eq!(oversubscribed.number(&mut Input::new(&[0x80])).ok(), Some(Some(2)));
    }
}
