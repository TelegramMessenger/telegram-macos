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
        Self { width, rows, ones }
    }

    pub fn length(&self, rows: usize, columns: usize) -> usize {
        let word = rows * self.width + columns / BITS;
        let low = self.rows[word] & ((1 << (columns % BITS)) - 1);
        columns - (self.ones[word] + low.count_ones()) as usize
    }
}
