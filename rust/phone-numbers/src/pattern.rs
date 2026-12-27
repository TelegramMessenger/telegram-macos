use std::ops::Range;

const GROUPS: usize = 6;
const DIGITS: &[u8] = b"0-9";

#[derive(Debug)]
pub(crate) struct Pattern(Box<[Step]>);

#[derive(Clone, Copy, Debug)]
enum Step {
    Branch { other: Option<u16> },
    Digits { set: u16, least: u8, most: u8 },
    Group { number: Option<u8>, least: u8, most: u8, after: u16 },
    Ahead { after: u16 },
    LineEnd,
    End,
}

pub(crate) struct Found {
    pub(crate) end: usize,
    groups: [(usize, usize); GROUPS],
}

impl Found {
    pub(crate) fn group(&self, number: usize) -> Range<usize> {
        self.groups.get(number).map_or(0..0, |&(start, end)| start..end)
    }
}

impl Pattern {
    pub(crate) fn new(text: &str) -> Self {
        let mut reader = Reader { rest: text.as_bytes(), steps: Vec::new(), groups: 0 };
        reader.branches();
        Self(reader.steps.into())
    }

    pub(crate) fn at_start(&self, number: &str) -> Option<Found> {
        self.find(number, false)
    }

    pub(crate) fn whole(&self, number: &str) -> Option<Found> {
        self.find(number, true)
    }

    pub(crate) fn is_whole(&self, number: &str) -> bool {
        self.whole(number).is_some()
    }

    fn find(&self, number: &str, whole: bool) -> Option<Found> {
        let mut walk = Walk { steps: &self.0, number: number.as_bytes(), groups: [(0, 0); GROUPS] };
        let end = walk.branches(0, 0, &Next::Done { whole })?;
        Some(Found { end, groups: walk.groups })
    }
}

struct Reader<'a> {
    rest: &'a [u8],
    steps: Vec<Step>,
    groups: u8,
}

impl Reader<'_> {
    fn place(&self) -> u16 {
        u16::try_from(self.steps.len()).unwrap_or(u16::MAX)
    }

    fn skip(&mut self, count: usize) {
        self.rest = self.rest.get(count..).unwrap_or_default();
    }

    fn branches(&mut self) {
        loop {
            let start = self.steps.len();
            self.steps.push(Step::Branch { other: None });
            while !matches!(self.rest, [] | [b'|' | b')', ..]) {
                self.piece();
            }
            self.steps.push(Step::End);
            let has_other = self.rest.starts_with(b"|");
            self.skip(1);
            if !has_other {
                return;
            }
            self.steps[start] = Step::Branch { other: Some(self.place()) };
        }
    }

    fn piece(&mut self) {
        match self.rest {
            [b'(', b'?', b'=', ..] => {
                let start = self.group(3);
                self.steps[start] = Step::Ahead { after: self.place() };
            }
            [b'(', b'?', ..] => self.repeated_group(3, None),
            [b'(', ..] => {
                self.groups += 1;
                self.repeated_group(1, Some(self.groups));
            }
            [b'$', ..] => {
                self.skip(1);
                self.steps.push(Step::LineEnd);
            }
            [b'[', class @ ..] => {
                let length = class.iter().take_while(|&&byte| byte != b']').count();
                self.digits(set(&class[..length]), length + 2);
            }
            [b'\\', ..] => self.digits(set(DIGITS), 2),
            [digit, ..] => self.digits(set(&[*digit]), 1),
            [] => {}
        }
    }

    fn group(&mut self, opening: usize) -> usize {
        let start = self.steps.len();
        self.skip(opening);
        self.steps.push(Step::End);
        self.branches();
        start
    }

    fn repeated_group(&mut self, opening: usize, number: Option<u8>) {
        let start = self.group(opening);
        let (least, most) = self.quantifier();
        self.steps[start] = Step::Group { number, least, most, after: self.place() };
    }

    fn digits(&mut self, set: u16, length: usize) {
        self.skip(length);
        let (least, most) = self.quantifier();
        self.steps.push(Step::Digits { set, least, most });
    }

    fn quantifier(&mut self) -> (u8, u8) {
        let (least, most, length) = match self.rest {
            [b'?', ..] => (0, 1, 1),
            [b'*', ..] => (0, u8::MAX, 1),
            [b'{', bounds @ ..] => {
                let bounds = bounds.split(|&byte| byte == b'}').next().unwrap_or_default();
                let mut ends = bounds.split(|&byte| byte == b',').map(number);
                let least = ends.next().unwrap_or_default();
                (least, ends.next().unwrap_or(least), bounds.len() + 2)
            }
            _ => (1, 1, 0),
        };
        self.skip(length);
        (least, most)
    }
}

