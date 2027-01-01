use super::compact::{MOST_STEPS, Pen, add, font_matrix, sub};
use crate::{
    Lexer, Object,
    budget::{Budget, Hold, nearest},
    file::find,
    hex,
    matrix::Matrix,
    names::GLYPHS,
    space,
};
use path_raster::{Contours, cff};
use std::{borrow::Cow, cell::Cell, collections::HashMap};

struct Glyph {
    bytes: Box<[u8]>,
    width: Cell<Option<f64>>,
}

#[derive(Default)]
struct Programs {
    glyphs: HashMap<String, Glyph>,
    order: Vec<String>,
    subroutines: HashMap<i64, Box<[u8]>>,
}

pub(super) struct Type1 {
    pub codes: HashMap<usize, Cow<'static, str>>,
    programs: Programs,
    matrix: Matrix,
    _hold: Hold,
}

fn unpacked(data: &[u8]) -> Vec<u8> {
    let mut output = Vec::new();
    let mut rest = data;
    while let [0x80, kind, a, b, c, d, tail @ ..] = rest {
        if *kind == 3 {
            break;
        }
        let size = u32::from_le_bytes([*a, *b, *c, *d]) as usize;
        let (part, next) = tail.split_at(size.min(tail.len()));
        output.extend_from_slice(part);
        rest = next;
    }
    output
}

fn decrypt(bytes: &mut [u8], mut key: u16) {
    for byte in bytes {
        let input = *byte;
        *byte ^= (key >> 8) as u8;
        key = key.wrapping_add(u16::from(input)).wrapping_mul(52845).wrapping_add(22719);
    }
}

fn body(bytes: &[u8]) -> Vec<u8> {
    let start = bytes.iter().position(|&b| !space(b)).unwrap_or(bytes.len());
    let bytes = &bytes[start..];
    let mut output = if bytes.iter().take(4).all(|&b| hex(b).is_some()) {
        let mut digits = bytes.iter().copied().filter_map(hex);
        std::iter::from_fn(|| Some(digits.next()? << 4 | digits.next()?)).collect()
    } else {
        bytes.to_vec()
    };
    decrypt(&mut output, 55665);
    output
}

fn read_matrix(head: &[u8]) -> Option<Matrix> {
    let at = find(head, b"/FontMatrix")?;
    let Object::Array(values) = Lexer::at(head, at + 11, false).next()? else { return None };
    if values.len() != 6 {
        return None;
    }
    let matrix = Matrix::new(std::array::from_fn(|i| values[i].number().unwrap_or(0.0)));
    (matrix.determinant() != 0.0).then_some(matrix)
}

fn read_codes(head: &[u8]) -> HashMap<usize, Cow<'static, str>> {
    let mut codes = HashMap::new();
    let Some(at) = find(head, b"/Encoding") else { return codes };
    let mut lexer = Lexer::at(head, at + 9, false);
    if lexer.next().as_ref().and_then(Object::word) == Some("StandardEncoding") {
        for (code, name) in GLYPHS.standard_codes.iter().enumerate() {
            if let Some(name) = name {
                codes.insert(code, Cow::Borrowed(*name));
            }
        }
        return codes;
    }
    let mut last = None;
    for value in lexer {
        if matches!(value.word(), Some("def" | "readonly")) {
            break;
        }
        if let (Some(code @ 0..=255), Some(name)) = (last, value.name()) {
            codes.insert(code as usize, Cow::Owned(name.to_owned()));
        }
        last = value.integer();
    }
    codes
}

fn read_programs(body: &[u8]) -> Programs {
    let mut programs = Programs::default();
    let mut lexer = Lexer::new(body, false);
    let (mut previous, mut last) = (Object::Null, Object::Null);
    let mut skip = 4;
    let mut inside = false;
    while let Some(value) = lexer.next() {
        if matches!(value.word(), Some("RD" | "-|"))
            && let Some(n) = last.integer().and_then(|n| usize::try_from(n).ok())
            && let Some(start) = lexer.at.checked_add(1)
            && let Some(end) = start.checked_add(n)
            && let Some(part) = body.get(start..end)
        {
            let plain = || {
                if skip < 0 {
                    return Box::<[u8]>::from(part);
                }
                let mut bytes = part.to_vec();
                decrypt(&mut bytes, 4330);
                let count = bytes.len().saturating_sub(skip as usize);
                if count > 0 {
                    bytes.copy_within(skip as usize.., 0);
                }
                bytes.truncate(count);
                bytes.into_boxed_slice()
            };
            if let Some(name) = previous.name() {
                programs.glyphs.entry(name.to_owned()).or_insert_with(|| {
                    programs.order.push(name.to_owned());
                    Glyph { bytes: plain(), width: Cell::new(None) }
                });
            } else if !inside && let Some(index) = previous.integer() {
                programs.subroutines.entry(index).or_insert_with(plain);
            }
            lexer.at = end;
            previous = Object::Null;
            last = Object::Null;
            continue;
        }
        if value.name() == Some("CharStrings") {
            inside = true;
        }
        if last.name() == Some("lenIV")
            && let Some(n) = value.integer()
        {
            skip = n;
        }
        previous = last;
        last = value;
    }
    if let Some(missing) = programs.order.iter().position(|name| name == ".notdef") {
        programs.order.swap(0, missing);
    }
    programs
}

