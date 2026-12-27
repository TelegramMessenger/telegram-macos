use crate::bytes::ByteSet;
use crate::pattern::{Node, Repeat, UNLIMITED};

const DEEPEST_PREFIX: usize = 16;

#[derive(Clone, Copy)]
pub(crate) struct First {
    pub(crate) set: ByteSet,
    pub(crate) at_end: bool,
}

impl First {
    pub(crate) const ANYTHING: Self = Self { set: ByteSet::ALL, at_end: true };
    pub(crate) const NOTHING: Self = Self { set: ByteSet::EMPTY, at_end: false };

    pub(crate) fn or(self, other: Self) -> Self {
        Self { set: self.set.union(other.set), at_end: self.at_end || other.at_end }
    }
}

impl Node {
    pub(crate) fn simplified(self) -> Node {
        match self {
            Node::Sequence(items) => {
                let mut result: Vec<Node> = Vec::with_capacity(items.len());
                for item in items.into_iter().rev() {
                    let item = item.simplified();
                    if let (Node::Look(body, negative), Some(last)) = (&item, result.last_mut()) {
                        if let Node::Bytes(set) = **body {
                            let set = if *negative { set.inverted() } else { set };
                            if let Some(next) = last.narrowed(set) {
                                *last = next;
                                continue;
                            }
                        } else if let (true, Node::Bytes(set)) = (negative, &*last) {
                            let (set, first) = (*set, body.first(First::ANYTHING));
                            if !first.at_end && set.common(first.set) != set {
                                let checked = Node::Sequence(vec![item, Node::Bytes(set.common(first.set))]);
                                *last = Node::Choice(vec![Node::Bytes(set.common(first.set.inverted())), checked], true);
                                continue;
                            }
                        }
                    }
                    result.push(item);
                }
                if result.len() == 1 {
                    return result.remove(0);
                }
                result.reverse();
                Node::Sequence(result)
            }
            Node::Choice(items, _) => {
                let items: Vec<Node> = items.into_iter().map(Node::simplified).collect();
                if items.windows(2).any(|pair| pair[0].leading().is_some() && pair[0].leading() == pair[1].leading()) {
                    shared(&items.iter().map(Node::parts).collect::<Vec<_>>(), 0)
                } else {
                    Node::Choice(items, false)
                }
            }
            Node::Group(group, body) => Node::Group(group, Box::new(body.simplified())),
            Node::Look(body, negative) => Node::Look(Box::new(body.simplified()), negative),
            Node::Whole(body) => Node::Whole(Box::new(body.simplified())),
            Node::Loop(body, repeat) => Node::Loop(Box::new(body.simplified()), repeat),
            node => node,
        }
    }

    pub(crate) fn takes_all(&self) -> bool {
        let Node::Loop(body, Repeat { least: 1, most: UNLIMITED, greedy: true }) = self else { return false };
        matches!(**body, Node::Bytes(ByteSet::ALL))
    }

    pub(crate) fn first(&self, follow: First) -> First {
        match self {
            Node::Bytes(set) => First { set: *set, at_end: false },
            Node::Sequence(items) => items.iter().rev().fold(follow, |follow, item| item.first(follow)),
            Node::Choice(items, _) => items.iter().fold(First::NOTHING, |first, item| first.or(item.first(follow))),
            Node::Group(_, body) | Node::Whole(body) => body.first(follow),
            Node::Loop(body, Repeat { least: 1.., .. }) => body.first(follow),
            Node::Loop(body, _) => body.first(follow).or(follow),
            Node::Look(body, true) => match **body {
                Node::Bytes(set) => First { set: follow.set.common(set.inverted()), at_end: follow.at_end },
                _ => follow,
            },
            Node::Look(body, false) => {
                let inner = body.first(First::ANYTHING);
                First { set: inner.set.common(follow.set), at_end: inner.at_end && follow.at_end }
            }
            Node::Reference(_) => First::ANYTHING,
            Node::TextEnd => First { set: ByteSet::EMPTY, at_end: follow.at_end },
            Node::LineEnd => First { set: follow.set.common(ByteSet::SEPARATORS), at_end: follow.at_end },
            Node::TextStart | Node::LineStart | Node::WordEdge | Node::WordInside => follow,
        }
    }

