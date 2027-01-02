use crate::number::Number;
use std::borrow::Cow;
use std::collections::HashMap;
use telegram_characters::canonical;

const DEPTH_LIMIT: usize = 512;
const SMALL_OBJECT_LIMIT: usize = 16;
const POW10: [f64; 16] = [
    1.0,
    10.0,
    100.0,
    1_000.0,
    10_000.0,
    100_000.0,
    1_000_000.0,
    10_000_000.0,
    100_000_000.0,
    1_000_000_000.0,
    10_000_000_000.0,
    100_000_000_000.0,
    1_000_000_000_000.0,
    10_000_000_000_000.0,
    100_000_000_000_000.0,
    1_000_000_000_000_000.0,
];

#[inline]
fn is_space(byte: u8) -> bool {
    matches!(byte, b' ' | b'\t' | b'\n' | b'\r')
}

#[inline]
fn skip_space(bytes: &[u8], mut at: usize) -> usize {
    if at < bytes.len() && bytes[at] > b' ' {
        return at;
    }
    while at < bytes.len() && is_space(bytes[at]) {
        at += 1;
    }
    at
}

#[inline]
fn has_zero_byte(word: u64) -> u64 {
    word.wrapping_sub(0x0101_0101_0101_0101) & !word & 0x8080_8080_8080_8080
}

#[inline]
fn find_string_special(bytes: &[u8]) -> usize {
    let mut offset = 0;
    let (chunks, rest) = bytes.as_chunks::<8>();
    for chunk in chunks {
        let word = u64::from_le_bytes(*chunk);
        let control = word.wrapping_sub(0x2020_2020_2020_2020) & !word & 0x8080_8080_8080_8080;
        let quote = has_zero_byte(word ^ 0x2222_2222_2222_2222);
        let slash = has_zero_byte(word ^ 0x5c5c_5c5c_5c5c_5c5c);
        let mask = control | quote | slash;
        if mask != 0 {
            return offset + (mask.trailing_zeros() as usize >> 3);
        }
        offset += 8;
    }
    for (i, &byte) in rest.iter().enumerate() {
        if byte < 0x20 || byte == b'"' || byte == b'\\' {
            return offset + i;
        }
    }
    bytes.len()
}

