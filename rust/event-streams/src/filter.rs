use crate::Kind;
use telegram_characters::{cluster_end, is_same};

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct Peer {
    pub namespace: i32,
    pub id: i64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct Message {
    pub peer: Peer,
    pub namespace: i32,
    pub id: i32,
}

#[derive(Clone, Copy, Debug)]
pub struct Event<'a> {
    pub kind: Kind,
    pub peer: Option<Peer>,
    pub message: Option<Message>,
    pub is_incoming: bool,
    pub is_mention: bool,
    pub is_reply: bool,
    pub has_media: bool,
    pub chat_kind: Option<&'a str>,
    pub text: Option<&'a str>,
    pub folder: Option<&'a str>,
    pub call_scope: Option<&'a str>,
}

impl Event<'_> {
    pub fn new(kind: Kind) -> Self {
        Event {
            kind,
            peer: None,
            message: None,
            is_incoming: true,
            is_mention: false,
            is_reply: false,
            has_media: false,
            chat_kind: None,
            text: None,
            folder: None,
            call_scope: None,
        }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Selection {
    #[default]
    All,
    Incoming,
    Outgoing,
    Mentions,
    Replies,
    Media,
    Text,
    Private,
    Groups,
    Channels,
    Bots,
    Unknown,
}

impl Selection {
    pub fn named(name: &str) -> Selection {
        match name {
            "all" => Selection::All,
            "incoming" => Selection::Incoming,
            "outgoing" => Selection::Outgoing,
            "mentions" => Selection::Mentions,
            "replies" => Selection::Replies,
            "media" => Selection::Media,
            "text" => Selection::Text,
            "private" => Selection::Private,
            "groups" => Selection::Groups,
            "channels" => Selection::Channels,
            "bots" => Selection::Bots,
            _ => Selection::Unknown,
        }
    }

    fn accepts(self, event: &Event) -> bool {
        match self {
            Selection::All => true,
            Selection::Incoming => event.is_incoming,
            Selection::Outgoing => !event.is_incoming,
            Selection::Mentions => event.is_mention,
            Selection::Replies => event.is_reply,
            Selection::Media => event.has_media,
            Selection::Text => event.text.is_some_and(|text| !text.is_empty()),
            Selection::Private => event.chat_kind == Some("user"),
            Selection::Groups => event.chat_kind == Some("group"),
            Selection::Channels => event.chat_kind == Some("channel"),
            Selection::Bots => event.chat_kind == Some("bot"),
            Selection::Unknown => false,
        }
    }
}

#[derive(Clone, Debug, Default)]
pub struct Filter {
    pub selection: Selection,
    pub peer: Option<Peer>,
    pub message: Option<Message>,
    pub incoming_only: bool,
    pub has_media: Option<bool>,
    pub query: String,
    pub min_length: usize,
    pub folder: Option<String>,
    pub call_scope: Option<String>,
}

impl Filter {
    pub fn with_query(mut self, query: &str) -> Filter {
        self.query = query.trim_matches(|sign: char| sign.is_whitespace() || sign == '\u{200b}').to_string();
        self
    }

    pub fn matches(&self, event: &Event, contains: impl Fn(&str, &str) -> bool) -> bool {
        if self.peer.is_some() && self.peer != event.peer || self.message.is_some() && self.message != event.message {
            return false;
        }
        match event.kind {
            Kind::NewMessage => {
                let text = event.text.unwrap_or_default();
                self.selection.accepts(event)
                    && (!self.incoming_only || event.is_incoming)
                    && self.has_media.is_none_or(|wanted| wanted == event.has_media)
                    && (self.query.is_empty() || event.text.is_some_and(|text| contains(text, &self.query)))
                    && has_characters(text, self.min_length)
            }
            Kind::ChatListChange => match (&self.folder, event.folder) {
                (Some(wanted), Some(folder)) => is_same(wanted, folder),
                _ => true,
            },
            Kind::Call => match &self.call_scope {
                Some(wanted) if wanted != "all" => event.call_scope.is_some_and(|scope| is_same(wanted, scope)),
                _ => true,
            },
            _ => true,
        }
    }
}

fn has_characters(text: &str, count: usize) -> bool {
    let Some(prefix) = text.as_bytes().get(..count) else { return false };
    if prefix.is_ascii() && !prefix.contains(&b'\r') {
        return true;
    }
    let mut end = 0;
    (0..count).all(|_| {
        let start = end;
        if start < text.len() {
            end = cluster_end(text, start);
        }
        end > start
    })
}
