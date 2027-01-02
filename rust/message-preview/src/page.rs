use std::ops::Range;

pub enum Part<'a> {
    Text(&'a str),
    Emoji(i64, &'a str),
    Formula,
    Spoiler(&'a Part<'a>),
    Concat(&'a [Part<'a>]),
    Blocks(&'a [Part<'a>]),
    First(&'a [Part<'a>]),
    List { ordered: bool, items: &'a [Item<'a>] },
}

pub struct Item<'a> {
    pub number: Option<&'a str>,
    pub checked: Option<bool>,
    pub body: Part<'a>,
}

pub enum OwnedPart<'a> {
    Text(&'a str),
    Emoji(i64, &'a str),
    Formula,
    Spoiler(Box<OwnedPart<'a>>),
    Concat(Vec<OwnedPart<'a>>),
    Blocks(Vec<OwnedPart<'a>>),
    First(Vec<OwnedPart<'a>>),
    List { ordered: bool, items: Vec<OwnedItem<'a>> },
}

pub struct OwnedItem<'a> {
    pub number: Option<&'a str>,
    pub checked: Option<bool>,
    pub body: OwnedPart<'a>,
}

const CHECKED: &str = "\u{1f}tg-md-task:checked";
const UNCHECKED: &str = "\u{1f}tg-md-task:unchecked";

trait ListItem {
    type Part: Node;
    fn number(&self) -> Option<&str>;
    fn checked(&self) -> Option<bool>;
    fn body(&self) -> &Self::Part;
}

trait Node: Sized {
    type Item: ListItem<Part = Self>;
    fn view(&self) -> View<'_, Self>;
}

enum View<'a, N: Node> {
    Text(&'a str),
    Emoji(i64, &'a str),
    Formula,
    Spoiler(&'a N),
    Concat(&'a [N]),
    Blocks(&'a [N]),
    First(&'a [N]),
    List { ordered: bool, items: &'a [N::Item] },
}

impl<'a> ListItem for Item<'a> {
    type Part = Part<'a>;
    fn number(&self) -> Option<&str> {
        self.number
    }
    fn checked(&self) -> Option<bool> {
        self.checked
    }
    fn body(&self) -> &Self::Part {
        &self.body
    }
}

impl<'a> Node for Part<'a> {
    type Item = Item<'a>;
    fn view(&self) -> View<'_, Self> {
        match self {
            Part::Text(s) => View::Text(s),
            Part::Emoji(f, s) => View::Emoji(*f, s),
            Part::Formula => View::Formula,
            Part::Spoiler(p) => View::Spoiler(p),
            Part::Concat(ps) => View::Concat(ps),
            Part::Blocks(ps) => View::Blocks(ps),
            Part::First(ps) => View::First(ps),
            Part::List { ordered, items } => View::List { ordered: *ordered, items },
        }
    }
}

impl<'a> ListItem for OwnedItem<'a> {
    type Part = OwnedPart<'a>;
    fn number(&self) -> Option<&str> {
        self.number
    }
    fn checked(&self) -> Option<bool> {
        self.checked
    }
    fn body(&self) -> &Self::Part {
        &self.body
    }
}

impl<'a> Node for OwnedPart<'a> {
    type Item = OwnedItem<'a>;
    fn view(&self) -> View<'_, Self> {
        match self {
            OwnedPart::Text(s) => View::Text(s),
            OwnedPart::Emoji(f, s) => View::Emoji(*f, s),
            OwnedPart::Formula => View::Formula,
            OwnedPart::Spoiler(p) => View::Spoiler(p),
            OwnedPart::Concat(ps) => View::Concat(ps),
            OwnedPart::Blocks(ps) => View::Blocks(ps),
            OwnedPart::First(ps) => View::First(ps),
            OwnedPart::List { ordered, items } => View::List { ordered: *ordered, items },
        }
    }
}

fn explicit(number: Option<&str>) -> Option<&str> {
    number.filter(|n| !matches!(*n, "" | CHECKED | UNCHECKED))
}

fn write_prefix<I: ListItem>(item: &I, out: &mut Output, ordered: bool, has_explicit: bool, count: usize) {
    if count > 0 {
        out.append(", ");
    }
    let checked = item.checked().or(match item.number() {
        Some(CHECKED) => Some(true),
        Some(UNCHECKED) => Some(false),
        _ => None,
    });
    if let Some(done) = checked {
        out.append(if done { "☑ " } else { "☐ " });
    } else if !ordered {
        out.append("• ");
    } else {
        if !has_explicit {
            let mut n = count + 1;
            let mut buf = [0u8; 20];
            let mut pos = buf.len();
            while n > 0 {
                pos -= 1;
                buf[pos] = b'0' + (n % 10) as u8;
                n /= 10;
            }
            out.append(std::str::from_utf8(&buf[pos..]).unwrap());
        } else if let Some(number) = explicit(item.number()) {
            out.append(number);
        } else {
            return;
        }
        out.append(". ");
    }
}

#[derive(Debug, Eq, PartialEq)]
pub struct Emoji {
    pub range: Range<usize>,
    pub file: i64,
}

#[derive(Default, Debug, Eq, PartialEq)]
pub struct Preview {
    pub text: String,
    pub emoji: Vec<Emoji>,
}

enum Work<'a, N: Node> {
    Visit(&'a N),
    Join(&'a [N]),
    EndSpoiler,
    Next(&'a [N], usize),
    Alternative(&'a [N], Position, usize),
    Items(&'a [N::Item], bool, bool, usize),
    Rollback(Position, usize),
}

#[inline]
fn space(c: char) -> bool {
    if c.is_ascii() {
        return matches!(c as u8, 9..=13 | 32);
    }
    matches!(c as u32, 0x85 | 0xa0 | 0x1680 | 0x2000..=0x200b | 0x2028 | 0x2029 | 0x202f | 0x205f | 0x3000)
}

#[inline]
fn blank(c: char) -> bool {
    space(c) || matches!(c, '\u{200c}' | '\u{200d}' | '\u{2060}' | '\u{feff}')
}

#[derive(Clone, Copy)]
struct Position {
    bytes: usize,
    units: usize,
}

#[derive(Default)]
struct Output {
    text: String,
    units: usize,
    hidden: usize,
}

impl Output {
    fn position(&self) -> Position {
        Position { bytes: self.text.len(), units: self.units }
    }

    fn truncate(&mut self, to: Position) {
        self.text.truncate(to.bytes);
        self.units = to.units;
    }

    fn append(&mut self, s: &str) {
        if self.hidden == 0 {
            self.text.push_str(s);
            self.units += if s.is_ascii() { s.len() } else { s.encode_utf16().count() };
        } else {
            self.text.reserve(s.len().saturating_mul(3));
            if self.hidden == 1 {
                for u in s.encode_utf16() {
                    let masked = super::mask_unit(u);
                    if let Some(ch) = char::from_u32(u32::from(masked)) {
                        self.text.push(ch);
                    }
                    self.units += 1;
                }
            } else {
                for mut u in s.encode_utf16() {
                    for _ in 0..self.hidden {
                        u = super::mask_unit(u);
                    }
                    if let Some(ch) = char::from_u32(u32::from(u)) {
                        self.text.push(ch);
                    }
                    self.units += 1;
                }
            }
        }
    }
}

fn run_preview<N: Node>(blocks: &[N], conceal: bool, record: bool) -> Preview {
    use Work::*;
    if let [only] = blocks
        && let View::Text(s) = only.view()
    {
        let trimmed = s.trim_matches(space);
        if trimmed.chars().all(blank) {
            return Preview::default();
        }
        return Preview { text: trimmed.to_owned(), emoji: Vec::new() };
    }
    let mut out = Output::default();
    let mut emoji = Vec::new();
    let mut stack = Vec::new();
    let mut total = 0;
    for block in blocks {
        let before = out.position();
        if before.units > 0 {
            out.append(" ");
        }
        let start = out.position();
        let first = emoji.len();
        let mut accepted_end = 0;
        stack.push(Visit(block));
        while let Some(work) = stack.pop() {
            let at = out.position();
            match work {
                Visit(node) => match node.view() {
                    View::Text(s) => out.append(s),
                    View::Formula => out.append("𝑓𝑥"),
                    View::Emoji(file, s) => {
                        out.append(s);
                        if record && out.hidden == 0 && at.units < out.units {
                            emoji.push(Emoji { range: at.units..out.units, file });
                        }
                    }
                    View::Spoiler(inner) => {
                        if conceal {
                            out.hidden += 1;
                            stack.push(EndSpoiler);
                        }
                        stack.push(Visit(inner));
                    }
                    View::Concat(mut parts) => {
                        while let Some((first_part, tail)) = parts.split_first() {
                            if let View::Text(s) = first_part.view() {
                                out.append(s);
                                parts = tail;
                            } else {
                                break;
                            }
                        }
                        let Some((head, tail)) = parts.split_first() else { continue };
                        if !tail.is_empty() {
                            stack.push(Join(tail));
                        }
                        stack.push(Visit(head));
                    }
                    View::Blocks(parts) => stack.push(Next(parts, at.units)),
                    View::First(parts) => stack.push(Alternative(parts, at, emoji.len())),
                    View::List { ordered, items } => {
                        let has_explicit = ordered && items.iter().any(|i| explicit(i.number()).is_some());
                        stack.push(Items(items, ordered, has_explicit, 0));
                    }
                },
                EndSpoiler => out.hidden -= 1,
                Join(mut parts) => {
                    while let Some((first_part, tail)) = parts.split_first() {
                        if let View::Text(s) = first_part.view() {
                            out.append(s);
                            parts = tail;
                        } else {
                            break;
                        }
                    }
                    let Some((head, tail)) = parts.split_first() else { continue };
                    if !tail.is_empty() {
                        stack.push(Join(tail));
                    }
                    stack.push(Visit(head));
                }
                Alternative(parts, from, first_emoji) => {
                    if at.bytes > from.bytes {
                        if accepted_end > from.bytes || !out.text[from.bytes..].chars().all(blank) {
                            accepted_end = at.bytes;
                            continue;
                        }
                        out.truncate(from);
                        emoji.truncate(first_emoji);
                    }
                    if let Some((head, tail)) = parts.split_first() {
                        stack.push(Alternative(tail, from, first_emoji));
                        stack.push(Visit(head));
                    }
                }
                Next(parts, from) => {
                    let Some((head, tail)) = parts.split_first() else { continue };
                    stack.push(Next(tail, from));
                    if at.units > from {
                        out.append(" ");
                        stack.push(Rollback(at, out.units));
                    }
                    stack.push(Visit(head));
                }
                Items(items, ordered, has_explicit, count) => {
                    let Some((head, tail)) = items.split_first() else { continue };
                    write_prefix(head, &mut out, ordered, has_explicit, count);
                    stack.push(Items(tail, ordered, has_explicit, count));
                    stack.push(Rollback(at, out.units));
                    stack.push(Visit(head.body()));
                }
                Rollback(from, prefix) => {
                    if at.units == prefix {
                        out.truncate(from);
                    } else if let Some(Items(_, _, _, count)) = stack.last_mut() {
                        *count += 1;
                    }
                }
            }
        }
        let block = &out.text[start.bytes..];
        let head = block.trim_start_matches(space);
        let kept = head.trim_end_matches(space);
        if kept.chars().all(blank) {
            out.truncate(before);
            emoji.truncate(first);
            continue;
        }
        let skipped = block.len() - head.len();
        let left = block[..skipped].encode_utf16().count();
        let end = out.units - head[kept.len()..].encode_utf16().count();
        out.text.truncate(start.bytes + skipped + kept.len());
        out.text.drain(start.bytes..start.bytes + skipped);
        out.units = end - left;
        let mut keep = first;
        for i in first..emoji.len() {
            let range = &mut emoji[i].range;
            if range.start >= start.units + left && range.end <= end {
                range.start -= left;
                range.end -= left;
                emoji.swap(keep, i);
                keep += 1;
            }
        }
        emoji.truncate(keep);
        total += out.units - start.units;
        if total > 140 {
            break;
        }
    }
    Preview { text: out.text, emoji }
}

pub fn preview(blocks: &[Part<'_>], conceal: bool, record: bool) -> Preview {
    run_preview(blocks, conceal, record)
}

pub fn preview_owned(blocks: &[OwnedPart<'_>], conceal: bool, record: bool) -> Preview {
    run_preview(blocks, conceal, record)
}
