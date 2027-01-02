use crate::{
    Bytes,
    budget::{Budget, Hold, nearest},
    matrix::Matrix,
    names::GLYPHS,
};
use path_raster::{Contours, Point, STANDARD_NAMES, cff, uint};
use std::{
    borrow::Cow,
    cell::OnceCell,
    collections::{BTreeMap, HashMap, hash_map::Entry},
    ops::{Range, RangeInclusive},
    rc::Rc,
};

const EXPERT_CODES: [RangeInclusive<usize>; 16] = [
    32..=34,
    36..=63,
    65..=69,
    73..=73,
    76..=79,
    82..=84,
    86..=91,
    93..=126,
    161..=163,
    166..=170,
    172..=172,
    175..=175,
    178..=179,
    182..=184,
    188..=197,
    200..=255,
];
const EXPERT_NAMES: [RangeInclusive<u32>; 17] = [
    0..=1,
    229..=238,
    13..=15,
    99..=99,
    239..=248,
    27..=28,
    249..=266,
    109..=110,
    267..=318,
    158..=158,
    155..=155,
    163..=163,
    319..=326,
    150..=150,
    164..=164,
    169..=169,
    327..=378,
];
const FEWER_EXPERT_NAMES: [RangeInclusive<u32>; 23] = [
    0..=1,
    231..=232,
    235..=238,
    13..=15,
    99..=99,
    239..=248,
    27..=28,
    249..=251,
    253..=266,
    109..=110,
    267..=270,
    272..=272,
    300..=302,
    305..=305,
    314..=315,
    158..=158,
    155..=155,
    163..=163,
    320..=326,
    150..=150,
    164..=164,
    169..=169,
    327..=346,
];

pub(super) const MOST_STEPS: i32 = 1 << 16;
const MOST_SUBROUTINES: usize = 1 << 18;
type Index = Vec<Range<usize>>;
type Dictionary = BTreeMap<usize, Vec<f64>>;

pub(super) fn font_matrix() -> Matrix {
    Matrix::new([0.001, 0.0, 0.0, 0.001, 0.0, 0.0])
}

pub(super) fn add(a: Point, b: Point) -> Point {
    [a[0] + b[0], a[1] + b[1]]
}

pub(super) fn sub(a: Point, b: Point) -> Point {
    [a[0] - b[0], a[1] - b[1]]
}

#[derive(Default)]
pub(super) struct Pen {
    pub at: Point,
    points: Vec<Point>,
    starts: Vec<usize>,
    open: bool,
}

impl Pen {
    pub fn start(&mut self, at: Point) {
        self.at = at;
        self.open = false;
    }

    fn open(&mut self) {
        if !self.open {
            self.open = true;
            self.starts.push(self.points.len());
            self.points.push(self.at);
        }
    }

    pub fn line(&mut self, step: Point) {
        self.open();
        self.at = add(self.at, step);
        let start = self.points[self.points.len() - 1];
        let third = sub(self.at, start).map(|v| v / 3.0);
        self.points.extend([add(start, third), sub(self.at, third), self.at]);
    }

    pub fn curve(&mut self, [a, b, c, d, e, f]: [f64; 6]) {
        self.open();
        let first = add(self.at, [a, b]);
        let second = add(first, [c, d]);
        self.at = add(second, [e, f]);
        self.points.extend([first, second, self.at]);
    }

    pub fn finish(mut self, matrix: Matrix) -> Contours {
        for point in &mut self.points {
            *point = matrix.apply(*point);
        }
        Contours::from_parts(self.points, self.starts).unwrap_or_default()
    }
}

fn whole(n: f64) -> i64 {
    if n.is_finite() { nearest(n, -1_000_000_000, 1_000_000_000) } else { 0 }
}

fn index(bytes: &[u8], start: i64, budget: &mut Budget<'_>) -> Option<(Index, usize)> {
    cff::index(
        bytes,
        usize::try_from(start).ok()?,
        |n| budget.charge(n, 16),
        |range| (range.start <= bytes.len()).then_some(range.start..range.end.min(bytes.len())),
    )
}

