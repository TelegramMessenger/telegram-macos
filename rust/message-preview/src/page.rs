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

    fn prefix(&self, out: &mut Vec<u16>, ordered: bool, explicit: bool, count: usize) {
        if count > 0 {
            out.extend([44, 32]);
        }
        let checked = self.checked.or(match self.number {
            Some(CHECKED) => Some(true),
            Some(UNCHECKED) => Some(false),
            _ => None,
        });
        if let Some(done) = checked {
            out.extend([if done { 0x2611 } else { 0x2610 }, 32]);
        } else if !ordered {
            out.extend([0x2022, 32]);
        } else {
            if !explicit {
                out.extend((count + 1).to_string().encode_utf16());
            } else if let Some(number) = self.explicit() {
                out.extend(number.encode_utf16());
            } else {
                return;
            }
            out.extend([46, 32]);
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
    Hide(usize, usize),
    Next(&'a [Part<'a>], usize, bool),
    Items(&'a [Item<'a>], bool, bool, usize),
    Rollback(usize, usize),
}

fn space(unit: u16) -> bool {
    matches!(unit, 9..=13 | 32 | 0x85 | 0xa0 | 0x1680 | 0x2000..=0x200b | 0x2028 | 0x2029 | 0x202f | 0x205f | 0x3000)
}

pub fn preview(blocks: &[Part<'_>], conceal: bool, record: bool) -> Preview {
    use Work::*;
    let mut text = Vec::new();
    let mut emoji = Vec::new();
    let mut stack = Vec::new();
    let mut total = 0;
    for block in blocks {
        let before = text.len();
        if before > 0 {
            text.push(32);
        }
        let start = text.len();
        let first = emoji.len();
        stack.push(Visit(block));
        while let Some(work) = stack.pop() {
            let at = text.len();
            match work {
                Visit(Part::Text(s)) => text.extend(s.encode_utf16()),
                Visit(Part::Formula) => text.extend("𝑓𝑥".encode_utf16()),
                Visit(Part::Emoji(file, s)) => {
                    text.extend(s.encode_utf16());
                    if record && at < text.len() {
                        emoji.push(Emoji { range: at..text.len(), file: *file });
                    }
                }
                Visit(Part::Spoiler(inner)) => {
                    if conceal {
                        stack.push(Hide(at, emoji.len()));
                    }
                    stack.push(Visit(inner));
                }
                Hide(from, kept) => {
                    super::mask(&mut text[from..]);
                    emoji.truncate(kept);
                }
                Visit(Part::Concat(parts)) => stack.extend(parts.iter().rev().map(Visit)),
                Visit(Part::Blocks(parts)) => stack.push(Next(parts, at, false)),
                Visit(Part::First(parts)) => stack.push(Next(parts, at, true)),
                Next(parts, from, fallback) => {
                    let Some((head, tail)) = parts.split_first() else { continue };
                    if fallback && at > from {
                        continue;
                    }
                    stack.push(Next(tail, from, fallback));
                    if at > from {
                        text.push(32);
                        stack.push(Rollback(at, at + 1));
                    }
                    stack.push(Visit(head));
                }
                Visit(Part::List { ordered, items }) => {
                    let explicit = *ordered && items.iter().any(|i| i.explicit().is_some());
                    stack.push(Items(items, *ordered, explicit, 0));
                }
                Items(items, ordered, explicit, count) => {
                    let Some((head, tail)) = items.split_first() else { continue };
                    head.prefix(&mut text, ordered, explicit, count);
                    stack.push(Items(tail, ordered, explicit, count));
                    stack.push(Rollback(at, text.len()));
                    stack.push(Visit(&head.body));
                }
                Rollback(from, prefix) => {
                    if at == prefix {
                        text.truncate(from);
                    } else if let Some(Items(_, _, _, count)) = stack.last_mut() {
                        *count += 1;
                    }
                }
            }
        }
        let Some(left) = text[start..].iter().position(|&u| !space(u)) else {
            text.truncate(before);
            emoji.truncate(first);
            continue;
        };
        while text.last().is_some_and(|&u| space(u)) {
            text.pop();
        }
        let end = text.len();
        text.copy_within(start + left.., start);
        text.truncate(end - left);
        let mut keep = first;
        for i in first..emoji.len() {
            let range = &mut emoji[i].range;
            if range.start >= start + left && range.end <= end {
                range.start -= left;
                range.end -= left;
                emoji.swap(keep, i);
                keep += 1;
            }
        }
        emoji.truncate(keep);
        total += text.len() - start;
        if total > 140 {
            break;
        }
    }
    Preview { text: String::from_utf16_lossy(&text), emoji }
}
