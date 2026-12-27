use crate::Stop;

const DIRECTIONS: usize = 8;
pub const HALF: usize = DIRECTIONS / 2;
const ROOT: u32 = u32::MAX - 1;
const NONE: u32 = u32::MAX;
const SOURCE: u8 = 1;
const FOUND: u8 = 2;
const QUEUED: u8 = 4;
const IS_ROOT: u8 = 8;
const TREE: u8 = SOURCE | FOUND;

#[derive(Clone, Copy)]
struct Age {
    mark: u32,
    depth: u32,
}

pub struct Flow<'a> {
    open: &'a [u8],
    offsets: [isize; DIRECTIONS],
    room: Vec<f32>,
    ends: Vec<f32>,
    parents: Vec<u32>,
    states: Vec<u8>,
    ages: Vec<Age>,
    time: u32,
    queue: Vec<u32>,
    head: usize,
    tail: usize,
    orphans: Vec<u32>,
}

#[inline(always)]
fn place(slot: u32) -> usize {
    slot as usize / DIRECTIONS
}

#[inline(always)]
fn back(index: usize, slot: u32) -> usize {
    index * DIRECTIONS + ((slot as usize % DIRECTIONS) ^ 4)
}

#[inline(always)]
fn least(amount: f32, room: f32) -> f32 {
    if room < amount { room } else { amount }
}

impl<'a> Flow<'a> {
    pub fn new(open: &'a [u8], offsets: [isize; DIRECTIONS]) -> Self {
        Self {
            open,
            offsets,
            room: Vec::with_capacity(open.len() * DIRECTIONS),
            ends: Vec::with_capacity(open.len()),
            parents: Vec::with_capacity(open.len()),
            states: Vec::with_capacity(open.len()),
            ages: Vec::with_capacity(open.len()),
            time: 0,
            queue: vec![0; open.len() + 1],
            head: 0,
            tail: 0,
            orphans: Vec::new(),
        }
    }

    pub fn cut(&mut self, terminals: &[f32], links: &[[f32; HALF]], stop: Stop) -> Option<Vec<bool>> {
        self.start(terminals, links);
        while self.head != self.tail {
            let index = self.queue[self.head] as usize;
            let bridge = if self.states[index] & FOUND > 0 { self.grown(index) } else { None };
            let Some((from, slot)) = bridge else {
                self.states[index] &= !QUEUED;
                self.head = self.after(self.head);
                continue;
            };
            self.time += 1;
            if self.time & 255 == 0 && stop() {
                return None;
            }
            self.push(from, slot);
            self.adopt();
        }
        Some(self.states.iter().map(|state| state & TREE == TREE).collect())
    }

    fn start(&mut self, terminals: &[f32], links: &[[f32; HALF]]) {
        (self.time, self.head, self.tail) = (0, 0, 0);
        self.room.resize(links.len() * DIRECTIONS, 0.0);
        for (index, links) in links.iter().enumerate() {
            self.room[index * DIRECTIONS..][..HALF].copy_from_slice(links);
            for (direction, &link) in links.iter().enumerate().filter(|(_, link)| **link > 0.0) {
                let other = index.wrapping_add_signed(self.offsets[direction]);
                self.room[other * DIRECTIONS + direction + HALF] = link;
            }
        }
        self.ends.clear();
        self.ends.extend_from_slice(terminals);
        self.ages.clear();
        self.ages.resize(terminals.len(), Age { mark: 0, depth: 1 });
        self.parents.clear();
        self.parents.extend(terminals.iter().map(|&end| if end == 0.0 { NONE } else { ROOT }));
        self.states.clear();
        for (index, &end) in terminals.iter().enumerate() {
            if end == 0.0 {
                self.states.push(0);
            } else {
                self.states.push(FOUND | QUEUED | IS_ROOT | if end > 0.0 { SOURCE } else { 0 });
                self.enqueue(index);
            }
        }
    }

    fn after(&self, slot: usize) -> usize {
        if slot + 1 == self.queue.len() { 0 } else { slot + 1 }
    }

    fn enqueue(&mut self, index: usize) {
        self.queue[self.tail] = index as u32;
        self.tail = self.after(self.tail);
    }

    fn wake(&mut self, index: usize) {
        if self.states[index] & QUEUED == 0 {
            self.states[index] |= QUEUED;
            self.enqueue(index);
        }
    }

    #[inline(always)]
    fn neighbors(&self, index: usize) -> impl Iterator<Item = (usize, u32)> + use<> {
        let (open, offsets) = (self.open[index], self.offsets);
        offsets.into_iter().enumerate().filter(move |(direction, _)| open >> direction & 1 == 1).map(
            move |(direction, offset)| {
                let other = index.wrapping_add_signed(offset);
                (other, (other * DIRECTIONS + (direction ^ 4)) as u32)
            },
        )
    }

