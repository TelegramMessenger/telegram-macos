use std::collections::HashMap;

use crate::bytes::ByteSet;
use crate::doom::{Doom, Place};
use crate::grammars::Pattern;
use crate::node::First;
use crate::openings::Openings;
use crate::pattern::{Node, Repeat, UNLIMITED, parse};

const FEWEST_PICKED: usize = 5;

pub(crate) const WORDS: u32 = 0;

#[derive(Default)]
pub(crate) struct Tables {
    pub(crate) rows: Vec<[bool; 256]>,
    pub(crate) sets: Vec<ByteSet>,
    places: HashMap<ByteSet, u32>,
}

impl Tables {
    pub(crate) fn new() -> Self {
        let mut tables = Self::default();
        tables.place(ByteSet::WORDS);
        tables
    }

    fn place(&mut self, set: ByteSet) -> u32 {
        *self.places.entry(set).or_insert_with(|| {
            self.rows.push(std::array::from_fn(|byte| set.contains(byte as u8)));
            self.sets.push(set);
            self.rows.len() as u32 - 1
        })
    }
}

#[derive(Clone, Copy)]
pub(crate) struct Gate {
    pub(crate) table: u32,
    pub(crate) at_end: bool,
}

#[derive(Clone, Copy)]
pub(crate) struct Glide {
    pub(crate) table: u32,
    pub(crate) cost: u8,
    pub(crate) stop: Option<u8>,
}

#[derive(Clone, Copy, PartialEq)]
pub(crate) enum Check {
    TextStart,
    TextEnd,
    LineStart,
    LineEnd,
    WordEdge,
    WordInside,
}

#[derive(Clone, Copy)]
pub(crate) enum Op {
    Accept,
    Byte(u8),
    Set(u32),
    Open(u32),
    Close(u32),
    Reference(u32),
    Check(Check),
    Jump,
    Choice { gate: Gate, at_start: bool, other: u32, other_gate: Gate, is_free: bool },
    Pick(u32),
    Run { inner: u32, table: u32, leave: Gate, repeat: Repeat, is_firm: bool, is_edged: bool },
    Enter(u32),
    Loop { gate: Gate, sure: Option<u32>, glide: Option<Glide>, body: u32, leave: Gate, repeat: Repeat, slot: u32 },
    Look { body: u32, negative: bool, saves: bool },
    Whole { body: u32, saves: bool },
    Peek(Gate),
}

#[derive(Clone, Copy)]
pub(crate) struct Step {
    pub(crate) op: Op,
    pub(crate) next: u32,
    pub(crate) cost: u8,
}

pub(crate) enum Anchor {
    None,
    Text,
    Line(u32),
    Word,
}

pub(crate) struct Outline {
    node: Node,
    start: First,
    needs: Vec<ByteSet>,
    groups: usize,
    references: u16,
}

pub(crate) struct Program {
    pub(crate) steps: Vec<Step>,
    pub(crate) picks: Vec<[i32; 257]>,
    pub(crate) entry: u32,
    pub(crate) after_edge: Option<u32>,
    pub(crate) at_end: bool,
    pub(crate) starts: ByteSet,
    pub(crate) openings: Openings,
    pub(crate) gap: u32,
    pub(crate) anchor: Anchor,
    pub(crate) doom: [[Option<i64>; 2]; 2],
    pub(crate) slots: usize,
    pub(crate) loops: usize,
    pub(crate) lead: Option<u32>,
    pub(crate) is_byte: bool,
    pub(crate) is_whole: bool,
    pub(crate) leading_run: Option<u32>,
    pub(crate) echo: Option<u32>,
    pub(crate) ignores_case: bool,
    pub(crate) starts_at_edge: bool,
}

impl Outline {
    pub(crate) fn new(pattern: &Pattern) -> Option<Self> {
        let parsed = parse(pattern.source, pattern.ignores_case, pattern.multiline)?;
        let node = parsed.node.simplified();
        let mut needs = Vec::new();
        node.needs(&mut needs);
        let start = node.first(First::ANYTHING);
        Some(Self { node, start, needs, groups: parsed.groups, references: parsed.references })
    }

    pub(crate) fn can_match(&self, present: ByteSet) -> bool {
        (self.start.at_end || self.start.set.meets(present)) && self.needs.iter().all(|set| set.meets(present))
    }

