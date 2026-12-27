//! Reads one case of `compare.py` (numbers, -1 for nil) and answers it; shared by the recorded Swift answers and
//! the comparison.
use telegram_message_rules::*;

/// The same table stands in `compare.py`.
const TEXTS: [&str; 7] = ["", "Anna", "\u{e9}", "e\u{301}", "\u{2126}", "\u{3a9}", "e"];

struct Numbers<'a>(std::str::SplitAsciiWhitespace<'a>);

impl Numbers<'_> {
    fn next(&mut self) -> i64 {
        self.0.next().unwrap().parse().unwrap()
    }
    fn flag(&mut self) -> bool {
        self.next() != 0
    }
    fn peer(&mut self) -> Option<PeerId> {
        let code = self.next();
        (code >= 0).then_some(PeerId { namespace: (code / 100) as i32, id: code % 100 })
    }
    fn text(&mut self) -> Option<&'static str> {
        usize::try_from(self.next()).ok().map(|index| TEXTS[index])
    }
}

#[derive(Default)]
struct Parts {
    attributes: Vec<Attribute<'static>>,
    files: Vec<Vec<FileAttribute>>,
    media: Vec<(i64, bool)>,
    peers: Vec<Peer>,
}

fn read(numbers: &mut Numbers, parts: &mut Parts) -> Message<'static> {
    let peer_id = numbers.peer().unwrap();
    let namespace = numbers.next() as i32;
    let timestamp = numbers.next() as i32;
    let incoming = numbers.flag();
    let forward = numbers.flag().then(|| ForwardInfo {
        author: numbers.peer(),
        author_signature: numbers.text(),
        date: numbers.next() as i32,
        is_imported: numbers.flag(),
    });
    let author = numbers.peer();
    for _ in 0..numbers.next() {
        parts.attributes.push(match numbers.next() {
            0 => Attribute::SourceReference(numbers.peer().unwrap()),
            1 => Attribute::SourceAuthor {
                original_author: numbers.peer(),
                original_author_name: numbers.text(),
                original_outgoing: numbers.flag(),
            },
            2 => Attribute::AuthorSignature(numbers.text().unwrap()),
            3 => Attribute::PaidStars,
            4 => Attribute::ReplyMarkup { inline: numbers.flag(), has_rows: numbers.flag() },
            _ => Attribute::Other,
        });
    }
    for _ in 0..numbers.next() {
        let kind = numbers.next();
        let mut file = Vec::new();
        let mut mention = false;
        if kind == 0 {
            mention = numbers.flag();
        } else if kind == 1 {
            for _ in 0..numbers.next() {
                file.push(match numbers.next() {
                    0 => FileAttribute::Sticker,
                    1 => FileAttribute::Video { instant_round: numbers.flag() },
                    _ => FileAttribute::Other,
                });
            }
        }
        parts.media.push((kind, mention));
        parts.files.push(file);
    }
    for _ in 0..numbers.next() {
        let id = numbers.peer().unwrap();
        let channel = match numbers.next() {
            0 => None,
            kind => Some(Channel {
                kind: match kind {
                    1 => ChannelKind::Group,
                    2 => ChannelKind::Broadcast { has_profiles: false },
                    _ => ChannelKind::Broadcast { has_profiles: true },
                },
                is_monoforum: numbers.flag(),
            }),
        };
        parts.peers.push(Peer { id, channel });
    }
    Message { peer_id, namespace, timestamp, incoming, forward, author, attributes: &[], media: &[], peers: &[] }
}

fn media(parts: &Parts) -> Vec<Media<'_>> {
    parts
        .media
        .iter()
        .zip(&parts.files)
        .map(|(&(kind, is_mention), attributes)| match kind {
            0 => Media::Story { is_mention },
            1 => Media::File { attributes },
            2 => Media::Action,
            3 => Media::ExpiredContent,
            _ => Media::Other,
        })
        .collect()
}

