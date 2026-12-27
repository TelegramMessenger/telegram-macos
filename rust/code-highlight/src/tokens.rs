use std::ops::Range;

use crate::bytes::ByteSet;
use crate::grammars::Role;
use crate::kind::TokenKind;

const TEXT: u32 = u32::MAX;
const UNREAD: u32 = u32::MAX;

#[derive(Clone, Copy)]
pub(crate) struct Node {
    pub(crate) previous: u32,
    pub(crate) next: u32,
    pub(crate) length: u32,
    children: u32,
    bytes: u32,
    pub(crate) role: Role,
    pub(crate) kind: Option<TokenKind>,
}

impl Node {
    pub(crate) fn text(length: usize) -> Self {
        Self { previous: 0, next: 0, length: length as u32, children: TEXT, bytes: UNREAD, role: Role::Plain, kind: None }
    }

    pub(crate) fn token(length: usize, role: Role, kind: Option<TokenKind>, children: u32) -> Self {
        Self { children, role, kind, ..Self::text(length) }
    }

    pub(crate) fn children(&self) -> Option<u32> {
        (self.children != TEXT).then_some(self.children)
    }
}

#[derive(Default)]
pub(crate) struct Tokens {
    nodes: Vec<Node>,
    bytes: Vec<ByteSet>,
}

impl Tokens {
    pub(crate) fn clear(&mut self) {
        self.nodes.clear();
        self.bytes.clear();
    }

    pub(crate) fn count(&self) -> usize {
        self.nodes.len()
    }

    pub(crate) fn node(&self, index: u32) -> &Node {
        &self.nodes[index as usize]
    }

    fn node_mut(&mut self, index: u32) -> &mut Node {
        &mut self.nodes[index as usize]
    }

    pub(crate) fn size(&self, list: u32) -> i32 {
        self.node(list).length as i32
    }

    pub(crate) fn first(&self, list: u32) -> u32 {
        self.node(list).next
    }

    pub(crate) fn make_list(&mut self) -> u32 {
        let list = self.nodes.len() as u32;
        self.nodes.push(Node { previous: list, next: list, ..Node::text(0) });
        list
    }

    pub(crate) fn make_text_list(&mut self, length: usize) -> u32 {
        let list = self.make_list();
        self.insert(Node::text(length), list, list);
        list
    }

    pub(crate) fn bytes(&mut self, index: u32, text: &[u8], start: usize) -> ByteSet {
        let node = &mut self.nodes[index as usize];
        if node.bytes == UNREAD {
            node.bytes = self.bytes.len() as u32;
            self.bytes.push(ByteSet::of(&text[start..start + node.length as usize]));
        }
        self.bytes[node.bytes as usize]
    }

    pub(crate) fn insert(&mut self, node: Node, previous: u32, list: u32) -> u32 {
        let index = self.nodes.len() as u32;
        let next = self.node(previous).next;
        self.nodes.push(Node { previous, next, ..node });
        self.node_mut(next).previous = index;
        self.node_mut(previous).next = index;
        self.node_mut(list).length += 1;
        index
    }

    pub(crate) fn remove(&mut self, count: usize, previous: u32, list: u32) {
        for _ in 0..count {
            let next = self.node(self.node(previous).next).next;
            self.node_mut(previous).next = next;
            self.node_mut(next).previous = previous;
            self.node_mut(list).length = self.node(list).length.wrapping_sub(1);
        }
    }

    pub(crate) fn range(&self, index: u32, start: usize) -> Range<usize> {
        start..start + self.node(index).length as usize
    }
}
