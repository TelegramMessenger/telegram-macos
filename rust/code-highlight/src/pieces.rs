use std::ops::Range;

use crate::grammars::Role;
use crate::kind::TokenKind;

#[derive(Clone, Copy)]
pub(crate) enum Children {
    Text,
    Plain,
    List(u32),
}

#[derive(Clone, Copy)]
pub(crate) struct Piece {
    pub(crate) length: u32,
    pub(crate) children: Children,
    pub(crate) role: Role,
    pub(crate) kind: Option<TokenKind>,
}

impl Piece {
    pub(crate) fn text(length: usize) -> Self {
        Self { length: length as u32, children: Children::Text, role: Role::Plain, kind: None }
    }
}

#[derive(Default)]
pub(crate) struct Pieces {
    pub(crate) all: Vec<Piece>,
    lists: Vec<Range<u32>>,
}

impl Pieces {
    pub(crate) fn clear(&mut self) {
        self.all.clear();
        self.lists.clear();
    }

    pub(crate) fn add(&mut self, pieces: impl Iterator<Item = Piece>) -> Children {
        let start = self.all.len() as u32;
        self.all.extend(pieces);
        self.lists.push(start..self.all.len() as u32);
        Children::List(self.lists.len() as u32 - 1)
    }

    pub(crate) fn range(&self, list: u32) -> Range<usize> {
        let range = &self.lists[list as usize];
        range.start as usize..range.end as usize
    }
}
