use std::ops::Range;

const INLINE_GROUPS: usize = 8;
const ANY_BYTE: u16 = 0xFFFF;

pub(crate) struct Groups {
    inline: [(usize, usize); INLINE_GROUPS],
    len: usize,
    extra: Vec<Range<usize>>,
}

impl Groups {
    fn new() -> Self {
        Self { inline: [(0, 0); INLINE_GROUPS], len: 0, extra: Vec::new() }
    }

    fn push(&mut self, range: Range<usize>) {
        if self.len < INLINE_GROUPS {
            self.inline[self.len] = (range.start, range.end);
        } else {
            self.extra.push(range);
        }
        self.len += 1;
    }

    fn pop(&mut self) {
        self.len -= 1;
        if self.len >= INLINE_GROUPS {
            self.extra.pop();
        }
    }

    pub(crate) fn get(&self, index: usize) -> Option<Range<usize>> {
        if index >= self.len {
            return None;
        }
        if index < INLINE_GROUPS {
            let (start, end) = self.inline[index];
            Some(start..end)
        } else {
            self.extra.get(index - INLINE_GROUPS).cloned()
        }
    }
}

pub(crate) struct Found {
    pub(crate) end: usize,
    pub(crate) groups: Groups,
}

#[derive(Clone, Copy)]
enum Op {
    Lit(u8),
    Any,
    Digits(u16),
    Class(u32, u32),
    RepeatLit { byte: u8, min: u32, max: u32 },
    RepeatAny { min: u32, max: u32 },
    RepeatDigits { mask: u16, min: u32, max: u32 },
    RepeatClass { start: u32, len: u32, min: u32, max: u32 },
    End,
    Branch { alt: u32, first: u16 },
    Group { after: u32, first: u16, optional: bool },
    Capture { after: u32, first: u16, optional: bool },
    Lookahead { after: u32 },
    Stop,
}

pub(crate) struct Program {
    ops: Box<[Op]>,
    classes: Box<[u8]>,
}

impl Program {
    pub(crate) fn compile(pattern: &str) -> Self {
        let mut compiler = Compiler { ops: Vec::new(), classes: Vec::new() };
        compiler.compile_branches(pattern.as_bytes());
        Self {
            ops: compiler.ops.into_boxed_slice(),
            classes: compiler.classes.into_boxed_slice(),
        }
    }

    pub(crate) fn at_start(&self, number: &str) -> Option<Found> {
        self.find(number, false)
    }

    pub(crate) fn whole(&self, number: &str) -> Option<Found> {
        self.find(number, true)
    }

    pub(crate) fn matches_start(&self, number: &str) -> bool {
        let mut end = 0;
        let cont = Cont::Done { is_whole: false };
        run(&self.ops, &self.classes, 0, number.as_bytes(), 0, None, &mut end, &cont)
    }

    pub(crate) fn matches_whole(&self, number: &str) -> bool {
        let mut end = 0;
        let cont = Cont::Done { is_whole: true };
        run(&self.ops, &self.classes, 0, number.as_bytes(), 0, None, &mut end, &cont)
    }

    fn find(&self, number: &str, is_whole: bool) -> Option<Found> {
        let mut found = Found { end: 0, groups: Groups::new() };
        let cont = Cont::Done { is_whole };
        run(
            &self.ops,
            &self.classes,
            0,
            number.as_bytes(),
            0,
            Some(&mut found.groups),
            &mut found.end,
            &cont,
        )
        .then_some(found)
    }
}

struct Compiler {
    ops: Vec<Op>,
    classes: Vec<u8>,
}

