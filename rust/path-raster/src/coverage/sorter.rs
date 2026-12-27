use crate::number::{least, most};
use std::mem::swap;

const MOVES: usize = 8;

pub trait Placed: Copy {
    fn x(&self) -> f64;
}

#[derive(Clone, Debug)]
pub struct Sorter<Item> {
    spare: Vec<Item>,
    slots: Vec<u32>,
}

impl<Item: Placed> Sorter<Item> {
    pub fn new() -> Self {
        Self { spare: Vec::new(), slots: Vec::new() }
    }

    pub fn sort(&mut self, items: &mut Vec<Item>, is_wild: bool) -> bool {
        if !is_wild && insert(items) {
            return false;
        }
        self.scatter(items);
        if !insert(items) {
            items.sort_unstable_by(|first, second| first.x().total_cmp(&second.x()));
        }
        !is_wild
    }

    fn scatter(&mut self, items: &mut Vec<Item>) {
        let Self { spare, slots } = self;
        let ends = |(low, high), item: &Item| (least(low, item.x()), most(high, item.x()));
        let (low, high) = items.iter().fold((f64::MAX, 0.0), ends);
        let scale = items.len() as f64 / (high - low);
        let scale = if scale.is_finite() { scale } else { 0.0 };
        let slot = |item: &Item| ((item.x() - low) * scale) as i32 as usize;
        slots.clear();
        slots.resize(items.len() + 2, 0);
        for item in &*items {
            slots[slot(item) + 1] += 1;
        }
        let mut sum = 0;
        for slot in &mut *slots {
            sum += *slot;
            *slot = sum;
        }
        spare.clear();
        spare.extend_from_slice(items);
        for item in &*items {
            let slot = &mut slots[slot(item)];
            spare[*slot as usize] = *item;
            *slot += 1;
        }
        swap(items, spare);
    }
}

pub fn is_many(count: usize) -> bool {
    count > 2 * MOVES
}

fn insert<Item: Placed>(items: &mut [Item]) -> bool {
    let mut room = items.len() * MOVES;
    for index in 1..items.len() {
        let item = items[index];
        let mut at = index;
        while at > 0 && items[at - 1].x() > item.x() {
            items[at] = items[at - 1];
            at -= 1;
        }
        items[at] = item;
        if index - at > room {
            return false;
        }
        room -= index - at;
    }
    true
}
