use crate::Style;
use std::ops::Range;

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Part {
    Paragraph,
    Run { end: u32, flags: u8, emoji: bool, link: bool },
    Code { end: u32 },
    Quote { collapsed: bool },
    EndQuote,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Kind {
    Style(Style),
    Emoji(u32),
    Link(u32),
    Pre(u32),
    Quote(bool),
}

#[derive(Debug, Eq, PartialEq)]
pub struct Attribute {
    pub range: Range<u32>,
    pub kind: Kind,
}

#[derive(Default, Debug, Eq, PartialEq)]
pub struct Message {
    pub text: String,
    pub attributes: Vec<Attribute>,
}

fn utf16_len(text: &str) -> u32 {
    text.bytes().map(|b| u32::from(b & 0xc0 != 0x80) + u32::from(b >= 0xf0)).sum()
}

impl Message {
    fn block(&mut self, range: Range<u32>, kind: Kind) -> Option<()> {
        if !range.is_empty() {
            self.attributes.try_reserve(1).ok()?;
            self.attributes.push(Attribute { range, kind });
        }
        Some(())
    }

    fn run(&mut self, range: Range<u32>, flags: u8, emoji: Option<u32>, link: Option<u32>) -> Option<()> {
        use Style::*;
        const ORDER: [Style; 6] = [Bold, Italic, InlineCode, Strikethrough, Underline, Spoiler];

        if flags >= 1 << ORDER.len() {
            return None;
        }
        if range.is_empty() || (flags == 0 && emoji.is_none() && link.is_none()) {
            return Some(());
        }
        let count = flags.count_ones() as usize + usize::from(emoji.is_some()) + usize::from(link.is_some());
        self.attributes.try_reserve(count).ok()?;
        let mut add = |kind| self.attributes.push(Attribute { range: range.clone(), kind });
        if let Some(i) = emoji {
            add(Kind::Emoji(i));
        }
        for style in ORDER {
            if flags & (1 << style as u8) != 0 {
                add(Kind::Style(style));
            }
        }
        if let Some(i) = link {
            add(Kind::Link(i));
        }
        Some(())
    }
}

pub fn compose(bytes: &[u8], parts: &[Part]) -> Option<Message> {
    let capacity = bytes.len().checked_add(parts.len())?;
    u32::try_from(capacity).ok()?;
    let input = str::from_utf8(bytes).ok()?;
    let ascii = input.is_ascii();
    let mut message = Message::default();
    message.text.try_reserve_exact(capacity).ok()?;
    let mut quotes = Vec::new();
    let (mut cursor, mut units) = (0, 0u32);
    let (mut emojis, mut links, mut languages) = (0, 0, 0);
    let mut copied = 0;
    let mut first = true;
    let mut paragraph = false;
    for &part in parts {
        if matches!(part, Part::Paragraph | Part::Code { .. } | Part::Quote { .. }) {
            if !first {
                message.text.push_str(&input[copied..cursor]);
                copied = cursor;
                message.text.push('\n');
                units += 1;
            }
            first = false;
            paragraph = matches!(part, Part::Paragraph);
        }
        let end = match part {
            Part::Paragraph => continue,
            Part::Quote { collapsed } => {
                quotes.try_reserve(1).ok()?;
                quotes.push((units, collapsed));
                first = true;
                continue;
            }
            Part::EndQuote => {
                let (start, collapsed) = quotes.pop()?;
                first = false;
                paragraph = false;
                message.block(start..units, Kind::Quote(collapsed))?;
                continue;
            }
            Part::Run { .. } if !paragraph => return None,
            Part::Run { end, .. } | Part::Code { end } => end as usize,
        };
        let text = input.get(cursor..end)?;
        cursor = end;
        let start = units;
        units += if ascii { text.len() as u32 } else { utf16_len(text) };
        if let Part::Run { flags, emoji, link, .. } = part {
            message.run(start..units, flags, emoji.then_some(emojis), link.then_some(links))?;
            emojis += u32::from(emoji);
            links += u32::from(link);
        } else {
            message.block(start..units, Kind::Pre(languages))?;
            languages += 1;
        }
    }
    if cursor != input.len() || !quotes.is_empty() {
        return None;
    }
    message.text.push_str(&input[copied..]);
    Some(message)
}
