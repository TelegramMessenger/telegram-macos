use telegram_folder_badges::{Folder, Group, Peer, Tag, Unread, corrections};

#[test]
fn swift_folder_corrections() {
    for case in include_str!("swift.txt").lines() {
        let (input, expected) = case.split_once('|').unwrap();
        let mut words = input.split_whitespace().map(|s| s.parse::<i32>().unwrap());
        let n = words.next().unwrap() as usize;
        let mut children = vec![vec![]; n];
        let mut records = Vec::new();
        for i in 0..n {
            let flags = words.next().unwrap();
            let owner = usize::try_from(words.next().unwrap()).ok();
            if words.next().unwrap() != 0
                && let Some(parent) = owner
            {
                children[parent].push(i);
            }
            records.push((flags, owner));
        }
        let peers: Vec<_> = records
            .iter()
            .enumerate()
            .map(|(i, &(flags, owner))| Peer {
                owner,
                secret_chats: &children[i],
                unread: usize::try_from(flags).ok().map(|f| Unread {
                    tag: [
                        Tag::Contact,
                        Tag::NonContact,
                        Tag::Group,
                        Tag::Bot,
                        Tag::Channel,
                        Tag::Other,
                    ][f % 6],
                    group: [Group::Root, Group::Archive, Group::Other][f / 6 % 3],
                    muted: f & 32 != 0,
                    in_totals: f & 64 == 0,
                }),
            })
            .collect();
        let mut data = Vec::new();
        while let Some(flags) = words.next() {
            let mut ids = || {
                let count = words.next().unwrap() as usize;
                words
                    .by_ref()
                    .take(count)
                    .map(|id| id as usize)
                    .collect::<Vec<_>>()
            };
            data.push((flags, ids(), ids(), ids()));
        }
        let folders: Vec<_> = data
            .iter()
            .map(|(flags, included, pinned, excluded)| Folder {
                categories: std::array::from_fn(|i| flags & (1 << i) != 0),
                exclude_muted: flags & 32 != 0,
                exclude_archived: flags & 64 != 0,
                included,
                pinned,
                excluded,
            })
            .collect();
        let actual: Vec<_> = corrections(&peers, &folders)
            .iter()
            .flat_map(|d| [d.count, d.unmuted])
            .collect();
        assert_eq!(
            actual,
            expected
                .split_whitespace()
                .map(|s| s.parse::<i64>().unwrap())
                .collect::<Vec<_>>(),
            "{case}"
        );
    }
}
