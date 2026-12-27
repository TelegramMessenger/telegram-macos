use crate::bytes::ByteSet;
use crate::escapes::{digit, widened};

const DEEPEST: usize = 200;

pub(crate) const UNLIMITED: i32 = i32::MAX;

#[derive(Clone)]
pub(crate) enum Node {
    Bytes(ByteSet),
    Sequence(Vec<Node>),
    Choice(Vec<Node>, bool),
    Group(usize, Box<Node>),
    Look(Box<Node>, bool),
    Whole(Box<Node>),
    Loop(Box<Node>, Repeat),
    Reference(usize),
    TextStart,
    TextEnd,
    LineStart,
    LineEnd,
    WordEdge,
    WordInside,
}

#[derive(Clone, Copy)]
pub(crate) struct Repeat {
    pub(crate) least: i32,
    pub(crate) most: i32,
    pub(crate) greedy: bool,
}

pub(crate) struct Parsed {
    pub(crate) node: Node,
    pub(crate) groups: usize,
    pub(crate) references: u16,
}

struct Parser {
    source: Vec<u8>,
    ignores_case: bool,
    multiline: bool,
    position: usize,
    depth: usize,
    groups: usize,
    references: u16,
}

pub(crate) fn parse(source: &[u8], ignores_case: bool, multiline: bool) -> Option<Parsed> {
    let source = widened(source);
    let mut parser = Parser { source, ignores_case, multiline, position: 0, depth: 0, groups: 0, references: 0 };
    let node = parser.choice()?;
    let known = parser.groups >= 9 || parser.references >> (parser.groups + 1) == 0;
    (parser.position == parser.source.len() && known).then_some(Parsed { node, groups: parser.groups, references: parser.references })
}

fn joined(mut items: Vec<Node>) -> Node {
    if items.len() == 1 { items.remove(0) } else { Node::Sequence(items) }
}

fn class(byte: u8) -> Option<ByteSet> {
    Some(match byte {
        b's' => ByteSet::SPACES,
        b'S' => ByteSet::SPACES.inverted(),
        b'd' => ByteSet::DIGITS,
        b'D' => ByteSet::DIGITS.inverted(),
        b'w' => ByteSet::WORDS,
        b'W' => ByteSet::WORDS.inverted(),
        _ => return None,
    })
}

impl Parser {
    fn peek(&self, offset: usize) -> Option<u8> {
        self.source.get(self.position + offset).copied()
    }

    fn take(&mut self, text: &[u8]) -> bool {
        let found = self.source[self.position..].starts_with(text);
        if found {
            self.position += text.len();
        }
        found
    }

    fn choice(&mut self) -> Option<Node> {
        self.depth += 1;
        if self.depth > DEEPEST {
            return None;
        }
        let (mut choices, mut items) = (Vec::new(), Vec::new());
        while let Some(byte) = self.peek(0).filter(|&byte| byte != b')') {
            if byte == b'|' {
                self.position += 1;
                choices.push(joined(std::mem::take(&mut items)));
            } else if let Some(repeat) = self.repeat(byte) {
                let (repeat, whole) = repeat;
                let body = items.pop()?;
                if repeat.least > repeat.most
                    || matches!(body, Node::TextStart | Node::TextEnd | Node::LineStart | Node::LineEnd | Node::WordEdge | Node::WordInside)
                {
                    return None;
                }
                let node = Node::Loop(Box::new(body), repeat);
                items.push(if whole { Node::Whole(Box::new(node)) } else { node });
            } else {
                items.push(self.item(byte)?);
            }
        }
        self.depth -= 1;
        let last = joined(items);
        if choices.is_empty() {
            return Some(last);
        }
        choices.push(last);
        Some(Node::Choice(choices, false))
    }

    fn item(&mut self, byte: u8) -> Option<Node> {
        self.position += 1;
        Some(match byte {
            b'(' => return self.group(),
            b'[' => return self.set(),
            b'\\' => return self.escape(),
            b'.' => Node::Bytes(ByteSet::SEPARATORS.inverted()),
            b'^' if self.multiline => Node::LineStart,
            b'^' => Node::TextStart,
            b'$' if self.multiline => Node::LineEnd,
            b'$' => Node::TextEnd,
            _ => self.literal(byte),
        })
    }

    fn literal(&self, byte: u8) -> Node {
        Node::Bytes(ByteSet::literal(byte, self.ignores_case))
    }