fn edit_media(numbers: &mut Numbers) -> Option<EditMedia> {
    Some(match numbers.next() {
        0 => EditMedia::File {
            static_sticker: numbers.flag(),
            animated_sticker: numbers.flag(),
            instant_video: numbers.flag(),
        },
        1 => EditMedia::Contact,
        2 => EditMedia::Action,
        3 => EditMedia::Map,
        4 => EditMedia::Dice,
        5 => EditMedia::Poll,
        6 => EditMedia::Story,
        7 => EditMedia::Todo,
        8 => EditMedia::Other,
        _ => return None,
    })
}

/// The answers of the edit rules about `message`, read from the end of a case.
fn edit(numbers: &mut Numbers, message: &Message, account: PeerId) -> String {
    let (unsent, failed, first_media) = (numbers.flag(), numbers.flag(), edit_media(numbers));
    let secret_chat = numbers.flag();
    let rights = ChannelRights {
        send_text: numbers.flag(),
        edit_all_messages: numbers.flag(),
        pin_messages: numbers.flag(),
        delete_all_messages: false,
        send_something: false,
    };
    let attributes: Vec<_> = (0..numbers.next())
        .map(|_| match numbers.next() {
            0 => EditAttribute::InlineBot,
            1 => EditAttribute::Autoremove { timeout: numbers.next() as i32 },
            2 => EditAttribute::SuggestedPost { has_state: numbers.flag() },
            _ => EditAttribute::Other,
        })
        .collect();
    let facts = EditFacts { unsent, failed, first_media, secret_chat, rights, attributes: &attributes };
    let request = EditRequest {
        media: edit_media(numbers),
        is_animated_emoji: numbers.flag(),
        account,
        timestamp: numbers.next() as i32,
        interval: numbers.next() as i32,
        ignore_poll: numbers.flag(),
    };
    let is_channel = message.peers.iter().any(|peer| peer.id == message.peer_id && peer.channel.is_some());
    let permitted = permissions(numbers, message, facts, &request);
    format!(
        "{}{}{}{permitted}",
        u8::from(can_edit_message(message, &facts, &request)),
        u8::from(request.media.is_some_and(|media| has_fixed_content(media, request.is_animated_emoji))),
        u8::from(is_channel && !secret_chat && can_manage_own_channel_post(message, &facts)),
    )
}