impl Type1 {
    pub fn new(data: &[u8], budget: &mut Budget<'_>) -> Option<Self> {
        if !budget.charge(data.len(), 16) {
            return None;
        }
        let packed;
        let data = if data.first() == Some(&0x80) {
            packed = unpacked(data);
            &packed[..]
        } else {
            data
        };
        let mark = find(data, b"eexec")?;
        let head = &data[..mark];
        let matrix = read_matrix(head).unwrap_or_else(font_matrix);
        let codes = read_codes(head);
        let body = body(&data[mark + 5..]);
        let programs = read_programs(body.get(4..)?);
        if programs.glyphs.is_empty() {
            return None;
        }
        let glyphs: usize = programs.glyphs.values().map(|g| g.bytes.len() + 160).sum();
        let subroutines: usize = programs.subroutines.values().map(|b| b.len() + 96).sum();
        Some(Self { codes, programs, matrix, _hold: budget.hold(glyphs + subroutines)? })
    }

    pub fn keyed(&self, key: usize) -> Option<&str> {
        self.programs.order.get(key).map(String::as_str)
    }

    pub fn advance(&self, name: &str, budget: &mut Budget<'_>) -> Option<f64> {
        if self.programs.glyphs.get(name).is_none_or(|glyph| glyph.width.get().is_none()) {
            self.outline(name, budget);
        }
        self.programs.glyphs.get(name)?.width.get()
    }

    pub fn outline(&self, name: &str, budget: &mut Budget<'_>) -> Contours {
        if budget.left() == 0 {
            return Contours::new();
        }
        let mut pen = Pen::default();
        let mut room = MOST_STEPS;
        self.run(name, &mut pen, &mut room, false);
        budget.charge((MOST_STEPS - room) as usize, 32);
        pen.finish(self.matrix)
    }

