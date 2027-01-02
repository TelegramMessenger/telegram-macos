use telegram_folder_badges::{Counters, Folder, Group, Peer, Tag, Unread, corrections};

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
    let (states, words) = words.split_at_checked(count)?;
    let (totals, words) = words.split_first_chunk::<20>()?;
    if !tail.is_empty() || !extra.is_empty() || count > words.len() / 2 || out.len() > (words.len() - count * 2) / 4 {
        return None;
    }
    let totals = std::array::from_fn(|group| {
        std::array::from_fn(|category| {
            let i = group * 10 + category * 2;
            Counters {
                absolute: i32::from_ne_bytes(totals[i]),
                filtered: i32::from_ne_bytes(totals[i + 1]),
            }
        })
    });
    let words: Vec<_> = words.iter().map(|&word| u32::from_ne_bytes(word) as usize).collect();
    let mut records = Records { words: &words, peers: count };
    let mut peers = Vec::with_capacity(count);
    for &state in states {
        let state = u32::from_ne_bytes(state) as usize;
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
                tag: [Tag::Contact, Tag::NonContact, Tag::Group, Tag::Bot, Tag::Channel, Tag::Other][code % 6],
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
    for ((row, folder), delta) in out.iter_mut().zip(&folders).zip(corrections(&peers, &folders)) {
        let (count, unmuted) = folder.badge(&totals, delta);
        row[..8].copy_from_slice(&count.to_ne_bytes());
        row[8..].copy_from_slice(&i64::from(unmuted).to_ne_bytes());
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
        let mut words = vec![65, 3, 1];
        words.extend([0; 18]);
        words.extend([u32::MAX, 0, 1, 0, 0, 1, 0, 0, 0, 1, 0, 0]);
        let input: Vec<u8> = words.into_iter().flat_map(u32::to_ne_bytes).collect();
        let mut output = [0; 32];
        assert!(batch(1, &input, &mut output).is_some());
        assert_eq!(output.as_slice(), [2_i64, 0, 1, 1].map(i64::to_ne_bytes).as_flattened());
        for end in 0..input.len() {
            assert!(batch(1, &input[..end], &mut output).is_none());
        }
        assert!(batch(1, &input, &mut output[..31]).is_none());
        assert!(batch(u64::MAX, &input, &mut output).is_none());
        let mut bad = input;
        bad[108..112].copy_from_slice(&1_u32.to_ne_bytes());
        assert!(batch(1, &bad, &mut output).is_none());
    }

    #[test]
    fn categories_without_listed_peers_count_bots_and_channels_separately() {
        let mut words = vec![0u32; 20];
        words[6] = 2;
        words[8] = 4;
        words[16] = 3;
        words[17] = 1;
        words.extend([8, 0, 0, 0, 16, 0, 0, 0, 8 | 32, 0, 0, 0, 8 | 64, 0, 0, 0]);
        let mut input: Vec<_> = words.into_iter().flat_map(u32::to_ne_bytes).collect();
        let mut output = [0; 64];
        assert!(batch(0, &input, &mut output).is_some());
        assert_eq!(output.as_slice(), [5_i64, 1, 4, 0, 1, 1, 2, 0].map(i64::to_ne_bytes).as_flattened());
        input.extend([0; 4]);
        assert!(batch(0, &input, &mut output).is_none());
    }

    #[test]
    fn single_chat_badges_match_visibility_for_every_filter_mask() {
        for group in 0..2 {
            for tag in 0..5 {
                for muted in [false, true] {
                    for in_totals in [false, true] {
                        let mut words = vec![0u32; 21];
                        words[0] = (1 + group * 6 + tag) as u32 | (u32::from(muted) << 5) | (u32::from(in_totals) << 6);
                        let offset = 1 + group * 10 + tag * 2;
                        words[offset] = u32::from(in_totals);
                        words[offset + 1] = u32::from(in_totals && !muted);
                        words.extend([u32::MAX, 0]);
                        let mut expected = Vec::new();
                        for mask in 0..128 {
                            for (included, pinned, excluded) in [(false, false, false), (true, false, false), (true, true, false), (false, false, true)] {
                                words.push(mask);
                                for listed in [included, pinned, excluded] {
                                    words.push(u32::from(listed));
                                    if listed {
                                        words.push(0);
                                    }
                                }
                                let visible_group = group == 0 || mask & 64 == 0;
                                let in_category = mask & (1 << tag) != 0 && (mask & 32 == 0 || !muted) && in_totals;
                                let visible = pinned || (visible_group && !excluded && (included || in_category));
                                expected.extend([i64::from(visible), i64::from(visible && in_totals && !muted)]);
                            }
                        }
                        let input: Vec<_> = words.into_iter().flat_map(u32::to_ne_bytes).collect();
                        let mut output = vec![0; expected.len() * 8];
                        batch(1, &input, &mut output).unwrap();
                        for (i, (&row, value)) in output.as_chunks::<8>().0.iter().zip(expected).enumerate() {
                            assert_eq!(
                                row,
                                value.to_ne_bytes(),
                                "group {group}, tag {tag}, muted {muted}, in_totals {in_totals}, word {i}"
                            );
                        }
                    }
                }
            }
        }
    }
}
