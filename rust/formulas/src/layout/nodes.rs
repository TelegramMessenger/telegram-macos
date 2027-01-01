use std::num::NonZeroU32;
use std::ops::{Index, IndexMut, Range};

use crate::numbers::{Point, most};

#[derive(Clone, Copy, Debug, PartialEq)]
pub(super) struct Id(NonZeroU32);

#[derive(Clone, Copy, Debug)]
pub(super) struct Run {
    pub start: u32,
    pub end: u32,
}

impl Run {
    pub fn range(self) -> Range<u32> {
        self.start..self.end
    }
}

#[derive(Clone, Copy, Debug)]
pub(super) struct Values<const COUNT: usize>(u32);

#[derive(Clone, Copy, Debug)]
pub(super) enum Part {
    List { first: Option<Id> },
    Text { text: Run, first_letter: u32, size: Values<1> },
    Sign { pieces: Run, size_stretch_shift: Values<3> },
    Fraction { numerator: Id, denominator: Id, up_down_axis_thickness: Values<4> },
    Radical { radicand: Id, sign: Id, degree: Option<Id>, shift_kern_thickness: Values<3> },
    Limits { nucleus: Id, upper: Option<Id>, lower: Option<Id>, shift_and_gaps: Values<3> },
    Ruled { inner: Id, shift_thickness: Values<2> },
    Boxed { inner: Id, padding_thickness: Values<2> },
    Bar { middle_thickness: Values<2> },
    Accented { inner: Id, mark: Id },
    Rule { thickness: Values<1> },
    Shifted { inner: Id, shift: Values<1> },
    Crossed { inner: Id, rises: bool, falls: bool, thickness: Values<1> },
}

#[derive(Clone, Copy, Debug)]
pub(super) struct Node {
    pub part: Part,
    pub ascent: f64,
    pub descent: f64,
    pub width: f64,
    pub at: Point,
    pub next: Option<Id>,
}

#[derive(Clone, Copy, Default)]
pub(super) struct Chain {
    pub first: Option<Id>,
    pub last: Option<Id>,
}

pub(super) struct Nodes {
    nodes: Vec<Node>,
    values: Vec<f64>,
}

impl Index<Id> for Nodes {
    type Output = Node;

    fn index(&self, id: Id) -> &Node {
        &self.nodes[id.0.get() as usize - 1]
    }
}

impl IndexMut<Id> for Nodes {
    fn index_mut(&mut self, id: Id) -> &mut Node {
        &mut self.nodes[id.0.get() as usize - 1]
    }
}

impl Nodes {
    pub fn with_capacity(count: usize) -> Self {
        Self { nodes: Vec::with_capacity(count), values: Vec::new() }
    }

    pub fn len(&self) -> usize {
        self.nodes.len()
    }

    pub fn shapes(&self) -> usize {
        let count = |node: &Node| match node.part {
            Part::List { .. } | Part::Accented { .. } => 0,
            Part::Boxed { .. } => 4,
            Part::Crossed { .. } => 2,
            _ => 1,
        };
        self.nodes.iter().map(count).sum()
    }

    pub fn add(&mut self, part: Part, [ascent, descent, width]: [f64; 3]) -> Id {
        let id = Id(NonZeroU32::MIN.saturating_add(self.nodes.len() as u32));
        self.nodes.push(Node { part, ascent, descent, width, at: Point::default(), next: None });
        id
    }

    pub fn keep<const COUNT: usize>(&mut self, values: [f64; COUNT]) -> Values<COUNT> {
        let start = self.values.len() as u32;
        self.values.extend(values);
        Values(start)
    }

    pub fn keep_size(&mut self, size: f64) -> Values<1> {
        if self.values.last() == Some(&size) { Values(self.values.len() as u32 - 1) } else { self.keep([size]) }
    }

    pub fn kept<const COUNT: usize>(&self, values: Values<COUNT>) -> [f64; COUNT] {
        std::array::from_fn(|index| self.values[values.0 as usize + index])
    }

    pub fn change<const COUNT: usize>(&mut self, values: Values<COUNT>, changed: [f64; COUNT]) {
        self.values[values.0 as usize..][..COUNT].copy_from_slice(&changed);
    }

    pub fn append(&mut self, chain: &mut Chain, id: Id, at: Point) {
        self[id].at = at;
        match chain.last {
            Some(last) => self[last].next = Some(id),
            None => chain.first = Some(id),
        }
        chain.last = Some(id);
    }

    pub fn ids(&self, first: Option<Id>) -> impl Iterator<Item = Id> {
        std::iter::successors(first, |id| self[*id].next)
    }

    pub fn chained(&self, first: Option<Id>) -> impl Iterator<Item = &Node> {
        self.ids(first).map(|id| &self[id])
    }

    pub fn list(&mut self, chain: Chain) -> Id {
        self.add(Part::List { first: chain.first }, self.measured(chain.first))
    }

    pub fn empty_list(&mut self) -> Id {
        self.list(Chain::default())
    }

    pub fn measured(&self, first: Option<Id>) -> [f64; 3] {
        let mut sizes = [0.0; 3];
        for node in self.chained(first) {
            let above = most(0.0, node.at.y + node.ascent);
            let below = most(0.0, node.descent - node.at.y);
            for (size, value) in sizes.iter_mut().zip([above, below, node.width + node.at.x]) {
                if value > *size {
                    *size = value;
                }
            }
        }
        sizes
    }

    pub fn only_child(&mut self, list: Id) -> Id {
        match self[list].part {
            Part::List { first: Some(first) } if self[first].next.is_none() => {
                self[first].at = Point::default();
                let sizes = self.measured(Some(first));
                let node = &mut self[list];
                [node.ascent, node.descent, node.width] = sizes;
                first
            }
            _ => list,
        }
    }
}