impl Compiler {
    fn compile_branches(&mut self, mut pattern: &[u8]) -> u16 {
        let (first_branch, rest) = split_top_bar(pattern);
        if rest.is_none() {
            let start = self.ops.len();
            self.compile_seq(first_branch);
            self.ops.push(Op::Stop);
            return first_mask_at(&self.ops, start);
        }
        let mut union = 0u16;
        loop {
            let (branch, tail) = split_top_bar(pattern);
            let br_pc = self.ops.len();
            self.ops.push(Op::Branch { alt: u32::MAX, first: ANY_BYTE });
            let body_start = self.ops.len();
            self.compile_seq(branch);
            self.ops.push(Op::Stop);
            let first = first_mask_at(&self.ops, body_start);
            union |= first;
            let alt = if tail.is_some() { self.ops.len() as u32 } else { u32::MAX };
            self.ops[br_pc] = Op::Branch { alt, first };
            match tail {
                Some(next) => pattern = next,
                None => return union,
            }
        }
    }

    fn compile_seq(&mut self, mut pattern: &[u8]) {
        loop {
            match pattern {
                [] => return,
                [b'$', rest @ ..] => {
                    self.ops.push(Op::End);
                    pattern = rest;
                }
                [b'(', rest @ ..] => {
                    let close = find_close_paren(rest);
                    let inside = &rest[..close];
                    let after_paren = &rest[close + 1..];
                    let (least, _, after) = match after_paren.first() {
                        Some(b'?' | b'*' | b'{') => quantifier(after_paren),
                        _ => (1, 1, after_paren),
                    };
                    let optional = least == 0;
                    let header_pc = self.ops.len();
                    match inside {
                        [b'?', b'=', ahead @ ..] => {
                            self.ops.push(Op::Lookahead { after: 0 });
                            self.compile_branches(ahead);
                            let after_pc = self.ops.len() as u32;
                            self.ops[header_pc] = Op::Lookahead { after: after_pc };
                        }
                        [b'?', b':', body @ ..] => {
                            self.ops.push(Op::Group { after: 0, first: ANY_BYTE, optional });
                            let body_first = self.compile_branches(body);
                            let after_pc = self.ops.len() as u32;
                            let first = if optional { ANY_BYTE } else { body_first };
                            self.ops[header_pc] = Op::Group { after: after_pc, first, optional };
                        }
                        _ => {
                            self.ops.push(Op::Capture { after: 0, first: ANY_BYTE, optional });
                            let body_first = self.compile_branches(inside);
                            let after_pc = self.ops.len() as u32;
                            let first = if optional { ANY_BYTE } else { body_first };
                            self.ops[header_pc] = Op::Capture { after: after_pc, first, optional };
                        }
                    }
                    pattern = after;
                }
                [b'[', rest @ ..] => {
                    let len = rest.iter().take_while(|&&byte| byte != b']').count();
                    let raw = &rest[..len];
                    let after_bracket = &rest[len + 1..];
                    let (min, max, after) = match after_bracket.first() {
                        Some(b'?' | b'*' | b'{') => quantifier(after_bracket),
                        _ => (1, 1, after_bracket),
                    };
                    if let Some(mask) = digit_class_mask(raw) {
                        if min == 1 && max == 1 {
                            self.ops.push(Op::Digits(mask));
                        } else {
                            self.ops.push(Op::RepeatDigits { mask, min, max });
                        }
                    } else {
                        let with_close = &rest[..=len];
                        let start = self.classes.len() as u32;
                        self.classes.extend_from_slice(with_close);
                        let class_len = with_close.len() as u32;
                        if min == 1 && max == 1 {
                            self.ops.push(Op::Class(start, class_len));
                        } else {
                            self.ops.push(Op::RepeatClass { start, len: class_len, min, max });
                        }
                    }
                    pattern = after;
                }
                [b'\\', _, rest @ ..] => {
                    let (min, max, after) = match rest.first() {
                        Some(b'?' | b'*' | b'{') => quantifier(rest),
                        _ => (1, 1, rest),
                    };
                    if min == 1 && max == 1 {
                        self.ops.push(Op::Any);
                    } else {
                        self.ops.push(Op::RepeatAny { min, max });
                    }
                    pattern = after;
                }
                [byte, rest @ ..] => {
                    let (min, max, after) = match rest.first() {
                        Some(b'?' | b'*' | b'{') => quantifier(rest),
                        _ => (1, 1, rest),
                    };
                    if min == 1 && max == 1 {
                        self.ops.push(Op::Lit(*byte));
                    } else {
                        self.ops.push(Op::RepeatLit { byte: *byte, min, max });
                    }
                    pattern = after;
                }
            }
        }
    }
}

