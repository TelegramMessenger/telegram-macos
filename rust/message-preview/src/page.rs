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

const CHECKED: &str = "\u{1f}tg-md-task:checked";
const UNCHECKED: &str = "\u{1f}tg-md-task:unchecked";

impl Item<'_> {
    fn explicit(&self) -> Option<&str> {
        self.number.filter(|n| !matches!(*n, "" | CHECKED | UNCHECKED))
    }

    fn prefix(&self, out: &mut Output, ordered: bool, explicit: bool, count: usize) {
        if count > 0 {
            out.append(", ");
        }
        let checked = self.checked.or(match self.number {
            Some(CHECKED) => Some(true),
            Some(UNCHECKED) => Some(false),
            _ => None,
        });
        if let Some(done) = checked {
            out.append(if done { "☑ " } else { "☐ " });
        } else if !ordered {
            out.append("• ");
        } else {
            if !explicit {
                out.append(&(count + 1).to_string());
            } else if let Some(number) = self.explicit() {
                out.append(number);
            } else {
                return;
            }
            out.append(". ");
        }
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

enum Work<'a> {
    Visit(&'a Part<'a>),
    Join(&'a [Part<'a>]),
    EndSpoiler,
    Next(&'a [Part<'a>], usize, bool),
    Items(&'a [Item<'a>], bool, bool, usize),
    Rollback(Position, usize),
}

fn space(c: char) -> bool {
    matches!(c as u32, 9..=13 | 32 | 0x85 | 0xa0 | 0x1680 | 0x2000..=0x200b | 0x2028 | 0x2029 | 0x202f | 0x205f | 0x3000)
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
            for mut u in s.encode_utf16() {
                for _ in 0..self.hidden {
                    super::mask(std::slice::from_mut(&mut u));
                }
                self.text.push(char::from_u32(u32::from(u)).unwrap());
                self.units += 1;
            }
        }
    }
}

pub fn preview(blocks: &[Part<'_>], conceal: bool, record: bool) -> Preview {
    use Work::*;
    if let [Part::Text(s)] = blocks {
        let trimmed = s.trim_matches(space);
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
        stack.push(Visit(block));
        while let Some(work) = stack.pop() {
            let at = out.position();
            match work {
                Visit(Part::Text(s)) => out.append(s),
                Visit(Part::Formula) => out.append("𝑓𝑥"),
                Visit(Part::Emoji(file, s)) => {
                    out.append(s);
                    if record && out.hidden == 0 && at.units < out.units {
                        emoji.push(Emoji { range: at.units..out.units, file: *file });
                    }
                }
                Visit(Part::Spoiler(inner)) => {
                    if conceal {
                        out.hidden += 1;
                        stack.push(EndSpoiler);
                    }
                    stack.push(Visit(inner));
                }
                EndSpoiler => out.hidden -= 1,
                Visit(&Part::Concat(mut parts)) | Join(mut parts) => {
                    while let [Part::Text(s), tail @ ..] = parts {
                        out.append(s);
                        parts = tail;
                    }
                    let Some((head, tail)) = parts.split_first() else { continue };
                    if !tail.is_empty() {
                        stack.push(Join(tail));
                    }
                    stack.push(Visit(head));
                }
                Visit(Part::Blocks(parts)) => stack.push(Next(parts, at.units, false)),
                Visit(Part::First(parts)) => stack.push(Next(parts, at.units, true)),
                Next(parts, from, fallback) => {
                    let Some((head, tail)) = parts.split_first() else { continue };
                    if fallback && at.units > from {
                        continue;
                    }
                    stack.push(Next(tail, from, fallback));
                    if at.units > from {
                        out.append(" ");
                        stack.push(Rollback(at, out.units));
                    }
                    stack.push(Visit(head));
                }
                Visit(Part::List { ordered, items }) => {
                    let explicit = *ordered && items.iter().any(|i| i.explicit().is_some());
                    stack.push(Items(items, *ordered, explicit, 0));
                }
                Items(items, ordered, explicit, count) => {
                    let Some((head, tail)) = items.split_first() else { continue };
                    head.prefix(&mut out, ordered, explicit, count);
                    stack.push(Items(tail, ordered, explicit, count));
                    stack.push(Rollback(at, out.units));
                    stack.push(Visit(&head.body));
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
        if kept.is_empty() {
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
