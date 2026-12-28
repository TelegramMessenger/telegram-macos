#![forbid(unsafe_code)]

use telegram_storage_usage::*;

#[test]
fn sorted_and_shuffled_files_keep_peer_ties_and_skip_pending_sizes() {
    let entry = |peer_id, bytes, visible| Message {
        id: MessageId {
            namespace: 1,
            id: 9,
            peer_namespace: 2,
            peer_id,
        },
        kind: Some(Kind::Files),
        bytes,
        visible,
    };
    let mut list = [
        entry(2, Some(90), true),
        entry(3, None, true),
        entry(5, Some(90), true),
        entry(1, Some(800), false),
        entry(7, Some(120), true),
    ];
    for _ in 0..list.len() {
        let peers = |items: &[Message]| {
            page(items, Kind::Files, false, false)
                .rows
                .into_iter()
                .map(|i| items[i].id.peer_id)
                .collect::<Vec<_>>()
        };
        assert_eq!(peers(&list), [7, 5, 2]);
        list.rotate_left(1);
    }
    assert_eq!(
        page(&[list[4], list[2], list[0]], Kind::Files, true, false).rows,
        [0, 1, 2]
    );
}
