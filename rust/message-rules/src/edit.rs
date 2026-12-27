use crate::{ChannelKind, Message, PeerId};

const LOCAL: i32 = 1;
const SCHEDULED: [i32; 2] = [3, 4];

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum EditMedia {
    File { static_sticker: bool, animated_sticker: bool, instant_video: bool },
    Contact,
    Action,
    Map,
    Dice,
    Poll,
    Story,
    Todo,
    Other,
}

#[derive(Clone, Copy, Debug)]
pub enum EditAttribute {
    InlineBot,
    Autoremove { timeout: i32 },
    SuggestedPost { has_state: bool },
    Other,
}

#[derive(Clone, Copy, Debug, Default)]
pub struct ChannelRights {
    pub send_text: bool,
    pub edit_all_messages: bool,
    pub pin_messages: bool,
    pub delete_all_messages: bool,
    pub send_something: bool,
}

#[derive(Clone, Copy, Debug)]
pub struct EditFacts<'a> {
    pub unsent: bool,
    pub failed: bool,
    pub first_media: Option<EditMedia>,
    pub secret_chat: bool,
    pub rights: ChannelRights,
    pub attributes: &'a [EditAttribute],
}

pub fn can_manage_own_channel_post(message: &Message, facts: &EditFacts) -> bool {
    facts.rights.send_text && !message.incoming && facts.first_media != Some(EditMedia::Action)
}

pub fn has_fixed_content(media: EditMedia, is_animated_emoji: bool) -> bool {
    match media {
        EditMedia::File { static_sticker, animated_sticker, instant_video } => {
            static_sticker || (animated_sticker && !is_animated_emoji) || instant_video
        }
        EditMedia::Contact | EditMedia::Action | EditMedia::Map | EditMedia::Dice => true,
        EditMedia::Poll | EditMedia::Story | EditMedia::Todo | EditMedia::Other => false,
    }
}

#[derive(Clone, Copy, Debug)]
pub struct EditRequest {
    pub media: Option<EditMedia>,
    pub is_animated_emoji: bool,
    pub account: PeerId,
    pub timestamp: i32,
    pub interval: i32,
    pub ignore_poll: bool,
}

pub fn can_edit_message(message: &Message, facts: &EditFacts, request: &EditRequest) -> bool {
    if message.forward.is_some() || facts.unsent || facts.failed || message.namespace == LOCAL {
        return false;
    }
    if facts.first_media == Some(EditMedia::Story) || facts.secret_chat {
        return false;
    }
    if let Some(media) = request.media
        && (has_fixed_content(media, request.is_animated_emoji) || (media == EditMedia::Poll && !request.ignore_poll))
    {
        return false;
    }
    let refused = facts.attributes.iter().any(|attribute| match *attribute {
        EditAttribute::InlineBot => true,
        EditAttribute::Autoremove { timeout } => timeout <= 60,
        _ => false,
    });
    if refused {
        return false;
    }

    let mut in_time = i64::from(message.timestamp) + i64::from(request.interval) > i64::from(request.timestamp);
    let suggested = facts.attributes.iter().find_map(|attribute| match *attribute {
        EditAttribute::SuggestedPost { has_state } => Some(has_state),
        _ => None,
    });
    if facts.first_media == Some(EditMedia::Todo) || suggested == Some(false) {
        in_time = true;
    }

    let channel = message.channel().map(|(_, channel)| channel);
    let rights = facts.rights;
    match channel.map(|channel| channel.kind) {
        Some(ChannelKind::Broadcast { .. }) => {
            if SCHEDULED.contains(&message.namespace) {
                return rights.send_text || rights.edit_all_messages;
            }
            return (in_time || rights.pin_messages)
                && (rights.edit_all_messages || can_manage_own_channel_post(message, facts));
        }
        Some(ChannelKind::Group) if !message.incoming => return rights.pin_messages || in_time,
        _ => {}
    }
    if message.peer_id == request.account {
        return true;
    }
    !message.effectively_incoming(request.account, channel) && in_time
}
