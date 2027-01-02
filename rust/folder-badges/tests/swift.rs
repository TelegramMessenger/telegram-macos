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

#[test]
fn pinned_secret_muted_archived_and_forum_badges() {
    const USER: usize = 0;
    const SECRET: usize = 1;
    const FORUM: usize = 2;
    const SECOND: usize = 2;
    const THIRD: usize = 3;
    let empty = Folder {
        categories: [false; 5],
        exclude_archived: false,
        exclude_muted: false,
        included: &[],
        pinned: &[],
        excluded: &[],
    };
    let people = [false, true, false, false, false];
    let groups = [false, false, true, false, false];
    let pinned = Folder { included: &[USER], pinned: &[USER], ..empty };
    let included = Folder { included: &[USER], ..empty };
    let excluded = Folder { excluded: &[USER], categories: people, ..empty };
    let forum = Folder { included: &[FORUM], ..empty };
    let plain = || Unread { tag: Tag::NonContact, group: Group::Root, muted: false, in_totals: true };
    let archived = || Unread { group: Group::Archive, ..plain() };
    let muted = || Unread { muted: true, ..plain() };
    let group = || Unread { tag: Tag::Group, ..plain() };
    let outside = || Unread { in_totals: false, ..group() };
    let cases = [
        (Folder { included: &[USER, SECOND], ..pinned }, USER, Some(plain()), [1, 1]),
        (Folder { exclude_archived: true, ..pinned }, USER, Some(archived()), [1, 1]),
        (Folder { pinned: &[SECRET], ..excluded }, SECRET, Some(plain()), [0, 0]),
        (Folder { pinned: &[SECRET], excluded: &[USER], ..empty }, SECRET, Some(plain()), [1, 1]),
        (Folder { categories: people, excluded: &[USER], ..pinned }, USER, Some(plain()), [0, 0]),
        (Folder { categories: people, exclude_muted: true, ..pinned }, USER, Some(muted()), [1, 0]),
        (Folder { ..pinned }, SECRET, Some(plain()), [0, 0]),
        (Folder { categories: people, ..pinned }, SECRET, Some(plain()), [0, 0]),
        (Folder { ..included }, SECRET, Some(plain()), [1, 1]),
        (Folder { ..excluded }, SECRET, Some(plain()), [-1, -1]),
        (Folder { exclude_archived: true, ..included }, USER, Some(archived()), [0, 0]),
        (Folder { categories: groups, ..included }, USER, Some(plain()), [1, 1]),
        (Folder { categories: people, ..included }, USER, Some(plain()), [0, 0]),
        (Folder { categories: people, exclude_muted: true, ..included }, USER, Some(muted()), [1, 0]),
        (Folder { ..excluded }, USER, Some(muted()), [-1, 0]),
        (Folder { exclude_muted: true, ..excluded }, USER, Some(muted()), [0, 0]),
        (Folder { exclude_archived: true, ..excluded }, USER, Some(archived()), [0, 0]),
        (Folder { included: &[SECOND, USER], pinned: &[SECOND], excluded: &[THIRD], ..empty }, USER, None, [0, 0]),
        (Folder { ..forum }, FORUM, Some(outside()), [1, 0]),
        (Folder { categories: groups, ..forum }, FORUM, Some(outside()), [1, 0]),
        (Folder { categories: groups, exclude_muted: true, pinned: &[FORUM], ..forum }, FORUM, Some(outside()), [1, 0]),
        (Folder { categories: groups, excluded: &[FORUM], ..empty }, FORUM, Some(outside()), [0, 0]),
        (Folder { ..forum }, FORUM, Some(group()), [1, 1]),
        (Folder { categories: groups, ..forum }, FORUM, Some(group()), [0, 0]),
    ];
    for (index, (folder, peer, unread, expected)) in cases.into_iter().enumerate() {
        let count = folder.included.iter().chain(folder.pinned).chain(folder.excluded)
            .copied().max().unwrap_or(0).max(SECRET) + 1;
        let mut peers: Vec<_> = (0..count).map(|_| Peer { unread: None, owner: None, secret_chats: &[] }).collect();
        peers[USER].secret_chats = &[SECRET];
        peers[SECRET].owner = Some(USER);
        peers[peer].unread = unread;
        let result = corrections(&peers, &[folder]);
        assert_eq!([result[0].count, result[0].unmuted], expected, "case {}", index + 1);
    }
}
