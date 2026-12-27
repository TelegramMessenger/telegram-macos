use std::collections::BTreeMap;

const NEIGHBORHOOD: usize = 12;
pub const CANDIDATE_LIMIT: usize = 16;

#[derive(Clone, Copy, Debug, Eq, Ord, PartialEq, PartialOrd)]
pub struct PatchMessageId {
    pub peer: i64,
    pub namespace: i32,
    pub id: i32,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct PatchEntry {
    pub object: u64,
    pub incoming: bool,
    pub id: PatchMessageId,
    pub grouping_key: Option<i64>,
    pub stable_id: u32,
    pub is_read: bool,
    pub timestamp: i32,
    pub location: Option<(i32, i32)>,
    pub month_location: Option<i32>,
    pub author_is_contact: bool,
}

impl PatchEntry {
    fn same_place(&self, other: &Self) -> bool {
        (self.id, self.timestamp, self.location, self.month_location)
            == (other.id, other.timestamp, other.location, other.month_location)
    }
}

#[derive(Clone, Copy, Debug)]
pub struct PatchView<'a, H> {
    pub object: u64,
    pub head: H,
    pub entries: &'a [PatchEntry],
}

#[derive(Clone, Debug, Default, Eq, PartialEq)]
pub struct PatchCandidates {
    pub indices: Vec<usize>,
    pub reads: BTreeMap<PatchMessageId, bool>,
}

pub fn patch_candidates<H: PartialEq>(
    old: &PatchView<'_, H>,
    new: &PatchView<'_, H>,
    patches_reads: bool,
) -> Option<PatchCandidates> {
    if old.object == new.object || old.entries.len() != new.entries.len() || old.head != new.head {
        return None;
    }
    let mut result = PatchCandidates::default();
    let mut last_incoming = None;
    let mut effective_read = |entry: &PatchEntry, index: usize| {
        if entry.incoming {
            return entry.is_read;
        }
        let last = *last_incoming.get_or_insert_with(|| new.entries.iter().rposition(|e| e.incoming));
        entry.is_read || last.is_some_and(|last| index < last)
    };
    let mut pairs = old.entries.iter().zip(new.entries).enumerate();
    while let Some((index, (old, new))) =
        pairs.find(|(_, (old, new))| old.object != new.object || old.is_read != new.is_read)
    {
        if old.object == new.object {
            if old.is_read != new.is_read {
                if !patches_reads || !old.same_place(new) {
                    return None;
                }
                let read = effective_read(new, index);
                if read != effective_read(old, index) {
                    result.reads.insert(new.id, read);
                }
            }
            continue;
        }
        if !old.same_place(new)
            || old.is_read != new.is_read
            || old.author_is_contact != new.author_is_contact
            || old.grouping_key != new.grouping_key
            || old.stable_id != new.stable_id
        {
            return None;
        }
        result.indices.push(index);
        if result.indices.len() > CANDIDATE_LIMIT {
            return None;
        }
    }
    Some(result)
}

pub fn appended_count<H: PartialEq>(old: &PatchView<'_, H>, new: &PatchView<'_, H>) -> Option<usize> {
    let appended = new.entries.len().checked_sub(old.entries.len())?;
    if old.object == new.object
        || !(1..=CANDIDATE_LIMIT).contains(&appended)
        || old.entries.len() <= NEIGHBORHOOD
        || old.head != new.head
    {
        return None;
    }
    let same = old
        .entries
        .iter()
        .zip(new.entries)
        .all(|(old, new)| old.object == new.object && old.is_read == new.is_read && old.same_place(new));
    same.then_some(appended)
}
