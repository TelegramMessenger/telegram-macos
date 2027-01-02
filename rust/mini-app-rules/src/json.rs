pub use crate::number::Number;
use crate::order;
use crate::text::push_script_string;
use std::borrow::Cow;
use std::collections::HashMap;
use telegram_characters::canonical;

const DEPTH_LIMIT: usize = 512;
const MOST_COMPARED_KEYS: usize = 8;
const MOST_LINEAR_KEYS: usize = 8;

#[derive(Debug)]
pub enum Json {
    Null,
    Bool(bool),
    Number(Number),
    String(String),
    Array(Vec<Json>),
    Object(Vec<(String, Json)>),
}

impl Json {
    pub fn get(&self, key: &str) -> Option<&Json> {
        let Self::Object(pairs) = self else { return None };
        pairs.iter().find(|pair| canonical(&pair.0) == key).map(|pair| &pair.1)
    }

    pub fn string(&self) -> Option<&str> {
        match self {
            Self::String(value) => Some(value),
            _ => None,
        }
    }

    pub fn boolean(&self) -> Option<bool> {
        match *self {
            Self::Bool(value) => Some(value),
            _ => None,
        }
    }

    pub fn number(&self) -> Option<Number> {
        match *self {
            Self::Number(value) => Some(value),
            _ => None,
        }
    }

    pub fn is_container(&self) -> bool {
        matches!(self, Self::Array(_) | Self::Object(_))
    }

    pub fn from_i64(value: i64) -> Self {
        Self::Number(Number::Signed(value))
    }

    pub fn from_f64(value: f64) -> Self {
        Self::Number(Number::Double(value))
    }

    pub fn is_finite(&self) -> bool {
        match self {
            Self::Number(value) => value.double().is_finite(),
            Self::Array(items) => items.iter().all(Self::is_finite),
            Self::Object(pairs) => pairs.iter().all(|pair| pair.1.is_finite()),
            _ => true,
        }
    }

    pub fn is_writable(&self) -> bool {
        self.fits(0)
    }

    fn fits(&self, depth: usize) -> bool {
        depth < DEPTH_LIMIT
            && match self {
                Self::Array(items) => items.iter().all(|item| item.fits(depth + 1)),
                Self::Object(pairs) => pairs.iter().all(|pair| pair.1.fits(depth + 1)),
                _ => true,
            }
    }

    pub fn written(&self) -> String {
        let mut out = String::new();
        self.write(&mut out);
        out
    }

    fn write(&self, out: &mut String) {
        match self {
            Self::Null => out.push_str("null"),
            Self::Bool(value) => out.push_str(if *value { "true" } else { "false" }),
            Self::Number(value) => value.write(out),
            Self::String(value) => push_script_string(out, value),
            Self::Array(items) => {
                out.push('[');
                for (at, item) in items.iter().enumerate() {
                    if at > 0 {
                        out.push(',');
                    }
                    item.write(out);
                }
                out.push(']');
            }
            Self::Object(pairs) => {
                if let [(key, value)] = pairs.as_slice() {
                    out.push('{');
                    push_script_string(out, key);
                    out.push(':');
                    value.write(out);
                    out.push('}');
                    return;
                }
                let mut sorted: Vec<&(String, Json)> = pairs.iter().collect();
                if pairs.len() <= MOST_COMPARED_KEYS {
                    sorted.sort_unstable_by(|left, right| order::compare(&left.0, &right.0));
                } else {
                    sorted.sort_by_cached_key(|pair| order::key(&pair.0));
                }
                out.push('{');
                for (at, (key, value)) in sorted.into_iter().map(|pair| (&pair.0, &pair.1)).enumerate() {
                    if at > 0 {
                        out.push(',');
                    }
                    push_script_string(out, key);
                    out.push(':');
                    value.write(out);
                }
                out.push('}');
            }
        }
    }
}

pub fn object(bytes: &[u8]) -> Option<Json> {
    parse(bytes).filter(|value| matches!(value, Json::Object(_)))
}

pub fn parse(bytes: &[u8]) -> Option<Json> {
    let text = decoded(bytes)?;
    let mut parser = Parser { text: &text, at: 0 };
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
        return units.map(char::from_u32).collect::<Option<String>>().map(Cow::Owned);
    }
    char::decode_utf16(units.map(|unit| unit as u16)).collect::<Result<String, _>>().ok().map(Cow::Owned)
}

struct Parser<'a> {
    text: &'a str,
    at: usize,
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
            b'"' => self.string().map(Json::String),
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
        Number::parse(&self.text[start..self.at]).map(Json::Number)
    }

    fn array(&mut self, depth: usize) -> Option<Json> {
        self.at += 1;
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
        let mut canonical_keys: Vec<Option<String>> = Vec::new();
        let mut places: Option<HashMap<String, usize>> = None;
        loop {
            self.space();
            if self.take(b'}') {
                return Some(Json::Object(pairs));
            }
            if self.peek() != Some(b'"') {
                return None;
            }
            let key = self.string()?;
            self.space();
            if !self.take(b':') {
                return None;
            }
            let value = self.value(depth)?;
            let wanted = canonical(&key);
            let place = if let Some(places) = &mut places {
                *places.entry(wanted.clone().into_owned()).or_insert(pairs.len())
            } else {
                let found = (0..pairs.len()).find(|&at| match &canonical_keys[at] {
                    Some(own) => *own == *wanted,
                    None => pairs[at].0 == *wanted,
                });
                found.unwrap_or(pairs.len())
            };
            if place == pairs.len() && places.is_none() {
                let owned = match wanted {
                    Cow::Borrowed(_) => None,
                    Cow::Owned(text) => Some(text),
                };
                if pairs.len() >= MOST_LINEAR_KEYS {
                    let mut map: HashMap<String, usize> = HashMap::with_capacity(pairs.len() * 4);
                    for (at, (own, pair)) in canonical_keys.drain(..).zip(&pairs).enumerate() {
                        map.insert(own.unwrap_or_else(|| pair.0.clone()), at);
                    }
                    map.insert(owned.unwrap_or_else(|| key.clone()), pairs.len());
                    places = Some(map);
                } else {
                    canonical_keys.push(owned);
                }
            }
            match pairs.get_mut(place) {
                Some(pair) => pair.1 = value,
                None => pairs.push((key, value)),
            }
            self.space();
            if !self.take(b',') && self.peek() != Some(b'}') {
                return None;
            }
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

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_key_is_read_once_however_many_keys_stand_beside_it() {
        let long = "z".repeat(500_000);
        let keys: Vec<String> = (0..4000).map(|at| format!("a{at}")).chain([long]).collect();
        let total: usize = keys.iter().map(String::len).sum();
        let object = Json::Object(keys.into_iter().map(|key| (key, Json::Null)).collect());
        order::STEPS.set(0);
        object.written();
        assert!(order::STEPS.get() <= total);
    }
}
