#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Kind {
    NewMessage,
    Edit,
    Delete,
    Reaction,
    ReadState,
    Typing,
    ChatListChange,
    Call,
    StoryPosted,
}

impl Kind {
    pub const ALL: [Kind; 9] = [
        Kind::NewMessage,
        Kind::Edit,
        Kind::Delete,
        Kind::Reaction,
        Kind::ReadState,
        Kind::Typing,
        Kind::ChatListChange,
        Kind::Call,
        Kind::StoryPosted,
    ];

    pub fn source_name(self) -> &'static str {
        match self {
            Kind::NewMessage => "telegram.events.onNewMessage",
            Kind::Edit => "telegram.events.onEdit",
            Kind::Delete => "telegram.events.onDelete",
            Kind::Reaction => "telegram.events.onReaction",
            Kind::ReadState => "telegram.events.onReadState",
            Kind::Typing => "telegram.events.onTyping",
            Kind::ChatListChange => "telegram.events.onChatListChange",
            Kind::Call => "telegram.events.onCall",
            Kind::StoryPosted => "telegram.events.onStoryPosted",
        }
    }

    pub fn from_source_name(name: &str) -> Option<Kind> {
        Kind::ALL.into_iter().find(|kind| kind.source_name() == name)
    }

    pub fn permission(self) -> &'static str {
        match self {
            Kind::NewMessage | Kind::Edit | Kind::Delete | Kind::Reaction => "messages.read",
            Kind::ReadState | Kind::Typing | Kind::ChatListChange => "chats.read",
            Kind::Call => "calls.read",
            Kind::StoryPosted => "stories.read",
        }
    }
}
