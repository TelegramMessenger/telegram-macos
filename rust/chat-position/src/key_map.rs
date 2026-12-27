use crate::height_tree::Leaf;

const EMPTY: u32 = u32::MAX;
const TAG_MASK: u32 = 0x7F00_0000;
const LOC_MASK: u32 = 0x00FF_FFFF;
const MAX_TAGGED_LEAF: u32 = 1 << 19;

#[derive(Clone, Debug)]
pub(crate) struct KeyMap {
    buckets: Vec<u32>,
    len: usize,
    mask: usize,
    tagged: bool,
}

impl KeyMap {
    #[inline]
    pub(crate) fn with_capacity(capacity: usize) -> Self {
        if capacity == 0 {
            return Self { buckets: Vec::new(), len: 0, mask: 0, tagged: true };
        }
        let buckets = Self::buckets_for(capacity);
        Self { buckets: vec![EMPTY; buckets], len: 0, mask: buckets - 1, tagged: true }
    }

    #[inline]
    fn buckets_for(capacity: usize) -> usize {
        let needed = capacity.saturating_mul(5) / 4 + 1;
        needed.max(8).checked_next_power_of_two().unwrap_or(1 << 30)
    }

    #[inline(always)]
    fn hash_u64(key: i64) -> u64 {
        (key as u64).wrapping_mul(0x9E37_79B9_7F4A_7C15)
    }

    #[inline(always)]
    fn hash_pos(h: u64, mask: usize) -> usize {
        ((h ^ (h >> 32)) as usize) & mask
    }

    #[inline(always)]
    fn hash_tag(h: u64) -> u32 {
        ((h >> 57) as u32) << 24
    }

    #[inline(always)]
    fn pack(&self, tag: u32, leaf: u32, slot: usize) -> u32 {
        let loc = (leaf << 5) | (slot as u32);
        if self.tagged { tag | loc } else { loc }
    }

    #[inline(always)]
    fn unpack(&self, v: u32) -> (u32, u8) {
        let loc = if self.tagged { v & LOC_MASK } else { v };
        (loc >> 5, (loc & 31) as u8)
    }

    #[inline(always)]
    fn entry_key(&self, v: u32, leaves: &[Leaf]) -> i64 {
        let (leaf, slot) = self.unpack(v);
        leaves[leaf as usize].keys[slot as usize]
    }

    #[cold]
    fn disable_tags(&mut self) {
        if !self.tagged {
            return;
        }
        for b in &mut self.buckets {
            if *b != EMPTY {
                *b &= LOC_MASK;
            }
        }
        self.tagged = false;
    }

    #[cfg(test)]
    #[inline(always)]
    pub(crate) fn len(&self) -> usize {
        self.len
    }

    #[inline]
    pub(crate) fn clear(&mut self) {
        if self.len > 0 {
            self.buckets.fill(EMPTY);
            self.len = 0;
        }
        self.tagged = true;
    }

    #[inline]
    pub(crate) fn reserve_total(&mut self, total: usize, leaves: &[Leaf]) {
        if total == 0 {
            return;
        }
        let needed = Self::buckets_for(total);
        if needed > self.buckets.len() {
            self.rehash(needed, leaves);
        }
    }

    #[inline(always)]
    pub(crate) fn get(&self, key: i64, leaves: &[Leaf]) -> Option<(u32, u8)> {
        if self.len == 0 {
            return None;
        }
        let h = Self::hash_u64(key);
        let mask = self.mask;
        let mut pos = Self::hash_pos(h, mask);
        if self.tagged {
            let tag = Self::hash_tag(h);
            loop {
                let v = self.buckets[pos];
                if v == EMPTY {
                    return None;
                }
                if (v & TAG_MASK) == tag {
                    let loc = v & LOC_MASK;
                    let leaf = loc >> 5;
                    let slot = (loc & 31) as usize;
                    if leaves[leaf as usize].keys[slot] == key {
                        return Some((leaf, slot as u8));
                    }
                }
                pos = (pos + 1) & mask;
            }
        }
        loop {
            let v = self.buckets[pos];
            if v == EMPTY {
                return None;
            }
            let leaf = v >> 5;
            let slot = (v & 31) as usize;
            if leaves[leaf as usize].keys[slot] == key {
                return Some((leaf, slot as u8));
            }
            pos = (pos + 1) & mask;
        }
    }

