use std::borrow::Cow;
use std::fmt::Write;
use std::str;

const DEPTH: usize = 512;
const LEAST_PLAIN: f64 = 1e-4;

pub(crate) fn utf16(bytes: &[u8], read: fn([u8; 2]) -> u16) -> Option<String> {
    char::decode_utf16(bytes.as_chunks().0.iter().map(|&unit| read(unit))).map(Result::ok).collect()
}

fn utf32(bytes: &[u8], read: fn([u8; 4]) -> u32) -> Option<String> {
    bytes.as_chunks().0.iter().map(|&value| char::from_u32(read(value))).collect()
}

pub(crate) fn utf8(bytes: &[u8]) -> Option<Cow<'_, [u8]>> {
    let text = match *bytes {
        [0, 0, 0xFE, 0xFF, ref rest @ ..] => utf32(rest, u32::from_be_bytes),
        [0xFE, 0xFF, 0, 0, ref rest @ ..] => utf32(rest, u32::from_le_bytes),
        [0xFE, 0xFF, ref rest @ ..] => utf16(rest, u16::from_be_bytes),
        [0xFF, 0xFE, ref rest @ ..] => utf16(rest, u16::from_le_bytes),
        [0xEF, 0xBB, 0xBF, ref rest @ ..] => return Some(rest.into()),
        [0, 0, 0, last, ..] if last != 0 => utf32(bytes, u32::from_be_bytes),
        [first, 0, 0, 0, ..] if first != 0 => utf32(bytes, u32::from_le_bytes),
        [0, first, 0, second, ..] if first != 0 && second != 0 => utf16(bytes, u16::from_be_bytes),
        [first, 0, second, 0, ..] if first != 0 && second != 0 => utf16(bytes, u16::from_le_bytes),
        _ => return Some(bytes.into()),
    };
    text.map(|text| Cow::Owned(text.into_bytes()))
}

pub struct Json<'a> {
    bytes: &'a [u8],
    at: usize,
    depth: usize,
}

impl<'a> Json<'a> {
    pub fn read<T>(bytes: &'a [u8], value: impl FnOnce(&mut Self) -> Option<T>) -> Option<T> {
        let mut json = Self { bytes, at: 0, depth: 0 };
        let value = value(&mut json)?;
        json.next().is_none().then_some(value)
    }

    fn peek(&self) -> Option<u8> {
        self.bytes.get(self.at).copied()
    }

    fn next(&mut self) -> Option<u8> {
        while matches!(self.peek()?, b' ' | b'\t' | b'\n' | b'\r') {
            self.at += 1;
        }
        self.peek()
    }

    fn expect(&mut self, byte: u8) -> Option<()> {
        (self.next()? == byte).then(|| self.at += 1)
    }

    fn list(&mut self, start: u8, end: u8, mut item: impl FnMut(&mut Self) -> Option<()>) -> Option<()> {
        self.expect(start)?;
        self.depth += 1;
        if self.depth > DEPTH {
            return None;
        }
        while self.next()? != end {
            item(self)?;
            match self.next()? {
                b',' => self.at += 1,
                byte if byte == end => break,
                _ => return None,
            }
        }
        self.depth -= 1;
        self.at += 1;
        Some(())
    }

    pub fn array(&mut self, item: impl FnMut(&mut Self) -> Option<()>) -> Option<()> {
        self.list(b'[', b']', item)
    }

    pub fn object(&mut self, mut field: impl FnMut(&mut Self, &str) -> Option<()>) -> Option<()> {
        self.list(b'{', b'}', |json| {
            let key = json.string()?;
            json.expect(b':')?;
            field(json, &key)
        })
    }

    pub fn field<T>(&mut self, slot: &mut Option<T>, read: impl FnOnce(&mut Self) -> Option<T>) -> Option<()> {
        if slot.is_some() {
            return self.skip();
        }
        *slot = Some(read(self)?);
        Some(())
    }