#[inline]
fn first_mask_at(ops: &[Op], pc: usize) -> u16 {
    match ops[pc] {
        Op::Lit(byte) if byte.is_ascii_digit() => 1u16 << (byte - b'0'),
        Op::Digits(mask) => mask,
        Op::RepeatLit { byte, min, .. } if min > 0 && byte.is_ascii_digit() => 1u16 << (byte - b'0'),
        Op::RepeatDigits { mask, min, .. } if min > 0 => mask,
        Op::Branch { .. } => {
            let mut union = 0u16;
            let mut cur = pc;
            while let Op::Branch { alt, first } = ops[cur] {
                union |= first;
                if alt == u32::MAX {
                    break;
                }
                cur = alt as usize;
            }
            union
        }
        Op::Group { first, .. } | Op::Capture { first, .. } => first,
        Op::Lookahead { after } => first_mask_at(ops, after as usize),
        _ => ANY_BYTE,
    }
}

#[inline]
fn first_ok(first: u16, number: &[u8], place: usize) -> bool {
    if first == ANY_BYTE {
        return true;
    }
    let Some(&byte) = number.get(place) else { return false };
    let offset = byte.wrapping_sub(b'0');
    offset < 10 && (first & (1u16 << offset)) != 0
}

#[inline]
fn split_top_bar(pattern: &[u8]) -> (&[u8], Option<&[u8]>) {
    let mut depth = 0i32;
    let mut index = 0;
    while index < pattern.len() {
        match pattern[index] {
            b'(' => depth += 1,
            b')' => depth -= 1,
            b'|' if depth == 0 => return (&pattern[..index], Some(&pattern[index + 1..])),
            _ => {}
        }
        index += 1;
    }
    (pattern, None)
}

#[inline]
fn find_close_paren(pattern: &[u8]) -> usize {
    let mut depth = 1i32;
    let mut index = 0;
    while index < pattern.len() {
        match pattern[index] {
            b'(' => depth += 1,
            b')' => {
                depth -= 1;
                if depth == 0 {
                    return index;
                }
            }
            _ => {}
        }
        index += 1;
    }
    pattern.len()
}

fn digit_class_mask(mut digits: &[u8]) -> Option<u16> {
    let mut mask = 0u16;
    while let Some(&first) = digits.first() {
        if digits.len() >= 3 && digits[1] == b'-' {
            let last = digits[2];
            if first.is_ascii_digit() && last.is_ascii_digit() {
                if first <= last {
                    let lo = first - b'0';
                    let hi = last - b'0';
                    mask |= ((1u16 << (hi - lo + 1)) - 1) << lo;
                }
                digits = &digits[3..];
                continue;
            }
            return None;
        }
        if first.is_ascii_digit() {
            mask |= 1u16 << (first - b'0');
            digits = &digits[1..];
        } else {
            return None;
        }
    }
    Some(mask)
}

#[inline]
fn class_has(mut digits: &[u8], digit: u8) -> bool {
    while let Some(&first) = digits.first() {
        if first == b'\\' {
            return true;
        }
        if digits.len() >= 3 && digits[1] == b'-' {
            if (first..=digits[2]).contains(&digit) {
                return true;
            }
            digits = &digits[3..];
        } else {
            if first == digit {
                return true;
            }
            digits = &digits[1..];
        }
    }
    false
}

