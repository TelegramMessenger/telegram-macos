#![forbid(unsafe_code)]

use telegram_assistant_chats::{Chat, ChatList, Edit, Places};

#[test]
fn visible_chats_do_not_displace_hidden_candidates_on_a_tie() {
    let chat = |id, project, editor| Chat {
        id,
        project: Some(project),
        created: 0,
        updated: 1,
        unread: 0,
        is_main: false,
        is_disposable: true,
        is_temporary: false,
        is_blank: true,
        is_empty: true,
        places: Places { editor, ..Places::default() },
    };
    let rows = [chat(1, 5, false), chat(2, 6, true), chat(3, 6, false), chat(4, 6, false), chat(5, 5, false)];
    assert_eq!(ChatList::new(&rows, 1).spare(), [Edit::Remove(4), Edit::Remove(5)]);
}
