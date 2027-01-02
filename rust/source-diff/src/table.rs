const BITS: usize = u64::BITS as usize;

pub struct Table {
    width: usize,
    rows: Vec<u64>,
    ones: Vec<u32>,
}

impl Table {
    pub fn new(removed: &[usize], added: &[usize]) -> Self {
        let width = added.len() / BITS + 1;
        let kinds = added.iter().max().map_or(0, |&number| number + 1);
        if width == 1 {
            let mut masks = vec![0_u64; kinds];
            for (place, &number) in added.iter().rev().enumerate() {
                masks[number] |= 1_u64 << place;
            }
            let mut rows = Vec::with_capacity(removed.len() + 1);
            let mut before = u64::MAX;
            rows.push(before);
            for &number in removed.iter().rev() {
                if let Some(&mask) = masks.get(number) {
                    before = before.wrapping_add(before & mask) | (before & !mask);
                }
                rows.push(before);
            }
            return Self { width, rows, ones: vec![0; removed.len() + 1] };
        }
        let mut offsets = vec![0_usize; kinds + 1];
        for &number in added {
            offsets[number + 1] += 1;
        }
        for i in 1..=kinds {
            offsets[i] += offsets[i - 1];
        }
        let mut cursor = offsets[..kinds].to_vec();
        let mut flat = vec![0_usize; added.len()];
        for (place, &number) in added.iter().rev().enumerate() {
            flat[cursor[number]] = place;
            cursor[number] += 1;
        }
        let total = (removed.len() + 1) * width;
        let mut rows = vec![0_u64; total];
        let mut ones = vec![0_u32; total];
        rows[..width].fill(u64::MAX);
        for (word, slot) in ones[..width].iter_mut().enumerate() {
            *slot = (word as u32) * (BITS as u32);
        }
        let mut found = vec![0_u64; width];
        for (row, &number) in removed.iter().rev().enumerate() {
            let split = (row + 1) * width;
            let (prev_rows, rest_rows) = rows.split_at_mut(split);
            let prev = &prev_rows[row * width..];
            let next = &mut rest_rows[..width];
            let (prev_ones_all, rest_ones) = ones.split_at_mut(split);
            let prev_ones = &prev_ones_all[row * width..];
            let next_ones = &mut rest_ones[..width];
            let slice = if number < kinds { &flat[offsets[number]..offsets[number + 1]] } else { &[] };
            if slice.is_empty() {
                next.copy_from_slice(prev);
                next_ones.copy_from_slice(prev_ones);
                continue;
            }
            let first_word = slice[0] / BITS;
            let last_word = slice[slice.len() - 1] / BITS;
            next[..first_word].copy_from_slice(&prev[..first_word]);
            next_ones[..first_word].copy_from_slice(&prev_ones[..first_word]);
            let mut sum = prev_ones[first_word];
            let mut carry = false;
            if slice.len() == 1 {
                let before = prev[first_word];
                let mask = 1_u64 << (slice[0] % BITS);
                let (added_word, first) = before.overflowing_add(before & mask);
                carry = first;
                let value = added_word | (before & !mask);
                next[first_word] = value;
                next_ones[first_word] = sum;
                sum += value.count_ones();
            } else {
                for &place in slice {
                    found[place / BITS] |= 1_u64 << (place % BITS);
                }
                for word in first_word..=last_word {
                    let mask = found[word];
                    found[word] = 0;
                    let before = prev[word];
                    let (added_word, first) = before.overflowing_add(before & mask);
                    let (added_word, second) = added_word.overflowing_add(u64::from(carry));
                    carry = first || second;
                    let value = added_word | (before & !mask);
                    next[word] = value;
                    next_ones[word] = sum;
                    sum += value.count_ones();
                }
            }
            let mut word = last_word + 1;
            while carry && word < width {
                let before = prev[word];
                let (value, next_carry) = before.overflowing_add(1);
                carry = next_carry;
                let value = value | before;
                next[word] = value;
                next_ones[word] = sum;
                sum += value.count_ones();
                word += 1;
            }
            if word < width {
                next[word..].copy_from_slice(&prev[word..]);
                let prev_base = prev_ones[word];
                if sum == prev_base {
                    next_ones[word..].copy_from_slice(&prev_ones[word..]);
                } else {
                    let delta = sum.wrapping_sub(prev_base);
                    for (dst, &src) in next_ones[word..].iter_mut().zip(&prev_ones[word..]) {
                        *dst = src.wrapping_add(delta);
                    }
                }
            }
        }
        Self { width, rows, ones }
    }