    fn grown(&mut self, index: usize) -> Option<(usize, u32)> {
        let tree = self.states[index] & TREE;
        let is_source = tree & SOURCE > 0;
        for (other, slot) in self.neighbors(index) {
            let state = self.states[other];
            if state & (TREE | IS_ROOT) == tree | IS_ROOT {
                continue;
            }
            let own = back(index, slot);
            if self.room[if is_source { own } else { slot as usize }] <= 0.0 {
                continue;
            }
            if state & FOUND > 0 && state & TREE != tree {
                return Some(if is_source { (index, slot) } else { (other, own as u32) });
            }
            let Age { mark, depth } = self.ages[index];
            let age = &mut self.ages[other];
            if state & FOUND == 0 {
                self.states[other] = state & QUEUED | tree;
            } else if age.mark > mark || age.depth <= depth {
                continue;
            }
            *age = Age { mark, depth: depth + 1 };
            self.parents[other] = own as u32;
            if state & FOUND == 0 {
                self.wake(other);
            }
        }
        None
    }

    fn push(&mut self, from: usize, slot: u32) {
        let (to, bridge) = (place(slot), back(from, slot));
        let amount = self.narrowest::<false>(to, self.narrowest::<true>(from, self.room[bridge]));
        self.room[bridge] -= amount;
        self.room[slot as usize] += amount;
        self.take::<true>(from, amount);
        self.take::<false>(to, amount);
    }

    fn narrowest<const IS_FROM: bool>(&self, mut index: usize, mut amount: f32) -> f32 {
        loop {
            let slot = self.parents[index];
            if slot >= ROOT {
                return least(amount, self.ends[index].abs());
            }
            amount = least(amount, self.room[if IS_FROM { slot as usize } else { back(index, slot) }]);
            index = place(slot);
        }
    }

    fn take<const IS_FROM: bool>(&mut self, mut index: usize, amount: f32) {
        loop {
            let slot = self.parents[index];
            if slot >= ROOT {
                break;
            }
            let (down, up) = (slot as usize, back(index, slot));
            let (used, freed) = if IS_FROM { (down, up) } else { (up, down) };
            self.room[freed] += amount;
            let left = self.room[used] - amount;
            self.room[used] = left;
            if left <= 0.0 {
                self.orphan(index);
            }
            index = place(slot);
        }
        let end = self.ends[index] - if IS_FROM { amount } else { -amount };
        let is_over = if IS_FROM { end <= 0.0 } else { end >= 0.0 };
        self.ends[index] = if is_over { 0.0 } else { end };
        if is_over {
            self.orphan(index);
        }
    }

    fn orphan(&mut self, index: usize) {
        self.parents[index] = NONE;
        self.states[index] &= !IS_ROOT;
        self.orphans.push(index as u32);
    }

    fn depth(&mut self, start: usize) -> Option<u32> {
        let (mut index, mut total) = (start, 0);
        loop {
            let age = self.ages[index];
            if age.mark == self.time {
                total += age.depth;
                break;
            }
            total += 1;
            match self.parents[index] {
                NONE => return None,
                ROOT => {
                    self.ages[index] = Age { mark: self.time, depth: 1 };
                    break;
                }
                slot => index = place(slot),
            }
        }
        let (last, mut depth) = (index, total);
        index = start;
        while index != last {
            self.ages[index] = Age { mark: self.time, depth };
            depth -= 1;
            index = place(self.parents[index]);
        }
        Some(total)
    }

    fn adopt(&mut self) {
        while let Some(index) = self.orphans.pop() {
            let index = index as usize;
            let tree = self.states[index] & TREE;
            if tree & FOUND == 0 {
                continue;
            }
            let is_source = tree & SOURCE > 0;
            let supply = |slot: u32| if is_source { slot as usize } else { back(index, slot) };
            let mut best = (NONE, u32::MAX);
            for (other, slot) in self.neighbors(index) {
                if self.states[other] & TREE != tree || self.room[supply(slot)] <= 0.0 {
                    continue;
                }
                if let Some(depth) = self.depth(other).filter(|&depth| depth < best.1) {
                    best = (slot, depth);
                }
            }
            if best.0 != NONE {
                self.parents[index] = best.0;
                self.ages[index] = Age { mark: self.time, depth: best.1 + 1 };
                continue;
            }
            for (other, slot) in self.neighbors(index) {
                if self.states[other] & TREE != tree {
                    continue;
                }
                if self.room[supply(slot)] > 0.0 {
                    self.wake(other);
                }
                if self.parents[other] == back(index, slot) as u32 {
                    self.orphan(other);
                }
            }
            self.states[index] &= !FOUND;
        }
    }
}
