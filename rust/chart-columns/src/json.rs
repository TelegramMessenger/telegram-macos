use crate::number::Number;
use std::borrow::Cow;
use std::collections::HashMap;
use telegram_characters::canonical;

const DEPTH_LIMIT: usize = 512;

#[derive(Debug)]
pub enum Json {
    Null,
    Bool(bool),
    Number(Number),
    String(String),
    Array(Vec<Json>),
    Column(String, Vec<f64>),
    Object(Vec<(String, Json)>),
}

impl Json {
    pub fn take(&mut self, key: &str) -> Option<Json> {
        let Self::Object(pairs) = self else { return None };
        let index = pairs.iter().position(|pair| canonical(&pair.0) == key)?;
        Some(pairs.swap_remove(index).1)
    }

    fn is_finite(&self) -> bool {
        match self {
            Self::Number(value) => value.double().is_finite(),
            Self::Array(items) => items.iter().all(Self::is_finite),
            Self::Object(pairs) => pairs.iter().all(|pair| pair.1.is_finite()),
            _ => true,
        }
    }
}

pub fn parse(bytes: &[u8], apple: bool) -> Option<Json> {
    let text = decoded(bytes)?;
    let mut parser = Parser { text: &text, at: 0, apple };
    let value = parser.value(0)?;
    parser.space();
    (parser.at == text.len() && value.is_finite()).then_some(value)
}

fn decoded(bytes: &[u8]) -> Option<Cow<'_, str>> {
    let (width, big, skip) = match bytes {
        [0, 0, 0xfe, 0xff, ..] => (4, true, 4),
        [0xff, 0xfe, 0, 0, ..] => (4, false, 4),
        [0xfe, 0xff, ..] => (2, true, 2),
        [0xff, 0xfe, ..] => (2, false, 2),
        [0xef, 0xbb, 0xbf, ..] => (1, false, 3),
        [0, 0, 0, _, ..] => (4, true, 0),
        [_, 0, 0, 0, ..] => (4, false, 0),
        [0, _, ..] => (2, true, 0),
        [_, 0, ..] => (2, false, 0),
        _ => (1, false, 0),
    };
    let body = bytes.get(skip..)?;
    if width == 1 {
        return std::str::from_utf8(body).ok().map(Cow::Borrowed);
    }
    let units = body.chunks_exact(width).map(|chunk| {
        let join = |value: u32, byte: &u8| (value << 8) | u32::from(*byte);
        if big { chunk.iter().fold(0, join) } else { chunk.iter().rev().fold(0, join) }
    });
    if width == 4 {
        return units.map(char::from_u32).collect::<Option<_>>().map(Cow::Owned);
    }
    char::decode_utf16(units.map(|unit| unit as u16)).collect::<Result<_, _>>().ok().map(Cow::Owned)
}

struct Parser<'a> {
    text: &'a str,
    at: usize,
    apple: bool,
}