    pub(crate) fn program(&mut self, pattern: &Pattern, tables: &mut Tables) -> Program {
        let node = std::mem::replace(&mut self.node, Node::Sequence(Vec::new()));
        let kept = self.references | u16::from(pattern.keeps_lead && self.groups > 0) << 1;
        let quotes = node.quotes(pattern.ignores_case);
        let mut writer = Writer { kept, quotes, steps: vec![Step { op: Op::Accept, next: 0, cost: 1 }], picks: Vec::new(), loops: 0 };
        let starts_at_edge = matches!(&node, Node::Loop(body, Repeat { least: 1.., .. }) if is_edged(body));
        let entry = writer.emit(&node, 0, First::ANYTHING, tables).0;
        writer.steps.shrink_to_fit();
        let start = self.start;
        let anchor = match writer.first_check(entry) {
            Op::Check(Check::LineStart) => Anchor::Line(tables.place(ByteSet::SEPARATORS.inverted())),
            Op::Check(Check::TextStart) => Anchor::Text,
            Op::Check(Check::WordEdge) if !start.at_end && start.set.common(ByteSet::WORDS) == start.set => Anchor::Word,
            _ => Anchor::None,
        };
        let can_start_text = writer.steps.iter().any(|step| matches!(step.op, Op::Check(Check::TextStart)));
        Program {
            entry,
            after_edge: matches!((&anchor, writer.steps[entry as usize].op), (Anchor::Word, Op::Check(Check::WordEdge)))
                .then(|| writer.steps[entry as usize].next),
            at_end: start.at_end,
            starts: start.set,
            openings: Openings::new(&node, can_start_text),
            gap: tables.place(start.set.inverted()),
            anchor,
            doom: writer.dooms(entry, tables),
            slots: kept.count_ones() as usize,
            loops: writer.loops as usize,
            is_byte: matches!(node, Node::Bytes(_)) && !pattern.keeps_lead,
            is_whole: node.takes_all() && !pattern.keeps_lead && !pattern.greedy,
            lead: (pattern.keeps_lead && kept & 2 != 0).then(|| writer.slot(1)),
            leading_run: if self.references == 0 { writer.leading_run(entry) } else { None },
            echo: writer.echo(entry, &tables.sets),
            ignores_case: pattern.ignores_case,
            starts_at_edge,
            steps: writer.steps,
            picks: writer.picks,
        }
    }
}

struct Writer {
    kept: u16,
    quotes: u16,
    steps: Vec<Step>,
    picks: Vec<[i32; 257]>,
    loops: u32,
}

fn sure_bytes(body: &Node, follow: First) -> ByteSet {
    let Node::Choice(items, _) = body else { return ByteSet::EMPTY };
    let firsts: Vec<ByteSet> = items.iter().map(|item| item.first(follow).set).collect();
    items.iter().enumerate().fold(ByteSet::EMPTY, |result, (index, item)| {
        let Node::Bytes(set) = item else { return result };
        let others = firsts.iter().enumerate().filter(|&(other, _)| other != index);
        let others = others.fold(follow.set, |others, (_, first)| others.union(*first));
        result.union(set.common(others.inverted()))
    })
}

fn is_edged(body: &Node) -> bool {
    let is_word = |node: &Node| matches!(node, Node::Bytes(set) if set.common(ByteSet::WORDS) == *set);
    let Node::Sequence(items) = body else { return false };
    let items = match &items[..] {
        [Node::Loop(first, Repeat { most: 1, .. }), rest @ ..] if matches!(**first, Node::Bytes(set) if !set.meets(ByteSet::WORDS)) => rest,
        items => items,
    };
    let [Node::WordEdge, head, Node::Loop(tail, Repeat { most: UNLIMITED, greedy: true, .. })] = items else { return false };
    is_word(head) && is_word(tail)
}

fn ways<'a>(node: &'a Node, result: &mut Vec<&'a Node>) {
    match node {
        Node::Choice(items, _) => items.iter().for_each(|item| ways(item, result)),
        _ => result.push(node),
    }
}

fn fill(pick: &mut [i32; 257], first: First, entry: u32) {
    for byte in first.set.members() {
        pick[usize::from(byte)] = entry as i32;
    }
    if first.at_end {
        pick[256] = entry as i32;
    }
}

impl Writer {
    fn slot(&self, group: usize) -> u32 {
        (self.kept & ((1 << group) - 1)).count_ones()
    }

    fn first_check(&self, entry: u32) -> Op {
        let mut index = entry;
        while let Op::Open(_) = self.steps[index as usize].op {
            index = self.steps[index as usize].next;
        }
        self.steps[index as usize].op
    }

    fn leading_run(&self, entry: u32) -> Option<u32> {
        let mut index = entry;
        loop {
            let step = self.steps[index as usize];
            match step.op {
                Op::Open(_) | Op::Look { .. } | Op::Peek(_) | Op::Check(_) => index = step.next,
                Op::Run { repeat: Repeat { greedy: true, .. }, .. } => return Some(index),
                _ => return None,
            }
        }
    }