#[inline]
fn quantifier(pattern: &[u8]) -> (u32, u32, &[u8]) {
    match pattern {
        [b'?', rest @ ..] => (0, 1, rest),
        [b'*', rest @ ..] => (0, u32::MAX, rest),
        [b'{', rest @ ..] => {
            let mut parts = rest.splitn(2, |&byte| byte == b'}');
            let mut bounds = parts.next().unwrap_or_default().split(|&byte| byte == b',').map(count);
            let least = bounds.next().unwrap_or_default();
            (least, bounds.next().unwrap_or(least), parts.next().unwrap_or_default())
        }
        _ => (1, 1, pattern),
    }
}

#[inline]
fn count(digits: &[u8]) -> u32 {
    digits.iter().fold(0u32, |count, digit| count.saturating_mul(10).saturating_add(u32::from(digit - b'0')))
}

enum Cont<'a> {
    Done { is_whole: bool },
    After { pc: usize, outer: &'a Cont<'a> },
    CloseCapture { start: usize, pc: usize, outer: &'a Cont<'a> },
}

#[inline]
fn apply_cont(
    ops: &[Op],
    classes: &[u8],
    cont: &Cont<'_>,
    number: &[u8],
    place: usize,
    groups: Option<&mut Groups>,
    end_out: &mut usize,
) -> bool {
    match cont {
        Cont::Done { is_whole } => {
            *end_out = place;
            !*is_whole || place == number.len()
        }
        Cont::After { pc, outer } => run(ops, classes, *pc, number, place, groups, end_out, outer),
        Cont::CloseCapture { start, pc, outer } => match groups {
            Some(groups) => {
                groups.push(*start..place);
                let ok = run(ops, classes, *pc, number, place, Some(groups), end_out, outer);
                if !ok {
                    groups.pop();
                }
                ok
            }
            None => run(ops, classes, *pc, number, place, None, end_out, outer),
        },
    }
}

#[inline]
fn run_repeat(
    ops: &[Op],
    classes: &[u8],
    next_pc: usize,
    number: &[u8],
    place: usize,
    min: usize,
    fitting: usize,
    mut groups: Option<&mut Groups>,
    end_out: &mut usize,
    cont: &Cont<'_>,
) -> bool {
    for count in (min..=fitting).rev() {
        if run(ops, classes, next_pc, number, place + count, groups.as_deref_mut(), end_out, cont) {
            return true;
        }
    }
    false
}