fn dictionary(bytes: &[u8], budget: &mut Budget<'_>) -> Dictionary {
    let bytes = &bytes[..bytes.len().min(1 << 16)];
    if !budget.charge(bytes.len(), 16) {
        return Dictionary::new();
    }
    cff::dictionary(bytes, 0..bytes.len(), true, 512, |byte, at| {
        if byte != 30 {
            return cff::integer(bytes, byte, at, Some(0)).map(f64::from);
        }
        let mut text = String::new();
        'digits: while let Some(&pair) = bytes.get(*at) {
            *at += 1;
            for digit in [pair >> 4, pair & 15] {
                match digit {
                    0..=9 => text.push(char::from(b'0' + digit)),
                    10 => text.push('.'),
                    11 => text.push('e'),
                    12 => text.push_str("e-"),
                    14 => text.push('-'),
                    _ => break 'digits,
                }
            }
        }
        Some(text.parse().unwrap_or(0.0))
    })
    .unwrap_or_default()
}

fn operand(values: &Dictionary, key: usize) -> Option<i64> {
    Some(whole(*values.get(&key)?.first()?))
}

fn matrix(values: &Dictionary) -> Option<Matrix> {
    Some(Matrix::new(values.get(&1207)?.as_slice().try_into().ok()?))
}

fn local_subroutines(bytes: &[u8], values: &Dictionary, budget: &mut Budget<'_>) -> Option<Index> {
    let [size, offset] = values.get(&18)?.as_slice() else { return None };
    let start = usize::try_from(whole(*offset)).ok()?;
    let length = usize::try_from(whole(*size)).ok()?;
    let private = dictionary(bytes.get(start..(start + length).min(bytes.len()))?, budget);
    Some(index(bytes, start as i64 + operand(&private, 19)?, budget)?.0)
}

fn read_owners(bytes: &[u8], start: i64, count: usize) -> Vec<u8> {
    let mut owners = vec![0; count];
    if start <= 0 {
        return owners;
    }
    let start = start as usize;
    match bytes.get(start) {
        Some(0) => {
            let n = count.min(bytes.len() - start - 1);
            owners[..n].copy_from_slice(&bytes[start + 1..start + 1 + n]);
        }
        Some(3) => {
            if let Some(n) = uint(bytes, start + 1, 2) {
                for part in bytes[start + 3..].windows(5).step_by(3).take(n) {
                    let from = usize::from(u16::from_be_bytes([part[0], part[1]]));
                    let to = usize::from(u16::from_be_bytes([part[3], part[4]]));
                    if from > to {
                        break;
                    }
                    owners[from.min(count)..to.min(count)].fill(part[2]);
                }
            }
        }
        _ => {}
    }
    owners
}

pub(super) struct Compact<'a> {
    file: Bytes<'a>,
    strings: Index,
    shared: Index,
    local: Vec<Index>,
    owners: Vec<u8>,
    matrices: Vec<Matrix>,
    matrix: Matrix,
    pub is_keyed: bool,
    codes: HashMap<usize, usize>,
    glyphs: HashMap<usize, usize>,
    names: HashMap<Cow<'static, str>, usize>,
    reverse: OnceCell<HashMap<usize, String>>,
    _hold: Hold,
}