    #[inline(always)]
    pub(crate) fn contains(&self, key: i64, leaves: &[Leaf]) -> bool {
        self.get(key, leaves).is_some()
    }

    #[inline]
    pub(crate) fn insert_if_absent(&mut self, key: i64, leaf: u32, slot: usize, leaves: &[Leaf]) -> bool {
        if self.tagged && leaf >= MAX_TAGGED_LEAF {
            self.disable_tags();
        }
        if self.buckets.is_empty()
            || self.len.saturating_add(1).saturating_mul(5) > self.buckets.len().saturating_mul(4)
        {
            let next_cap = if self.buckets.is_empty() { 8 } else { self.buckets.len() * 2 };
            self.rehash(next_cap, leaves);
        }
        let h = Self::hash_u64(key);
        let mask = self.mask;
        let mut pos = Self::hash_pos(h, mask);
        if self.tagged {
            let tag = Self::hash_tag(h);
            loop {
                let v = self.buckets[pos];
                if v == EMPTY {
                    self.buckets[pos] = tag | (leaf << 5) | (slot as u32);
                    self.len += 1;
                    return true;
                }
                if (v & TAG_MASK) == tag {
                    let loc = v & LOC_MASK;
                    if leaves[(loc >> 5) as usize].keys[(loc & 31) as usize] == key {
                        return false;
                    }
                }
                pos = (pos + 1) & mask;
            }
        }
        loop {
            let v = self.buckets[pos];
            if v == EMPTY {
                self.buckets[pos] = (leaf << 5) | (slot as u32);
                self.len += 1;
                return true;
            }
            if leaves[(v >> 5) as usize].keys[(v & 31) as usize] == key {
                return false;
            }
            pos = (pos + 1) & mask;
        }
    }

    #[inline]
    pub(crate) fn set_existing(&mut self, key: i64, leaf: u32, slot: usize, leaves: &[Leaf]) {
        if self.len == 0 {
            return;
        }
        if self.tagged && leaf >= MAX_TAGGED_LEAF {
            self.disable_tags();
        }
        let h = Self::hash_u64(key);
        let tag = Self::hash_tag(h);
        let mask = self.mask;
        let mut pos = Self::hash_pos(h, mask);
        loop {
            let v = self.buckets[pos];
            if v == EMPTY {
                return;
            }
            if (!self.tagged || (v & TAG_MASK) == tag) && self.entry_key(v, leaves) == key {
                self.buckets[pos] = self.pack(tag, leaf, slot);
                return;
            }
            pos = (pos + 1) & mask;
        }
    }

    #[inline]
    pub(crate) fn remove(&mut self, key: i64, leaves: &[Leaf]) -> Option<(u32, u8)> {
        if self.len == 0 {
            return None;
        }
        let h = Self::hash_u64(key);
        let tag = Self::hash_tag(h);
        let mask = self.mask;
        let mut pos = Self::hash_pos(h, mask);
        loop {
            let v = self.buckets[pos];
            if v == EMPTY {
                return None;
            }
            if (!self.tagged || (v & TAG_MASK) == tag) && self.entry_key(v, leaves) == key {
                self.len -= 1;
                let mut hole = pos;
                let mut cur = (hole + 1) & mask;
                loop {
                    let cv = self.buckets[cur];
                    if cv == EMPTY {
                        self.buckets[hole] = EMPTY;
                        return Some(self.unpack(v));
                    }
                    let ideal = Self::hash_pos(Self::hash_u64(self.entry_key(cv, leaves)), mask);
                    let dist_cur = cur.wrapping_sub(ideal) & mask;
                    let dist_hole = hole.wrapping_sub(ideal) & mask;
                    if dist_hole < dist_cur {
                        self.buckets[hole] = cv;
                        hole = cur;
                    }
                    cur = (cur + 1) & mask;
                }
            }
            pos = (pos + 1) & mask;
        }
    }

    fn rehash(&mut self, new_buckets: usize, leaves: &[Leaf]) {
        let mut next = vec![EMPTY; new_buckets];
        let mask = new_buckets - 1;
        if self.len > 0 {
            for &v in &self.buckets {
                if v != EMPTY {
                    let k = self.entry_key(v, leaves);
                    let mut pos = Self::hash_pos(Self::hash_u64(k), mask);
                    while next[pos] != EMPTY {
                        pos = (pos + 1) & mask;
                    }
                    next[pos] = v;
                }
            }
        }
        self.buckets = next;
        self.mask = mask;
    }
}
