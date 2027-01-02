use crate::{Bytes, Dict, Object, Reference};

const MOST_ITEMS: usize = 1 << 20;
const MOST_MADE: usize = 1 << 24;
const LONGEST_NAME: usize = 128;
const DEEPEST: usize = 64;
const FREE_LOOK: usize = 64;
const SWAR_EACH: u64 = 0x0101_0101_0101_0101;
const SWAR_HIGH: u64 = 0x8080_8080_8080_8080;

#[inline(always)]
fn string_marks(word: u64) -> u64 {
    let open = word ^ (SWAR_EACH * u64::from(b'('));
    let close = word ^ (SWAR_EACH * u64::from(b')'));
    let slash = word ^ (SWAR_EACH * u64::from(b'\\'));
    ((open.wrapping_sub(SWAR_EACH) & !open)
        | (close.wrapping_sub(SWAR_EACH) & !close)
        | (slash.wrapping_sub(SWAR_EACH) & !slash))
        & SWAR_HIGH
}

#[inline(never)]
fn next_string_mark(bytes: &[u8], mut at: usize) -> usize {
    let (blocks, tail) = bytes[at..].as_chunks::<16>();
    for block in blocks {
        let low = string_marks(u64::from_le_bytes([
            block[0], block[1], block[2], block[3], block[4], block[5], block[6], block[7],
        ]));
        if low != 0 {
            return at + (low.trailing_zeros() / 8) as usize;
        }
        let high = string_marks(u64::from_le_bytes([
            block[8], block[9], block[10], block[11], block[12], block[13], block[14], block[15],
        ]));
        if high != 0 {
            return at + 8 + (high.trailing_zeros() / 8) as usize;
        }
        at += 16;
    }
    let (words, tail) = tail.as_chunks::<8>();
    for word in words {
        let mark = string_marks(u64::from_le_bytes(*word));
        if mark != 0 {
            return at + (mark.trailing_zeros() / 8) as usize;
        }
        at += 8;
    }
    for &b in tail {
        if matches!(b, b'(' | b')' | b'\\') {
            return at;
        }
        at += 1;
    }
    at
}

pub struct Lexer<'a> {
    bytes: Bytes<'a>,
    references: bool,
    pub at: usize,
    pub made: usize,
    pub(crate) looked: usize,
    most: usize,
}

pub fn space(b: u8) -> bool {
    matches!(b, 0 | 9 | 10 | 12 | 13 | 32)
}
pub fn delimiter(b: u8) -> bool {
    matches!(b, b'(' | b')' | b'<' | b'>' | b'[' | b']' | b'{' | b'}' | b'/' | b'%')
}
pub(crate) fn beyond_free(looked: usize) -> usize {
    if looked > FREE_LOOK { looked } else { 0 }
}
fn boundary(b: u8) -> bool {
    space(b) || delimiter(b)
}

pub fn hex(b: u8) -> Option<u8> {
    match b {
        b'0'..=b'9' => Some(b - b'0'),
        b'A'..=b'F' => Some(b - b'A' + 10),
        b'a'..=b'f' => Some(b - b'a' + 10),
        _ => None,
    }
}

impl<'a> Lexer<'a> {
    pub fn new(bytes: &'a [u8], references: bool) -> Self {
        Self::from_bytes(Bytes::new(bytes), references)
    }

    pub fn from_bytes(bytes: Bytes<'a>, references: bool) -> Self {
        Self { bytes, references, at: 0, made: 0, looked: 0, most: 0 }
    }

    pub(crate) fn at(bytes: &'a [u8], at: usize, references: bool) -> Self {
        let mut lexer = Self::new(bytes, references);
        lexer.at = at;
        lexer
    }

    pub fn starts(&self, word: &[u8]) -> bool {
        self.bytes.get(self.at..).is_some_and(|s| s.starts_with(word))
    }