impl<'a> Compact<'a> {
    pub fn new(file: Bytes<'a>, budget: &mut Budget<'_>) -> Option<Self> {
        let header = i64::from(*file.get(2)?);
        let (_, after_names) = index(&file, header, budget)?;
        let (tops, after_tops) = index(&file, after_names as i64, budget)?;
        let top = tops.first()?;
        let (custom, after_strings) = index(&file, after_tops as i64, budget)?;
        let (shared, _) = index(&file, after_strings as i64, budget)?;
        let values = dictionary(&file[top.clone()], budget);
        let (strings, _) = index(&file, operand(&values, 17)?, budget)?;
        if strings.is_empty() {
            return None;
        }
        let is_keyed = values.contains_key(&1230);
        let mut transform = matrix(&values).unwrap_or_else(font_matrix);
        let mut local = Vec::new();
        let mut matrices = Vec::new();
        let owners;
        let mut subroutines = 0;
        if is_keyed && let Some((parts, _)) = operand(&values, 1236).and_then(|at| index(&file, at, budget)) {
            for part in parts.into_iter().take(256) {
                if subroutines >= MOST_SUBROUTINES {
                    break;
                }
                let inner = dictionary(&file[part], budget);
                let own = local_subroutines(&file, &inner, budget).unwrap_or_default();
                subroutines += own.len();
                local.push(own);
                matrices.push(matrix(&inner).unwrap_or_default());
            }
            if !values.contains_key(&1207) && matrices.iter().any(|m| m.0[0].abs() < 0.1) {
                transform = Matrix::default();
            }
            owners = read_owners(&file, operand(&values, 1237).unwrap_or(0), strings.len());
        } else {
            let own = local_subroutines(&file, &values, budget).unwrap_or_default();
            subroutines = own.len();
            local.push(own);
            owners = Vec::new();
        }
        let kinds = match operand(&values, 15).unwrap_or(0) {
            0 => (0..strings.len().min(229) as u32).collect(),
            1 if !is_keyed => EXPERT_NAMES.into_iter().flatten().collect(),
            2 if !is_keyed => FEWER_EXPERT_NAMES.into_iter().flatten().collect(),
            ..=2 => vec![0],
            start => cff::charset(&file, start as usize, strings.len()),
        };
        let mut glyphs = HashMap::with_capacity(kinds.len());
        let mut names = HashMap::new();
        for (glyph, kind) in kinds.into_iter().take(strings.len()).enumerate() {
            let kind = kind as usize;
            let Entry::Vacant(slot) = glyphs.entry(kind) else { continue };
            slot.insert(glyph);
            if !is_keyed {
                let name = if let Some(&name) = STANDARD_NAMES.get(kind) {
                    Cow::Borrowed(name)
                } else if let Some(range) = kind.checked_sub(STANDARD_NAMES.len()).and_then(|i| custom.get(i)) {
                    Cow::Owned(String::from_utf8_lossy(&file[range.clone()]).into_owned())
                } else {
                    Cow::Borrowed("")
                };
                names.entry(name).or_insert(glyph);
            }
        }
        let hold = budget
            .hold((strings.len() + shared.len() + subroutines + glyphs.len() + owners.len()) * 48 + names.len() * 96)?;
        let mut font = Self {
            file,
            strings,
            shared,
            local,
            owners,
            matrices,
            matrix: transform,
            is_keyed,
            codes: HashMap::new(),
            glyphs,
            names,
            reverse: OnceCell::new(),
            _hold: hold,
        };
        if !is_keyed {
            font.read_codes(operand(&values, 16).unwrap_or(0));
        }
        Some(font)
    }

    fn read_codes(&mut self, start: i64) {
        if start == 1 {
            for (code, kind) in EXPERT_CODES.into_iter().flatten().zip(EXPERT_NAMES.into_iter().flatten().skip(1)) {
                if let Some(&glyph) = self.glyphs.get(&(kind as usize)) {
                    self.codes.insert(code, glyph);
                }
            }
            return;
        }
        if start <= 0 {
            for (code, name) in GLYPHS.standard_codes.iter().enumerate() {
                if let Some(glyph) = name.and_then(|n| self.named(n)) {
                    self.codes.insert(code, glyph);
                }
            }
            return;
        }
        let start = start as usize;
        let Some(&[format, count]) = self.file.get(start..start + 2) else { return };
        let (mut at, mut glyph) = (start + 2, 1);
        for _ in 0..count {
            let Some(&first) = self.file.get(at) else { return };
            at += 1;
            let extra = if format & 127 == 0 {
                0
            } else {
                at += 1;
                self.file.get(at - 1).copied().unwrap_or(0)
            };
            for code in usize::from(first)..=usize::from(first) + usize::from(extra) {
                self.codes.insert(code, glyph);
                glyph += 1;
            }
        }
        if format & 128 != 0
            && let Some(&n) = self.file.get(at)
        {
            for part in self.file[at + 1..].as_chunks::<3>().0.iter().take(usize::from(n)) {
                let kind = usize::from(u16::from_be_bytes([part[1], part[2]]));
                if let Some(&glyph) = self.glyphs.get(&kind) {
                    self.codes.insert(usize::from(part[0]), glyph);
                }
            }
        }
    }

