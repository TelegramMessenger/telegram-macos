use crate::{
    CLOUD_CHANNEL, ChannelKind, EditFacts, EditMedia, EditRequest, Message, PeerId, can_edit_message,
    can_manage_own_channel_post, has_fixed_content,
};

const CLOUD_USER: i32 = 0;
const SECRET_CHAT: i32 = 3;
const LOCAL: i32 = 1;
const SCHEDULED: [i32; 2] = [3, 4];
const EPHEMERAL_LOCAL: i32 = 7;
const WELCOME_CLOUD: i32 = 9;
const VIEW_ONCE: i32 = i32::MAX;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ContentsKind {
    WelcomeMessages,
    SearchHashtag,
    AiAssistant,
    Other,
}

#[derive(Clone, Copy, Debug)]
pub struct ChatContents {
    pub kind: ContentsKind,
    pub can_forward_messages: bool,
    pub allows_replies: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ThreadKind {
    Replies,
    Comments,
    Topic,
    SavedMessages,
    Saved,
}

#[derive(Clone, Copy, Debug)]
pub enum Mode {
    History,
    Scheduled,
    Pinned,
    Preview,
    Thread(ThreadKind),
    Custom(ChatContents),
    CustomLink,
}

impl Mode {
    fn contents(self) -> Option<ChatContents> {
        match self {
            Self::Custom(contents) => Some(contents),
            _ => None,
        }
    }
}

#[derive(Clone, Copy, Debug, Default)]
pub struct ChatPeer {
    pub user: bool,
    pub is_user: bool,
    pub flag_protects: bool,
    pub protection_enabled: bool,
}

#[derive(Clone, Copy, Debug)]
pub struct MainPeer {
    pub can_send: bool,
    pub channel_sends_something: bool,
    pub channel_or_group: bool,
}

#[derive(Clone, Copy, Debug)]
pub struct PermissionFacts<'a> {
    pub edit: EditFacts<'a>,
    pub message_id: i32,
    pub sending: bool,
    pub copy_protected: bool,
    pub chat_peer: ChatPeer,
    pub cached_user_protects: bool,
    pub main_peer: Option<MainPeer>,
    pub chat_peer_is_bot: bool,
    pub forwarding_disabled: bool,
    pub expired_story: bool,
    pub consumable_content: bool,
    pub autoclear_timeout: Option<i32>,
    pub autoremove_timeout: Option<i32>,
    pub is_ad: bool,
    pub extended_media_is_action: bool,
    pub screenshot_note: bool,
    pub any_media: Option<EditMedia>,
    pub any_media_is_emoji: bool,
}

pub fn is_copy_protected(facts: &PermissionFacts) -> bool {
    let peer = facts.chat_peer;
    facts.copy_protected
        || peer.flag_protects
        || peer.protection_enabled
        || (peer.user || facts.edit.secret_chat) && facts.cached_user_protects
}

pub fn can_delete(message: &Message, facts: &PermissionFacts, account: PeerId) -> bool {
    if message.namespace == EPHEMERAL_LOCAL {
        return true;
    }
    match message.peer_id.namespace {
        CLOUD_CHANNEL => {
            let channel = message.channel().filter(|_| !facts.edit.secret_chat).map(|(_, channel)| channel);
            if channel.is_some() && facts.edit.rights.delete_all_messages {
                return true;
            }
            if matches!(channel.map(|channel| channel.kind), Some(ChannelKind::Broadcast { .. })) {
                return can_manage_own_channel_post(message, &facts.edit);
            }
            !message.effectively_incoming(account, channel)
        }
        CLOUD_USER | SECRET_CHAT => !facts.screenshot_note,
        _ => true,
    }
}