    fn dooms(&self, entry: u32, tables: &Tables) -> [[Option<i64>; 2]; 2] {
        let doom =
            |after_word, at| Doom { steps: &self.steps, picks: &self.picks, sets: &tables.sets, fuel: 64 }.cost(entry, 1, after_word, at);
        [false, true].map(|after_word| [Place::Other, Place::Word].map(|at| doom(after_word, at)))
    }

    fn echo(&self, entry: u32, sets: &[ByteSet]) -> Option<u32> {
        let set = |index: u32| match self.steps[index as usize].op {
            Op::Byte(byte) => Some(ByteSet::of(&[byte])),
            Op::Set(table) => Some(sets[table as usize]),
            _ => None,
        };
        let Step { op, next, .. } = self.steps[entry as usize];
        let (head, skipped) = match op {
            Op::Run { table, repeat: Repeat { least: 0, .. }, .. } => (next, sets[table as usize]),
            _ => (entry, ByteSet::EMPTY),
        };
        set(head)?;
        let run = self.steps[head as usize].next;
        match self.steps[run as usize].op {
            Op::Run { table, repeat: Repeat { most: UNLIMITED, greedy: true, .. }, .. } => {
                (!sets[table as usize].meets(skipped)).then_some(run)
            }
            _ => None,
        }
    }

    fn glide(&self, body: &Node, greedy: bool, next: u32, follow: First, tables: &mut Tables) -> Option<Glide> {
        let mut index = next as usize;
        while let Op::Jump | Op::Close(_) = self.steps[index].op {
            index = self.steps[index].next as usize;
        }
        let (is_last, quote) = match self.steps[index].op {
            Op::Accept if index == 0 => (greedy, None),
            Op::Reference(slot) => (false, Some(slot)),
            _ => (false, None),
        };
        let mut items = Vec::new();
        ways(body, &mut items);
        if items.len() >= 64 {
            return None;
        }
        let firsts: Vec<ByteSet> = items.iter().map(|item| item.first(follow).set).collect();
        let mut stop = quote.filter(|_| greedy);
        let (mut plain, mut quoted) = (ByteSet::EMPTY, ByteSet::EMPTY);
        for (index, item) in items.iter().enumerate() {
            let others = firsts.iter().enumerate().filter(|&(other, _)| other != index);
            let others = others.fold(ByteSet::EMPTY, |others, (_, first)| others.union(*first));
            match item {
                Node::Bytes(set) => plain = plain.union(set.common(others.inverted())),
                Node::Sequence(parts) => {
                    if let [Node::Look(look, true), Node::Bytes(set)] = &parts[..]
                        && let Node::Reference(group) = **look
                        && self.quotes >> group & 1 == 1
                        && stop.is_none_or(|stop| stop == self.slot(group))
                    {
                        stop = Some(self.slot(group));
                        quoted = quoted.union(set.common(others.inverted()));
                    }
                }
                _ => {}
            }
        }
        let is_quote = |slot: u32| (1..16).any(|group| self.quotes >> group & 1 == 1 && self.slot(group) == slot);
        let stop = stop.filter(|&slot| is_quote(slot));
        let set = if stop.is_some() { plain.union(quoted) } else { plain };
        let is_free = is_last || greedy && stop.is_some() && stop == quote;
        let set = if is_free { set } else { set.common(follow.set.inverted()) };
        let cost = 3 + items.len() as u8 + if quoted == ByteSet::EMPTY { 0 } else { 5 };
        (set != ByteSet::EMPTY).then(|| Glide { table: tables.place(set), cost, stop: stop.map(|stop| stop as u8) })
    }

    fn add(&mut self, op: Op, next: u32) -> u32 {
        if next as usize + 1 != self.steps.len() && !matches!(op, Op::Pick(_) | Op::Enter(_)) {
            self.steps.push(Step { op: Op::Jump, next, cost: 0 });
        }
        let cost = u8::from(!matches!(op, Op::Pick(_) | Op::Choice { is_free: true, .. }));
        self.steps.push(Step { op, next, cost });
        self.steps.len() as u32 - 1
    }

    fn aside(&mut self, body: &Node, tables: &mut Tables) -> (u32, bool) {
        let start = self.steps.len();
        let entry = self.emit(body, 0, First::ANYTHING, tables).0;
        (entry, self.steps[start..].iter().any(|step| matches!(step.op, Op::Open(_))))
    }

