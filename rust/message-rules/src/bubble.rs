//! `packages/ChatHistoryModel/Sources/ChatHistoryRules/BubbleMerge.swift`.
use crate::{Attribute, CLOUD_CHANNEL, Channel, ChannelKind, FileAttribute, Media, Message, PeerId};
use telegram_characters::is_same;

/// `Namespaces.Message.allEphemeral` and `allWelcomeMessages`.
const EPHEMERAL: [i32; 2] = [7, 8];
const WELCOME: [i32; 2] = [9, 10];

#[derive(Clone, Copy, Debug)]
pub struct BubbleRunRule {
    pub window: i32,
    pub joins_round_videos: bool,
}

impl BubbleRunRule {
    /// Ten minutes, round videos stand alone.
    pub const STANDARD: Self = Self { window: 10 * 60, joins_round_videos: false };
}

/// Swift compares strings by canonical equivalence.
fn same_text(left: Option<&str>, right: Option<&str>) -> bool {
    match (left, right) {
        (Some(left), Some(right)) => is_same(left, right),
        (None, None) => true,
        _ => false,
    }
}

fn breaks_merge(media: &Media, rule: BubbleRunRule) -> bool {
    match *media {
        Media::Story { is_mention } => is_mention,
        Media::File { attributes } => attributes
            .iter()
            .find_map(|attribute| match attribute {
                FileAttribute::Sticker => Some(false),
                FileAttribute::Video { instant_round: true } => Some(!rule.joins_round_videos),
                _ => None,
            })
            .unwrap_or(false),
        Media::Action | Media::ExpiredContent => true,
        Media::Other => false,
    }
}

#[derive(Default)]
struct Attributes<'a> {
    source_reference: Option<PeerId>,
    signature: Option<&'a str>,
    paid_stars: bool,
    inline_markup: Option<bool>,
}

impl<'a> Attributes<'a> {
    fn new(message: &Message<'a>, need_source_reference: bool) -> Self {
        let mut result = Self { signature: message.author_signature(), ..Self::default() };
        for attribute in message.attributes {
            match *attribute {
                Attribute::SourceReference(peer) if need_source_reference => {
                    result.source_reference.get_or_insert(peer);
                }
                Attribute::PaidStars => result.paid_stars = true,
                Attribute::ReplyMarkup { inline, has_rows } => {
                    result.inline_markup.get_or_insert(inline && has_rows);
                }
                _ => {}
            }
        }
        result
    }
}

fn resolved_author(message: &Message, raw: bool, source_reference: Option<PeerId>, replies: PeerId) -> Option<PeerId> {
    if raw {
        return message.author;
    }
    let mut author = message.author;
    if let Some(reference) = source_reference {
        author = if message.peer_id == replies {
            message.forward.and_then(|forward| forward.author).or(author)
        } else {
            message.peer(reference).map(|peer| peer.id)
        };
    }
    match message.source_author().and_then(|source| source.original_author) {
        Some(original) => message.peer(original).map(|peer| peer.id),
        None => author,
    }
}

fn anonymous_admin_signature(
    channel: Option<(PeerId, Channel)>,
    author: Option<PeerId>,
    signature: Option<&str>,
) -> Option<&str> {
    let (id, channel) = channel?;
    if channel.kind != ChannelKind::Group || author != Some(id) {
        return None;
    }
    signature.filter(|signature| !signature.is_empty())
}

/// `isSameListAuthor`.
pub fn is_same_list_author(upper: &Message, lower: &Message, account: Option<PeerId>) -> bool {
    let author = upper.author;
    if author != lower.author {
        return false;
    }
    let incoming = |message: &Message| match account {
        Some(account) => message.effectively_incoming(account, message.channel().map(|(_, channel)| channel)),
        None => message.incoming,
    };
    if incoming(upper) != incoming(lower) {
        return false;
    }
    let signature = |message: &Message<'_>| {
        if message.peer_id.namespace != CLOUD_CHANNEL {
            return None;
        }
        anonymous_admin_signature(message.channel(), author, message.author_signature()).map(str::to_owned)
    };
    same_text(signature(upper).as_deref(), signature(lower).as_deref())
}