    pub fn skip_space(&mut self) {
        while let Some(&b) = self.bytes.get(self.at) {
            if b == b'%' {
                while self.at < self.bytes.len() && !matches!(self.bytes[self.at], 10 | 13) {
                    self.at += 1
                }
            } else if space(b) {
                self.at += 1
            } else {
                break;
            }
        }
    }

    pub fn integer(&mut self) -> Option<usize> {
        self.skip_space();
        let start = self.at;
        let mut value = 0usize;
        while let Some(&b @ b'0'..=b'9') = self.bytes.get(self.at) {
            if value >= 1 << 36 {
                return None;
            }
            value = value * 10 + usize::from(b - b'0');
            self.at += 1;
        }
        (self.at > start).then_some(value)
    }

    fn read(&mut self, depth: usize) -> Option<Object<'a>> {
        self.skip_space();
        if depth >= DEEPEST || self.made >= self.most {
            return None;
        }
        let b = *self.bytes.get(self.at)?;
        self.made += 1;
        let start = self.at;
        Some(match b {
            b'/' => Object::Name(self.name()),
            b'<' if self.starts(b"<<") => return self.dictionary(depth),
            b'(' | b'<' => {
                let bytes = if b == b'(' { self.string() } else { self.hex_string() };
                self.made += bytes.len() / 24;
                Object::String(bytes)
            }
            b'[' => return self.array(depth),
            b']' | b'{' | b'}' | b')' | b'>' => {
                self.at += if self.starts(b">>") { 2 } else { 1 };
                Object::Word(self.bytes.slice(start..self.at))
            }
            b'0'..=b'9' | b'+' | b'-' | b'.' => self.number(),
            _ => self.word(start),
        })
    }

    fn word(&mut self, start: usize) -> Object<'a> {
        while self.at < self.bytes.len() && !boundary(self.bytes[self.at]) {
            self.at += 1
        }
        let text = self.bytes.slice(start..self.at.min(start + 64));
        match &*text {
            b"true" => Object::Bool(true),
            b"false" => Object::Bool(false),
            b"null" => Object::Null,
            _ => Object::Word(text.utf8()),
        }
    }

    fn number(&mut self) -> Object<'a> {
        let start = self.at;
        let (mut value, mut scale) = (0.0, 0.0);
        let (mut negative, mut plain) = (false, true);
        while let Some(&b) = self.bytes.get(self.at) {
            match b {
                b'0'..=b'9' => {
                    let digit = f64::from(b - b'0');
                    if scale == 0.0 {
                        value = value * 10.0 + digit
                    } else {
                        value += digit * scale;
                        scale /= 10.0
                    }
                }
                b'.' if scale == 0.0 => {
                    scale = 0.1;
                    plain = false
                }
                b'-' | b'+' => {
                    if self.at == start {
                        negative = b == b'-'
                    } else if self.bytes[self.at - 1] != b'-' {
                        break;
                    }
                    plain = false;
                }
                _ => break,
            }
            self.at += 1;
        }
        if !plain && self.at - start < 2 && self.bytes.get(self.at).is_some_and(|&b| !boundary(b)) {
            return self.word(start);
        }
        if self.references && plain && value < 1e9 {
            let saved = self.at;
            if let Some(generation) = self.integer().filter(|&g| g < 65536) {
                self.skip_space();
                if self.bytes.get(self.at) == Some(&b'R') && self.bytes.get(self.at + 1).is_none_or(|&b| boundary(b)) {
                    self.at += 1;
                    return Object::Reference(Reference { number: value as usize, generation });
                }
            }
            self.looked += beyond_free(self.at - saved);
            self.at = saved;
        }
        Object::Number(if negative { -value } else { value })
    }

    fn name(&mut self) -> Bytes<'a> {
        self.at += 1;
        let start = self.at;
        while let Some(&b) = self.bytes.get(self.at) {
            if boundary(b) {
                break;
            }
            if b == b'#' && self.at - start < LONGEST_NAME {
                let mut name = self.bytes[start..self.at].to_vec();
                while let Some(&b) = self.bytes.get(self.at) {
                    if boundary(b) {
                        break;
                    }
                    self.at += 1;
                    if name.len() == LONGEST_NAME {
                        continue;
                    }
                    if b == b'#'
                        && self.at + 1 < self.bytes.len()
                        && let (Some(high), Some(low)) = (hex(self.bytes[self.at]), hex(self.bytes[self.at + 1]))
                    {
                        name.push(high << 4 | low);
                        self.at += 2;
                    } else {
                        name.push(b)
                    }
                }
                return Bytes::owned(name).utf8();
            }
            self.at += 1;
        }
        self.bytes.slice(start..self.at.min(start + LONGEST_NAME)).utf8()
    }

    fn string(&mut self) -> Bytes<'a> {
        self.at += 1;
        let mut depth = 1;
        let mut plain = self.at;
        let mut run = 0usize;
        let mut out: Option<Vec<u8>> = None;
        while let Some(&b) = self.bytes.get(self.at) {
            self.at += 1;
            match b {
                b'(' => {
                    depth += 1;
                    run = 0;
                }
                b')' => {
                    depth -= 1;
                    if depth == 0 {
                        break;
                    }
                    run = 0;
                }
                b'\\' => {
                    let bytes = out.get_or_insert_with(Vec::new);
                    bytes.extend_from_slice(&self.bytes[plain..self.at - 1]);
                    let Some(&escaped) = self.bytes.get(self.at) else { return Bytes::owned(out.unwrap_or_default()) };
                    self.at += 1;
                    match escaped {
                        b'n' => bytes.push(10),
                        b'r' => bytes.push(13),
                        b't' => bytes.push(9),
                        b'b' => bytes.push(8),
                        b'f' => bytes.push(12),
                        13 => self.at += usize::from(self.bytes.get(self.at) == Some(&10)),
                        10 => {}
                        b'0'..=b'7' => {
                            let mut code = escaped - b'0';
                            for _ in 0..2 {
                                let Some(&digit @ b'0'..=b'7') = self.bytes.get(self.at) else { break };
                                code = (code << 3) | (digit - b'0');
                                self.at += 1;
                            }
                            bytes.push(code)
                        }
                        _ => bytes.push(escaped),
                    }
                    plain = self.at;
                    run = 0;
                }
                _ => {
                    run += 1;
                    if run == 5 {
                        self.at = next_string_mark(&self.bytes, self.at);
                        run = 0;
                    }
                }
            }
        }
        let end = self.at - usize::from(depth == 0);
        if let Some(mut out) = out {
            out.extend_from_slice(&self.bytes[plain..end]);
            Bytes::owned(out)
        } else {
            self.bytes.slice(plain..end)
        }
    }

    fn hex_string(&mut self) -> Bytes<'a> {
        self.at += 1;
        let mut out = Vec::new();
        let mut high = None;
        while let Some(&b) = self.bytes.get(self.at) {
            if b == b'>' {
                break;
            }
            self.at += 1;
            if let Some(n) = hex(b) {
                if let Some(first) = high.take() { out.push(first << 4 | n) } else { high = Some(n) }
            }
        }
        self.at += 1;
        if let Some(first) = high {
            out.push(first << 4)
        }
        Bytes::owned(out)
    }

    fn array(&mut self, depth: usize) -> Option<Object<'a>> {
        self.at += 1;
        let mut values = Vec::new();
        while let Some(value) = self.read(depth + 1) {
            if let Object::Word(word) = value {
                if &*word == b"]" {
                    return Some(Object::Array(values.into()));
                }
                continue;
            }
            if values.len() >= MOST_ITEMS {
                return None;
            }
            values.push(value);
        }
        (depth == 0 && !values.is_empty()).then(|| Object::Array(values.into()))
    }

    fn dictionary(&mut self, depth: usize) -> Option<Object<'a>> {
        self.at += 2;
        self.skip_space();
        if self.starts(b"<<") && !self.bytes[self.at + 2..].trim_ascii_start().starts_with(b">>") {
            self.at += 2;
        }
        let mut pairs = Vec::new();
        while let Some(key) = self.read(depth + 1) {
            let Object::Name(key) = key else {
                if matches!(key.word(), Some(">>" | "endobj")) {
                    return Some(Object::Dictionary(Dict::new(pairs)));
                }
                continue;
            };
            let saved = self.at;
            let Some(value) = self.read(depth + 1) else { break };
            match value.word() {
                Some(">>") => return Some(Object::Dictionary(Dict::new(pairs))),
                Some("endobj" | "stream") => {
                    self.at = saved;
                    return Some(Object::Dictionary(Dict::new(pairs)));
                }
                Some(_) => continue,
                None => {
                    if pairs.len() >= MOST_ITEMS {
                        return None;
                    }
                    pairs.push((key, value))
                }
            }
        }
        (!pairs.is_empty()).then(|| Object::Dictionary(Dict::new(pairs)))
    }
}

