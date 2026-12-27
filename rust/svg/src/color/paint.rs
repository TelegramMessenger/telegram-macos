use super::tint::{self, Tint};
use super::tree::Tree;
use crate::scan::{find_byte, is_space, skip, skip_back, starts_in_any_case, trimmed};

const LINK: &[u8] = b"url(";

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Reference {
    pub length: usize,
    pub target: Option<usize>,
}

impl Reference {
    pub fn parse(tree: &Tree, text: &[u8]) -> Option<Self> {
        let is_left_out = |byte| is_space(byte) || byte == b'"' || byte == b'\'';
        if !starts_in_any_case(text, 0, LINK) {
            return None;
        }
        let end = find_byte(text, 0, b')')?;
        let start = skip(text, LINK.len(), is_left_out);
        let name = &text[start..skip_back(text, start, end.max(start), is_left_out)];
        let id = name.strip_prefix(b"#")?;
        if id.iter().any(|&byte| is_left_out(byte)) {
            let id: Vec<u8> = id.iter().copied().filter(|&byte| !is_left_out(byte)).collect();
            return Some(Self { length: id.len(), target: tree.element(&id) });
        }
        Some(Self { length: id.len(), target: tree.element(id) })
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Ink {
    None,
    Current,
    Tint(Tint),
    ContextFill,
    ContextStroke,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Paint {
    pub ink: Ink,
    pub server: Option<Reference>,
}

impl Paint {
    pub const BLACK: Self = Self { ink: Ink::Tint(tint::BLACK), server: None };
    pub const WHITE: Self = Self { ink: Ink::Tint(tint::WHITE), server: None };

    pub fn parse(tree: &Tree, text: &[u8]) -> Option<Self> {
        let is_link = starts_in_any_case(text, 0, LINK);
        let rest = match find_byte(text, 0, b')') {
            _ if !is_link => text,
            Some(end) => trimmed(&text[end + 1..]).1,
            None => b"",
        };
        let ink = if rest.eq_ignore_ascii_case(b"none") {
            Ink::None
        } else if rest.eq_ignore_ascii_case(b"currentcolor") {
            Ink::Current
        } else if let Some(tint) = tint::parse(rest) {
            Ink::Tint(tint)
        } else if rest.eq_ignore_ascii_case(b"context-fill") {
            Ink::ContextFill
        } else if rest.eq_ignore_ascii_case(b"context-stroke") {
            Ink::ContextStroke
        } else if is_link {
            Ink::None
        } else {
            return None;
        };
        Some(Self { ink, server: Reference::parse(tree, text) })
    }

    pub fn is_none(&self) -> bool {
        self.ink == Ink::None && self.server.is_none()
    }

    pub fn tint(&self, current: Tint) -> Option<Tint> {
        match self.ink {
            Ink::Tint(tint) => Some(tint),
            Ink::Current => Some(current),
            Ink::None | Ink::ContextFill | Ink::ContextStroke => None,
        }
    }
}