/// The answers of the permission rules, read from the end of a case.
fn permissions(numbers: &mut Numbers, message: &Message, mut edit: EditFacts, request: &EditRequest) -> String {
    edit.rights.delete_all_messages = numbers.flag();
    edit.rights.send_something = numbers.flag();
    let (message_id, sending, copy_protected) = (numbers.next() as i32, numbers.flag(), numbers.flag());
    // The type of the chat's peer: a channel or a secret chat of the case wins over `kind`.
    let (kind, is_user, flag, enabled) = (numbers.next(), numbers.flag(), numbers.flag(), numbers.flag());
    let cached_user_protects = numbers.flag();
    let (regular, can_send, channel_or_group) = (numbers.flag(), numbers.flag(), numbers.flag());
    let channel = message.peers.iter().any(|peer| peer.id == message.peer_id && peer.channel.is_some());
    let channel = channel && !edit.secret_chat;
    let present = channel || edit.secret_chat || kind != 0;
    let user = kind == 1 && !channel && !edit.secret_chat;
    let chat_peer = ChatPeer {
        user,
        is_user: user && is_user,
        flag_protects: flag && !edit.secret_chat && (channel || kind == 2),
        protection_enabled: present && enabled,
    };
    let main_peer = (present && (!edit.secret_chat || regular)).then_some(MainPeer {
        can_send,
        channel_sends_something: channel && edit.rights.send_something,
        channel_or_group,
    });
    let chat_peer_is_bot = numbers.flag();
    let (forwarding_disabled, expired_story, consumable_content) = (numbers.flag(), numbers.flag(), numbers.flag());
    let timeout = |value: i64| (value != -2).then_some(value as i32);
    let (autoclear_timeout, autoremove_timeout) = (timeout(numbers.next()), timeout(numbers.next()));
    let (is_ad, extended_media_is_action, screenshot_note) = (numbers.flag(), numbers.flag(), numbers.flag());
    // The note about a screenshot is a media of the message: the first one when there is no other.
    if screenshot_note && edit.first_media.is_none() {
        edit.first_media = Some(EditMedia::Action);
    }
    let (any_media, any_media_is_emoji) = (edit_media(numbers), numbers.flag());
    // `isEmojiAnimatedSticker` is a property of a file.
    let any_media_is_emoji = any_media_is_emoji && matches!(any_media, Some(EditMedia::File { .. }));
    let mode = numbers.next();
    let contents = ChatContents {
        kind: match numbers.next() {
            0 => ContentsKind::WelcomeMessages,
            1 => ContentsKind::SearchHashtag,
            2 => ContentsKind::AiAssistant,
            _ => ContentsKind::Other,
        },
        can_forward_messages: numbers.flag(),
        allows_replies: numbers.flag(),
    };
    let threads =
        [ThreadKind::Replies, ThreadKind::Comments, ThreadKind::Topic, ThreadKind::SavedMessages, ThreadKind::Saved];
    let thread = threads[numbers.next() as usize];
    let mode = match mode {
        0 => Mode::History,
        1 => Mode::Scheduled,
        2 => Mode::Pinned,
        3 => Mode::Preview,
        4 => Mode::Thread(thread),
        5 => Mode::Custom(contents),
        _ => Mode::CustomLink,
    };
    let (is_thread_head, peer_id) = (numbers.flag(), numbers.peer().unwrap());
    let thread_id = Some(numbers.next()).filter(|&id| id >= 0);
    let facts = PermissionFacts {
        edit,
        message_id,
        sending,
        copy_protected,
        chat_peer,
        cached_user_protects,
        main_peer,
        chat_peer_is_bot,
        forwarding_disabled,
        expired_story,
        consumable_content,
        autoclear_timeout,
        autoremove_timeout,
        is_ad,
        extended_media_is_action,
        screenshot_note,
        any_media,
        any_media_is_emoji,
    };
    let account = request.account;
    [
        can_delete_message(message, &facts, account, is_thread_head, mode),
        can_forward_message(message, &facts, mode),
        can_reply_message(message, &facts, peer_id, thread_id, mode),
        can_edit_in_chat(message, &facts, mode, request),
        can_fact_check(&facts),
        can_report_message(message, &facts, account),
        is_copy_protected(&facts),
    ]
    .iter()
    .map(|&yes| if yes { '1' } else { '0' })
    .collect()
}

/// The answers about one case, as `compare.py` prints them for Swift.
pub fn answer(line: &str) -> String {
    let mut numbers = Numbers(line.split_ascii_whitespace());
    let account = numbers.peer().unwrap();
    let replies = numbers.peer().unwrap();
    let rule = BubbleRunRule { window: numbers.next() as i32, joins_round_videos: numbers.flag() };
    let (mut first, mut second) = (Parts::default(), Parts::default());
    let upper = read(&mut numbers, &mut first);
    let lower = read(&mut numbers, &mut second);
    let (upper_media, lower_media) = (media(&first), media(&second));
    let upper = Message { attributes: &first.attributes, media: &upper_media, peers: &first.peers, ..upper };
    let lower = Message { attributes: &second.attributes, media: &lower_media, peers: &second.peers, ..lower };
    let merged: String = [
        should_merge_bubbles(&upper, &lower, account, replies, rule),
        is_same_list_author(&upper, &lower, Some(account)),
        is_same_list_author(&upper, &lower, None),
    ]
    .iter()
    .map(|&yes| if yes { '1' } else { '0' })
    .collect();
    merged + &edit(&mut numbers, &upper, account)
}
