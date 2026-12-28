#![forbid(unsafe_code)]

use telegram_assistant_rules::{GroupEdit, GroupList};

#[test]
fn removing_one_group_leaves_only_its_chats_in_order() {
    let chats = [(5, Some(4)), (2, None), (6, Some(1)), (7, Some(4))];
    for removed in [&[4][..], &[4, 4]] {
        let mut list = GroupList::default();
        list.groups = Some(vec![4, 1, 4]);
        assert!(list.removed(&[], &chats).is_empty());
        assert_eq!(list.removed(removed, &chats), [GroupEdit::Leave(5), GroupEdit::Leave(7)]);
        assert_eq!(list.groups.unwrap(), [1]);
    }
}