    fn group(&mut self) -> Option<Node> {
        let mut group = None;
        let mut look = None;
        if self.take(b"?=") {
            look = Some(false);
        } else if self.take(b"?!") {
            look = Some(true);
        } else if !self.take(b"?:") {
            if matches!(self.peek(0), Some(b'?' | b'*')) {
                return None;
            }
            self.groups += 1;
            group = Some(self.groups);
        }
        let node = self.choice()?;
        if !self.take(b")") {
            return None;
        }
        Some(match (group, look) {
            (Some(group), _) => Node::Group(group, Box::new(node)),
            (_, Some(negative)) => Node::Look(Box::new(node), negative),
            _ => node,
        })
    }

    fn repeat(&mut self, byte: u8) -> Option<(Repeat, bool)> {
        let start = self.position;
        self.position += 1;
        let range = match byte {
            b'*' => Some((0, UNLIMITED)),
            b'+' => Some((1, UNLIMITED)),
            b'?' => Some((0, 1)),
            b'{' => self.range(),
            _ => None,
        };
        let Some((least, most)) = range else {
            self.position = start;
            return None;
        };
        let greedy = !self.take(b"?");
        Some((Repeat { least, most, greedy }, self.take(b"+")))
    }

    fn range(&mut self) -> Option<(i32, i32)> {
        let least = self.number()?;
        let most = if self.take(b",") { self.number().unwrap_or(UNLIMITED) } else { least };
        self.take(b"}").then_some((least, most))
    }

    fn number(&mut self) -> Option<i32> {
        let digits = self.source[self.position..].iter().take_while(|byte| byte.is_ascii_digit());
        let (count, value) = digits.take(7).fold((0, 0), |(count, value), &byte| (count + 1, value * 10 + i32::from(byte - b'0')));
        if count == 0 || count == 7 {
            return None;
        }
        self.position += count;
        Some(value)
    }

    fn escape(&mut self) -> Option<Node> {
        let byte = self.peek(0)?;
        let node = match byte {
            b'b' => Node::WordEdge,
            b'B' => Node::WordInside,
            b'1'..=b'9' => {
                self.references |= 1 << (byte - b'0');
                Node::Reference(usize::from(byte - b'0'))
            }
            _ => match class(byte) {
                Some(set) => Node::Bytes(set),
                None => {
                    let byte = self.byte()?;
                    return Some(self.literal(byte));
                }
            },
        };
        self.position += 1;
        Some(node)
    }

    fn byte(&mut self) -> Option<u8> {
        let byte = self.peek(0)?;
        self.position += 1;
        Some(match byte {
            b'n' => 10,
            b'r' => 13,
            b't' => 9,
            b'f' => 12,
            b'b' => 8,
            b'u' | b'_' => byte,
            b'x' => {
                let value = digit(self.peek(0)?)? << 4 | digit(self.peek(1)?)?;
                self.position += 2;
                value as u8
            }
            _ if byte.is_ascii_alphanumeric() => return None,
            _ => byte,
        })
    }

    fn set(&mut self) -> Option<Node> {
        let inverted = self.take(b"^");
        let (mut set, mut empty) = (ByteSet::EMPTY, true);
        while let Some(byte) = self.peek(0).filter(|&byte| byte != b']' || empty) {
            let next = self.peek(1);
            if let Some(members) = next.filter(|_| byte == b'\\').and_then(class) {
                self.position += 2;
                set = set.union(members);
            } else {
                if byte == b'-' && !empty && next != Some(b']') || byte == b'[' && matches!(next, Some(b':' | b'.' | b'=')) {
                    return None;
                }
                let mut first = self.member()?;
                if self.peek(0) == Some(b'-') && self.peek(1).is_some_and(|next| next != b']') {
                    self.position += 1;
                    let mut last = self.member()?;
                    if self.peek(0) == Some(b'-') && self.peek(1) != Some(b']') {
                        return None;
                    }
                    if self.ignores_case {
                        (first, last) = (first.to_ascii_lowercase(), last.to_ascii_lowercase());
                    }
                    if first > last {
                        return None;
                    }
                    set = set.union(ByteSet::range(first, last));
                } else {
                    set = set.union(ByteSet::literal(first, self.ignores_case));
                }
            }
            empty = false;
        }
        if !self.take(b"]") {
            return None;
        }
        let members = if inverted { set.inverted() } else { set };
        Some(Node::Bytes(if self.ignores_case { members.ignoring_case() } else { members }))
    }

    fn member(&mut self) -> Option<u8> {
        let byte = self.peek(0)?;
        self.position += 1;
        if byte == b'\\' { self.byte() } else { Some(byte) }
    }
}
