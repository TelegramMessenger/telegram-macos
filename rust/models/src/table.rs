use std::collections::hash_map::RandomState;
use std::hash::BuildHasher;

const FREE: u32 = u32::MAX;
const FIRST_SIZE: usize = 64;

fn folded(left: u64, right: u64) -> u64 {
    let product = u128::from(left) * u128::from(right);
    (product >> 64) as u64 ^ product as u64
}

pub struct Table {
    seed: u64,
    slots: Vec<(u32, u32)>,
}

impl Table {
    pub fn new() -> Table {
        Table { seed: RandomState::new().hash_one(0u8), slots: vec![(0, FREE); FIRST_SIZE] }
    }

    #[inline(always)]
    fn hash(&self, [first, second, third]: [u64; 3]) -> u32 {
        let mixed = folded(folded(first ^ self.seed, second ^ self.seed.swap_bytes()) ^ third, self.seed | 1);
        (mixed ^ mixed >> 32) as u32
    }

    #[inline(always)]
    pub fn index(&mut self, words: [u64; 3], next: usize, is_same: impl Fn(usize) -> bool) -> u32 {
        if next * 2 >= self.slots.len() {
            self.grow();
        }
        let hash = self.hash(words);
        let mask = self.slots.len() - 1;
        let mut place = hash as usize & mask;
        loop {
            let (known, index) = self.slots[place];
            if index == FREE {
                self.slots[place] = (hash, next as u32);
                return next as u32;
            }
            if known == hash && is_same(index as usize) {
                return index;
            }
            place = (place + 1) & mask;
        }
    }

    fn grow(&mut self) {
        let size = self.slots.len() * 2;
        let old = std::mem::replace(&mut self.slots, vec![(0, FREE); size]);
        for slot in old.into_iter().filter(|slot| slot.1 != FREE) {
            let mut place = slot.0 as usize & (size - 1);
            while self.slots[place].1 != FREE {
                place = (place + 1) & (size - 1);
            }
            self.slots[place] = slot;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::{FREE, Table};

    fn longest_run(keys: impl Iterator<Item = [u64; 3]>) -> usize {
        let mut table = Table::new();
        let mut known = Vec::new();
        for key in keys {
            let index = table.index(key, known.len(), |index| known[index] == key);
            assert_eq!(index as usize, known.len());
            known.push(key);
        }
        for (index, key) in known.iter().enumerate() {
            assert_eq!(table.index(*key, known.len(), |index| known[index] == *key) as usize, index);
        }
        table.slots.split(|slot| slot.1 == FREE).map(<[_]>::len).max().unwrap_or(0)
    }

    #[test]
    fn keys_that_cancel_a_known_number_do_not_share_a_place() {
        for second in [0, 0x9e37_79b9_7f4a_7c15, u64::MAX] {
            assert!(longest_run((0..20_000).map(|first| [first, second, 0])) < 400);
            assert!(longest_run((0..20_000).map(|first| [first << 32, second, 0])) < 400);
        }
        assert!(longest_run((0..20_000).map(|third| [0, 0, third])) < 400);
    }

    #[test]
    fn two_tables_do_not_agree_on_the_places() {
        let places = |table: Table| (0..64).map(|word| table.hash([word, 0, 0])).collect::<Vec<_>>();
        assert_ne!(places(Table::new()), places(Table::new()));
    }
}
