use telegram_message_rules::*;

const ACCOUNT: PeerId = PeerId { namespace: 0, id: 1 };
const FRIEND: PeerId = PeerId { namespace: 0, id: 2 };
const REPLIES: PeerId = PeerId { namespace: 0, id: 1271266957 };

fn message(timestamp: i32) -> Message<'static> {
    Message {
        peer_id: FRIEND,
        namespace: 0,
        timestamp,
        incoming: true,
        forward: None,
        author: Some(FRIEND),
        attributes: &[],
        media: &[],
        peers: &[],
    }
}

fn merged(upper: Message, lower: Message) -> bool {
    should_merge_bubbles(&upper, &lower, ACCOUNT, REPLIES, BubbleRunRule::STANDARD)
}

#[test]
fn messages_of_one_author_join_within_ten_minutes() {
    assert!(merged(message(0), message(599)));
    assert!(!merged(message(0), message(600)));
    assert!(!merged(message(i32::MIN), message(i32::MAX)));
    assert!(!merged(Message { namespace: 9, ..message(0) }, message(0)));
}

#[test]
fn a_service_message_or_inline_buttons_end_the_run() {
    let action = Message { media: &[Media::Action], ..message(0) };
    assert!(!merged(message(0), action));
    let buttons = Message { attributes: &[Attribute::ReplyMarkup { inline: true, has_rows: true }], ..message(0) };
    assert!(!merged(buttons, message(0)));
    assert!(merged(message(0), buttons));
}

#[test]
fn anonymous_admins_are_told_apart_by_signature_as_swift_compares_it() {
    let group = PeerId { namespace: CLOUD_CHANNEL, id: 5 };
    let peers = [Peer { id: group, channel: Some(Channel { kind: ChannelKind::Group, is_monoforum: false }) }];
    let signed = |signature| [Attribute::AuthorSignature(signature)];
    let (composed, decomposed, other) = (signed("\u{e9}"), signed("e\u{301}"), signed("e"));
    let base = Message { peer_id: group, author: Some(group), peers: &peers, ..message(0) };
    let with = |attributes| Message { attributes, ..base };
    assert!(merged(with(&composed), with(&decomposed)));
    assert!(!merged(with(&composed), with(&other)));
    assert!(is_same_list_author(&with(&composed), &with(&decomposed), Some(ACCOUNT)));
    assert!(!is_same_list_author(&with(&composed), &with(&other), None));
}

#[test]
fn imported_messages_without_authors_are_told_apart_by_the_forwarded_signature() {
    let from = |author_signature| Some(ForwardInfo { author: None, author_signature, date: 0, is_imported: true });
    let with = |signature| Message { forward: from(signature), ..message(0) };
    assert!(merged(with(Some("\u{e9}")), with(Some("e\u{301}"))));
    assert!(!merged(with(Some("Anna")), with(Some("Boris"))));
}

#[test]
fn a_channel_with_profiles_compares_the_authors_as_they_are() {
    let channel = PeerId { namespace: CLOUD_CHANNEL, id: 5 };
    let original = PeerId { namespace: 0, id: 3 };
    let kind = ChannelKind::Broadcast { has_profiles: true };
    let peers = [
        Peer { id: channel, channel: Some(Channel { kind, is_monoforum: false }) },
        Peer { id: original, channel: None },
    ];
    let source = [Attribute::SourceAuthor {
        original_author: Some(original),
        original_author_name: None,
        original_outgoing: false,
    }];
    let from =
        |author| Message { peer_id: channel, author: Some(author), attributes: &source, peers: &peers, ..message(0) };
    assert!(merged(from(ACCOUNT), from(ACCOUNT)));
    assert!(!merged(from(ACCOUNT), from(FRIEND)));
}