    fn emit(&mut self, node: &Node, next: u32, follow: First, tables: &mut Tables) -> (u32, First) {
        let first = || node.first(follow);
        match node {
            Node::Bytes(set) => {
                let op = set.only().map_or_else(|| Op::Set(tables.place(*set)), Op::Byte);
                (self.add(op, next), first())
            }
            Node::Sequence(items) => items.iter().rev().fold((next, follow), |(next, follow), item| self.emit(item, next, follow, tables)),
            Node::Choice(items, shared) => self.choice(items, *shared, next, follow, tables),
            Node::Group(group, body) => {
                if self.kept.checked_shr(*group as u32).unwrap_or(0) & 1 == 0 {
                    return self.emit(body, next, follow, tables);
                }
                let slot = self.slot(*group);
                let close = self.add(Op::Close(slot), next);
                let (entry, first) = self.emit(body, close, follow, tables);
                (self.add(Op::Open(slot), entry), first)
            }
            Node::Look(body, negative) => {
                let op = if let Node::Bytes(set) = **body {
                    let set = if *negative { set.inverted() } else { set };
                    Op::Peek(Gate { table: tables.place(set), at_end: *negative })
                } else {
                    let (body, saves) = self.aside(body, tables);
                    Op::Look { body, negative: *negative, saves }
                };
                (self.add(op, next), first())
            }
            Node::Whole(body) => {
                let first = body.first(follow);
                let (body, saves) = self.aside(body, tables);
                (self.add(Op::Whole { body, saves }, next), first)
            }
            Node::Loop(body, repeat) => {
                let leave = Gate { table: tables.place(follow.set), at_end: follow.at_end };
                if let Node::Bytes(set) = &**body {
                    let stop = follow.set.inverted();
                    let inner = tables.place(if repeat.greedy { stop } else { set.common(stop) });
                    let is_firm = !follow.set.meets(*set);
                    let run = Op::Run { inner, table: tables.place(*set), leave, repeat: *repeat, is_firm, is_edged: false };
                    return (self.add(run, next), first());
                }
                let slot = self.loops;
                let edged = is_edged(body);
                self.loops += 1;
                let start = body.first(body.first(follow).or(follow));
                let sure = if repeat.greedy && repeat.most == UNLIMITED { sure_bytes(body, follow) } else { ByteSet::EMPTY };
                let sure = (sure != ByteSet::EMPTY).then(|| tables.place(sure));
                let gate = Gate { table: tables.place(start.set), at_end: start.at_end };
                let glides = repeat.most == UNLIMITED && sure.is_none();
                let glide = if glides { self.glide(body, repeat.greedy, next, follow, tables) } else { None };
                let index = self.add(Op::Accept, next);
                let body = self.emit(body, index, start.or(follow), tables).0;
                self.steps[index as usize].op = Op::Loop { gate, sure, glide, body, leave, repeat: *repeat, slot };
                if repeat.greedy && !follow.set.meets(ByteSet::WORDS) && edged {
                    self.close_words(index);
                }
                (self.add(Op::Enter(slot), index), first())
            }
            Node::Reference(group) => (self.add(Op::Reference(self.slot(*group)), next), First::ANYTHING),
            Node::TextStart => (self.add(Op::Check(Check::TextStart), next), follow),
            Node::TextEnd => (self.add(Op::Check(Check::TextEnd), next), first()),
            Node::LineStart => (self.add(Op::Check(Check::LineStart), next), follow),
            Node::LineEnd => (self.add(Op::Check(Check::LineEnd), next), first()),
            Node::WordEdge => (self.add(Op::Check(Check::WordEdge), next), follow),
            Node::WordInside => (self.add(Op::Check(Check::WordInside), next), follow),
        }
    }

    fn close_words(&mut self, after: u32) {
        for step in &mut self.steps {
            if step.next == after
                && let Op::Run { is_firm, is_edged, .. } = &mut step.op
            {
                (*is_firm, *is_edged) = (true, true);
            }
        }
    }

    fn choice(&mut self, items: &[Node], shared: bool, next: u32, follow: First, tables: &mut Tables) -> (u32, First) {
        let (mut entry, mut first) = self.emit(&items[items.len() - 1], next, follow, tables);
        let mut ways = vec![(first, entry)];
        for (index, item) in items.iter().enumerate().rev().skip(1) {
            let (other, start) = self.emit(item, next, follow, tables);
            let choice = Op::Choice {
                gate: Gate { table: tables.place(start.set), at_end: start.at_end },
                at_start: matches!(self.steps[other as usize].op, Op::Check(Check::TextStart)),
                other: entry,
                other_gate: Gate { table: tables.place(first.set), at_end: first.at_end },
                is_free: shared && index == 0,
            };
            entry = self.add(choice, other);
            first = first.or(start);
            ways.push((start, entry));
        }
        if items.len() >= FEWEST_PICKED {
            let mut pick = [-1; 257];
            ways.into_iter().for_each(|(first, entry)| fill(&mut pick, first, entry));
            self.picks.push(pick);
            entry = self.add(Op::Pick(self.picks.len() as u32 - 1), 0);
        }
        (entry, first)
    }
}