    fn quoted(&mut self) -> Option<&'a [u8]> {
        self.expect(b'"')?;
        let start = self.at;
        loop {
            match self.peek()? {
                b'"' => break,
                b'\\' if self.bytes.get(self.at + 1) == Some(&b'u') => {
                    let digits = self.bytes.get(self.at + 2..self.at + 6)?;
                    if digits.contains(&b'"') {
                        return None;
                    }
                    self.at += 6;
                }
                b'\\' => self.at += 2,
                _ => self.at += 1,
            }
        }
        self.at += 1;
        Some(&self.bytes[start..self.at - 1])
    }

    pub(crate) fn string(&mut self) -> Option<Cow<'a, str>> {
        let bytes = self.quoted()?;
        if bytes.iter().any(|&byte| byte < 0x20) {
            return None;
        }
        let mut parts = bytes.splitn(2, |&byte| byte == b'\\');
        let first = str::from_utf8(parts.next()?).ok()?;
        let Some(mut rest) = parts.next() else { return Some(Cow::Borrowed(first)) };
        let mut text = String::with_capacity(bytes.len());
        text.push_str(first);
        loop {
            text.push(escaped(&mut rest)?);
            let end = rest.iter().position(|&byte| byte == b'\\').unwrap_or(rest.len());
            text.push_str(str::from_utf8(&rest[..end]).ok()?);
            match rest.get(end + 1..) {
                Some(next) => rest = next,
                None => return Some(Cow::Owned(text)),
            }
        }
    }

    pub(crate) fn base64(&mut self, decode: impl FnOnce(&[u8]) -> Option<Vec<u8>>) -> Option<Vec<u8>> {
        self.expect(b'"')?;
        let rest = &self.bytes[self.at..];
        let end = rest.iter().position(|&b| b == b'"')?;
        self.at += end + 1;
        let data = &rest[..end];
        if !data.contains(&b'\\') {
            return decode(data);
        }
        let mut bytes = Vec::with_capacity(data.len());
        let mut parts = data.split(|&v| v == b'\\');
        bytes.extend_from_slice(parts.next()?);
        for part in parts {
            if part.first() != Some(&b'/') {
                return None;
            }
            bytes.extend_from_slice(part);
        }
        decode(&bytes)
    }

    fn digits(&mut self) -> &'a [u8] {
        let start = self.at;
        while matches!(self.peek(), Some(b'0'..=b'9' | b'.' | b'+' | b'-' | b'e' | b'E')) {
            self.at += 1;
        }
        &self.bytes[start..self.at]
    }

    fn value(&mut self) -> Option<(&'a [u8], f64)> {
        self.next()?;
        let number = self.digits();
        let digits = number.strip_prefix(b"-").unwrap_or(number);
        let is_whole = |byte: &u8| byte.is_ascii_digit();
        let is_valid = match digits {
            [b'0', next, ..] if is_whole(next) => false,
            [first, .., last] => {
                is_whole(first) && is_whole(last) && !has_pair(digits, b'.', |next| next | 0x20 == b'e')
            }
            [only] => is_whole(only),
            [] => false,
        };
        let value = str::from_utf8(number).ok().filter(|_| is_valid)?.parse().ok()?;
        Some((number, value))
    }

    pub fn number(&mut self) -> Option<f64> {
        let (digits, value) = self.value()?;
        let (fours, rest) = digits.as_chunks::<4>();
        let mut signs = fours.iter().flatten().chain(rest.iter().rev());
        let first = signs.find(|sign| matches!(sign, b'1'..=b'9' | b'e' | b'E'));
        let is_zero = !first.is_some_and(u8::is_ascii_digit);
        (value.is_finite() && (value != 0.0 || is_zero)).then_some(value)
    }

    pub(crate) fn integer(&mut self) -> Option<u32> {
        let value = self.value()?.1;
        (value.fract() == 0.0 && (0.0..=f64::from(u32::MAX)).contains(&value)).then_some(value as u32)
    }

    fn two<T: Copy + Default>(&mut self, mut read: impl FnMut(&mut Self) -> Option<T>) -> Option<[T; 2]> {
        let (mut values, mut count) = ([T::default(); 2], 0);
        self.array(|json| {
            match values.get_mut(count) {
                Some(value) => *value = read(json)?,
                None => json.skip()?,
            }
            count += 1;
            Some(())
        })?;
        (count >= 2).then_some(values)
    }

    pub(crate) fn pair(&mut self) -> Option<[f64; 2]> {
        self.two(Self::number)
    }

    pub(crate) fn rect(&mut self) -> Option<[f64; 4]> {
        let [[x, y], [width, height]] = self.two(Self::pair)?;
        Some([x, y, width, height])
    }

    pub fn nullable<T>(&mut self, read: impl FnOnce(&mut Self) -> Option<T>) -> Option<Option<T>> {
        if self.next()? == b'n' { self.skip().map(|()| None) } else { read(self).map(Some) }
    }

    pub fn skip(&mut self) -> Option<()> {
        match self.next()? {
            b'"' => self.quoted().map(|_| ()),
            b'{' => self.list(b'{', b'}', |json| {
                json.next()?;
                json.quoted()?;
                json.expect(b':')?;
                json.skip()
            }),
            b'[' => self.list(b'[', b']', Self::skip),
            b'-' | b'0'..=b'9' => {
                self.digits();
                Some(())
            }
            _ => {
                let word = [&b"true"[..], b"false", b"null"]
                    .into_iter()
                    .find(|word| self.bytes[self.at..].starts_with(word))?;
                self.at += word.len();
                Some(())
            }
        }
    }
}