fn number(digits: &[u8]) -> u8 {
    digits.iter().fold(0, |number, digit| number * 10 + (digit - b'0'))
}

fn set(class: &[u8]) -> u16 {
    let bit = |digit: u8| 1 << (digit - b'0');
    match class {
        [first, b'-', last, rest @ ..] => (*first..=*last).fold(set(rest), |digits, digit| digits | bit(digit)),
        [b'\\', _, rest @ ..] => set(DIGITS) | set(rest),
        [digit, rest @ ..] => bit(*digit) | set(rest),
        [] => 0,
    }
}

#[derive(Clone, Copy)]
struct Group {
    start: usize,
    number: Option<u8>,
    least: u8,
    most: u8,
    after: u16,
}

enum Next<'a> {
    Done { whole: bool },
    Again { group: Group, count: u8, place: usize, next: &'a Next<'a> },
}

struct Walk<'a> {
    steps: &'a [Step],
    number: &'a [u8],
    groups: [(usize, usize); GROUPS],
}

impl Walk<'_> {
    fn branches(&mut self, mut start: usize, place: usize, next: &Next) -> Option<usize> {
        while let Step::Branch { other } = self.steps[start] {
            let end = self.steps(start + 1, place, next);
            if end.is_some() {
                return end;
            }
            start = other?.into();
        }
        None
    }

    fn steps(&mut self, start: usize, place: usize, next: &Next) -> Option<usize> {
        match self.steps[start] {
            Step::Digits { set, least, most } => {
                let fitting = self.number[place..].iter().take(most.into());
                let longest = fitting.take_while(|&&digit| set >> (digit - b'0') & 1 == 1).count();
                (least.into()..=longest).rev().find_map(|count| self.steps(start + 1, place + count, next))
            }
            Step::Group { number, least, most, after } => {
                self.repeated(Group { start: start + 1, number, least, most, after }, 0, place, next)
            }
            Step::Ahead { after } => {
                self.branches(start + 1, place, &Next::Done { whole: false })?;
                self.steps(after.into(), place, next)
            }
            Step::LineEnd if place < self.number.len() => None,
            Step::LineEnd => self.steps(start + 1, place, next),
            Step::Branch { .. } | Step::End => self.finish(place, next),
        }
    }

    fn repeated(&mut self, group: Group, count: u8, place: usize, next: &Next) -> Option<usize> {
        if count < group.most {
            let groups = self.groups;
            let end = self.branches(group.start, place, &Next::Again { group, count, place, next });
            if end.is_some() {
                return end;
            }
            self.groups = groups;
        }
        if count < group.least { None } else { self.steps(group.after.into(), place, next) }
    }

    fn finish(&mut self, end: usize, next: &Next) -> Option<usize> {
        match *next {
            Next::Done { whole } => (!whole || end == self.number.len()).then_some(end),
            Next::Again { group, count, place, .. } if place == end && count >= group.least => None,
            Next::Again { group, count, place, next } => {
                if let Some(found) = group.number.and_then(|number| self.groups.get_mut(usize::from(number))) {
                    *found = (place, end);
                }
                self.repeated(group, count + 1, end, next)
            }
        }
    }
}