fn run(
    ops: &[Op],
    classes: &[u8],
    mut pc: usize,
    number: &[u8],
    mut place: usize,
    mut groups: Option<&mut Groups>,
    end_out: &mut usize,
    cont: &Cont<'_>,
) -> bool {
    loop {
        match ops[pc] {
            Op::Lit(byte) => {
                if number.get(place) != Some(&byte) {
                    return false;
                }
                place += 1;
                pc += 1;
            }
            Op::Any => {
                if place >= number.len() {
                    return false;
                }
                place += 1;
                pc += 1;
            }
            Op::Digits(mask) => {
                let Some(&byte) = number.get(place) else { return false };
                let offset = byte.wrapping_sub(b'0');
                if offset >= 10 || (mask & (1u16 << offset)) == 0 {
                    return false;
                }
                place += 1;
                pc += 1;
            }
            Op::Class(start, len) => {
                let Some(&byte) = number.get(place) else { return false };
                if !class_has(&classes[start as usize..(start + len) as usize], byte) {
                    return false;
                }
                place += 1;
                pc += 1;
            }
            Op::RepeatLit { byte, min, max } => {
                let min = min as usize;
                let max = if max == u32::MAX { usize::MAX } else { max as usize };
                let limit = (number.len() - place).min(max);
                if min > limit {
                    return false;
                }
                if min == max {
                    for &current in &number[place..place + min] {
                        if current != byte {
                            return false;
                        }
                    }
                    place += min;
                    pc += 1;
                } else {
                    let mut fitting = 0;
                    while fitting < limit && number[place + fitting] == byte {
                        fitting += 1;
                    }
                    if fitting < min {
                        return false;
                    }
                    return run_repeat(ops, classes, pc + 1, number, place, min, fitting, groups, end_out, cont);
                }
            }
            Op::RepeatAny { min, max } => {
                let min = min as usize;
                let max = if max == u32::MAX { usize::MAX } else { max as usize };
                let limit = (number.len() - place).min(max);
                if min > limit {
                    return false;
                }
                if min == max {
                    place += min;
                    pc += 1;
                } else {
                    return run_repeat(ops, classes, pc + 1, number, place, min, limit, groups, end_out, cont);
                }
            }
            Op::RepeatDigits { mask, min, max } => {
                let min = min as usize;
                let max = if max == u32::MAX { usize::MAX } else { max as usize };
                let limit = (number.len() - place).min(max);
                if min > limit {
                    return false;
                }
                if min == max {
                    for &current in &number[place..place + min] {
                        let offset = current.wrapping_sub(b'0');
                        if offset >= 10 || (mask & (1u16 << offset)) == 0 {
                            return false;
                        }
                    }
                    place += min;
                    pc += 1;
                } else {
                    let mut fitting = 0;
                    while fitting < limit {
                        let offset = number[place + fitting].wrapping_sub(b'0');
                        if offset >= 10 || (mask & (1u16 << offset)) == 0 {
                            break;
                        }
                        fitting += 1;
                    }
                    if fitting < min {
                        return false;
                    }
                    return run_repeat(ops, classes, pc + 1, number, place, min, fitting, groups, end_out, cont);
                }
            }
            Op::RepeatClass { start, len, min, max } => {
                let min = min as usize;
                let max = if max == u32::MAX { usize::MAX } else { max as usize };
                let limit = (number.len() - place).min(max);
                if min > limit {
                    return false;
                }
                let class = &classes[start as usize..(start + len) as usize];
                if min == max {
                    for &current in &number[place..place + min] {
                        if !class_has(class, current) {
                            return false;
                        }
                    }
                    place += min;
                    pc += 1;
                } else {
                    let mut fitting = 0;
                    while fitting < limit && class_has(class, number[place + fitting]) {
                        fitting += 1;
                    }
                    if fitting < min {
                        return false;
                    }
                    return run_repeat(ops, classes, pc + 1, number, place, min, fitting, groups, end_out, cont);
                }
            }
            Op::End => {
                if place != number.len() {
                    return false;
                }
                pc += 1;
            }
            Op::Branch { alt, first } => {
                if first_ok(first, number, place)
                    && run(ops, classes, pc + 1, number, place, groups.as_deref_mut(), end_out, cont)
                {
                    return true;
                }
                if alt == u32::MAX {
                    return false;
                }
                pc = alt as usize;
            }
            Op::Group { after, first, optional } => {
                let after = after as usize;
                let inner = Cont::After { pc: after, outer: cont };
                let matched = (optional || first_ok(first, number, place))
                    && run(ops, classes, pc + 1, number, place, groups.as_deref_mut(), end_out, &inner);
                if matched {
                    return true;
                }
                if !optional {
                    return false;
                }
                pc = after;
            }
            Op::Capture { after, first, optional } => {
                let after = after as usize;
                let inner = Cont::CloseCapture { start: place, pc: after, outer: cont };
                let matched = (optional || first_ok(first, number, place))
                    && run(ops, classes, pc + 1, number, place, groups.as_deref_mut(), end_out, &inner);
                if matched {
                    return true;
                }
                if !optional {
                    return false;
                }
                pc = after;
            }
            Op::Lookahead { after } => {
                let mut look_end = 0;
                let look = Cont::Done { is_whole: false };
                if !run(ops, classes, pc + 1, number, place, groups.as_deref_mut(), &mut look_end, &look) {
                    return false;
                }
                pc = after as usize;
            }
            Op::Stop => return apply_cont(ops, classes, cont, number, place, groups, end_out),
        }
    }
}
