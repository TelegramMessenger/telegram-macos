#![forbid(unsafe_code)]

use telegram_storage_usage::{Kind, Message, MessageId, page};

#[test]
fn visible_files_of_equal_size_use_descending_message_ids() {
    let file = |id, size, visible| Message {
        id: MessageId { namespace: 1, id, peer_namespace: 2, peer_id: 3 },
        bytes: Some(size),
        kind: Some(Kind::Files),
        visible,
    };
    let messages = [file(1, 40, true), file(2, 60, true), file(3, 40, true), file(4, 90, false)];
    assert_eq!(page(&messages, Kind::Files, false, false).rows, [1, 2, 0]);
}