fn has_pair(bytes: &[u8], first: u8, second: impl Fn(u8) -> bool) -> bool {
    bytes.windows(2).any(|pair| pair[0] == first && second(pair[1]))
}

fn hex(bytes: &mut &[u8]) -> Option<u32> {
    let (digits, rest) = bytes.split_first_chunk::<4>()?;
    *bytes = rest;
    digits.iter().try_fold(0, |value, &digit| Some(value << 4 | char::from(digit).to_digit(16)?))
}

fn escaped(rest: &mut &[u8]) -> Option<char> {
    let (&byte, after) = rest.split_first()?;
    *rest = after;
    Some(match byte {
        b'"' | b'\\' | b'/' => char::from(byte),
        b'b' => '\u{8}',
        b'f' => '\u{C}',
        b'n' => '\n',
        b'r' => '\r',
        b't' => '\t',
        b'u' => {
            let value = hex(rest)?;
            if value & 0xFC00 != 0xD800 {
                return char::from_u32(value);
            }
            *rest = rest.strip_prefix(b"\\u")?;
            let low = hex(rest)?.checked_sub(0xDC00).filter(|&low| low < 0x400)?;
            char::from_u32(0x10000 + ((value - 0xD800) << 10) + low)?
        }
        _ => return None,
    })
}

fn is_between(value: f64, places: usize) -> bool {
    let exponent = (value.to_bits() >> 52 & 0x7FF) as usize;
    let binary_places = 1075_usize.saturating_sub(exponent + (value.to_bits() | 1 << 52).trailing_zeros() as usize);
    binary_places == places + 1
}

#[derive(Default)]
pub(crate) struct Printer {
    text: String,
}

impl Printer {
    pub(crate) fn reserve(&mut self, bytes: usize) {
        self.text.reserve(bytes);
    }

    pub(crate) fn raw(&mut self, text: &str) {
        self.text.push_str(text);
    }

    pub(crate) fn list<T>(&mut self, items: impl IntoIterator<Item = T>, mut print: impl FnMut(&mut Self, T)) {
        self.raw("[");
        for (index, item) in items.into_iter().enumerate() {
            if index > 0 {
                self.raw(",");
            }
            print(self, item);
        }
        self.raw("]");
    }

    pub(crate) fn number(&mut self, value: f64) {
        let start = self.text.len();
        if value == 0.0 || value.abs() >= LEAST_PLAIN {
            let _ = write!(self.text, "{value}");
            let places = self.text[start..].split_once('.').map_or(0, |(_, places)| places.len());
            if is_between(value, places) {
                self.text.truncate(start);
                let _ = write!(self.text, "{value:.places$}");
            }
            return;
        }
        let _ = write!(self.text, "{value:e}");
        let Some((digits, power)) = self.text[start..].split_once("e-") else { return };
        let (count, power) = (digits.len(), power.parse().unwrap_or(0));
        let places = digits.split_once('.').map_or(0, |(_, places)| places.len());
        if is_between(value, places + power) {
            self.text.truncate(start);
            let _ = write!(self.text, "{value:.places$e}");
        }
        self.text.truncate(start + count);
        let _ = write!(self.text, "e-{power:02}");
    }

    pub(crate) fn pair(&mut self, [first, second]: [f64; 2]) {
        self.list([first, second], Self::number);
    }

    pub(crate) fn rect(&mut self, [x, y, width, height]: [f64; 4]) {
        self.list([[x, y], [width, height]], Self::pair);
    }

    pub(crate) fn string(&mut self, text: &str) {
        self.raw("\"");
        let mut start = 0;
        for (index, byte) in text.bytes().enumerate() {
            let escape = match byte {
                b'"' => "\\\"",
                b'\\' => "\\\\",
                b'/' => "\\/",
                0x8 => "\\b",
                0xC => "\\f",
                b'\n' => "\\n",
                b'\r' => "\\r",
                b'\t' => "\\t",
                0..0x20 => "",
                _ => continue,
            };
            self.raw(&text[start..index]);
            start = index + 1;
            match escape {
                "" => drop(write!(self.text, "\\u{byte:04x}")),
                _ => self.raw(escape),
            }
        }
        self.raw(&text[start..]);
        self.raw("\"");
    }

    pub(crate) fn finish(self, limit: usize) -> Option<Vec<u8>> {
        (self.text.len() <= limit).then(|| self.text.into_bytes())
    }
}
