#![forbid(unsafe_code)]

pub mod blocks;
pub mod bold;
pub mod caption;
pub mod entities;
pub mod entity_order;
pub mod links;
pub mod replacements;
pub mod segments;
pub use telegram_shared_links as shared_links;

use std::collections::BinaryHeap;

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Face {
    Bold,
    Italic,
    Mono,
}

#[derive(Clone, Copy, Debug, Default, Eq, PartialEq)]
pub struct Style {
    pub bold: bool,
    pub italic: bool,
    pub strike: bool,
    pub underline: bool,
    pub spoiler: bool,
    pub face: Option<Face>,
    pub emoji: Option<u32>,
    pub ink: Option<u32>,
    pub quote: Option<u32>,
}

#[derive(Clone, Copy, Debug, Default, Eq, PartialEq)]
pub struct Mark {
    pub lower: i32,
    pub upper: i32,
    pub reset: bool,
    pub style: Style,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct Run {
    pub location: i32,
    pub length: i32,
    pub bold: bool,
    pub italic: bool,
    pub mono: bool,
    pub strike: bool,
    pub underline: bool,
    pub spoiler: bool,
    pub emoji: Option<u32>,
    pub ink: Option<u32>,
    pub quote: Option<u32>,
}

impl Style {
    fn append(self, runs: &mut Vec<Run>, lower: i32, upper: i32, previous: Style) {
        if self == Style::default() {
            return;
        }
        if previous == self
            && let Some(last) = runs.last_mut()
        {
            last.length = upper.saturating_sub(last.location);
        } else {
            runs.push(self.run(lower, upper));
        }
    }

    fn run(self, lower: i32, upper: i32) -> Run {
        let both = self.bold && self.italic;
        Run {
            location: lower,
            length: upper.saturating_sub(lower),
            bold: both || self.face == Some(Face::Bold),
            italic: both || self.face == Some(Face::Italic),
            mono: !both && self.face == Some(Face::Mono),
            strike: self.strike,
            underline: self.underline,
            spoiler: self.spoiler,
            emoji: self.emoji,
            ink: self.ink,
            quote: self.quote,
        }
    }
}

#[derive(Default)]
struct Field {
    current: Option<usize>,
    older: BinaryHeap<usize>,
}

impl Field {
    fn start(&mut self, marks: &[Mark], index: usize) {
        let Some(current) = self.current else {
            self.current = Some(index);
            return;
        };
        let winner = current.max(index);
        let other = current.min(index);
        if marks[other].upper > marks[winner].upper {
            self.older.push(other);
        }
        self.current = Some(winner);
    }

    fn last(&mut self, marks: &[Mark], lower: i32) -> Style {
        while let Some(index) = self.current {
            if marks[index].upper > lower {
                return marks[index].style;
            }
            self.current = self.older.pop();
        }
        Style::default()
    }
}

#[derive(Default)]
struct Active {
    bold: Field,
    italic: Field,
    strike: Field,
    underline: Field,
    spoiler: Field,
    face: Field,
    emoji: Field,
    ink: Field,
    quote: Field,
}

impl Active {
    fn start(&mut self, index: usize, marks: &[Mark]) {
        let mark = marks[index];
        let style = mark.style;
        let add = |field: &mut Field, set| {
            if mark.reset || set {
                field.start(marks, index);
            }
        };
        add(&mut self.bold, style.bold);
        add(&mut self.italic, style.italic);
        add(&mut self.strike, style.strike);
        add(&mut self.underline, style.underline);
        add(&mut self.spoiler, style.spoiler);
        add(&mut self.face, style.face.is_some());
        add(&mut self.emoji, style.emoji.is_some());
        add(&mut self.ink, style.ink.is_some());
        add(&mut self.quote, style.quote.is_some());
    }

    fn style(&mut self, marks: &[Mark], lower: i32) -> Style {
        let last = |field: &mut Field| field.last(marks, lower);
        Style {
            bold: last(&mut self.bold).bold,
            italic: last(&mut self.italic).italic,
            strike: last(&mut self.strike).strike,
            underline: last(&mut self.underline).underline,
            spoiler: last(&mut self.spoiler).spoiler,
            face: last(&mut self.face).face,
            emoji: last(&mut self.emoji).emoji,
            ink: last(&mut self.ink).ink,
            quote: last(&mut self.quote).quote,
        }
    }
}

pub fn runs(marks: &[Mark]) -> Vec<Run> {
    if marks.windows(2).all(|pair| pair[0].upper <= pair[1].lower) && marks.iter().all(|m| m.lower < m.upper) {
        let mut runs = Vec::with_capacity(marks.len());
        let mut previous = Mark::default();
        for &mark in marks {
            let adjacent = if previous.upper == mark.lower { previous.style } else { Style::default() };
            mark.style.append(&mut runs, mark.lower, mark.upper, adjacent);
            previous = mark;
        }
        return runs;
    }
    let mut borders = Vec::with_capacity(marks.len() * 2);
    for (index, mark) in marks.iter().enumerate() {
        if mark.lower < mark.upper {
            borders.push((mark.lower, index));
            borders.push((mark.upper, index));
        }
    }
    borders.sort_unstable_by_key(|&(position, _)| position);
    let mut active = Active::default();
    let mut previous = Style::default();
    let mut runs: Vec<Run> = Vec::with_capacity(borders.len() / 2);
    let mut borders = borders.into_iter().peekable();
    while let Some((lower, index)) = borders.next() {
        let Some(&(upper, _)) = borders.peek() else { break };
        if marks[index].lower == lower {
            active.start(index, marks);
        }
        if lower == upper {
            continue;
        }
        let style = active.style(marks, lower);
        style.append(&mut runs, lower, upper, previous);
        previous = style;
    }
    runs
}
