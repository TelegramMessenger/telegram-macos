const BITS: usize = u64::BITS as usize;

pub struct Table {
    width: usize,
    rows: Vec<u64>,
    ones: Vec<u32>,
}

impl Table {
    pub fn new(removed: &[usize], added: &[usize], kinds: usize) -> Self {
        let width = added.len() / BITS + 1;
        let mut masks = vec![0_u64; (kinds + 1) * width];
        for (place, &number) in added.iter().rev().enumerate() {
            if number != 0 {
                masks[number * width + place / BITS] |= 1 << (place % BITS);
            }
        }
        let mut rows = Vec::with_capacity((removed.len() + 1) * width);
        rows.resize(width, u64::MAX);
        for (row, &number) in removed.iter().rev().enumerate() {
            let mask = &masks[number * width..(number + 1) * width];
            let mut carry = false;
            for (word, &matched) in mask.iter().enumerate() {
                let before = rows[row * width + word];
                let (sum, first) = before.overflowing_add(before & matched);
                let (sum, second) = sum.overflowing_add(u64::from(carry));
                carry = first || second;
                rows.push(sum | (before & !matched));
            }
        }
        drop(masks);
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
        Self { width, rows, ones }
    }

    pub fn length(&self, rows: usize, columns: usize) -> usize {
        let word = rows * self.width + columns / BITS;
        let low = self.rows[word] & ((1 << (columns % BITS)) - 1);
        columns - (self.ones[word] + low.count_ones()) as usize
    }
}