    pub fn count(&self) -> usize {
        self.strings.len()
    }

    /// The text of the glyph with this number, read from its name in the charset (fonts without names give none).
    pub fn text_of(&self, glyph: usize, budget: &mut Budget<'_>) -> Option<Rc<str>> {
        if !budget.charge(self.names.len(), 1) {
            return None;
        }
        let reverse = self
            .reverse
            .get_or_init(|| self.names.iter().filter_map(|(name, &glyph)| Some((glyph, GLYPHS.text(name)?))).collect());
        reverse.get(&glyph).map(|text| Rc::from(text.as_str()))
    }

    pub fn named(&self, name: &str) -> Option<usize> {
        self.names.get(name).copied()
    }

    pub fn keyed(&self, key: usize) -> Option<usize> {
        if self.is_keyed { self.glyphs.get(&key).copied() } else { (key < self.count()).then_some(key) }
    }

    pub fn code(&self, code: usize) -> Option<usize> {
        self.codes.get(&code).copied()
    }

    pub fn outline(&self, glyph: usize, budget: &mut Budget<'_>) -> Contours {
        if glyph >= self.count() || budget.left() == 0 {
            return Contours::new();
        }
        let owner = usize::from(self.owners.get(glyph).copied().unwrap_or(0));
        let local = self.local.get(owner).map_or(&[][..], Vec::as_slice);
        let mut pen = Pen::default();
        let mut room = MOST_STEPS;
        self.run(glyph, local, &mut pen, &mut room, false);
        budget.charge((MOST_STEPS - room) as usize, 32);
        pen.finish(self.matrices.get(owner).copied().unwrap_or_default() * self.matrix)
    }