impl<'a> Iterator for Lexer<'a> {
    type Item = Object<'a>;
    fn next(&mut self) -> Option<Self::Item> {
        self.most =
            self.made.saturating_add(MOST_ITEMS * 2).min(if self.references { MOST_ITEMS * 2 } else { MOST_MADE });
        self.read(0)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn lex_strings(input: &[u8]) -> (Vec<Vec<u8>>, usize) {
        let mut lexer = Lexer::new(input, false);
        let mut out = Vec::new();
        for token in lexer.by_ref() {
            if let Object::String(bytes) = token {
                out.push(bytes.to_vec());
            }
        }
        (out, lexer.at)
    }

    #[test]
    fn literal_string_scan_matches_every_chunk_boundary_and_escape() {
        for mark in [b'(', b')', b'\\'] {
            for len in 0..=40 {
                let mut data = vec![b'a'; len];
                data.push(mark);
                data.extend_from_slice(b"tail");
                assert_eq!(next_string_mark(&data, 0), len);
                let mut prefixed = vec![b'z'; 3];
                prefixed.extend_from_slice(&data);
                assert_eq!(next_string_mark(&prefixed, 3), 3 + len);
            }
        }
        for len in 0..=40 {
            let data = vec![b'x'; len];
            assert_eq!(next_string_mark(&data, 0), len);
        }
        for neighbor in [0u8, 0x27, 0x2a, 0x5b, 0x5d, 0xff] {
            for mark in [b'(', b')', b'\\'] {
                for pos in 0..16 {
                    let mut block = vec![neighbor; 24];
                    block[pos] = mark;
                    assert_eq!(next_string_mark(&block, 0), pos);
                }
            }
        }
        let samples: &[(&[u8], &[&[u8]], usize)] = &[
            (b"()", &[b""], 2),
            (b"(a)", &[b"a"], 3),
            (b"(0123456789abcdef)(ghij)", &[b"0123456789abcdef", b"ghij"], 24),
            (b"((nested) (ok))", &[b"(nested) (ok)"], 15),
            (b"(a\\nb\\rc\\td\\be\\f\\(\\)\\\\\\\r\n\\\n\\101\\7)", &[b"a\nb\rc\td\x08e\x0c()\\A\x07"], 34),
            (b"(0123456789abcdef\\n0123456789abcdef)", &[b"0123456789abcdef\n0123456789abcdef"], 36),
            (b"(unterminated plain bytes past sixteen)", &[b"unterminated plain bytes past sixteen"], 39),
            (b"(trailing\\", &[b"trailing"], 10),
        ];
        for &(input, expected, end) in samples {
            let (got, at) = lex_strings(input);
            let exp: Vec<Vec<u8>> = expected.iter().map(|s| s.to_vec()).collect();
            assert_eq!((got, at), (exp, end), "{:?}", String::from_utf8_lossy(input));
        }
    }
}
