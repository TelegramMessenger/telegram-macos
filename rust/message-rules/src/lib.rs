//! Rules about messages of the app, over the plain facts that the Swift rules read.

mod bubble;
mod edit;
mod permissions;

pub use bubble::{BubbleRunRule, is_same_list_author, should_merge_bubbles};
pub use edit::{
    ChannelRights, EditAttribute, EditFacts, EditMedia, EditRequest, can_edit_message, can_manage_own_channel_post,
    has_fixed_content,
};
pub use permissions::{
    ChatContents, ChatPeer, ContentsKind, MainPeer, Mode, PermissionFacts, ThreadKind, can_delete, can_delete_message,
    can_edit_in_chat, can_fact_check, can_forward_message, can_reply_message, can_report_message, is_copy_protected,
};

/// `Namespaces.Peer.CloudChannel`.
pub const CLOUD_CHANNEL: i32 = 2;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct PeerId {
    pub namespace: i32,
    pub id: i64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ChannelKind {
    /// `has_profiles`: the flag `messagesShouldHaveProfiles`.
    Broadcast {
        has_profiles: bool,
    },
    Group,
}

#[derive(Clone, Copy, Debug)]
pub struct Channel {
    pub kind: ChannelKind,
    pub is_monoforum: bool,
}

/// A peer of `Message.peers`; `channel` is set when it is a `TelegramChannel`.
#[derive(Clone, Copy, Debug)]
pub struct Peer {
    pub id: PeerId,
    pub channel: Option<Channel>,
}

#[derive(Clone, Copy, Debug)]
pub struct ForwardInfo<'a> {
    pub author: Option<PeerId>,
    pub author_signature: Option<&'a str>,
    pub date: i32,
    pub is_imported: bool,
}

/// The attributes the rules read, in the order of `Message.attributes`.
#[derive(Clone, Copy, Debug)]
pub enum Attribute<'a> {
    SourceReference(PeerId),
    SourceAuthor { original_author: Option<PeerId>, original_author_name: Option<&'a str>, original_outgoing: bool },
    AuthorSignature(&'a str),
    PaidStars,
    ReplyMarkup { inline: bool, has_rows: bool },
    Other,
}

#[derive(Clone, Copy, Debug)]
pub enum FileAttribute {
    Sticker,
    Video { instant_round: bool },
    Other,
}

#[derive(Clone, Copy, Debug)]
pub enum Media<'a> {
    Story { is_mention: bool },
    File { attributes: &'a [FileAttribute] },
    Action,
    ExpiredContent,
    Other,
}

#[derive(Clone, Copy, Debug)]
pub struct Message<'a> {
    pub peer_id: PeerId,
    pub namespace: i32,
    pub timestamp: i32,
    /// The flag `Incoming`.
    pub incoming: bool,
    pub forward: Option<ForwardInfo<'a>>,
    pub author: Option<PeerId>,
    pub attributes: &'a [Attribute<'a>],
    pub media: &'a [Media<'a>],
    pub peers: &'a [Peer],
}

/// The first `SourceAuthorInfoMessageAttribute`.
#[derive(Clone, Copy)]
pub(crate) struct SourceAuthor<'a> {
    pub original_author: Option<PeerId>,
    pub name: Option<&'a str>,
    pub original_outgoing: bool,
}

impl<'a> Message<'a> {
    pub(crate) fn peer(&self, id: PeerId) -> Option<&'a Peer> {
        self.peers.iter().find(|peer| peer.id == id)
    }

    /// `peers[peerId] as? TelegramChannel`, with the id of the peer.
    pub(crate) fn channel(&self) -> Option<(PeerId, Channel)> {
        let peer = self.peer(self.peer_id)?;
        Some((peer.id, peer.channel?))
    }

    pub(crate) fn source_author(&self) -> Option<SourceAuthor<'a>> {
        self.attributes.iter().find_map(|attribute| match *attribute {
            Attribute::SourceAuthor { original_author, original_author_name, original_outgoing } => {
                Some(SourceAuthor { original_author, name: original_author_name, original_outgoing })
            }
            _ => None,
        })
    }

    pub(crate) fn author_signature(&self) -> Option<&'a str> {
        self.attributes.iter().find_map(|attribute| match *attribute {
            Attribute::AuthorSignature(signature) => Some(signature),
            _ => None,
        })
    }

    /// `Message.effectivelyIncoming` of the engine; `BubbleMerge.swift` carries the same rule.
    pub(crate) fn effectively_incoming(&self, account: PeerId, channel: Option<Channel>) -> bool {
        let forward_author = self.forward.and_then(|forward| forward.author);
        if self.peer_id == account {
            match self.source_author() {
                Some(source) if source.original_outgoing || source.original_author == Some(account) => return false,
                None if forward_author == Some(account) => return false,
                _ => return self.forward.is_some(),
            }
        }
        let is_broadcast = matches!(channel, Some(Channel { kind: ChannelKind::Broadcast { .. }, .. }));
        if self.author == Some(account) {
            return is_broadcast;
        }
        self.incoming || is_broadcast
    }
}
