use telegram_folder_badges::{Folder, Group, Peer, Tag, Unread, corrections};

struct Records<'a> {
    words: &'a [usize],
    peers: usize,
}

impl<'a> Records<'a> {
    fn word(&mut self) -> Option<usize> {
        let (first, rest) = self.words.split_first()?;
        self.words = rest;
        Some(*first)
    }

    fn list(&mut self) -> Option<&'a [usize]> {
        let count = self.word()?;
        let (ids, rest) = self.words.split_at_checked(count)?;
        self.words = rest;
        ids.iter().all(|&id| id < self.peers).then_some(ids)
    }
}

fn batch(count: u64, input: &[u8], output: &mut [u8]) -> Option<()> {
    let count = usize::try_from(count).ok()?;
    let (words, tail) = input.as_chunks::<4>();
    let (out, extra) = output.as_chunks_mut::<16>();
    if !tail.is_empty()
        || !extra.is_empty()
        || count > words.len() / 3
        || out.len() > (words.len() - count * 3) / 4
    {
        return None;
    }
    let words: Vec<_> = words
        .iter()
        .map(|&word| u32::from_ne_bytes(word) as usize)
        .collect();
    let (states, words) = words.split_at(count);
    let mut records = Records {
        words,
        peers: count,
    };
    let mut peers = Vec::with_capacity(count);
    for &state in states {
        let owner = match records.word()? {
            i if i == u32::MAX as usize => None,
            i if i < count => Some(i),
            _ => return None,
        };
        let unread = if state == 0 {
            None
        } else {
            let code = (state & 31).checked_sub(1)?;
            if state > 127 {
                return None;
            }
            Some(Unread {
                tag: [
                    Tag::Contact,
                    Tag::NonContact,
                    Tag::Group,
                    Tag::Bot,
                    Tag::Channel,
                    Tag::Other,
                ][code % 6],
                group: *[Group::Root, Group::Archive, Group::Other].get(code / 6)?,
                muted: state & 32 != 0,
                in_totals: state & 64 != 0,
            })
        };
        peers.push(Peer {
            unread,
            owner,
            secret_chats: records.list()?,
        });
    }
    let mut folders = Vec::with_capacity(out.len());
    for _ in 0..out.len() {
        let flags = records.word()?;
        if flags > 127 {
            return None;
        }
        folders.push(Folder {
            categories: std::array::from_fn(|i| flags & (1 << i) != 0),
            exclude_muted: flags & 32 != 0,
            exclude_archived: flags & 64 != 0,
            included: records.list()?,
            pinned: records.list()?,
            excluded: records.list()?,
        });
    }
    if !records.words.is_empty() {
        return None;
    }
    for (row, delta) in out.iter_mut().zip(corrections(&peers, &folders)) {
        row[..8].copy_from_slice(&delta.count.to_ne_bytes());
        row[8..].copy_from_slice(&delta.unmuted.to_ne_bytes());
    }
    Some(())
}

loom_bridge::border! {
    fill telegram_folder_badges = |id, input, output| batch(id, input, output).is_some();
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn signed_corrections_and_invalid_lists() {
        let words = [65, u32::MAX, 0, 1, 0, 0, 1, 0, 0, 0, 1, 0, 0];
        let input: Vec<u8> = words.into_iter().flat_map(u32::to_ne_bytes).collect();
        let mut output = [0; 32];
        assert!(batch(1, &input, &mut output).is_some());
        assert_eq!(
            output.as_slice(),
            [-1_i64, -1, 1, 1].map(i64::to_ne_bytes).as_flattened()
        );
        for end in 0..input.len() {
            assert!(batch(1, &input[..end], &mut output).is_none());
        }
        assert!(batch(1, &input, &mut output[..31]).is_none());
        assert!(batch(u64::MAX, &input, &mut output).is_none());
        let mut bad = input;
        bad[28..32].copy_from_slice(&1_u32.to_ne_bytes());
        assert!(batch(1, &bad, &mut output).is_none());
    }
}
