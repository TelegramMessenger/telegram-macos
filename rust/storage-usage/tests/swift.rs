#![forbid(unsafe_code)]

use telegram_storage_usage::{Kind::*, Message, MessageId, SelectedChat, page, selected_bytes};

fn key(n: i64) -> MessageId {
    MessageId {
        peer_namespace: (n % 3) as i32,
        peer_id: n / 3,
        namespace: (n / 6 % 2) as i32,
        id: (n / 12) as i32,
    }
}

fn compare(line: &str) {
    let (input, expected) = line.split_once('|').unwrap();
    let mut numbers = input.split_whitespace().map(|n| n.parse::<i64>().unwrap());
    let mut next = || numbers.next().unwrap();
    let kinds = [Media, Files, Music, Voice];
    let tab = kinds[next() as usize];
    let cleared = next() != 0;
    let chats = next() != 0;
    let messages: Vec<_> = (0..next())
        .map(|i| {
            let kind = kinds.get(next() as usize).copied();
            let size = next();
            Message {
                id: key(i),
                kind,
                bytes: (size >= 0).then_some(size),
                visible: next() != 0,
            }
        })
        .collect();
    let selected: Vec<_> = (0..next())
        .map(|_| {
            let i = next();
            (
                key(i),
                messages.get(i as usize).and_then(|m| m.bytes).unwrap_or(0),
            )
        })
        .collect();
    let groups: Vec<_> = (0..next())
        .map(|_| {
            let total = next();
            let sizes: Vec<_> = (0..next()).map(|_| (key(next()), next())).collect();
            (total, sizes)
        })
        .collect();
    let peers: Vec<_> = groups
        .iter()
        .map(|(total, messages)| SelectedChat {
            total: *total,
            messages,
        })
        .collect();
    let result = page(&messages, tab, chats, cleared);
    let mut values = expected
        .split_whitespace()
        .map(|n| n.parse::<i64>().unwrap());
    assert_eq!(selected_bytes(&peers, &selected), values.next(), "{line}");
    assert_eq!(result.chats, values.next() == Some(1), "{line}");
    let tabs: Vec<_> = kinds
        .into_iter()
        .filter(|_| values.next() == Some(1))
        .collect();
    assert_eq!(result.tabs, tabs, "{line}");
    assert!(
        result.rows.into_iter().eq(values.map(|i| i as usize)),
        "{line}"
    );
}

#[test]
fn swift() {
    for line in include_str!("swift.txt").lines() {
        compare(line);
    }
    if let Some(path) = std::env::var_os("STORAGE_USAGE_CASES") {
        for line in std::fs::read_to_string(path).unwrap().lines() {
            compare(line);
        }
    }
}

#[test]
fn last_size_in_a_chat_wins() {
    let chats = [SelectedChat {
        total: 100,
        messages: &[(key(1), 10), (key(1), 20), (key(2), 30)],
    }];
    assert_eq!(
        selected_bytes(&chats, &[(key(2), 30), (key(3), 5)]),
        Some(85)
    );
}

#[test]
fn invalid_selection_or_overflow() {
    assert_eq!(selected_bytes(&[], &[(key(1), 1), (key(1), 1)]), None);
    assert_eq!(
        selected_bytes(&[], &[(key(1), i64::MAX), (key(2), 1)]),
        None
    );
    let chat = SelectedChat {
        total: i64::MIN,
        messages: &[(key(0), 1)],
    };
    assert_eq!(selected_bytes(&[chat], &[]), None);
}
