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

#[derive(Clone, Copy, PartialEq)]
enum Rule {
    Unseen,
    Associated,
    Included,
    Excluded,
    Pinned,
}

pub fn corrections(peers: &[Peer<'_>], folders: &[Folder<'_>]) -> Vec<Correction> {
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