    pub fn length(&self, rows: usize, columns: usize) -> usize {
        let word = rows * self.width + columns / BITS;
        let low = self.rows[word] & ((1 << (columns % BITS)) - 1);
        columns - (self.ones[word] + low.count_ones()) as usize
    }
}

#[cfg(test)]
mod tests {
    use super::{BITS, Table};

    fn reference(removed: &[usize], added: &[usize]) -> (usize, Vec<u64>, Vec<u32>) {
        let width = added.len() / BITS + 1;
        let kinds = added.iter().max().map_or(0, |&number| number + 1);
        let mut places = vec![Vec::new(); kinds];
        for (place, &number) in added.iter().rev().enumerate() {
            places[number].push(place);
        }
        let mut rows = vec![u64::MAX; width];
        rows.reserve(removed.len() * width);
        let mut found = vec![0_u64; width];
        for (row, number) in removed.iter().rev().enumerate() {
            let places = places.get(*number).map_or(&[][..], Vec::as_slice);
            places.iter().for_each(|&place| found[place / BITS] |= 1 << (place % BITS));
            let mut carry = false;
            for word in 0..width {
                let before = rows[row * width + word];
                let (sum, first) = before.overflowing_add(before & found[word]);
                let (sum, second) = sum.overflowing_add(u64::from(carry));
                carry = first || second;
                rows.push(sum | (before & !found[word]));
            }
            places.iter().for_each(|&place| found[place / BITS] = 0);
        }
        let ones = rows
            .chunks_exact(width)
            .flat_map(|row| {
                row.iter().scan(0, |sum, word| {
                    let before = *sum;
                    *sum += word.count_ones();
                    Some(before)
                })
            })
            .collect();
        (width, rows, ones)
    }

    fn check(removed: &[usize], added: &[usize]) {
        let table = Table::new(removed, added);
        let (width, rows, ones) = reference(removed, added);
        assert_eq!(table.width, width);
        assert_eq!(table.rows, rows);
        assert_eq!(table.ones, ones);
    }

    #[test]
    fn matches_reference_on_edges_and_word_boundaries() {
        check(&[], &[]);
        check(&[0, 5], &[]);
        check(&[], &[0, 1, 2]);
        for len in [1, 62, 63, 64, 65, 127, 128, 129, 255, 256] {
            let added: Vec<usize> = (0..len).collect();
            check(&[], &added);
            check(&[len + 10], &added);
            check(&[0, len - 1, len / 2, len + 5], &added);
            check(&added, &added);
        }
        let all_zero = vec![0; 192];
        check(&vec![0; 16], &all_zero);
        let mut carry_chain: Vec<usize> = vec![1; 192];
        carry_chain[0] = 0;
        carry_chain[63] = 2;
        carry_chain[191] = 0;
        check(&[0, 2, 0, 1, 3, 2, 0], &carry_chain);
    }

    #[test]
    fn matches_reference_on_random_inputs() {
        let mut seed = 0x9e37_79b9_7f4a_7c15_u64;
        let mut next = || {
            seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
            (seed >> 33) as usize
        };
        for case in 0..200 {
            let added_len = (next() % 300) + usize::from(case % 3 == 0);
            let removed_len = next() % 200;
            let kinds = (next() % (added_len.max(1) + 5)).max(1);
            let added: Vec<usize> = (0..added_len).map(|_| next() % kinds).collect();
            let removed: Vec<usize> = (0..removed_len).map(|_| next() % (kinds + 8)).collect();
            check(&removed, &added);
        }
    }
}