    fn run(&self, name: &str, pen: &mut Pen, room: &mut i32, component: bool) {
        let Some(glyph) = self.programs.glyphs.get(name) else { return };
        let mut code = &glyph.bytes[..];
        let mut at = 0;
        let mut calls = Vec::new();
        let mut stack = Vec::with_capacity(12);
        let mut posted = Vec::new();
        let mut bearing = [0.0; 2];
        let mut bending = false;
        let mut bends = Vec::new();
        let mut before = [0.0; 2];
        while *room > 0 && stack.len() < 256 {
            *room -= 1;
            let Some(&byte) = code.get(at) else {
                let Some(last) = calls.pop() else { return };
                (code, at) = last;
                continue;
            };
            at += 1;
            let v = |i: usize| stack.get(i).copied().unwrap_or(0.0);
            match byte {
                32..=254 => {
                    if let Some(n) = cff::integer(code, byte, &mut at, Some(0)) {
                        stack.push(f64::from(n));
                    }
                    continue;
                }
                255 => {
                    let bytes = std::array::from_fn(|i| code.get(at + i).copied().unwrap_or(0));
                    stack.push(f64::from(i32::from_be_bytes(bytes)));
                    at += 4;
                    continue;
                }
                13 => {
                    bearing = [v(0), 0.0];
                    if !component {
                        glyph.width.set(Some(v(1) * self.matrix.0[0]));
                    }
                    pen.at = add(pen.at, bearing);
                }
                4 | 21 | 22 => {
                    let last = stack.last().copied().unwrap_or(0.0);
                    let step = match byte {
                        4 => [0.0, last],
                        22 => [last, 0.0],
                        _ if stack.len() > 1 => [stack[stack.len() - 2], last],
                        _ => [0.0; 2],
                    };
                    if bending {
                        pen.at = add(pen.at, step);
                        if bends.len() < 7 {
                            bends.push(pen.at);
                        }
                    } else {
                        pen.start(add(pen.at, step));
                    }
                }
                5 => pen.line([v(0), v(1)]),
                6 => pen.line([v(0), 0.0]),
                7 => pen.line([0.0, v(0)]),
                8 => pen.curve([v(0), v(1), v(2), v(3), v(4), v(5)]),
                30 => pen.curve([0.0, v(0), v(1), v(2), v(3), 0.0]),
                31 => pen.curve([v(0), 0.0, v(1), v(2), 0.0, v(3)]),
                9 => pen.start(pen.at),
                10 => {
                    let Some(index) = stack.pop() else { return };
                    let Some(part) = self.programs.subroutines.get(&nearest(index, -1, 1_000_000)) else { return };
                    if calls.len() >= 16 {
                        return;
                    }
                    calls.push((code, at));
                    code = part;
                    at = 0;
                    continue;
                }
                11 => {
                    let Some(last) = calls.pop() else { return };
                    (code, at) = last;
                    continue;
                }
                14 => return,
                12 => {
                    let word = code.get(at).copied().unwrap_or(0);
                    at += 1;
                    match word {
                        6 => {
                            if component {
                                return;
                            }
                            let accent = [v(1) - v(0) + bearing[0], v(2)];
                            let origin = sub(pen.at, bearing);
                            for (code, start) in [(v(3), origin), (v(4), add(origin, accent))] {
                                if let Some(name) = GLYPHS.standard_codes[nearest(code, 0, 255) as usize] {
                                    pen.start(start);
                                    self.run(name, pen, room, true);
                                }
                            }
                            return;
                        }
                        7 => {
                            bearing = [v(0), v(1)];
                            if !component {
                                glyph.width.set(Some(v(2) * self.matrix.0[0]));
                            }
                            pen.at = add(pen.at, bearing);
                        }
                        12 => {
                            let second = stack.pop().unwrap_or(1.0);
                            let first = stack.pop().unwrap_or(0.0);
                            stack.push(if second == 0.0 { 0.0 } else { first / second });
                            continue;
                        }
                        16 => {
                            let index = nearest(stack.pop().unwrap_or(0.0), -1, 1_000_000);
                            let wanted = nearest(stack.pop().unwrap_or(0.0), 0, 256) as usize;
                            let start = stack.len().saturating_sub(wanted);
                            match index {
                                1 => {
                                    bending = true;
                                    bends.clear();
                                    before = pen.at;
                                }
                                2 => {}
                                0 => {
                                    bending = false;
                                    if bends.len() == 7 {
                                        pen.at = before;
                                        for part in [1, 4] {
                                            let a = sub(bends[part], if part == 1 { before } else { bends[3] });
                                            let b = sub(bends[part + 1], bends[part]);
                                            let c = sub(bends[part + 2], bends[part + 1]);
                                            pen.curve([a[0], a[1], b[0], b[1], c[0], c[1]]);
                                        }
                                    }
                                    posted.clear();
                                    posted.extend([pen.at[1], pen.at[0]]);
                                }
                                3 => {
                                    posted.clear();
                                    posted.push(3.0);
                                }
                                _ => {
                                    posted.clear();
                                    posted.extend(stack[start..].iter().rev().copied());
                                }
                            }
                            stack.truncate(start);
                            continue;
                        }
                        17 => {
                            stack.push(posted.pop().unwrap_or(0.0));
                            continue;
                        }
                        _ => {}
                    }
                }
                _ => {}
            }
            stack.clear();
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::budget::{MOST_HELD, PAGE_WORK};

    fn encrypted(body: &[u8]) -> Vec<u8> {
        let mut key = 55665u16;
        b"xxxx"
            .iter()
            .chain(body)
            .map(|&b| {
                let value = b ^ (key >> 8) as u8;
                key = key.wrapping_add(u16::from(value)).wrapping_mul(52845).wrapping_add(22719);
                value
            })
            .collect()
    }

    #[test]
    fn hex_and_segmented_fonts_share_width_and_limits() {
        let head = b"%!PS /FontMatrix [0 0 0 0 0 0] /Encoding 256 array dup 74 /A put readonly def eexec ";
        let mut body = b"/lenIV -1 def /CharStrings 1 dict /A 7 RD ".to_vec();
        body.extend([141, 248, 136, 13, 149, 6, 14]);
        body.extend_from_slice(b" ND");
        let secret = encrypted(&body);
        let mut plain = head.to_vec();
        let digits: String = secret.iter().map(|b| format!("{b:02x}")).collect();
        plain.extend_from_slice(digits.as_bytes());
        let mut packed = Vec::new();
        for (kind, part) in [(1, &head[..]), (2, &secret[..])] {
            packed.extend([0x80, kind]);
            packed.extend((part.len() as u32).to_le_bytes());
            packed.extend_from_slice(part);
        }
        packed.extend([0x80, 3]);
        for bytes in [plain, packed] {
            let mut budget = Budget::new(PAGE_WORK, &|| false);
            let face = Type1::new(&bytes, &mut budget).unwrap();
            assert_eq!(face.codes.get(&74).map(Cow::as_ref), Some("A"));
            assert_eq!(face.advance("A", &mut budget), Some(0.5));
            let left = budget.left();
            assert_eq!(face.advance("A", &mut budget), Some(0.5));
            assert_eq!(budget.left(), left);
            assert_eq!(face.outline("A", &mut budget).points().last(), Some(&[0.012, 0.0]));
            assert_eq!(left - budget.left(), 6 * 32);
            assert!(budget.hold(MOST_HELD - 166).is_none());
            drop(face);
            assert!(budget.hold(MOST_HELD).is_some());
            let mut short = Budget::new(bytes.len() * 16, &|| false);
            assert!(Type1::new(&bytes, &mut short).is_none());
        }
    }

    #[test]
    fn the_first_list_of_subroutines_stays() {
        let head = b"%!PS /Encoding StandardEncoding def eexec ";
        let mut body = b"/lenIV -1 def dup 0 3 RD ".to_vec();
        body.extend([149, 6, 11]);
        body.extend_from_slice(b" NP dup 0 1 RD ");
        body.push(11);
        body.extend_from_slice(b" NP /CharStrings 1 dict /A 3 RD ");
        body.extend([139, 10, 14]);
        body.extend_from_slice(b" ND");
        let mut bytes = head.to_vec();
        bytes.extend(encrypted(&body));
        let mut budget = Budget::new(PAGE_WORK, &|| false);
        let face = Type1::new(&bytes, &mut budget).unwrap();
        assert_eq!(face.outline("A", &mut budget).points().last(), Some(&[0.01, 0.0]));
    }

    #[test]
    fn a_composite_font_takes_the_letters_of_a_type_1_file_in_their_order() {
        let mut body = b"/lenIV -1 def /CharStrings 3 dict".to_vec();
        for (name, step) in [("afii10017", 149), (".notdef", 139), ("afii10018", 159)] {
            body.extend(format!(" ND /{name} 3 RD ").into_bytes());
            body.extend([step, 6, 14]);
        }
        let font = [b"%!PS eexec ".to_vec(), encrypted(&body)].concat();
        let mut pdf = b"%PDF-1.7\n1 0 obj<</Type/Catalog/Pages<<>>>>endobj\n2 0 obj<</Length ".to_vec();
        pdf.extend(format!("{}>>stream\n", font.len()).into_bytes());
        pdf.extend(font);
        pdf.extend_from_slice(b"\nendstream endobj");
        let mut file = crate::File::open(&pdf).expect("file");
        let dict = b"<</Subtype/Type0/Encoding/Identity-H/DescendantFonts[<</FontDescriptor<</FontFile 2 0 R>>>>]>>";
        let Some(Object::Dictionary(dict)) = Lexer::new(dict, true).next() else { panic!() };
        let mut font = crate::font::Font::read(&dict, &mut file, &mut crate::font::Fonts::new(&())).expect("font");
        for (code, last) in [(1, [0.01, 0.0]), (2, [0.02, 0.0])] {
            let letter = font.letter(&[0, code], &mut 0, &mut file.budget).expect("letter");
            assert_eq!(font.outline(letter.code, &mut file.budget).points().last(), Some(&last));
        }
        let letter = font.letter(&[0, 3], &mut 0, &mut file.budget).expect("letter");
        assert!(font.outline(letter.code, &mut file.budget).is_empty());
    }

    #[test]
    fn recursive_subroutines_stop_and_invalid_lengths_are_ignored() {
        let head = b"%!PS /Encoding StandardEncoding def eexec ";
        let mut body = b"/lenIV -1 def dup 0 3 RD ".to_vec();
        body.extend([139, 10, 11]);
        body.extend_from_slice(b" NP /CharStrings 1 dict /A 3 -| ");
        body.extend([139, 10, 14]);
        body.extend_from_slice(b" ND /B 9223372036854775806 RD abc ND");
        let mut bytes = head.to_vec();
        bytes.extend(encrypted(&body));
        let mut budget = Budget::new(PAGE_WORK, &|| false);
        let face = Type1::new(&bytes, &mut budget).unwrap();
        assert_eq!(face.codes.get(&65).map(Cow::as_ref), Some("A"));
        assert_eq!(face.programs.glyphs.len(), 1);
        let start = budget.left();
        assert!(face.outline("A", &mut budget).is_empty());
        assert_eq!(start - budget.left(), 34 * 32);
    }
}
