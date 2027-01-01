use std::borrow::Cow;
use std::collections::BTreeMap;

pub type Object<'a> = BTreeMap<String, Value<'a>>;

#[derive(Clone)]
pub enum Value<'a> {
    Object(Object<'a>),
    Array(Vec<Value<'a>>),
    String(Cow<'a, str>),
    Atom(Cow<'a, str>),
}

impl PartialEq for Value<'_> {
    fn eq(&self, other: &Self) -> bool {
        match (self, other) {
            (Self::Array(a), Self::Array(b)) => a == b,
            (Self::Object(a), Self::Object(b)) => a == b,
            (Self::String(a), Self::String(b)) => a == b,
            (Self::Atom(a), Self::Atom(b)) => a == b || self.integer().is_some_and(|n| Some(n) == other.integer()),
            _ => false,
        }
    }
}

impl<'a> Value<'a> {
    pub fn object(self) -> Option<Object<'a>> {
        match self {
            Self::Object(map) => Some(map),
            _ => None,
        }
    }

    pub fn integer(&self) -> Option<i64> {
        match self {
            Self::Atom(n) if n == "true" => Some(1),
            Self::Atom(n) if n == "false" => Some(0),
            Self::Atom(n) => n.parse().ok(),
            _ => None,
        }
    }
}

pub fn parse(input: &str) -> Option<Object<'_>> {
    let bytes = input.as_bytes();
    if bytes.len() >= 4 && bytes[..4].contains(&0) {
        let little = bytes[0] != 0;
        let text = if bytes[1] == 0 && bytes[2] == 0 {
            let (words, tail) = bytes.as_chunks::<4>();
            if !tail.is_empty() {
                return None;
            }
            words
                .iter()
                .map(|&word| char::from_u32(if little { u32::from_le_bytes(word) } else { u32::from_be_bytes(word) }))
                .collect::<Option<String>>()?
        } else {
            let (words, tail) = bytes.as_chunks::<2>();
            if !tail.is_empty() {
                return None;
            }
            char::decode_utf16(
                words.iter().map(|&word| if little { u16::from_le_bytes(word) } else { u16::from_be_bytes(word) }),
            )
            .collect::<Result<String, _>>()
            .ok()?
        };
        return owned(read(&text, Numbers::Any)?).object();
    }
    read(input, Numbers::Any)?.object()
}

pub fn parse_integers(input: &str) -> Option<Object<'_>> {
    read(input, Numbers::Integers)?.object()
}

fn owned(value: Value<'_>) -> Value<'static> {
    match value {
        Value::Array(items) => Value::Array(items.into_iter().map(owned).collect()),
        Value::Object(map) => Value::Object(map.into_iter().map(|(k, v)| (k, owned(v))).collect()),
        Value::String(s) => Value::String(s.into_owned().into()),
        Value::Atom(s) => Value::Atom(s.into_owned().into()),
    }
}

enum Numbers {
    Any,
    Integers,
}

fn read(input: &str, numbers: Numbers) -> Option<Value<'_>> {
    let mut reader = Reader(input.strip_prefix('\u{feff}').unwrap_or(input), numbers);
    let value = reader.value(0)?;
    reader.space();
    reader.0.is_empty().then_some(value)
}

#[inline]
pub fn string_mark(bytes: &[u8], slash: bool) -> Option<usize> {
    const ONE: u64 = 0x0101_0101_0101_0101;
    const HIGH: u64 = ONE * 128;
    let (words, tail) = bytes.as_chunks::<8>();
    for (i, &word) in words.iter().enumerate() {
        let w = u64::from_le_bytes(word);
        let equal = |b: u8| {
            let x = w ^ (ONE * u64::from(b));
            x.wrapping_sub(ONE) & !x
        };
        let marks = (w.wrapping_sub(32 * ONE) & !w) | equal(b'"') | equal(b'\\') | if slash { equal(b'/') } else { 0 };
        if marks & HIGH != 0 {
            return Some(8 * i + (marks & HIGH).trailing_zeros() as usize / 8);
        }
    }
    tail.iter().position(|&b| b < 32 || b == b'"' || b == b'\\' || slash && b == b'/').map(|i| words.len() * 8 + i)
}

struct Reader<'a>(&'a str, Numbers);

impl<'a> Reader<'a> {
    fn take(&mut self, prefix: &str) -> bool {
        if let Some(rest) = self.0.strip_prefix(prefix) {
            self.0 = rest;
            true
        } else {
            false
        }
    }

    fn space(&mut self) {
        self.0 = self.0.trim_start_matches([' ', '\n', '\r', '\t']);
    }