    fn run(&self, glyph: usize, local: &[Range<usize>], pen: &mut Pen, room: &mut i32, component: bool) {
        let mut code = &self.file[self.strings[glyph].clone()];
        let mut at = 0;
        let mut calls = Vec::new();
        let mut held = [0.0; 32];
        let mut stack = Vec::with_capacity(16);
        let mut hints = 0;
        while *room > 0 && stack.len() <= 256 {
            *room -= 1;
            let Some(&byte) = code.get(at) else {
                let Some(last) = calls.pop() else { return };
                (code, at) = last;
                continue;
            };
            at += 1;
            match byte {
                28 | 32..=254 => {
                    if let Some(n) = cff::integer(code, byte, &mut at, Some(0)) {
                        stack.push(f64::from(n));
                    }
                    continue;
                }
                255 => {
                    stack.push(f64::from(uint(code, at, 4).unwrap_or(0) as i32) / 65536.0);
                    at += 4;
                    continue;
                }
                1 | 3 | 18 | 19 | 20 | 23 => {
                    hints += stack.len() / 2;
                    if matches!(byte, 19 | 20) {
                        at += hints.div_ceil(8);
                    }
                }
                4 | 21 | 22 => {
                    let skip = stack.len().saturating_sub(if byte == 21 { 2 } else { 1 });
                    let value = |i| stack.get(skip + i).copied().unwrap_or(0.0);
                    let step = match byte {
                        4 => [0.0, value(0)],
                        21 => [value(0), value(1)],
                        _ => [value(0), 0.0],
                    };
                    pen.start(add(pen.at, step));
                }
                5..=7 => cff::lines(byte, &stack, |step| pen.line(step)),
                8 | 24 | 25 => {
                    let mut rest = stack.as_slice();
                    if byte == 25 {
                        while rest.len() >= 8 {
                            pen.line([rest[0], rest[1]]);
                            rest = &rest[2..];
                        }
                    }
                    let (curves, rest) = rest.as_chunks::<6>();
                    for &steps in curves {
                        pen.curve(steps);
                    }
                    if byte == 24 && rest.len() >= 2 {
                        pen.line([rest[0], rest[1]]);
                    }
                }
                26 | 27 => {
                    let skip = usize::from(!stack.len().is_multiple_of(4));
                    let mut side = if skip == 1 { stack[0] } else { 0.0 };
                    for &[a, b, c, d] in stack[skip..].as_chunks::<4>().0 {
                        pen.curve(if byte == 26 { [side, a, b, c, 0.0, d] } else { [a, side, b, c, d, 0.0] });
                        side = 0.0;
                    }
                }
                30 | 31 => cff::alternating_curves(byte, &stack, |steps| pen.curve(steps)),
                10 | 29 => {
                    let list = if byte == 10 { local } else { &self.shared };
                    let which = whole(stack.pop().unwrap_or(0.0)) + i64::from(cff::bias(list.len()));
                    let Some(range) = list.get(which as usize) else { return };
                    if calls.len() >= 16 {
                        return;
                    }
                    calls.push((code, at));
                    code = &self.file[range.clone()];
                    at = 0;
                    continue;
                }
                11 => {
                    let Some(last) = calls.pop() else { return };
                    (code, at) = last;
                    continue;
                }
                14 => {
                    if !component && let [.., dx, dy, base, accent] = stack.as_slice() {
                        for (code, origin) in [(*base, [0.0; 2]), (*accent, [*dx, *dy])] {
                            let Some(&Some(name)) = GLYPHS.standard_codes.get(whole(code) as usize) else { continue };
                            if let Some(id) = self.named(name) {
                                pen.start(origin);
                                self.run(id, local, pen, room, true);
                            }
                        }
                    }
                    return;
                }
                12 => {
                    let word = code.get(at).copied().unwrap_or(0);
                    at += 1;
                    if (34..=37).contains(&word) {
                        flex(word, &stack, pen);
                    } else {
                        *room -= (stack.len() / 8) as i32;
                        calculate(word, &mut stack, &mut held);
                        continue;
                    }
                }
                _ => {}
            }
            stack.clear();
        }
    }
}

fn flex(word: u8, stack: &[f64], pen: &mut Pen) {
    let v = |i: usize| stack.get(i).copied().unwrap_or(0.0);
    match word {
        34 => {
            pen.curve([v(0), 0.0, v(1), v(2), v(3), 0.0]);
            pen.curve([v(4), 0.0, v(5), -v(2), v(6), 0.0]);
        }
        35 => {
            pen.curve([v(0), v(1), v(2), v(3), v(4), v(5)]);
            pen.curve([v(6), v(7), v(8), v(9), v(10), v(11)]);
        }
        36 => {
            pen.curve([v(0), v(1), v(2), v(3), v(4), 0.0]);
            pen.curve([v(5), 0.0, v(6), v(7), v(8), -(v(1) + v(3) + v(7))]);
        }
        _ => {
            let x = v(0) + v(2) + v(4) + v(6) + v(8);
            let y = v(1) + v(3) + v(5) + v(7) + v(9);
            let [dx, dy] = if x.abs() > y.abs() { [v(10), -y] } else { [-x, v(10)] };
            pen.curve([v(0), v(1), v(2), v(3), v(4), v(5)]);
            pen.curve([v(6), v(7), v(8), v(9), dx, dy]);
        }
    }
}

