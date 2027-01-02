#![forbid(unsafe_code)]

mod ids;

pub use ids::{
    ChatCursor, DayDate, LinkTarget, MediaId, MessageCursor, MessageId, MessageLink, PeerId, chat_cursor, day_date,
    media_id, message_cursor, message_id, message_link, peer_id,
};
use ids::{canonical, is_word, trimmed};

#[derive(Clone, Debug, PartialEq)]
pub enum Value<'a> {
    Null,
    Bool(bool),
    Int(i64),
    Text(&'a str),
    List(Vec<Value<'a>>),
    Other,
}

macro_rules! kinds {
    ($($kind:ident)*) => {
        #[derive(Clone, Copy, Debug, PartialEq, Eq)]
        pub enum Kind {
            $($kind,)*
        }

        impl Kind {
            pub const ALL: &'static [Kind] = &[$(Kind::$kind,)*];
        }
    };
}

kinds!(String Bool Integer Count Offset Int32 Int64 PeerId MessageId MediaId ChatFolder StickerNamespace
    PackNamespace PackName StickerScope DayDate TzOffset Cursor MessageCursor ChatCursor MediaFilter SearchFilter
    SearchScope ChatFilter MemberFilter CallScope EmojiCategoryKind GiftFilter GiftSort ReactionKey MessageLink
    EventFilter CallEventScope TranslationTone WindowDirection StarsDirection StarsCount WriteText DraftText
    PollQuestion PollOptions ScheduleTimestamp MuteDuration AnalyticsMaxMessages TopWordsLimit ContextWindow
    ThreadDepth Strings Int64s PeerIds MessageIds NonemptyMessageIds);

#[derive(Clone, Copy, Debug)]
pub struct Parameter {
    pub kind: Kind,
    pub omittable: bool,
    pub nullable: bool,
}

const MEDIA: [&str; 13] = [
    "media",
    "photos",
    "videos",
    "files",
    "music",
    "links",
    "voice",
    "roundVideos",
    "voiceOrVideo",
    "gifs",
    "polls",
    "pinned",
    "liveLocations",
];
const MOST_ITEMS: usize = 200;

fn choice(kind: Kind, text: &str) -> Option<bool> {
    let allowed: &[&str] = match kind {
        Kind::ChatFolder => &["root", "archive"],
        Kind::StickerNamespace | Kind::PackNamespace => &["stickers", "masks", "emoji"],
        Kind::StickerScope => &["installed", "remote", "all"],
        Kind::MediaFilter => &MEDIA,
        Kind::SearchFilter => return Some(text == "all" || MEDIA.contains(&text)),
        Kind::SearchScope => &["everywhere", "channels", "groups", "private", "bots", "posts"],
        Kind::ChatFilter => &[
            "all",
            "archived",
            "unread",
            "muted",
            "unmuted",
            "bots",
            "users",
            "contacts",
            "nonContacts",
            "groups",
            "channels",
            "folder",
        ],
        Kind::MemberFilter => &["recent", "admins", "contacts", "bots", "restricted", "banned"],
        Kind::CallScope => &["all", "missed"],
        Kind::EmojiCategoryKind => &["emoji", "status", "avatar", "stickers"],
        Kind::GiftFilter => &["all", "unlimited", "limited", "unique", "displayed", "hidden"],
        Kind::GiftSort => &["date", "value"],
        Kind::EventFilter => &[
            "all", "incoming", "outgoing", "mentions", "replies", "media", "text", "private", "groups", "channels",
            "bots",
        ],
        Kind::CallEventScope => &["all", "incoming", "missed", "group"],
        Kind::TranslationTone => &["neutral", "formal", "casual"],
        Kind::WindowDirection => &["around", "earlier", "later"],
        Kind::StarsDirection => &["all", "incoming", "outgoing"],
        _ => return None,
    };
    Some(allowed.contains(&text))
}

fn range(kind: Kind) -> Option<std::ops::RangeInclusive<i64>> {
    Some(match kind {
        Kind::Count => 1..=200,
        Kind::StarsCount | Kind::TopWordsLimit => 1..=50,
        Kind::Offset => 0..=100_000,
        Kind::TzOffset => -43_200..=50_400,
        Kind::AnalyticsMaxMessages => 1..=5_000,
        Kind::ContextWindow => 0..=50,
        Kind::ThreadDepth => 1..=8,
        _ => return None,
    })
}

fn plain(text: &str, most: usize) -> bool {
    text.len() <= most && !text.contains('\0')
}

fn said(text: &str, most: usize) -> bool {
    plain(text, most) && !trimmed(text).is_empty()
}

fn reaction(text: &str) -> bool {
    if text.is_empty() || !plain(text, 64) {
        return false;
    }
    if text == "stars" {
        return true;
    }
    if let Some(raw) = text.strip_prefix("custom:").filter(|_| ids::ends_cluster(text, 7)) {
        return raw.len() <= 20 && canonical::<i64>(raw).is_some();
    }
    !trimmed(text).is_empty()
}

fn each(values: &[Value], kind: Kind) -> bool {
    values.len() <= MOST_ITEMS && values.iter().all(|value| valid(value, kind))
}

pub fn valid(value: &Value, kind: Kind) -> bool {
    if let Some(range) = range(kind) {
        return matches!(value, Value::Int(number) if range.contains(number));
    }
    match value {
        Value::Bool(_) => kind == Kind::Bool,
        Value::Int(number) => match kind {
            Kind::Integer => true,
            Kind::Int32 => i32::try_from(*number).is_ok(),
            Kind::ScheduleTimestamp => i32::try_from(*number).is_ok() && *number > 0,
            Kind::MuteDuration => *number == 0 || (60..=31_536_000).contains(number),
            _ => false,
        },
        Value::Text(text) => match choice(kind, text) {
            Some(known) => known,
            None => valid_text(text, kind),
        },
        Value::List(values) => match kind {
            Kind::PollOptions => {
                (2..=10).contains(&values.len())
                    && values.iter().all(|value| matches!(value, Value::Text(text) if said(text, 100)))
            }
            Kind::Strings => each(values, Kind::String),
            Kind::Int64s => each(values, Kind::Int64),
            Kind::PeerIds => each(values, Kind::PeerId),
            Kind::MessageIds => each(values, Kind::MessageId),
            Kind::NonemptyMessageIds => !values.is_empty() && each(values, Kind::MessageId),
            _ => false,
        },
        Value::Null | Value::Other => false,
    }
}

fn valid_text(text: &str, kind: Kind) -> bool {
    match kind {
        Kind::String => plain(text, 1024),
        Kind::WriteText => said(text, 4096),
        Kind::DraftText => plain(text, 4096),
        Kind::PollQuestion => said(text, 255),
        Kind::Cursor => (1..=128).contains(&text.len()) && text.bytes().all(|byte| byte.is_ascii_graphic()),
        Kind::MessageCursor => message_cursor(text).is_some(),
        Kind::ChatCursor => chat_cursor(text).is_some(),
        Kind::PackName => (1..=64).contains(&text.len()) && is_word(text),
        Kind::Int64 => text.len() <= 20 && canonical::<i64>(text).is_some(),
        Kind::PeerId => peer_id(text).is_some(),
        Kind::MessageId => message_id(text).is_some(),
        Kind::MediaId => media_id(text).is_some(),
        Kind::DayDate => day_date(text).is_some(),
        Kind::ReactionKey => reaction(text),
        Kind::MessageLink => message_link(text).is_some(),
        _ => false,
    }
}

pub fn check(parameters: &[Parameter], values: &[Value]) -> bool {
    values.len() <= parameters.len()
        && parameters.iter().enumerate().all(|(index, parameter)| match values.get(index) {
            None => parameter.omittable,
            Some(value) => (parameter.nullable && *value == Value::Null) || valid(value, parameter.kind),
        })
}

pub fn without_hidden<'a>(
    parameters: &[Parameter],
    values: &[Value<'a>],
    hidden: &dyn Fn(PeerId) -> bool,
) -> Option<Vec<Value<'a>>> {
    if !check(parameters, values) {
        return None;
    }
    let mut visible = values.to_vec();
    for (parameter, value) in parameters.iter().zip(&mut visible) {
        match value {
            Value::Text(text) => {
                let peer = match parameter.kind {
                    Kind::PeerId => peer_id(text),
                    Kind::MessageId => message_id(text).map(|message| message.peer),
                    Kind::MessageCursor => message_cursor(text).map(|cursor| cursor.message.peer),
                    Kind::ChatCursor => chat_cursor(text).map(|cursor| cursor.peer),
                    Kind::MessageLink => message_link(text).and_then(|link| match link.target {
                        LinkTarget::Channel(id) => Some(PeerId { namespace: 2, id }),
                        LinkTarget::Username(_) => None,
                    }),
                    _ => None,
                };
                if peer.is_some_and(hidden) {
                    return None;
                }
            }
            Value::List(items) => {
                let peer: fn(&str) -> Option<PeerId> = match parameter.kind {
                    Kind::PeerIds => peer_id,
                    Kind::MessageIds | Kind::NonemptyMessageIds => |text| message_id(text).map(|message| message.peer),
                    _ => continue,
                };
                items.retain(|item| matches!(item, Value::Text(text) if peer(text).is_some_and(|peer| !hidden(peer))));
                if items.is_empty() && parameter.kind == Kind::NonemptyMessageIds {
                    return None;
                }
            }
            _ => {}
        }
    }
    check(parameters, &visible).then_some(visible)
}