    fn value(&mut self, depth: usize) -> Option<Value<'a>> {
        self.space();
        let first = *self.0.as_bytes().first()?;
        if first == b'{' || first == b'[' {
            let map = first == b'{';
            let close = if map { "}" } else { "]" };
            self.0 = &self.0[1..];
            self.space();
            let mut fields = Object::new();
            let mut items = Vec::new();
            while !self.take(close) {
                if depth >= 512 {
                    return None;
                }
                if map {
                    let key = self.string()?.into_owned();
                    self.space();
                    if !self.take(":") {
                        return None;
                    }
                    let value = self.value(depth + 1)?;
                    fields.entry(key).or_insert(value);
                } else {
                    items.push(self.value(depth + 1)?);
                }
                self.space();
                if self.take(close) {
                    break;
                }
                if !self.take(",") {
                    return None;
                }
                self.space();
            }
            return Some(if map { Value::Object(fields) } else { Value::Array(items) });
        }
        if first == b'"' {
            return self.string().map(Value::String);
        }
        for word in ["null", "true", "false"] {
            if self.take(word) {
                return Some(Value::Atom(word.into()));
            }
        }
        self.number().map(Value::Atom)
    }

    fn hex(&mut self) -> Option<u32> {
        let digits = self.0.get(..4)?;
        if !digits.bytes().all(|b| b.is_ascii_hexdigit()) {
            return None;
        }
        self.0 = &self.0[4..];
        u32::from_str_radix(digits, 16).ok()
    }

    fn string(&mut self) -> Option<Cow<'a, str>> {
        if !self.take("\"") {
            return None;
        }
        let mut result = String::new();
        loop {
            let n = string_mark(self.0.as_bytes(), false)?;
            let part = &self.0[..n];
            self.0 = &self.0[n..];
            if self.take("\"") {
                if result.is_empty() {
                    return Some(part.into());
                }
                result.push_str(part);
                return Some(result.into());
            }
            if !self.take("\\") {
                return None;
            }
            result.push_str(part);
            let escape = self.0.chars().next()?;
            self.0 = &self.0[escape.len_utf8()..];
            result.push(match escape {
                '"' | '\\' | '/' => escape,
                'b' => '\x08',
                'f' => '\x0c',
                'n' => '\n',
                'r' => '\r',
                't' => '\t',
                'u' => {
                    let mut code = self.hex()?;
                    if (0xd800..=0xdbff).contains(&code) {
                        if !self.take("\\u") {
                            return None;
                        }
                        let low = self.hex()?;
                        if !(0xdc00..=0xdfff).contains(&low) {
                            return None;
                        }
                        code = 0x10000 + ((code - 0xd800) << 10) + low - 0xdc00;
                    }
                    char::from_u32(code)?
                }
                _ => return None,
            });
        }
    }

    fn digits(&mut self) -> Option<&'a str> {
        let start = self.0;
        self.0 = start.trim_start_matches(|c: char| c.is_ascii_digit());
        let count = start.len() - self.0.len();
        (count != 0).then_some(&start[..count])
    }

    fn number(&mut self) -> Option<Cow<'a, str>> {
        let start = self.0;
        let negative = self.take("-");
        let whole = self.digits()?;
        if whole.len() > 1 && whole.starts_with('0') {
            return None;
        }
        if matches!(self.1, Numbers::Integers) && self.0.starts_with(['.', 'e', 'E']) {
            return None;
        }
        let fraction = if self.take(".") { self.digits()? } else { "" };
        let exponent = if self.take("e") || self.take("E") {
            let start = self.0.len();
            let minus = self.take("-");
            if !minus {
                self.take("+");
            }
            let e = self.digits()?.parse::<i32>().ok()?;
            if start - self.0.len() > 4 {
                return None;
            }
            Some(if minus { -e } else { e })
        } else {
            None
        };
        let token = &start[..start.len() - self.0.len()];
        if fraction.is_empty() && exponent.is_none() && whole.len() <= 19 {
            return Some(if token == "-0" { "0" } else { token }.into());
        }
        if whole.trim_start_matches('0').len() + fraction.len() > 17 {
            return decimal(negative, whole, fraction, exponent.unwrap_or(0)).map(Cow::Owned);
        }
        let number = token.parse::<f64>().ok()?;
        if !number.is_finite() {
            return None;
        }
        let scientific = format!("{number:.16e}");
        let (digits, power) = scientific.split_once('e')?;
        let power = power.parse::<i32>().ok()?;
        let text = if (-4..17).contains(&power) {
            format!("{number:.precision$}", precision = (16 - power) as usize)
        } else {
            return Some(format!("{}e{power:+03}", digits.trim_end_matches('0').trim_end_matches('.')).into());
        };
        Some(if text.contains('.') { text.trim_end_matches('0').trim_end_matches('.').to_owned() } else { text }.into())
    }
}

fn decimal(negative: bool, whole: &str, fraction: &str, exponent: i32) -> Option<String> {
    let mut mantissa = 0u128;
    let mut power = exponent.checked_sub(i32::try_from(fraction.len()).ok()?)?;
    let digits = whole.bytes().chain(fraction.bytes());
    for (i, b) in digits.enumerate() {
        let Some(next) = mantissa.checked_mul(10).and_then(|n| n.checked_add(u128::from(b - b'0'))) else {
            power = power.checked_add(i32::try_from(whole.len() + fraction.len() - i).ok()?)?;
            break;
        };
        mantissa = next;
    }
    if !(-128..=127).contains(&power) {
        return None;
    }
    if mantissa == 0 {
        return Some("0".into());
    }
    let mut text = mantissa.to_string();
    if power >= 0 {
        text.extend(std::iter::repeat_n('0', power as usize));
    } else {
        let places = (-power) as usize;
        if text.len() <= places {
            text = format!("{text:0>width$}", width = places + 1);
        }
        text.insert(text.len() - places, '.');
        text.truncate(text.trim_end_matches('0').trim_end_matches('.').len());
    }
    if negative {
        text.insert(0, '-');
    }
    Some(text)
}
