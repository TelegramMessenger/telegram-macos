#![forbid(unsafe_code)]

use std::collections::HashSet;
use telegram_characters::{canonical, is_same};

pub const MAXIMUM_DEPTH: usize = 4;

#[derive(Clone)]
pub enum Value {
    Unsigned(u64),
    Negative(u64),
    Bytes(Vec<u8>),
    Text(String),
    List(Vec<Value>),
    Map(Vec<(Value, Value)>),
    Flag(bool),
    Null,
}

impl std::fmt::Debug for Value {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("Value(..)")
    }
}

impl PartialEq for Value {
    fn eq(&self, other: &Value) -> bool {
        match (self, other) {
            (Value::Unsigned(a), Value::Unsigned(b)) | (Value::Negative(a), Value::Negative(b)) => {
                a == b
            }
            (Value::Bytes(a), Value::Bytes(b)) => a == b,
            (Value::Text(a), Value::Text(b)) => is_same(a, b),
            (Value::List(a), Value::List(b)) => a == b,
            (Value::Map(a), Value::Map(b)) => {
                a.len() == b.len() && a.iter().all(|(key, value)| other.get(key) == Some(value))
            }
            (Value::Flag(a), Value::Flag(b)) => a == b,
            (Value::Null, Value::Null) => true,
            _ => false,
        }
    }
}

impl Value {
    pub fn get(&self, key: &Value) -> Option<&Value> {
        match self {
            Value::Map(entries) => entries
                .iter()
                .find(|entry| entry.0 == *key)
                .map(|entry| &entry.1),
            _ => None,
        }
    }

    pub fn decode(encoded: &[u8]) -> Option<Value> {
        let mut reader = Reader {
            bytes: encoded,
            position: 0,
        };
        let value = reader.value(0)?;
        (reader.position == encoded.len()).then_some(value)
    }

    pub fn encode(&self) -> Vec<u8> {
        let mut out = Vec::new();
        self.write(&mut out);
        out
    }

    fn write(&self, out: &mut Vec<u8>) {
        match self {
            Value::Unsigned(value) => head(out, 0, *value),
            Value::Negative(value) => head(out, 1, *value),
            Value::Bytes(bytes) => {
                head(out, 2, bytes.len() as u64);
                out.extend_from_slice(bytes);
            }
            Value::Text(text) => {
                head(out, 3, text.len() as u64);
                out.extend_from_slice(text.as_bytes());
            }
            Value::List(values) => {
                head(out, 4, values.len() as u64);
                for value in values {
                    value.write(out);
                }
            }
            Value::Map(entries) => {
                head(out, 5, entries.len() as u64);
                let mut sorted: Vec<_> = entries
                    .iter()
                    .map(|(key, value)| (key.encode(), value))
                    .collect();
                sorted.sort_by(|a, b| a.0.cmp(&b.0));
                for (key, value) in sorted {
                    out.extend_from_slice(&key);
                    value.write(out);
                }
            }
            Value::Flag(value) => out.push(if *value { 0xf5 } else { 0xf4 }),
            Value::Null => out.push(0xf6),
        }
    }
}

fn head(out: &mut Vec<u8>, major: u8, value: u64) {
    let major = major << 5;
    if value <= 23 {
        out.push(major | value as u8);
    } else if let Ok(value) = u8::try_from(value) {
        out.extend_from_slice(&[major | 24, value]);
    } else if let Ok(value) = u16::try_from(value) {
        out.push(major | 25);
        out.extend_from_slice(&value.to_be_bytes());
    } else if let Ok(value) = u32::try_from(value) {
        out.push(major | 26);
        out.extend_from_slice(&value.to_be_bytes());
    } else {
        out.push(major | 27);
        out.extend_from_slice(&value.to_be_bytes());
    }
}

struct Reader<'a> {
    bytes: &'a [u8],
    position: usize,
}

impl<'a> Reader<'a> {
    fn value(&mut self, depth: usize) -> Option<Value> {
        let (major, argument) = self.head()?;
        match (major, argument) {
            (0, _) => Some(Value::Unsigned(argument)),
            (1, _) => Some(Value::Negative(argument)),
            (2, _) => self
                .take(argument)
                .map(|bytes| Value::Bytes(bytes.to_vec())),
            (3, _) => self
                .take(argument)
                .map(|bytes| Value::Text(String::from_utf8_lossy(bytes).into_owned())),
            (4, _) => self.list(argument, depth + 1),
            (5, _) => self.map(argument, depth + 1),
            (7, 20 | 21) => Some(Value::Flag(argument == 21)),
            (7, 22) => Some(Value::Null),
            _ => None,
        }
    }

    fn list(&mut self, count: u64, depth: usize) -> Option<Value> {
        if depth > MAXIMUM_DEPTH {
            return None;
        }
        let left = (self.bytes.len() - self.position) as u64;
        let mut values = Vec::with_capacity(count.min(left).min(4096) as usize);
        for _ in 0..count {
            values.push(self.value(depth)?);
        }
        Some(Value::List(values))
    }

    fn map(&mut self, count: u64, depth: usize) -> Option<Value> {
        if depth > MAXIMUM_DEPTH {
            return None;
        }
        let bytes = self.bytes;
        let mut entries = Vec::new();
        let mut names = HashSet::new();
        let mut previous: &[u8] = &[];
        for _ in 0..count {
            let start = self.position;
            if !matches!(bytes.get(start)? >> 5, 0 | 1 | 3) {
                return None;
            }
            let key = self.value(depth)?;
            let encoded = &bytes[start..self.position];
            if previous >= encoded {
                return None;
            }
            let value = self.value(depth)?;
            if let Value::Text(text) = &key
                && !names.insert(canonical(text).into_owned())
            {
                return None;
            }
            entries.push((key, value));
            previous = encoded;
        }
        Some(Value::Map(entries))
    }

    fn head(&mut self) -> Option<(u8, u64)> {
        let first = *self.take(1)?.first()?;
        let (major, short) = (first >> 5, first & 31);
        if short <= 23 {
            return Some((major, u64::from(short)));
        }
        if short >= 28 || major == 7 {
            return None;
        }
        let argument = self
            .take(1 << (short - 24))?
            .iter()
            .fold(0u64, |sum, byte| sum << 8 | u64::from(*byte));
        let least = [24, 0x100, 0x1_0000, 0x1_0000_0000][usize::from(short - 24)];
        (argument >= least).then_some((major, argument))
    }

    fn take(&mut self, count: u64) -> Option<&'a [u8]> {
        let count = usize::try_from(count)
            .ok()
            .filter(|count| *count <= self.bytes.len() - self.position)?;
        let start = self.position;
        self.position += count;
        Some(&self.bytes[start..self.position])
    }
}
