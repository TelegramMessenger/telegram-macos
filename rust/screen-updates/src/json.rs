use std::borrow::Cow;

const MAX_DEPTH: usize = 513;
const BLOCK: usize = 16;
const MAX_DOUBLE_DIGITS: usize = 17;
const MAX_EXPONENT_BYTES: usize = 4;
const LONE_COPYRIGHT_SIGN: u8 = 0xA9;
const BYTE_ORDER_MARK: char = '\u{FEFF}';

pub struct Document<'a> {
    text: Cow<'a, str>,
    nodes: Vec<Node>,
}

struct Node {
    start: u32,
    next: u32,
}

#[derive(Clone, Copy)]
pub struct Value<'a> {
    text: &'a str,
    nodes: &'a [Node],
    index: usize,
}

impl<'a> Document<'a> {
    pub fn read(bytes: &'a [u8]) -> Option<Self> {
        let text = decode(bytes)?;
        u32::try_from(text.len()).ok()?;
        let mut reader = Reader { text: &text, place: 0 };
        let mut nodes = Vec::new();
        reader.skip_spaces();
        if !matches!(reader.byte(), Some(b'[' | b'{')) {
            return None;
        }
        reader.value(&mut nodes, MAX_DEPTH)?;
        reader.skip_spaces();
        let is_whole = reader.byte().is_none();
        is_whole.then_some(Self { text, nodes })
    }

    pub fn root(&self) -> Value<'_> {
        Value { text: &self.text, nodes: &self.nodes, index: 0 }
    }
}

impl<'a> Value<'a> {
    fn reader(self) -> Reader<'a> {
        let place = self.nodes.get(self.index).map_or(self.text.len(), |node| node.start as usize);
        Reader { text: self.text, place }
    }

    pub fn text(self) -> Option<Cow<'a, str>> {
        self.reader().string()
    }

    pub fn number(self) -> Option<f64> {
        self.reader().number()
    }

    pub fn integer(self) -> Option<i64> {
        self.reader().take_while(|b| matches!(b, b'0'..=b'9' | b'-' | b'.' | b'e' | b'E' | b'+')).parse().ok()
    }

    pub fn is_null(self) -> bool {
        self.reader().byte() == Some(b'n')
    }

    pub fn flag(self) -> Option<bool> {
        match self.reader().byte()? {
            b't' => Some(true),
            b'f' => Some(false),
            _ => None,
        }
    }

    pub fn items(self) -> Option<impl Iterator<Item = Self>> {
        (self.reader().byte()? == b'[').then(|| self.children())
    }

    pub fn members(self) -> Option<impl Iterator<Item = (Cow<'a, str>, Self)>> {
        let mut children = self.children();
        let member = move || Some((children.next()?.text()?, children.next()?));
        (self.reader().byte()? == b'{').then(|| std::iter::from_fn(member))
    }

    pub fn fields<const COUNT: usize>(self, names: [&str; COUNT]) -> Option<[Option<Self>; COUNT]> {
        let mut fields = [None; COUNT];
        for (key, value) in self.members()? {
            for (field, name) in fields.iter_mut().zip(names) {
                if name == key {
                    field.get_or_insert(value);
                }
            }
        }
        Some(fields)
    }

    fn children(self) -> impl Iterator<Item = Self> {
        let end = self.nodes.get(self.index).map_or(0, |node| node.next as usize);
        let nodes = self.nodes.get(..end).unwrap_or_default();
        let mut index = self.index + 1;
        std::iter::from_fn(move || {
            let child = Self { index, ..self };
            index = nodes.get(index)?.next as usize;
            Some(child)
        })
    }
}

#[derive(Clone, Copy)]
struct Reader<'a> {
    text: &'a str,
    place: usize,
}

