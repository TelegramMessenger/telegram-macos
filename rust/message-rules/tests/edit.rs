use telegram_message_rules::*;

const ACCOUNT: PeerId = PeerId { namespace: 0, id: 1 };
const FRIEND: PeerId = PeerId { namespace: 0, id: 2 };

const MESSAGE: Message<'static> = Message {
    peer_id: FRIEND,
    namespace: 0,
    timestamp: 1000,
    incoming: false,
    forward: None,
    author: Some(ACCOUNT),
    attributes: &[],
    media: &[],
    peers: &[],
};

const FACTS: EditFacts<'static> = EditFacts {
    unsent: false,
    failed: false,
    first_media: None,
    secret_chat: false,
    rights: ChannelRights {
        send_text: false,
        edit_all_messages: false,
        pin_messages: false,
        delete_all_messages: false,
        send_something: false,
    },
    attributes: &[],
};

fn request(timestamp: i32) -> EditRequest {
    EditRequest {
        media: None,
        is_animated_emoji: false,
        account: ACCOUNT,
        timestamp,
        interval: 100,
        ignore_poll: false,
    }
}

#[test]
fn own_messages_are_edited_within_the_interval() {
    assert!(can_edit_message(&MESSAGE, &FACTS, &request(1099)));
    assert!(!can_edit_message(&MESSAGE, &FACTS, &request(1100)));
    let checklist = EditFacts { first_media: Some(EditMedia::Todo), ..FACTS };
    assert!(can_edit_message(&MESSAGE, &checklist, &request(5000)));
}

#[test]
fn polls_stickers_and_short_timers_are_not_edited() {
    let poll = EditRequest { media: Some(EditMedia::Poll), ..request(1000) };
    assert!(!can_edit_message(&MESSAGE, &FACTS, &poll));
    assert!(can_edit_message(&MESSAGE, &FACTS, &EditRequest { ignore_poll: true, ..poll }));
    let sticker = EditMedia::File { static_sticker: false, animated_sticker: true, instant_video: false };
    assert!(has_fixed_content(sticker, false) && !has_fixed_content(sticker, true));
    let timer = EditFacts { attributes: &[EditAttribute::Autoremove { timeout: 60 }], ..FACTS };
    assert!(!can_edit_message(&MESSAGE, &timer, &request(1000)));
}

#[test]
fn a_scheduled_channel_post_needs_either_right() {
    let channel = PeerId { namespace: CLOUD_CHANNEL, id: 5 };
    let kind = ChannelKind::Broadcast { has_profiles: false };
    let peers = [Peer { id: channel, channel: Some(Channel { kind, is_monoforum: false }) }];
    let post = Message { peer_id: channel, namespace: 3, peers: &peers, ..MESSAGE };
    let rights = ChannelRights { edit_all_messages: true, ..ChannelRights::default() };
    assert!(can_edit_message(&post, &EditFacts { rights, ..FACTS }, &request(9000)));
    assert!(!can_edit_message(&post, &FACTS, &request(9000)));
}