impl Parser<'_> {
    fn peek(&self) -> Option<u8> {
        self.text.as_bytes().get(self.at).copied()
    }

    fn space(&mut self) {
        while matches!(self.peek(), Some(b' ' | b'\t' | b'\n' | b'\r')) {
            self.at += 1;
        }
    }

    fn take(&mut self, wanted: u8) -> bool {
        let found = self.peek() == Some(wanted);
        self.at += usize::from(found);
        found
    }

    fn value(&mut self, depth: usize) -> Option<Json> {
        self.space();
        match self.peek()? {
            b'{' if depth < DEPTH_LIMIT => self.object(depth + 1),
            b'[' if depth < DEPTH_LIMIT => self.array(depth + 1),
            b'"' => self.marked_string().map(Json::String),
            b't' => self.word("true", Json::Bool(true)),
            b'f' => self.word("false", Json::Bool(false)),
            b'n' => self.word("null", Json::Null),
            b'-' | b'0'..=b'9' => self.number(),
            _ => None,
        }
    }

    fn word(&mut self, word: &str, value: Json) -> Option<Json> {
        let found = self.text.get(self.at..)?.starts_with(word);
        self.at += word.len();
        found.then_some(value)
    }

    fn digits(&mut self) -> usize {
        let start = self.at;
        while matches!(self.peek(), Some(b'0'..=b'9')) {
            self.at += 1;
        }
        self.at - start
    }

    fn number(&mut self) -> Option<Json> {
        let start = self.at;
        self.take(b'-');
        let zero = self.peek() == Some(b'0');
        let count = self.digits();
        if count == 0 || (zero && count > 1) {
            return None;
        }
        if self.at - start <= 17 && !matches!(self.peek(), Some(b'.' | b'e' | b'E')) {
            return Some(Json::Number(Number::Signed(self.text[start..self.at].parse().ok()?)));
        }
        if self.take(b'.') && self.digits() == 0 {
            return None;
        }
        if self.take(b'e') || self.take(b'E') {
            if !self.take(b'+') {
                self.take(b'-');
            }
            if self.digits() == 0 {
                return None;
            }
        }
        let token = &self.text[start..self.at];
        if self.apple && (token.len() > 17 || has_long_exponent(token)) {
            foundation_number(token)?;
        }
        let number = Number::parse(token, self.apple)?;
        let is_lost = token.starts_with('-') && token.contains(['e', 'E']);
        if self.apple && is_lost && token.len() <= 16384 && number.double() == f64::NEG_INFINITY {
            foundation_number(token)?;
            return Some(Json::Null);
        }
        Some(Json::Number(number))
    }

    fn integer(&mut self) -> Option<f64> {
        let bytes = self.text.as_bytes().get(self.at..)?;
        let negative = bytes.first() == Some(&b'-');
        let mut value: i64 = 0;
        let mut end = usize::from(negative);
        while let Some(digit @ b'0'..=b'9') = bytes.get(end) {
            value = value.wrapping_mul(10).wrapping_add(i64::from(digit - b'0'));
            end += 1;
        }
        let first = usize::from(negative);
        let is_padded = end > first + 1 && bytes[first] == b'0';
        if end == first || end > 17 || is_padded || matches!(bytes.get(end), Some(b'.' | b'e' | b'E')) {
            return None;
        }
        self.at += end;
        Some(if negative { -value } else { value } as f64)
    }

    fn column(&mut self, depth: usize) -> Option<Json> {
        let id = self.marked_string()?;
        let mut values = Vec::new();
        let mut is_whole = true;
        self.space();
        while self.take(b',') {
            self.space();
            if self.peek() == Some(b']') {
                break;
            }
            if matches!(self.peek(), Some(b'[' | b'{')) {
                return None;
            }
            let whole = if is_whole { self.integer() } else { None };
            is_whole = whole.is_some();
            values.push(match whole {
                Some(value) => value,
                None => super::number(&self.value(depth)?, self.apple)?,
            });
            self.space();
        }
        self.take(b']').then_some(Json::Column(id, values))
    }

    fn array(&mut self, depth: usize) -> Option<Json> {
        self.at += 1;
        self.space();
        if self.peek() == Some(b'"') {
            let start = self.at;
            if let Some(column) = self.column(depth) {
                return Some(column);
            }
            self.at = start;
        }
        let mut items = Vec::new();
        loop {
            self.space();
            if self.take(b']') {
                return Some(Json::Array(items));
            }
            items.push(self.value(depth)?);
            self.space();
            if !self.take(b',') && self.peek() != Some(b']') {
                return None;
            }
        }
    }

    fn object(&mut self, depth: usize) -> Option<Json> {
        self.at += 1;
        let mut pairs: Vec<(String, Json)> = Vec::new();
        let mut places = HashMap::new();
        loop {
            self.space();
            if self.take(b'}') {
                return Some(Json::Object(pairs));
            }
            if self.peek() != Some(b'"') {
                return None;
            }
            let key = self.marked_string()?;
            self.space();
            if !self.take(b':') {
                return None;
            }
            let value = self.value(depth)?;
            let place = *places.entry(canonical(&key).into_owned()).or_insert(pairs.len());
            match pairs.get_mut(place) {
                Some(pair) if !self.apple => pair.1 = value,
                Some(_) => {}
                None => pairs.push((key, value)),
            }
            self.space();
            if !self.take(b',') && self.peek() != Some(b'}') {
                return None;
            }
        }
    }

    fn marked_string(&mut self) -> Option<String> {
        let text = self.string()?;
        match text.strip_prefix('\u{feff}') {
            Some(rest) if self.apple => Some(rest.to_owned()),
            _ => Some(text),
        }
    }

    fn string(&mut self) -> Option<String> {
        self.at += 1;
        let mut out = String::new();
        let mut start = self.at;
        loop {
            match self.peek()? {
                b'"' => {
                    out.push_str(self.segment(start));
                    self.at += 1;
                    return Some(out);
                }
                b'\\' => {
                    out.push_str(self.segment(start));
                    self.at += 1;
                    out.push(self.escape()?);
                    start = self.at;
                }
                0..=0x1f => return None,
                _ => self.at += 1,
            }
        }
    }

    fn segment(&self, start: usize) -> &str {
        let raw = &self.text[start..self.at];
        raw.strip_prefix('\u{feff}').unwrap_or(raw)
    }

    fn escape(&mut self) -> Option<char> {
        let mark = self.peek()?;
        self.at += 1;
        Some(match mark {
            b'"' => '"',
            b'\\' => '\\',
            b'/' => '/',
            b'b' => '\u{8}',
            b'f' => '\u{c}',
            b'n' => '\n',
            b'r' => '\r',
            b't' => '\t',
            b'u' => {
                let first = self.hex()?;
                if !(0xd800..0xdc00).contains(&first) {
                    return char::from_u32(first);
                }
                if !(self.take(b'\\') && self.take(b'u')) {
                    return None;
                }
                let second = self.hex()?.checked_sub(0xdc00).filter(|low| *low < 0x400)?;
                return char::from_u32(0x10000 + ((first - 0xd800) << 10) + second);
            }
            _ => return None,
        })
    }

    fn hex(&mut self) -> Option<u32> {
        let digits = self.text.get(self.at..self.at + 4)?;
        self.at += 4;
        if !digits.bytes().all(|byte| byte.is_ascii_hexdigit()) {
            return None;
        }
        u32::from_str_radix(digits, 16).ok()
    }
}

fn has_long_exponent(token: &str) -> bool {
    token.split(['e', 'E']).nth(1).is_some_and(|suffix| suffix.len() > 4)
}

fn foundation_number(raw: &str) -> Option<()> {
    let literal = raw.strip_prefix('-').unwrap_or(raw);
    let end = literal.find(['e', 'E']).unwrap_or(literal.len());
    let mut mantissa = &literal[..end];
    let exponent = if end == literal.len() {
        0
    } else {
        let suffix = literal.get(end + 1..)?;
        if suffix.len() > 4 {
            return None;
        }
        suffix.parse::<i32>().ok()?
    };
    if mantissa.starts_with("0.") {
        mantissa = &mantissa[1..];
    }
    let point = mantissa.find('.');
    let digits = mantissa.len() - usize::from(point.is_some());
    if digits > 17 {
        let fraction = point.map_or(0, |at| mantissa.len() - at - 1);
        i8::try_from(exponent.checked_sub(i32::try_from(fraction).ok()?)?).ok()?;
    }
    Some(())
}
