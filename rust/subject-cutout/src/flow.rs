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
struct Node {
    parent: u32,
    mark: u32,
    depth: u32,
    state: u8,
    open: u8,
}

pub struct Flow<'a> {
    open: &'a [u8],
    offsets: [isize; DIRECTIONS],
    room: Vec<f32>,
    ends: Vec<f32>,
    nodes: Vec<Node>,
    time: u32,
    queue: Vec<u32>,
    queue_mask: usize,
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
        let count = open.len();
        let queue_len = (count + 1).next_power_of_two();
        Self {
            open,
            offsets,
            room: vec![0.0; count * DIRECTIONS],
            ends: Vec::with_capacity(count),
            nodes: Vec::with_capacity(count),
            time: 0,
            queue: vec![0; queue_len],
            queue_mask: queue_len - 1,
            head: 0,
            tail: 0,
            orphans: Vec::new(),
        }
    }

    pub fn cut(&mut self, terminals: &[f32], links: &[[f32; HALF]], stop: Stop) -> Option<Vec<bool>> {
        self.start(terminals, links);
        while self.head != self.tail {
            let index = self.queue[self.head] as usize;
            let state = self.nodes[index].state;
            let bridge = if state & FOUND > 0 { self.grown(index) } else { None };
            let Some((from, slot)) = bridge else {
                self.nodes[index].state &= !QUEUED;
                self.head = (self.head + 1) & self.queue_mask;
                continue;
            };
            self.time += 1;
            if self.time & 255 == 0 && stop() {
                return None;
            }
            self.push(from, slot);
            self.adopt();
        }
        Some(self.nodes.iter().map(|node| node.state & TREE == TREE).collect())
    }

    fn start(&mut self, terminals: &[f32], links: &[[f32; HALF]]) {
        (self.time, self.head, self.tail) = (0, 0, 0);
        let [o0, o1, o2, o3] = [self.offsets[0], self.offsets[1], self.offsets[2], self.offsets[3]];
        for (index, (links, &open)) in links.iter().zip(self.open).enumerate() {
            let base = index * DIRECTIONS;
            self.room[base..base + HALF].copy_from_slice(links);
            if open == u8::MAX {
                self.room[index.wrapping_add_signed(o0) * DIRECTIONS + HALF] = links[0];
                self.room[index.wrapping_add_signed(o1) * DIRECTIONS + HALF + 1] = links[1];
                self.room[index.wrapping_add_signed(o2) * DIRECTIONS + HALF + 2] = links[2];
                self.room[index.wrapping_add_signed(o3) * DIRECTIONS + HALF + 3] = links[3];
            } else {
                for (direction, &link) in links.iter().enumerate() {
                    if link > 0.0 {
                        let other = index.wrapping_add_signed(self.offsets[direction]);
                        self.room[other * DIRECTIONS + direction + HALF] = link;
                    }
                }
            }
        }
        self.ends.clear();
        self.ends.extend_from_slice(terminals);
        self.nodes.clear();
        for (index, (&end, &open)) in terminals.iter().zip(self.open).enumerate() {
            if end == 0.0 {
                self.nodes.push(Node { parent: NONE, mark: 0, depth: 1, state: 0, open });
            } else {
                let state = FOUND | QUEUED | IS_ROOT | if end > 0.0 { SOURCE } else { 0 };
                self.nodes.push(Node { parent: ROOT, mark: 0, depth: 1, state, open });
                self.enqueue(index);
            }
        }
    }

    #[inline(always)]
    fn enqueue(&mut self, index: usize) {
        self.queue[self.tail] = index as u32;
        self.tail = (self.tail + 1) & self.queue_mask;
    }

    #[inline(always)]
    fn wake(&mut self, index: usize) {
        let state = self.nodes[index].state;
        if state & QUEUED == 0 {
            self.nodes[index].state = state | QUEUED;
            self.enqueue(index);
        }
    }

    #[inline(always)]
    fn grown(&mut self, index: usize) -> Option<(usize, u32)> {
        let node = self.nodes[index];
        let tree = node.state & TREE;
        if tree & SOURCE > 0 {
            self.grown_dir::<true>(index, tree, node.mark, node.depth, node.open)
        } else {
            self.grown_dir::<false>(index, tree, node.mark, node.depth, node.open)
        }
    }

    fn grown_dir<const IS_SOURCE: bool>(
        &mut self,
        index: usize,
        tree: u8,
        mark: u32,
        depth: u32,
        open: u8,
    ) -> Option<(usize, u32)> {
        let offsets = self.offsets;
        if open == u8::MAX {
            for (direction, offset) in offsets.into_iter().enumerate() {
                if let Some(bridge) = self.grown_step::<IS_SOURCE>(index, direction, offset, tree, mark, depth) {
                    return Some(bridge);
                }
            }
        } else {
            for (direction, offset) in offsets.into_iter().enumerate() {
                if open >> direction & 1 == 0 {
                    continue;
                }
                if let Some(bridge) = self.grown_step::<IS_SOURCE>(index, direction, offset, tree, mark, depth) {
                    return Some(bridge);
                }
            }
        }
        None
    }

    #[inline(always)]
    fn grown_step<const IS_SOURCE: bool>(
        &mut self,
        index: usize,
        direction: usize,
        offset: isize,
        tree: u8,
        mark: u32,
        depth: u32,
    ) -> Option<(usize, u32)> {
        let other = index.wrapping_add_signed(offset);
        let other_node = self.nodes[other];
        let state = other_node.state;
        if state & (TREE | IS_ROOT) == tree | IS_ROOT {
            return None;
        }
        let own = index * DIRECTIONS + direction;
        let slot = other * DIRECTIONS + (direction ^ 4);
        if self.room[if IS_SOURCE { own } else { slot }] <= 0.0 {
            return None;
        }
        if state & FOUND > 0 && state & TREE != tree {
            return Some(if IS_SOURCE { (index, slot as u32) } else { (other, own as u32) });
        }
        if state & FOUND == 0 {
            let target = &mut self.nodes[other];
            target.state = state & QUEUED | tree;
            target.mark = mark;
            target.depth = depth + 1;
            target.parent = own as u32;
            self.wake(other);
        } else if other_node.mark <= mark && other_node.depth > depth {
            let target = &mut self.nodes[other];
            target.mark = mark;
            target.depth = depth + 1;
            target.parent = own as u32;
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
            let slot = self.nodes[index].parent;
            if slot >= ROOT {
                return least(amount, self.ends[index].abs());
            }
            amount = least(amount, self.room[if IS_FROM { slot as usize } else { back(index, slot) }]);
            index = place(slot);
        }
    }

    fn take<const IS_FROM: bool>(&mut self, mut index: usize, amount: f32) {
        loop {
            let slot = self.nodes[index].parent;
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

    #[inline(always)]
    fn orphan(&mut self, index: usize) {
        let node = &mut self.nodes[index];
        node.parent = NONE;
        node.state &= !IS_ROOT;
        self.orphans.push(index as u32);
    }

    fn depth(&mut self, start: usize) -> Option<u32> {
        let (mut index, mut total) = (start, 0);
        let time = self.time;
        loop {
            let node = self.nodes[index];
            if node.mark == time {
                total += node.depth;
                break;
            }
            total += 1;
            match node.parent {
                NONE => return None,
                ROOT => {
                    self.nodes[index].mark = time;
                    self.nodes[index].depth = 1;
                    break;
                }
                slot => index = place(slot),
            }
        }
        let (last, mut depth) = (index, total);
        index = start;
        while index != last {
            let node = &mut self.nodes[index];
            node.mark = time;
            node.depth = depth;
            let parent = node.parent;
            depth -= 1;
            index = place(parent);
        }
        Some(total)
    }

    fn adopt(&mut self) {
        while let Some(index) = self.orphans.pop() {
            let index = index as usize;
            let node = self.nodes[index];
            let tree = node.state & TREE;
            if tree & FOUND == 0 {
                continue;
            }
            if tree & SOURCE > 0 {
                self.adopt_dir::<true>(index, tree, node.open);
            } else {
                self.adopt_dir::<false>(index, tree, node.open);
            }
        }
    }

    fn adopt_dir<const IS_SOURCE: bool>(&mut self, index: usize, tree: u8, open: u8) {
        let offsets = self.offsets;
        let own_base = index * DIRECTIONS;
        let mut best = (NONE, u32::MAX);
        for (direction, offset) in offsets.into_iter().enumerate() {
            if open != u8::MAX && open >> direction & 1 == 0 {
                continue;
            }
            let other = index.wrapping_add_signed(offset);
            let slot = other * DIRECTIONS + (direction ^ 4);
            let supply = if IS_SOURCE { slot } else { own_base + direction };
            if self.nodes[other].state & TREE != tree || self.room[supply] <= 0.0 {
                continue;
            }
            if let Some(depth) = self.depth(other).filter(|&depth| depth < best.1) {
                best = (slot as u32, depth);
            }
        }
        if best.0 != NONE {
            let node = &mut self.nodes[index];
            node.parent = best.0;
            node.mark = self.time;
            node.depth = best.1 + 1;
            return;
        }
        for (direction, offset) in offsets.into_iter().enumerate() {
            if open != u8::MAX && open >> direction & 1 == 0 {
                continue;
            }
            let other = index.wrapping_add_signed(offset);
            if self.nodes[other].state & TREE != tree {
                continue;
            }
            let own = own_base + direction;
            let supply = if IS_SOURCE { other * DIRECTIONS + (direction ^ 4) } else { own };
            if self.room[supply] > 0.0 {
                self.wake(other);
            }
            if self.nodes[other].parent == own as u32 {
                self.orphan(other);
            }
        }
        self.nodes[index].state &= !FOUND;
    }
}