fn calculate(word: u8, stack: &mut Vec<f64>, held: &mut [f64; 32]) {
    let mut pop = || stack.pop().unwrap_or(0.0);
    let result = match word {
        9 => pop().abs(),
        3 | 4 | 10..=12 | 15 | 24 => {
            let second = pop();
            let first = pop();
            match word {
                10 => first + second,
                11 => first - second,
                12 => {
                    if second == 0.0 {
                        0.0
                    } else {
                        first / second
                    }
                }
                24 => first * second,
                3 => f64::from(first != 0.0 && second != 0.0),
                4 => f64::from(first != 0.0 || second != 0.0),
                _ => f64::from(first == second),
            }
        }
        5 => f64::from(pop() == 0.0),
        14 => -pop(),
        18 => {
            pop();
            return;
        }
        20 => {
            let index = whole(pop()) as usize;
            let value = pop();
            if let Some(slot) = held.get_mut(index) {
                *slot = value;
            }
            return;
        }
        21 => held.get(whole(pop()) as usize).copied().unwrap_or(0.0),
        22 => {
            let second = pop();
            let first = pop();
            let other = pop();
            let value = pop();
            if first <= second { value } else { other }
        }
        23 => 0.5,
        26 => {
            let value = pop();
            if value >= 0.0 { value.sqrt() } else { 0.0 }
        }
        27 => stack.last().copied().unwrap_or(0.0),
        28 => {
            let n = stack.len();
            if n > 1 {
                stack.swap(n - 1, n - 2);
            }
            return;
        }
        29 => {
            let index = whole(pop()).max(0) as usize;
            stack.iter().rev().nth(index).copied().unwrap_or(0.0)
        }
        30 => {
            let turn = whole(pop());
            let size = whole(pop());
            if size > 0 && size as usize <= stack.len() {
                let start = stack.len() - size as usize;
                stack[start..].rotate_right(turn.rem_euclid(size) as usize);
            }
            return;
        }
        _ => {
            stack.clear();
            return;
        }
    };
    stack.push(result);
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::budget::{MOST_HELD, PAGE_WORK};

    fn font(code: &[u8]) -> Vec<u8> {
        let mut bytes = vec![
            1, 0, 4, 1, 0, 1, 1, 1, 2, 84, 0, 1, 1, 1, 5, 168, 15, 171, 17, 0, 0, 0, 1, 1, 1, 4, 32, 29, 11, 0, 0, 34,
            0, 2, 2, 0, 1, 0, 2, 255, 255, 14,
        ];
        bytes.extend_from_slice(code);
        bytes
    }

    #[test]
    fn expert_fonts_know_their_names_and_codes() {
        let mut budget = Budget::new(PAGE_WORK, &|| false);
        for (kind, name) in [(266u16, "ff"), (267, "ffi"), (240, "oneoldstyle"), (274, "Asmall")] {
            let mut bytes = font(&[14]);
            bytes[30..32].copy_from_slice(&kind.to_be_bytes());
            let face = Compact::new(Bytes::new(&bytes), &mut budget).unwrap();
            assert_eq!(face.named(name), Some(1), "{name}");
        }
        for charset in [140, 141] {
            let mut bytes = font(&[14]);
            bytes[15] = charset;
            let face = Compact::new(Bytes::new(&bytes), &mut budget).unwrap();
            assert_eq!(face.named("space"), Some(1), "{charset}");
        }
    }

    #[test]
    fn clipped_last_charstring_uses_cubic_line_points() {
        let bytes = font(&[139, 139, 21, 142, 143, 5, 14]);
        let mut budget = Budget::new(PAGE_WORK, &|| false);
        let face = Compact::new(Bytes::new(&bytes), &mut budget).unwrap();
        assert_eq!(face.named("A"), Some(1));
        assert_eq!(face.code(65), Some(1));
        assert_eq!(face.keyed(2), None);
        assert_eq!(budget.left(), PAGE_WORK - 9 * 16);
        let contours = face.outline(1, &mut budget);
        assert_eq!(contours.len(), 1);
        assert_eq!(contours.points()[0], [0.0; 2]);
        assert_eq!(contours.points()[1], [0.001, (4.0 / 3.0) * 0.001]);
        assert_eq!(contours.points()[2], [0.002, (4.0 - 4.0 / 3.0) * 0.001]);
        assert_eq!(contours.points()[3], [0.003, 0.004]);
        assert_eq!(budget.left(), PAGE_WORK - 9 * 16 - 7 * 32);
        assert!(budget.hold(MOST_HELD - 431).is_none());
        drop(face);
        assert!(budget.hold(MOST_HELD).is_some());
    }

    #[test]
    fn every_move_may_repeat_the_width() {
        let outline = |code: &[u8]| {
            let mut budget = Budget::new(PAGE_WORK, &|| false);
            let bytes = font(code);
            Compact::new(Bytes::new(&bytes), &mut budget).unwrap().outline(1, &mut budget)
        };
        let plain = outline(&[140, 141, 21, 142, 6, 143, 144, 21, 142, 6, 145, 4, 142, 6, 146, 22, 142, 6, 14]);
        let repeated = outline(&[
            199, 140, 141, 21, 142, 6, 199, 143, 144, 21, 142, 6, 199, 145, 4, 142, 6, 199, 146, 22, 142, 6, 14,
        ]);
        assert_eq!(repeated, plain);
        assert_eq!(repeated.len(), 4);
    }

    #[test]
    fn subroutine_depth_operand_limit_and_exhaustion() {
        let mut budget = Budget::new(PAGE_WORK, &|| false);
        let mut recursive = vec![15; 65531];
        recursive.extend([32, 29]);
        let mut rotate = vec![139; 256];
        rotate.extend([12, 28].repeat(2000));
        let counted = 256 + (MOST_STEPS as usize - 256).div_ceil(33) * 33;
        for (program, steps) in
            [(vec![32, 29, 14], 34), (vec![139; 257], 257), (recursive, MOST_STEPS as usize), (rotate, counted)]
        {
            let bytes = font(&program);
            let face = Compact::new(Bytes::new(&bytes), &mut budget).unwrap();
            let start = budget.left();
            assert!(face.outline(1, &mut budget).is_empty());
            assert_eq!(start - budget.left(), steps * 32);
        }
        let bytes = font(&[142, 143, 5, 14]);
        let mut short = Budget::new(9 * 16, &|| false);
        assert!(Compact::new(Bytes::new(&bytes), &mut short).is_none());
        let all = budget.hold(MOST_HELD).unwrap();
        assert!(Compact::new(Bytes::new(&bytes), &mut budget).is_none());
        drop(all);
        assert!(Compact::new(Bytes::new(&bytes), &mut budget).is_some());
    }

    #[test]
    fn flex_transient_storage_and_roll() {
        let mut held = [0.0; 32];
        let mut stack = vec![1.0, 2.0, 3.0, 3.0, -1.0];
        calculate(30, &mut stack, &mut held);
        assert_eq!(stack, [2.0, 3.0, 1.0]);
        calculate(20, &mut stack, &mut held);
        assert_eq!(held[1], 3.0);
        stack.push(1.0);
        calculate(21, &mut stack, &mut held);
        assert_eq!(stack, [2.0, 3.0]);
        calculate(255, &mut stack, &mut held);
        assert!(stack.is_empty());
        let mut pen = Pen::default();
        flex(34, &[1., 2., 3., 4., 5., 6., 7.], &mut pen);
        assert_eq!(pen.at, [25., 0.]);
        assert_eq!(pen.finish(Matrix::default()).points().len(), 7);
    }

    #[test]
    fn decimal_operands_and_owner_ranges() {
        let mut budget = Budget::new(PAGE_WORK, &|| false);
        let values = dictionary(&[30, 0x1c, 0x3f, 17], &mut budget);
        assert_eq!(values[&17], [0.001]);
        assert_eq!(read_owners(&[99, 3, 0, 2, 0, 0, 7, 0, 2, 8, 0, 6], 1, 4), [7, 7, 8, 8]);
        assert_eq!(read_owners(&[99, 0, 7, 8], 1, 4), [7, 8, 0, 0]);
    }
}
