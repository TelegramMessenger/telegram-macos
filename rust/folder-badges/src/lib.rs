#![forbid(unsafe_code)]

#[derive(Clone, Copy)]
pub enum Group {
    Root,
    Archive,
    Other,
}

#[derive(Clone, Copy)]
pub enum Tag {
    Contact,
    NonContact,
    Group,
    Bot,
    Channel,
    Other,
}

pub struct Unread {
    pub tag: Tag,
    pub group: Group,
    pub muted: bool,
    pub in_totals: bool,
}

pub struct Peer<'a> {
    pub unread: Option<Unread>,
    pub owner: Option<usize>,
    pub secret_chats: &'a [usize],
}

pub struct Folder<'a> {
    pub categories: [bool; 5],
    pub exclude_archived: bool,
    pub exclude_muted: bool,
    pub included: &'a [usize],
    pub pinned: &'a [usize],
    pub excluded: &'a [usize],
}

#[derive(Default, Debug, PartialEq, Eq)]
pub struct Correction {
    pub count: i64,
    pub unmuted: i64,
}

#[derive(Clone, Copy, Default)]
pub struct Counters {
    pub absolute: i32,
    pub filtered: i32,
}

impl Folder<'_> {
    pub fn badge(&self, totals: &[[Counters; 5]; 2], delta: Correction) -> (i64, bool) {
        let Correction {
            mut count,
            mut unmuted,
        } = delta;
        let groups = if self.exclude_archived { 1 } else { 2 };
        for group in &totals[..groups] {
            for (on, counters) in self.categories.iter().zip(group) {
                if *on {
                    count += i64::from(if self.exclude_muted {
                        counters.filtered
                    } else {
                        counters.absolute
                    });
                    unmuted += i64::from(counters.filtered);
                }
            }
        }
        (count.max(0), unmuted > 0)
    }
}

#[derive(Clone, Copy, Default)]
struct PeerMasks {
    associated: u8,
    included: u8,
    excluded: u8,
    pinned: u8,
}

impl PeerMasks {
    fn direct(self) -> u8 {
        self.included | self.excluded | self.pinned
    }
}

pub fn corrections(peers: &[Peer<'_>], folders: &[Folder<'_>]) -> Vec<Correction> {
    const WIDTH: usize = u8::BITS as usize;
    if folders.is_empty() {
        return Vec::new();
    }
    let dense = |folder: &Folder<'_>| {
        folder.included.len() + folder.excluded.len() + folder.pinned.len()
            >= peers.len().div_ceil(2)
    };
    if !folders.chunks(WIDTH).all(|batch| batch.iter().any(dense)) {
        return sparse_corrections(peers, folders);
    }
    let mut rules = vec![PeerMasks::default(); peers.len()];
    let mut results: Vec<_> = (0..folders.len()).map(|_| Correction::default()).collect();
    for (batch, deltas) in folders.chunks(WIDTH).zip(results.chunks_mut(WIDTH)) {
        let mut categories = [0; Tag::Other as usize + 1];
        let mut include_archived = 0;
        let mut include_muted = 0;
        for (f, folder) in batch.iter().enumerate() {
            let bit = 1u8 << f;
            for (slot, &on) in categories.iter_mut().zip(&folder.categories) {
                if on {
                    *slot |= bit;
                }
            }
            if !folder.exclude_archived {
                include_archived |= bit;
            }
            if !folder.exclude_muted {
                include_muted |= bit;
            }
            for &i in folder.included {
                if let Some(rule) = rules.get_mut(i) {
                    rule.included |= bit;
                }
            }
            for &i in folder.excluded {
                if let Some(rule) = rules.get_mut(i) {
                    rule.excluded |= bit;
                }
            }
            for &i in folder.pinned {
                if let Some(rule) = rules.get_mut(i) {
                    rule.pinned |= bit;
                }
            }
        }

        for (i, peer) in peers.iter().enumerate() {
            let direct = rules[i].direct();
            if direct != 0 {
                for &secret in peer.secret_chats {
                    if let Some(chat) = rules.get_mut(secret) {
                        chat.associated |= direct;
                    }
                }
            }
        }

        for (i, (peer, own)) in peers.iter().zip(&rules).enumerate() {
            let Some(chat) = &peer.unread else { continue };
            let listed = own.direct() | own.associated;
            if listed == 0 {
                continue;
            }
            let in_group = match chat.group {
                Group::Root => listed,
                Group::Archive => listed & include_archived,
                Group::Other => 0,
            };
            let counted = if chat.in_totals {
                let total = in_group & categories[chat.tag as usize];
                if chat.muted {
                    total & include_muted
                } else {
                    total
                }
            } else {
                0
            };
            let source = rules
                .get(peer.owner.unwrap_or(i))
                .copied()
                .unwrap_or_default();
            let applies = in_group & !source.pinned;
            let included = applies & source.included;
            let excluded = applies & source.excluded;
            let shown = own.pinned | ((counted | included) & !excluded);
            let mut changed = counted ^ shown;
            while changed != 0 {
                let index = changed.trailing_zeros();
                let delta = &mut deltas[index as usize];
                let add = if shown & (1 << index) != 0 { 1 } else { -1 };
                delta.count += add;
                if chat.in_totals && !chat.muted {
                    delta.unmuted += add;
                }
                changed &= changed - 1;
            }
        }
        rules.fill(PeerMasks::default());
    }
    results
}