/// `shouldMergeBubbles`. `replies` is `RepliesPeerIds.current`.
pub fn should_merge_bubbles(
    upper: &Message,
    lower: &Message,
    account: PeerId,
    replies: PeerId,
    rule: BubbleRunRule,
) -> bool {
    let peer_id = upper.peer_id;
    if peer_id != lower.peer_id {
        return false;
    }
    let upper_welcome = WELCOME.contains(&upper.namespace);
    let lower_welcome = WELCOME.contains(&lower.namespace);
    if (upper_welcome || EPHEMERAL.contains(&upper.namespace))
        != (lower_welcome || EPHEMERAL.contains(&lower.namespace))
    {
        return false;
    }

    let imported =
        |message: &Message| message.forward.filter(|forward| forward.is_imported).map(|forward| forward.date);
    let imported_dates = imported(upper).zip(imported(lower));
    let both_imported = imported_dates.is_some();
    if !(upper_welcome && lower_welcome) {
        let (first, second) = imported_dates.unwrap_or((upper.timestamp, lower.timestamp));
        if (i64::from(first) - i64::from(second)).abs() >= i64::from(rule.window) {
            return false;
        }
    }

    let is_channel = peer_id.namespace == CLOUD_CHANNEL;
    let upper_channel = if is_channel { upper.channel() } else { None };
    let lower_channel = if is_channel { lower.channel() } else { None };
    let raw = matches!(upper_channel, Some((_, Channel { kind: ChannelKind::Broadcast { has_profiles: true }, .. })));

    let upper_attributes = Attributes::new(upper, !raw);
    let upper_incoming = upper.effectively_incoming(account, upper_channel.map(|(_, channel)| channel));
    let lower_attributes = Attributes::new(lower, !raw);
    let lower_incoming = lower.effectively_incoming(account, lower_channel.map(|(_, channel)| channel));
    if !both_imported && upper_incoming != lower_incoming {
        return false;
    }

    let upper_author = resolved_author(upper, raw, upper_attributes.source_reference, replies);
    let lower_author = resolved_author(lower, raw, lower_attributes.source_reference, replies);

    let mut same_author = upper_author == lower_author && upper_incoming == lower_incoming;
    if same_author {
        same_author = match (upper.source_author(), lower.source_author()) {
            (Some(first), Some(second)) => {
                first.original_author == second.original_author && same_text(first.name, second.name)
            }
            (None, None) => true,
            _ => false,
        };
    }
    if same_author
        && is_channel
        && !same_text(
            anonymous_admin_signature(upper_channel, upper_author, upper_attributes.signature),
            anonymous_admin_signature(lower_channel, lower_author, lower_attributes.signature),
        )
    {
        same_author = false;
    }

    if let (true, Some(first), Some(second)) = (both_imported, upper.forward, lower.forward) {
        if first.author.is_some() == second.author.is_some()
            && first.author_signature.is_some() == second.author_signature.is_some()
        {
            if let (Some(one), Some(other)) = (first.author, second.author) {
                same_author = one == other;
            } else if let (Some(one), Some(other)) = (first.author_signature, second.author_signature) {
                same_author = is_same(one, other);
            }
        } else {
            same_author = false;
        }
    }

    if !same_author {
        return false;
    }
    let monoforum = upper_channel.is_some_and(|(_, channel)| channel.is_monoforum);
    if upper_attributes.paid_stars && lower_attributes.paid_stars && !monoforum {
        return false;
    }
    if let Some((id, Channel { kind: ChannelKind::Group, .. })) = upper_channel
        && upper_author == Some(id)
        && !upper_incoming
    {
        return false;
    }
    if upper_attributes.inline_markup == Some(true) {
        return false;
    }
    !upper.media.iter().chain(lower.media).any(|media| breaks_merge(media, rule))
}