#[inline]
fn parse_column_number(bytes: &[u8], start: usize) -> Option<(f64, usize)> {
    let mut at = start;
    let negative = match bytes.get(at) {
        Some(&b'-') => {
            at += 1;
            true
        }
        Some(_) => false,
        None => return None,
    };
    let int_start = at;
    let mut int_val: u64 = 0;
    while at < bytes.len() {
        let digit = bytes[at].wrapping_sub(b'0');
        if digit >= 10 {
            break;
        }
        int_val = int_val.wrapping_mul(10).wrapping_add(u64::from(digit));
        at += 1;
    }
    let int_digits = at - int_start;
    if int_digits == 0 || (int_digits > 1 && bytes[int_start] == b'0') {
        return None;
    }
    let next = bytes.get(at).copied();
    if !matches!(next, Some(b'.' | b'e' | b'E')) {
        if at - start > 17 {
            return None;
        }
        let signed = int_val as i64;
        return Some((if negative { -signed } else { signed } as f64, at));
    }
    if next != Some(b'.') {
        return None;
    }
    at += 1;
    let frac_start = at;
    let mut mantissa = int_val;
    while at < bytes.len() {
        let digit = bytes[at].wrapping_sub(b'0');
        if digit >= 10 {
            break;
        }
        mantissa = mantissa.wrapping_mul(10).wrapping_add(u64::from(digit));
        at += 1;
    }
    let frac_digits = at - frac_start;
    if frac_digits == 0
        || int_digits + frac_digits > 15
        || frac_digits >= POW10.len()
        || matches!(bytes.get(at), Some(b'e' | b'E'))
    {
        return None;
    }
    if mantissa == 0 {
        return Some((0.0, at));
    }
    let value = mantissa as f64 / POW10[frac_digits];
    Some((if negative { -value } else { value }, at))
}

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
        let key_ascii = key.is_ascii();
        let index = pairs.iter().position(|pair| {
            if key_ascii && pair.0.is_ascii() {
                pair.0 == key
            } else {
                canonical(&pair.0) == key
            }
        })?;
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
    #[inline]
    fn peek(&self) -> Option<u8> {
        self.text.as_bytes().get(self.at).copied()
    }

    #[inline]
    fn space(&mut self) {
        self.at = skip_space(self.text.as_bytes(), self.at);
    }

    #[inline]
    fn take(&mut self, wanted: u8) -> bool {
        let bytes = self.text.as_bytes();
        let found = self.at < bytes.len() && bytes[self.at] == wanted;
        self.at += usize::from(found);
        found
    }

    fn value(&mut self, depth: usize) -> Option<Json> {
        self.space();
        match self.peek()? {
            b'{' if depth < DEPTH_LIMIT => self.object(depth + 1),
            b'[' if depth < DEPTH_LIMIT => self.array(depth + 1),
            b'"' => self.marked_string().map(Json::String),
            b't' => self.word(b"true", Json::Bool(true)),
            b'f' => self.word(b"false", Json::Bool(false)),
            b'n' => self.word(b"null", Json::Null),
            b'-' | b'0'..=b'9' => self.number(),
            _ => None,
        }
    }

    #[inline]
    fn word(&mut self, word: &[u8], value: Json) -> Option<Json> {
        let bytes = self.text.as_bytes();
        let found = bytes.get(self.at..self.at + word.len()) == Some(word);
        self.at += word.len();
        found.then_some(value)
    }

    #[inline]
    fn digits(&mut self) -> usize {
        let bytes = self.text.as_bytes();
        let start = self.at;
        while self.at < bytes.len() && bytes[self.at].wrapping_sub(b'0') < 10 {
            self.at += 1;
        }
        self.at - start
    }

    fn number(&mut self) -> Option<Json> {
        let bytes = self.text.as_bytes();
        let start = self.at;
        let negative = self.take(b'-');
        let digit_start = self.at;
        let mut val: u64 = 0;
        while self.at < bytes.len() {
            let digit = bytes[self.at].wrapping_sub(b'0');
            if digit >= 10 {
                break;
            }
            val = val.wrapping_mul(10).wrapping_add(u64::from(digit));
            self.at += 1;
        }
        let count = self.at - digit_start;
        if count == 0 || (count > 1 && bytes[digit_start] == b'0') {
            return None;
        }
        if self.at - start <= 17 && !matches!(bytes.get(self.at), Some(b'.' | b'e' | b'E')) {
            let signed = val as i64;
            return Some(Json::Number(Number::Signed(if negative { -signed } else { signed })));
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

    fn column(&mut self, depth: usize) -> Option<Json> {
        let id = self.marked_string()?;
        let mut values = Vec::new();
        let mut fast = true;
        let bytes = self.text.as_bytes();
        self.at = skip_space(bytes, self.at);
        while self.at < bytes.len() && bytes[self.at] == b',' {
            self.at = skip_space(bytes, self.at + 1);
            if self.at >= bytes.len() {
                return None;
            }
            let next = bytes[self.at];
            if next == b']' {
                self.at += 1;
                return Some(Json::Column(id, values));
            }
            if next == b'[' || next == b'{' {
                return None;
            }
            if fast {
                if let Some((value, end)) = parse_column_number(bytes, self.at) {
                    values.push(value);
                    self.at = skip_space(bytes, end);
                    continue;
                }
                fast = false;
            }
            values.push(super::number(&self.value(depth)?, self.apple)?);
            self.at = skip_space(bytes, self.at);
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
        let mut places: Option<HashMap<String, usize>> = None;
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
            let existing = if let Some(map) = places.as_mut() {
                let canonical_key = if key.is_ascii() { key.clone() } else { canonical(&key).into_owned() };
                let entry = map.entry(canonical_key);
                match entry {
                    std::collections::hash_map::Entry::Occupied(occ) => Some(*occ.get()),
                    std::collections::hash_map::Entry::Vacant(vac) => {
                        vac.insert(pairs.len());
                        None
                    }
                }
            } else {
                let key_ascii = key.is_ascii();
                let mut found = None;
                let mut lazy_canon = None;
                for (index, pair) in pairs.iter().enumerate() {
                    let same = if key_ascii && pair.0.is_ascii() {
                        pair.0 == key
                    } else {
                        let target = lazy_canon.get_or_insert_with(|| canonical(&key));
                        canonical(&pair.0) == *target
                    };
                    if same {
                        found = Some(index);
                        break;
                    }
                }
                if found.is_none() && pairs.len() >= SMALL_OBJECT_LIMIT {
                    let mut map = HashMap::with_capacity(pairs.len() * 2 + 1);
                    for (index, pair) in pairs.iter().enumerate() {
                        let k = if pair.0.is_ascii() { pair.0.clone() } else { canonical(&pair.0).into_owned() };
                        map.entry(k).or_insert(index);
                    }
                    let k = if key_ascii { key.clone() } else { lazy_canon.unwrap_or_else(|| canonical(&key)).into_owned() };
                    map.insert(k, pairs.len());
                    places = Some(map);
                }
                found
            };
            match existing {
                Some(place) if !self.apple => pairs[place].1 = value,
                Some(_) => {}
                None => pairs.push((key, value)),
            }
            self.space();
            if !self.take(b',') && self.peek() != Some(b'}') {
                return None;
            }
        }
    }

    #[inline]
    fn marked_string(&mut self) -> Option<String> {
        let text = self.string()?;
        match text.strip_prefix('\u{feff}') {
            Some(rest) if self.apple => Some(rest.to_owned()),
            _ => Some(text),
        }
    }

    fn string(&mut self) -> Option<String> {
        let bytes = self.text.as_bytes();
        self.at += 1;
        let mut start = self.at;
        let first = find_string_special(bytes.get(start..)?);
        let pos = start + first;
        let byte = *bytes.get(pos)?;
        if byte == b'"' {
            self.at = pos + 1;
            let raw = &self.text[start..pos];
            return Some(raw.strip_prefix('\u{feff}').unwrap_or(raw).to_owned());
        }
        if byte < 0x20 {
            return None;
        }
        let mut out = String::with_capacity(first + 16);
        out.push_str(self.segment_at(start, pos));
        self.at = pos + 1;
        out.push(self.escape()?);
        start = self.at;
        loop {
            let offset = find_string_special(bytes.get(start..)?);
            let pos = start + offset;
            let byte = *bytes.get(pos)?;
            if byte == b'"' {
                out.push_str(self.segment_at(start, pos));
                self.at = pos + 1;
                return Some(out);
            }
            if byte < 0x20 {
                return None;
            }
            out.push_str(self.segment_at(start, pos));
            self.at = pos + 1;
            out.push(self.escape()?);
            start = self.at;
        }
    }

    #[inline]
    fn segment_at(&self, start: usize, end: usize) -> &str {
        let raw = &self.text[start..end];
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
