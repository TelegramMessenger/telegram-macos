use telegram_message_rules::*;

const ACCOUNT: PeerId = PeerId { namespace: 0, id: 1 };
const FRIEND: PeerId = PeerId { namespace: 0, id: 2 };

const MESSAGE: Message<'static> = Message {
    peer_id: FRIEND,
    namespace: 0,
    timestamp: 1000,
    incoming: true,
    forward: None,
    author: Some(FRIEND),
    attributes: &[],
    media: &[],
    peers: &[],
};

fn facts() -> PermissionFacts<'static> {
    PermissionFacts {
        edit: EditFacts {
            unsent: false,
            failed: false,
            first_media: None,
            secret_chat: false,
            rights: ChannelRights::default(),
            attributes: &[],
        },
        message_id: 7,
        sending: false,
        copy_protected: false,
        chat_peer: ChatPeer { user: true, is_user: true, ..ChatPeer::default() },
        cached_user_protects: false,
        main_peer: Some(MainPeer { can_send: true, channel_sends_something: false, channel_or_group: false }),
        chat_peer_is_bot: false,
        forwarding_disabled: false,
        expired_story: false,
        consumable_content: false,
        autoclear_timeout: None,
        autoremove_timeout: None,
        is_ad: false,
        extended_media_is_action: false,
        screenshot_note: false,
        any_media: None,
        any_media_is_emoji: false,
    }
}

#[test]
fn a_message_of_a_friend_is_forwarded_replied_to_and_deleted() {
    assert!(can_forward_message(&MESSAGE, &facts(), Mode::History));
    assert!(can_reply_message(&MESSAGE, &facts(), FRIEND, None, Mode::History));
    assert!(can_delete_message(&MESSAGE, &facts(), ACCOUNT, false, Mode::History));
    assert!(!can_report_message(&MESSAGE, &facts(), ACCOUNT));
}

#[test]
fn protection_and_short_timers_stop_forwarding() {
    let protected = PermissionFacts { cached_user_protects: true, ..facts() };
    assert!(!can_forward_message(&MESSAGE, &protected, Mode::History));
    let timer = PermissionFacts { autoremove_timeout: Some(60), ..facts() };
    assert!(!can_forward_message(&MESSAGE, &timer, Mode::History));
}

#[test]
fn the_head_of_a_thread_is_not_answered_in_it() {
    let mode = Mode::Thread(ThreadKind::Comments);
    assert!(!can_reply_message(&MESSAGE, &facts(), FRIEND, Some(7), mode));
    assert!(can_reply_message(&MESSAGE, &facts(), FRIEND, Some(8), mode));
    assert!(!can_reply_message(&MESSAGE, &facts(), FRIEND, None, mode));
}