impl<'a> Reader<'a> {
    fn rest(&self) -> &'a [u8] {
        self.text.as_bytes().get(self.place..).unwrap_or_default()
    }

    fn byte(&self) -> Option<u8> {
        self.rest().first().copied()
    }

    fn take(&mut self, expected: &[u8]) -> bool {
        let is_next = self.rest().starts_with(expected);
        if is_next {
            self.place += expected.len();
        }
        is_next
    }

    fn take_while(&mut self, is_wanted: impl Fn(u8) -> bool) -> &'a str {
        let rest = self.rest();
        let count = rest.iter().position(|byte| !is_wanted(*byte)).unwrap_or(rest.len());
        let start = self.place;
        self.place += count;
        self.text.get(start..self.place).unwrap_or_default()
    }

    fn skip_spaces(&mut self) {
        self.take_while(|byte| matches!(byte, b' ' | b'\t' | b'\n' | b'\r'));
    }

    fn value(&mut self, nodes: &mut Vec<Node>, depth: usize) -> Option<()> {
        let depth = depth.checked_sub(1)?;
        let index = self.open(nodes)?;
        match self.byte()? {
            b'"' => self.string().map(drop)?,
            b'[' => self.container(b']', |reader| reader.value(nodes, depth))?,
            b'{' => self.container(b'}', |reader| {
                let key = reader.open(nodes)?;
                reader.string()?;
                Self::close(nodes, key)?;
                reader.skip_spaces();
                reader.take(b":").then_some(())?;
                reader.skip_spaces();
                reader.value(nodes, depth)
            })?,
            b'n' => self.take(b"null").then_some(())?,
            b't' => self.take(b"true").then_some(())?,
            b'f' => self.take(b"false").then_some(())?,
            _ => self.number().map(drop)?,
        }
        Self::close(nodes, index)
    }

    fn open(&self, nodes: &mut Vec<Node>) -> Option<usize> {
        nodes.push(Node { start: u32::try_from(self.place).ok()?, next: 0 });
        nodes.len().checked_sub(1)
    }

    fn close(nodes: &mut [Node], index: usize) -> Option<()> {
        let next = u32::try_from(nodes.len()).ok()?;
        nodes.get_mut(index)?.next = next;
        Some(())
    }

    fn container(&mut self, close: u8, mut read: impl FnMut(&mut Self) -> Option<()>) -> Option<()> {
        self.place += 1;
        self.skip_spaces();
        while !self.take(&[close]) {
            read(self)?;
            self.skip_spaces();
            if self.take(b",") {
                self.skip_spaces();
            } else if self.byte()? != close {
                return None;
            }
        }
        Some(())
    }

    fn string(&mut self) -> Option<Cow<'a, str>> {
        if !self.take(b"\"") {
            return None;
        }
        let mut text = Cow::Borrowed(self.plain_text());
        while !self.take(b"\"") {
            let text = text.to_mut();
            text.push(self.escape()?);
            text.push_str(self.plain_text());
        }
        let without_mark = text.strip_prefix(BYTE_ORDER_MARK).map(|rest| Cow::Owned(rest.to_owned()));
        Some(without_mark.unwrap_or(text))
    }

    fn plain_text(&mut self) -> &'a str {
        let is_plain = |byte| (byte >= b' ') & (byte != b'"') & (byte != b'\\');
        let blocks = self.rest().as_chunks::<BLOCK>().0;
        let is_plain_block = |block: &&[u8; BLOCK]| block.iter().fold(true, |all, byte| all & is_plain(*byte));
        let start = self.place;
        self.place += blocks.iter().take_while(is_plain_block).count() * BLOCK;
        self.take_while(is_plain);
        self.text.get(start..self.place).unwrap_or_default()
    }

    fn escape(&mut self) -> Option<char> {
        let [b'\\', letter, ..] = *self.rest() else { return None };
        self.place += 2;
        Some(match letter {
            b'"' | b'\\' | b'/' => char::from(letter),
            b'b' => '\u{8}',
            b'f' => '\u{C}',
            b'n' => '\n',
            b'r' => '\r',
            b't' => '\t',
            b'u' => {
                let first = self.code_unit()?;
                if !(0xD800..0xDC00).contains(&first) {
                    return char::from_u32(first.into());
                }
                self.take(b"\\u").then_some(())?;
                return char::decode_utf16([first, self.code_unit()?]).next()?.ok();
            }
            _ => return None,
        })
    }

    fn code_unit(&mut self) -> Option<u16> {
        let digits = self.rest().get(..4)?;
        self.place += 4;
        digits.iter().try_fold(0, |unit, digit| {
            let digit = char::from(*digit).to_digit(16)?;
            Some(unit << 4 | u16::try_from(digit).ok()?)
        })
    }

    fn digits(&mut self) -> &'a str {
        self.take_while(|byte| byte.is_ascii_digit())
    }

    fn number(&mut self) -> Option<f64> {
        let start = self.place;
        let is_negative = self.take(b"-");
        let whole = self.digits();
        if whole.is_empty() || (whole.len() > 1 && whole.starts_with('0')) {
            return None;
        }
        let has_fraction = self.take(b".");
        let fraction = if has_fraction { self.digits() } else { "" };
        if has_fraction && fraction.is_empty() {
            return None;
        }
        let exponent = if self.take(b"e") || self.take(b"E") { Some(self.exponent()?) } else { None };
        if !has_fraction
            && exponent.is_none()
            && let Some(integer) = integer(is_negative, whole)
        {
            return Some(integer);
        }
        let digits = fraction.len() + if whole == "0" { 0 } else { whole.len() };
        if digits <= MAX_DOUBLE_DIGITS && (has_fraction || exponent.is_some()) {
            let double = self.text.get(start..self.place)?.parse().ok()?;
            return (double != f64::INFINITY).then_some(double);
        }
        decimal(is_negative, whole, fraction, exponent.unwrap_or(0))
    }

    fn exponent(&mut self) -> Option<i64> {
        let start = self.place;
        let _has_sign = self.take(b"+") || self.take(b"-");
        self.digits();
        let exponent = self.text.get(start..self.place)?;
        if exponent.len() > MAX_EXPONENT_BYTES { None } else { exponent.parse().ok() }
    }
}

