use crate::bytes::ByteSet;
use crate::pattern::Node;

pub(crate) const GROUPS: usize = 8;

#[derive(Clone, Copy)]
struct Opening {
    sets: [ByteSet; 3],
    ends: [bool; 3],
}

impl Opening {
    const ANYTHING: Self = Self { sets: [ByteSet::ALL; 3], ends: [true; 3] };
    const NOTHING: Self = Self { sets: [ByteSet::EMPTY; 3], ends: [false; 3] };
    const END: Self = Self { sets: [ByteSet::EMPTY; 3], ends: [true; 3] };

    fn or(self, other: Self) -> Self {
        Self {
            sets: std::array::from_fn(|place| self.sets[place].union(other.sets[place])),
            ends: std::array::from_fn(|place| self.ends[place] || other.ends[place]),
        }
    }

    fn after(self, set: ByteSet) -> Self {
        Self { sets: [set, self.sets[0], self.sets[1]], ends: [false, self.ends[0], self.ends[1]] }
    }
}

pub(crate) type Masks = [[u8; 257]; 3];

pub(crate) struct Openings {
    pub(crate) masks: Masks,
    pub(crate) at_start: Option<Box<Masks>>,
}

impl Openings {
    pub(crate) fn new(node: &Node, can_start_text: bool) -> Self {
        Self { masks: masks(node, false), at_start: can_start_text.then(|| Box::new(masks(node, true))) }
    }

    pub(crate) fn change_at_start(&self) -> bool {
        self.at_start.is_some()
    }

    #[inline(always)]
    pub(crate) fn skip(&self, text: &[u8], start: usize, end: usize) -> usize {
        if start >= end {
            return start;
        }
        let [first, second, third] = &self.masks;
        let next = text[start..end + 2].windows(3).position(|bytes| {
            let mask = first[usize::from(bytes[0])];
            mask != 0 && mask & second[usize::from(bytes[1])] & third[usize::from(bytes[2])] != 0
        });
        next.map_or(end, |next| start + next)
    }

    #[inline(always)]
    pub(crate) fn can_start(&self, text: &[u8], position: usize, at_start: bool) -> bool {
        let [first, second, third] = self.at_start.as_deref().filter(|_| at_start).unwrap_or(&self.masks);
        let place = |offset: usize| text.get(position + offset).map_or(256, |&byte| usize::from(byte));
        first[place(0)] & second[place(1)] & third[place(2)] != 0
    }
}

fn masks(node: &Node, at_start: bool) -> Masks {
    let mut groups: Vec<Opening> = Vec::with_capacity(GROUPS);
    for (index, opening) in openings(node, vec![Opening::ANYTHING], at_start, 0).into_iter().enumerate() {
        if let Some(same) = groups.iter().position(|group| group.sets[0] == opening.sets[0]) {
            groups[same] = groups[same].or(opening);
        } else if groups.len() < GROUPS {
            groups.push(opening);
        } else {
            groups[index % GROUPS] = groups[index % GROUPS].or(opening);
        }
    }
    let mut masks = [[0; 257]; 3];
    for (index, group) in groups.iter().enumerate() {
        for (place, row) in masks.iter_mut().enumerate() {
            for byte in group.sets[place].members() {
                row[usize::from(byte)] |= 1 << index;
            }
            row[256] |= u8::from(group.ends[place]) << index;
        }
    }
    masks
}

fn openings(node: &Node, follow: Vec<Opening>, at_start: bool, depth: usize) -> Vec<Opening> {
    match node {
        Node::Bytes(set) => vec![joined(&follow).after(*set)],
        Node::Sequence(items) => items.iter().rev().fold(follow, |follow, item| openings(item, follow, at_start, depth)),
        Node::Choice(items, _) => items.iter().flat_map(|item| openings(item, follow.clone(), at_start, depth)).collect(),
        Node::Group(_, body) | Node::Whole(body) => openings(body, follow, at_start, depth),
        Node::Loop(_, repeat) if repeat.most == 0 => follow,
        Node::Loop(..) if depth >= 3 => vec![Opening::ANYTHING],
        Node::Loop(body, repeat) => {
            let mut result = if repeat.most == 1 {
                openings(body, follow.clone(), at_start, depth + 1)
            } else {
                let mut next = joined(&follow);
                if let Node::Bytes(set) = **body {
                    for _ in 0..2 {
                        next = next.or(next.after(set));
                    }
                    vec![next.after(set)]
                } else {
                    next = next.or(joined(&openings(body, vec![Opening::ANYTHING], at_start, depth + 1)));
                    openings(body, vec![next], at_start, depth + 1)
                }
            };
            if repeat.least == 0 {
                result.extend(follow);
            }
            result
        }
        Node::Reference(_) => vec![Opening::ANYTHING],
        Node::TextEnd => vec![Opening::END],
        Node::LineEnd => narrowed(follow, ByteSet::SEPARATORS, true),
        Node::TextStart if at_start => follow,
        Node::TextStart => Vec::new(),
        Node::Look(body, negative) => match **body {
            Node::Bytes(set) => narrowed(follow, if *negative { set.inverted() } else { set }, *negative),
            _ => follow,
        },
        Node::LineStart | Node::WordEdge | Node::WordInside => follow,
    }
}

fn narrowed(mut openings: Vec<Opening>, set: ByteSet, at_end: bool) -> Vec<Opening> {
    for opening in &mut openings {
        opening.sets[0] = opening.sets[0].common(set);
        opening.ends[0] &= at_end;
    }
    openings
}

fn joined(openings: &[Opening]) -> Opening {
    openings.iter().fold(Opening::NOTHING, |joined, &opening| joined.or(opening))
}
