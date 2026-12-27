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
    [
        should_merge_bubbles(&upper, &lower, account, replies, rule),
        is_same_list_author(&upper, &lower, Some(account)),
        is_same_list_author(&upper, &lower, None),
    ]
    .iter()
    .map(|&yes| if yes { '1' } else { '0' })
    .collect()
}