#[derive(Clone, Copy, PartialEq)]
enum Rule {
    Unseen,
    Associated,
    Included,
    Excluded,
    Pinned,
}

fn sparse_corrections(peers: &[Peer<'_>], folders: &[Folder<'_>]) -> Vec<Correction> {
    let mut rules = vec![Rule::Unseen; peers.len()];
    let mut listed = Vec::new();
    let mut results = Vec::with_capacity(folders.len());
    for folder in folders {
        for (indices, rule) in [
            (folder.included, Rule::Included),
            (folder.excluded, Rule::Excluded),
            (folder.pinned, Rule::Pinned),
        ] {
            for &i in indices {
                let Some(peer) = peers.get(i) else { continue };
                let previous = std::mem::replace(&mut rules[i], rule);
                if previous == Rule::Unseen {
                    listed.push(i);
                }
                if matches!(previous, Rule::Unseen | Rule::Associated) {
                    for &chat in peer.secret_chats {
                        if let Some(slot @ Rule::Unseen) = rules.get_mut(chat) {
                            *slot = Rule::Associated;
                            listed.push(chat);
                        }
                    }
                }
            }
        }

        let mut delta = Correction::default();
        for &i in &listed {
            let Some(chat) = &peers[i].unread else {
                continue;
            };
            let in_group = match chat.group {
                Group::Root => true,
                Group::Archive => !folder.exclude_archived,
                Group::Other => false,
            };
            let category = folder
                .categories
                .get(chat.tag as usize)
                .copied()
                .unwrap_or(false);
            let in_totals = in_group && category && chat.in_totals;
            let counted = in_totals && !(chat.muted && folder.exclude_muted);
            let identity = peers[i].owner.unwrap_or(i);
            let shown = rules[i] == Rule::Pinned
                || (in_group
                    && match rules.get(identity) {
                        Some(Rule::Excluded) => false,
                        Some(Rule::Included) => true,
                        _ => counted,
                    });
            delta.count += i64::from(shown) - i64::from(counted);
            if chat.in_totals && !chat.muted {
                delta.unmuted += i64::from(shown) - i64::from(in_totals);
            }
        }
        for i in listed.drain(..) {
            rules[i] = Rule::Unseen;
        }
        results.push(delta);
    }
    results
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn badges_combine_the_selected_groups_and_categories_before_clamping() {
        let mut totals = [[Counters::default(); 5]; 2];
        totals[0][0] = Counters {
            absolute: 3,
            filtered: 2,
        };
        totals[0][3] = Counters {
            absolute: 8,
            filtered: 1,
        };
        totals[0][4] = Counters {
            absolute: 9,
            filtered: 8,
        };
        totals[1][0] = Counters {
            absolute: 2,
            filtered: 0,
        };
        totals[1][3] = Counters {
            absolute: 5,
            filtered: 2,
        };
        for (exclude_archived, exclude_muted, expected) in [
            (false, false, (15, true)),
            (false, true, (2, true)),
            (true, false, (8, false)),
            (true, true, (0, false)),
        ] {
            let folder = Folder {
                categories: [true, false, false, true, false],
                exclude_archived,
                exclude_muted,
                included: &[],
                pinned: &[],
                excluded: &[],
            };
            assert_eq!(
                folder.badge(
                    &totals,
                    Correction {
                        count: -3,
                        unmuted: -3
                    }
                ),
                expected
            );
            assert_eq!(
                folder.badge(
                    &totals,
                    Correction {
                        count: -20,
                        unmuted: -20
                    }
                ),
                (0, false)
            );
        }
    }

    #[test]
    fn badges_keep_wide_totals_and_independent_unmuted_flags() {
        let folder = Folder {
            categories: [true; 5],
            exclude_archived: false,
            exclude_muted: false,
            included: &[],
            pinned: &[],
            excluded: &[],
        };
        let totals = [[Counters {
            absolute: i32::MAX,
            filtered: 0,
        }; 5]; 2];
        assert_eq!(
            folder.badge(&totals, Correction::default()),
            (10 * i64::from(i32::MAX), false)
        );
        assert_eq!(
            folder.badge(
                &[[Counters::default(); 5]; 2],
                Correction {
                    count: -1,
                    unmuted: 1
                }
            ),
            (0, true)
        );
    }
}