fn integer(is_negative: bool, digits: &str) -> Option<f64> {
    if is_negative {
        let magnitude: i64 = digits.parse().ok()?;
        Some(magnitude.checked_neg()? as f64)
    } else {
        digits.parse::<u64>().ok().map(|integer| integer as f64)
    }
}

fn decimal(is_negative: bool, whole: &str, fraction: &str, exponent: i64) -> Option<f64> {
    let mut mantissa = 0u128;
    let mut scale = 0i64;
    let mut is_full = false;
    let whole = whole.bytes().map(|digit| (digit, false));
    for (digit, is_fraction) in whole.chain(fraction.bytes().map(|digit| (digit, true))) {
        let digit = digit.checked_sub(b'0')?;
        let longer = mantissa.checked_mul(10).and_then(|tens| tens.checked_add(digit.into()));
        match longer {
            Some(longer) if !is_full => {
                mantissa = longer;
                scale -= i64::from(is_fraction);
            }
            _ => {
                is_full = true;
                scale += i64::from(!is_fraction);
            }
        }
    }
    let scale = i8::try_from(scale).ok()?;
    let mut scale = i8::try_from(i64::from(scale) + exponent).ok()?;
    if mantissa == 0 {
        return Some(0.0);
    }
    while mantissa.is_multiple_of(10) && scale < i8::MAX {
        mantissa /= 10;
        scale += 1;
    }
    let mut double = 0.0;
    for byte in mantissa.to_be_bytes().as_chunks().0 {
        double = double * 65536.0 + f64::from(u16::from_be_bytes(*byte));
    }
    for _ in 0..scale.unsigned_abs() {
        double = if scale < 0 { double / 10.0 } else { double * 10.0 };
    }
    Some(if is_negative { -double } else { double })
}

fn decode(bytes: &[u8]) -> Option<Cow<'_, str>> {
    match bytes {
        [0xEF, 0xBB, 0xBF, rest @ ..] => utf8(rest),
        [0, 0, 0xFE, 0xFF, rest @ ..] => utf32(rest, u32::from_be_bytes),
        [0xFF, 0xFE, rest @ ..] => utf16(rest, u16::from_le_bytes),
        [0xFE, 0xFF, rest @ ..] => utf16(rest, u16::from_be_bytes),
        [0, 0, 0, _, ..] => utf32(bytes, u32::from_be_bytes),
        [_, 0, 0, 0, ..] => utf32(bytes, u32::from_le_bytes),
        [0, _, 0, _, _, ..] => utf16(bytes, u16::from_be_bytes),
        [_, 0, _, 0, _, ..] => utf16(bytes, u16::from_le_bytes),
        _ => utf8(bytes),
    }
}

fn utf8(bytes: &[u8]) -> Option<Cow<'_, str>> {
    if let Ok(text) = str::from_utf8(bytes) {
        return Some(Cow::Borrowed(text));
    }
    let mut text = String::new();
    for chunk in bytes.utf8_chunks() {
        text.push_str(chunk.valid());
        match chunk.invalid() {
            [] => {}
            [LONE_COPYRIGHT_SIGN] => text.push(char::REPLACEMENT_CHARACTER),
            _ => return None,
        }
    }
    Some(Cow::Owned(text))
}

fn utf16(bytes: &[u8], unit: fn([u8; 2]) -> u16) -> Option<Cow<'_, str>> {
    let units = bytes.as_chunks().0.iter().map(|bytes| unit(*bytes));
    char::decode_utf16(units).collect::<Result<String, _>>().ok().map(Cow::Owned)
}

fn utf32(bytes: &[u8], unit: fn([u8; 4]) -> u32) -> Option<Cow<'_, str>> {
    let units = bytes.as_chunks().0.iter().map(|bytes| unit(*bytes));
    units.map(char::from_u32).collect::<Option<String>>().map(Cow::Owned)
}