pub fn can_delete_message(
    message: &Message,
    facts: &PermissionFacts,
    account: PeerId,
    is_thread_head: bool,
    mode: Mode,
) -> bool {
    if let Some(contents) = mode.contents() {
        return contents.kind != ContentsKind::SearchHashtag;
    }
    if is_thread_head || facts.is_ad || matches!(mode, Mode::Thread(ThreadKind::Saved)) {
        return false;
    }
    can_delete(message, facts, account)
}

pub fn can_forward_message(message: &Message, facts: &PermissionFacts, mode: Mode) -> bool {
    if facts.forwarding_disabled || facts.edit.secret_chat {
        return false;
    }
    let sent = !facts.edit.failed && !facts.edit.unsent;
    if let Some(contents) = mode.contents() {
        if contents.can_forward_messages {
            return sent;
        }
        if contents.kind != ContentsKind::SearchHashtag {
            return false;
        }
    }
    let vanishes = facts.consumable_content
        && facts.autoclear_timeout.is_some_and(|timeout| timeout <= 60 || timeout == VIEW_ONCE);
    if facts.expired_story || vanishes || !sent || SCHEDULED.contains(&message.namespace) || facts.is_ad {
        return false;
    }
    if is_copy_protected(facts) || facts.extended_media_is_action {
        return false;
    }
    !(facts.chat_peer.user && facts.chat_peer.is_user && facts.autoremove_timeout.is_some_and(|timeout| timeout <= 60))
}

pub fn can_reply_message(
    message: &Message,
    facts: &PermissionFacts,
    peer_id: PeerId,
    thread_id: Option<i64>,
    mode: Mode,
) -> bool {
    let Some(main_peer) = facts.main_peer else { return false };
    if SCHEDULED.contains(&message.namespace) {
        return false;
    }
    let sent = !facts.edit.unsent && !facts.edit.failed;
    if let Some(contents) = mode.contents() {
        if contents.allows_replies {
            return sent;
        }
        if message.namespace == LOCAL {
            return false;
        }
    }
    if peer_id != message.peer_id || !sent || message.namespace == LOCAL && message.peer_id.namespace != SECRET_CHAT {
        return false;
    }
    match mode {
        Mode::History | Mode::Custom(_) => true,
        Mode::Thread(ThreadKind::Replies | ThreadKind::Comments | ThreadKind::Topic) => {
            thread_id.is_some_and(|thread| {
                i64::from(facts.message_id) != thread && (main_peer.channel_sends_something || main_peer.can_send)
            })
        }
        _ => false,
    }
}

pub fn can_edit_in_chat(message: &Message, facts: &PermissionFacts, mode: Mode, request: &EditRequest) -> bool {
    let sent = !facts.edit.unsent && !facts.edit.failed;
    match mode.contents().map(|contents| contents.kind) {
        Some(ContentsKind::SearchHashtag) => false,
        Some(ContentsKind::WelcomeMessages) => message.namespace == WELCOME_CLOUD && sent,
        Some(ContentsKind::AiAssistant) => {
            !message.incoming && message.author == Some(request.account) && facts.edit.first_media.is_none()
        }
        Some(ContentsKind::Other) => true,
        None => {
            let request = EditRequest {
                media: facts.any_media,
                is_animated_emoji: facts.any_media.is_some() && facts.any_media_is_emoji,
                ..*request
            };
            can_edit_message(message, &facts.edit, &request)
        }
    }
}

pub fn can_fact_check(facts: &PermissionFacts) -> bool {
    facts.any_media.is_none_or(|media| {
        !has_fixed_content(media, facts.any_media_is_emoji) && media != EditMedia::Poll && !facts.any_media_is_emoji
    })
}

pub fn can_report_message(message: &Message, facts: &PermissionFacts, account: PeerId) -> bool {
    if SCHEDULED.contains(&message.namespace) || facts.edit.failed || facts.sending || message.namespace == LOCAL {
        return false;
    }
    facts.main_peer.is_some_and(|peer| {
        message.author != Some(account) && message.incoming && (peer.channel_or_group || facts.chat_peer_is_bot)
    })
}
