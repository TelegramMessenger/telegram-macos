use std::collections::{BTreeSet, HashSet};
use std::hash::{BuildHasherDefault, Hasher};

/// Multiplicative hasher for the small integer group ids, in place of the SipHash default.
#[derive(Default)]
struct Ids(u64);

impl Hasher for Ids {
    fn finish(&self) -> u64 {
        self.0.rotate_left(26)
    }
    fn write(&mut self, bytes: &[u8]) {
        for &byte in bytes {
            self.0 = (self.0.rotate_left(5) ^ u64::from(byte)).wrapping_mul(0x517c_c1b7_2722_0a95);
        }
    }
    fn write_i64(&mut self, id: i64) {
        self.0 = (self.0.rotate_left(5) ^ id as u64).wrapping_mul(0x517c_c1b7_2722_0a95);
    }
}

type IdSet = HashSet<i64, BuildHasherDefault<Ids>>;

#[derive(Debug, PartialEq, Eq)]
pub enum GroupEdit {
    RemoveAgain(i64),
    Join(i64),
    Leave(i32),
}

#[derive(Default)]
pub struct GroupList {
    pub groups: Option<Vec<i64>>,
    pub removals: BTreeSet<i64>,
    pub whole: bool,
    failures: u8,
    waiting: bool,
}

fn leave(chats: &[(i32, Option<i64>)], gone: impl Fn(i64) -> bool) -> impl Iterator<Item = GroupEdit> {
    chats.iter().filter_map(move |&(id, g)| g.filter(|&k| gone(k)).map(|_| GroupEdit::Leave(id)))
}

impl GroupList {
    pub fn loaded(&mut self, loaded: &[i64], chats: &[(i32, Option<i64>)]) -> Vec<GroupEdit> {
        self.connected();
        self.whole = true;
        let mut present: IdSet = loaded.iter().copied().collect();
        self.removals.retain(|id| present.remove(id));
        let kept: Vec<_> = loaded.iter().copied().filter(|id| present.contains(id)).collect();
        let edits = self
            .removals
            .iter()
            .copied()
            .map(GroupEdit::RemoveAgain)
            .chain(kept.iter().copied().map(GroupEdit::Join))
            .chain(leave(chats, |id| !present.contains(&id)))
            .collect();
        self.groups = Some(kept);
        edits
    }

    pub fn saved(&mut self, id: i64) -> Option<GroupEdit> {
        if self.removals.contains(&id) {
            return None;
        }
        let groups = self.groups.get_or_insert_default();
        if !groups.contains(&id) {
            groups.push(id)
        }
        Some(GroupEdit::Join(id))
    }

    pub fn removed(&mut self, ids: &[i64], chats: &[(i32, Option<i64>)]) -> Vec<GroupEdit> {
        if ids.is_empty() {
            return Vec::new();
        }
        if let &[removed] = ids {
            if let Some(groups) = &mut self.groups {
                groups.retain(|&id| id != removed);
            }
            return leave(chats, |id| id == removed).collect();
        }
        let gone: IdSet = ids.iter().copied().collect();
        if let Some(groups) = &mut self.groups {
            groups.retain(|id| !gone.contains(id))
        }
        leave(chats, |id| gone.contains(&id)).collect()
    }

    pub fn is_gone(&self, id: i64) -> bool {
        self.whole && !self.groups.as_ref().is_some_and(|g| g.contains(&id))
    }
    pub fn connected(&mut self) {
        self.failures = 0
    }
    pub fn failed(&mut self) -> Option<u8> {
        if self.waiting || self.failures >= 6 {
            return None;
        }
        self.waiting = true;
        self.failures += 1;
        Some((1 << self.failures).min(60))
    }
    pub fn retries(&mut self) {
        self.waiting = false
    }
}

#[derive(Default)]
pub struct Reload {
    running: bool,
    outdated: bool,
}

impl Reload {
    pub fn start(&mut self) -> bool {
        self.changed();
        self.running = true;
        !self.outdated
    }
    pub fn changed(&mut self) {
        self.outdated = self.running
    }
    pub fn ended(&mut self) -> bool {
        std::mem::take(self).outdated
    }
}
