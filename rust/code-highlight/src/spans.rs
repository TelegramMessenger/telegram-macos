use crate::MAXIMUM_SPANS;
use crate::grammars::Role;
use crate::kind::TokenKind;
use crate::pieces::{Children, Pieces};

const DEEPEST: usize = 64;
pub(crate) const MOST_VISITED: usize = 65536;

pub(crate) struct Writer<'a> {
    text: &'a str,
    pieces: &'a Pieces,
    spans: Vec<[u32; 3]>,
    most: usize,
    position: usize,
    is_ascii: bool,
    offset: u32,
    nodes: usize,
}

pub(crate) fn spans(pieces: &Pieces, children: Children, text: &str) -> Option<Vec<[u32; 3]>> {
    let most = MAXIMUM_SPANS.min(text.len().max(1));
    let mut writer = Writer { text, pieces, spans: Vec::new(), most, position: 0, is_ascii: text.is_ascii(), offset: 0, nodes: 0 };
    writer.visit(children, text.len(), None, 0)?;
    (writer.position == text.len()).then_some(writer.spans)
}

impl Writer<'_> {
    fn visit(&mut self, children: Children, length: usize, kind: Option<TokenKind>, depth: usize) -> Option<()> {
        if depth > DEEPEST {
            return None;
        }
        let Children::List(list) = children else {
            self.nodes += 1;
            return if self.nodes > MOST_VISITED { None } else { self.add(length, kind) };
        };
        for piece in &self.pieces.all[self.pieces.range(list)] {
            self.nodes += 1;
            if self.nodes > MOST_VISITED {
                return None;
            }
            match piece.children {
                Children::Text => self.add(piece.length as usize, kind)?,
                children => {
                    let outer = kind.filter(|&outer| piece.role != Role::Script || outer != TokenKind::Tag);
                    self.visit(children, piece.length as usize, piece.kind.or(outer), depth + 1)?;
                }
            }
        }
        Some(())
    }

    fn add(&mut self, length: usize, kind: Option<TokenKind>) -> Option<()> {
        let (start, end) = (self.offset, self.position + length);
        let count = if self.is_ascii {
            length as u32
        } else {
            let part = self.text.get(self.position..end)?;
            part.bytes().map(|byte| u32::from(byte & 0xc0 != 0x80) + u32::from(byte >= 0xf0)).sum()
        };
        self.position = end;
        self.offset += count;
        let Some(kind) = kind.map(|kind| kind as u32).filter(|_| count > 0) else { return Some(()) };
        if let Some(last) = self.spans.last_mut()
            && last[2] == kind
            && last[0] + last[1] == start
        {
            last[1] += count;
            return Some(());
        }
        if self.spans.len() >= self.most {
            return None;
        }
        self.spans.push([start, count, kind]);
        Some(())
    }
}
