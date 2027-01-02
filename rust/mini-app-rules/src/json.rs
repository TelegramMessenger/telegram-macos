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
    (parser.at == text.len()).then_some(value)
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

fn hex_value(byte: u8) -> Option<u32> {
    match byte {
        b'0'..=b'9' => Some(u32::from(byte - b'0')),
        b'a'..=b'f' => Some(u32::from(byte - b'a' + 10)),
        b'A'..=b'F' => Some(u32::from(byte - b'A' + 10)),
        _ => None,
    }
}

struct Parser<'a> {
    text: &'a str,
    at: usize,
}

impl Parser<'_> {
    #[inline(always)]
    fn peek(&self) -> Option<u8> {
        self.text.as_bytes().get(self.at).copied()
    }

    #[inline]
    fn space(&mut self) {
        let bytes = self.text.as_bytes();
        let mut at = self.at;
        while at < bytes.len() && matches!(bytes[at], b' ' | b'\t' | b'\n' | b'\r') {
            at += 1;
        }
        self.at = at;
    }

    #[inline(always)]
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
            b't' => self.word(b"true", Json::Bool(true)),
            b'f' => self.word(b"false", Json::Bool(false)),
            b'n' => self.word(b"null", Json::Null),
            b'-' | b'0'..=b'9' => self.number(),
            _ => None,
        }
    }

    #[inline]
    fn word(&mut self, word: &[u8], value: Json) -> Option<Json> {
        let end = self.at.checked_add(word.len())?;
        let found = self.text.as_bytes().get(self.at..end)? == word;
        self.at = end;
        found.then_some(value)
    }

    #[inline]
    fn digits(&mut self) -> usize {
        let bytes = self.text.as_bytes();
        let start = self.at;
        let mut at = start;
        while at < bytes.len() && bytes[at].is_ascii_digit() {
            at += 1;
        }
        self.at = at;
        at - start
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
        let number = Number::parse(&self.text[start..self.at])?;
        number.double().is_finite().then_some(Json::Number(number))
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
        let mut canonical_keys: Vec<(usize, String)> = Vec::new();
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
            let wanted = if key.is_ascii() { Cow::Borrowed(key.as_str()) } else { canonical(&key) };
            let place = if let Some(places) = &mut places {
                match places.get(wanted.as_ref()).copied() {
                    Some(existing) => existing,
                    None => {
                        let index = pairs.len();
                        places.insert(wanted.into_owned(), index);
                        index
                    }
                }
            } else {
                let mut found = pairs.len();
                for (at, pair) in pairs.iter().enumerate() {
                    let stored = canonical_keys
                        .iter()
                        .find(|(idx, _)| *idx == at)
                        .map_or(pair.0.as_str(), |(_, own)| own.as_str());
                    if stored == wanted.as_ref() {
                        found = at;
                        break;
                    }
                }
                if found == pairs.len() {
                    if pairs.len() >= MOST_LINEAR_KEYS {
                        let mut map: HashMap<String, usize> = HashMap::with_capacity(pairs.len() * 4);
                        for (at, pair) in pairs.iter().enumerate() {
                            let name = canonical_keys
                                .iter()
                                .find(|(idx, _)| *idx == at)
                                .map_or_else(|| pair.0.clone(), |(_, own)| own.clone());
                            map.insert(name, at);
                        }
                        map.insert(wanted.into_owned(), pairs.len());
                        places = Some(map);
                    } else if let Cow::Owned(text) = wanted {
                        canonical_keys.push((pairs.len(), text));
                    }
                }
                found
            };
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
        let bytes = self.text.as_bytes();
        let start = self.at + 1;
        let mut at = start;
        while at < bytes.len() {
            let byte = bytes[at];
            if byte == b'"' {
                self.at = at + 1;
                return Some(self.segment_range(start, at).to_owned());
            }
            if byte == b'\\' {
                let first = self.segment_range(start, at);
                let mut out = String::with_capacity(first.len() + 16);
                out.push_str(first);
                self.at = at + 1;
                out.push(self.escape()?);
                let mut seg_start = self.at;
                at = seg_start;
                while at < bytes.len() {
                    let b = bytes[at];
                    if b == b'"' {
                        out.push_str(self.segment_range(seg_start, at));
                        self.at = at + 1;
                        return Some(out);
                    }
                    if b == b'\\' {
                        out.push_str(self.segment_range(seg_start, at));
                        self.at = at + 1;
                        out.push(self.escape()?);
                        seg_start = self.at;
                        at = seg_start;
                        continue;
                    }
                    if b < 0x20 {
                        return None;
                    }
                    at += 1;
                }
                return None;
            }
            if byte < 0x20 {
                return None;
            }
            at += 1;
        }
        None
    }

    #[inline(always)]
    fn segment_range(&self, start: usize, end: usize) -> &str {
        let raw = &self.text[start..end];
        if raw.as_bytes().starts_with(&[0xef, 0xbb, 0xbf]) {
            &raw[3..]
        } else {
            raw
        }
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

    #[inline]
    fn hex(&mut self) -> Option<u32> {
        let bytes = self.text.as_bytes().get(self.at..self.at + 4)?;
        self.at += 4;
        Some(
            (hex_value(bytes[0])? << 12)
                | (hex_value(bytes[1])? << 8)
                | (hex_value(bytes[2])? << 4)
                | hex_value(bytes[3])?,
        )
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