    fn one_byte(&self) -> Option<ByteSet> {
        match self {
            Node::Bytes(set) => Some(*set),
            Node::Choice(items, _) => items.iter().try_fold(ByteSet::EMPTY, |union, item| Some(union.union(item.one_byte()?))),
            _ => None,
        }
    }

    pub(crate) fn quotes(&self, ignores_case: bool) -> u16 {
        match self {
            Node::Group(group, body) => match body.one_byte() {
                Some(set) if *group < 16 && !(ignores_case && set.meets(ByteSet::WORDS)) => 1 << group,
                _ => body.quotes(ignores_case),
            },
            Node::Sequence(items) | Node::Choice(items, _) => items.iter().fold(0, |quotes, item| quotes | item.quotes(ignores_case)),
            Node::Look(body, _) | Node::Whole(body) | Node::Loop(body, _) => body.quotes(ignores_case),
            _ => 0,
        }
    }

    pub(crate) fn needs(&self, result: &mut Vec<ByteSet>) {
        match self {
            Node::Bytes(set) => result.push(*set),
            Node::Sequence(items) => items.iter().for_each(|item| item.needs(result)),
            Node::Choice(..) => result.extend(self.rarest()),
            Node::Group(_, body) | Node::Whole(body) | Node::Look(body, false) | Node::Loop(body, Repeat { least: 1.., .. }) => {
                body.needs(result)
            }
            _ => {}
        }
    }

    fn rarest(&self) -> Option<ByteSet> {
        match self {
            Node::Bytes(set) => Some(*set),
            Node::Sequence(items) => items.iter().filter_map(Node::rarest).min_by_key(ByteSet::count),
            Node::Choice(items, _) => items.iter().try_fold(ByteSet::EMPTY, |union, item| Some(union.union(item.rarest()?))),
            Node::Group(_, body) | Node::Whole(body) | Node::Look(body, false) | Node::Loop(body, Repeat { least: 1.., .. }) => {
                body.rarest()
            }
            _ => None,
        }
    }

    fn narrowed(&self, set: ByteSet) -> Option<Node> {
        match self {
            Node::Bytes(own) => Some(Node::Bytes(own.common(set))),
            Node::Sequence(items) => {
                let index = items.iter().position(|item| !matches!(item, Node::Look(..)))?;
                let item = items[index].narrowed(set)?;
                let mut items = items.clone();
                items[index] = item;
                Some(Node::Sequence(items))
            }
            Node::Choice(items, shared) => Some(Node::Choice(items.iter().map(|item| item.narrowed(set)).collect::<Option<_>>()?, *shared)),
            _ => None,
        }
    }

    fn leading(&self) -> Option<ByteSet> {
        leading(self.parts())
    }

    fn parts(&self) -> &[Node] {
        match self {
            Node::Sequence(items) => items,
            _ => std::slice::from_ref(self),
        }
    }
}

fn leading(parts: &[Node]) -> Option<ByteSet> {
    match parts.first() {
        Some(Node::Bytes(set)) => Some(*set),
        _ => None,
    }
}

fn shared(items: &[&[Node]], depth: usize) -> Node {
    let mut result = Vec::new();
    let mut index = 0;
    while index < items.len() {
        let set = leading(items[index]).filter(|_| depth < DEEPEST_PREFIX);
        let same = items[index..].iter().take_while(|parts| set.is_some() && leading(parts) == set).count();
        if let (Some(set), 2..) = (set, same) {
            let rest: Vec<&[Node]> = items[index..index + same].iter().map(|parts| &parts[1..]).collect();
            result.push(Node::Sequence(vec![Node::Bytes(set), shared(&rest, depth + 1)]));
            index += same;
        } else {
            result.push(match items[index] {
                [item] => item.clone(),
                parts => Node::Sequence(parts.to_vec()),
            });
            index += 1;
        }
    }
    if result.len() == 1 { result.remove(0) } else { Node::Choice(result, depth > 0) }
}
