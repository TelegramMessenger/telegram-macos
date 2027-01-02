#![forbid(unsafe_code)]

use std::cmp::Ordering;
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
                if a.len() != b.len() {
                    return false;
                }
                let mut used = vec![false; b.len()];
                a.iter().all(|(key, value)| {
                    b.iter()
                        .zip(&mut used)
                        .find(|((other_key, other_value), taken)| {
                            !**taken && other_key == key && other_value == value
                        })
                        .is_some_and(|(_, taken)| {
                            *taken = true;
                            true
                        })
                })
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
        let mut out = Vec::with_capacity(self.encoded_len());
        self.write(&mut out);
        out
    }

    fn encoded_len(&self) -> usize {
        match self {
            Value::Unsigned(value) | Value::Negative(value) => head_len(*value),
            Value::Bytes(bytes) => head_len(bytes.len() as u64) + bytes.len(),
            Value::Text(text) => head_len(text.len() as u64) + text.len(),
            Value::List(values) => {
                head_len(values.len() as u64) + values.iter().map(Value::encoded_len).sum::<usize>()
            }
            Value::Map(entries) => {
                head_len(entries.len() as u64)
                    + entries
                        .iter()
                        .map(|(key, value)| key.encoded_len() + value.encoded_len())
                        .sum::<usize>()
            }
            Value::Flag(_) | Value::Null => 1,
        }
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
            Value::Map(entries) => write_map(out, entries),
            Value::Flag(value) => out.push(if *value { 0xf5 } else { 0xf4 }),
            Value::Null => out.push(0xf6),
        }
    }
}

fn scalar_order(value: &Value) -> Option<u8> {
    match value {
        Value::Unsigned(_) => Some(0),
        Value::Negative(_) => Some(1),
        Value::Bytes(_) => Some(2),
        Value::Text(_) => Some(3),
        Value::Flag(false) => Some(6),
        Value::Flag(true) => Some(7),
        Value::Null => Some(8),
        Value::List(_) | Value::Map(_) => None,
    }
}

fn cmp_scalar_key(left: &Value, right: &Value) -> Option<Ordering> {
    let left_tag = scalar_order(left)?;
    let right_tag = scalar_order(right)?;
    if left_tag != right_tag {
        return Some(left_tag.cmp(&right_tag));
    }
    Some(match (left, right) {
        (Value::Unsigned(a), Value::Unsigned(b)) | (Value::Negative(a), Value::Negative(b)) => {
            a.cmp(b)
        }
        (Value::Bytes(a), Value::Bytes(b)) => a.len().cmp(&b.len()).then_with(|| a.cmp(b)),
        (Value::Text(a), Value::Text(b)) => a
            .len()
            .cmp(&b.len())
            .then_with(|| a.as_bytes().cmp(b.as_bytes())),
        _ => Ordering::Equal,
    })
}

fn write_map(out: &mut Vec<u8>, entries: &[(Value, Value)]) {
    head(out, 5, entries.len() as u64);
    match entries {
        [] => {}
        [(key, value)] => {
            key.write(out);
            value.write(out);
        }
        _ if entries.iter().all(|(key, _)| scalar_order(key).is_some()) => {
            let sorted = entries
                .windows(2)
                .all(|pair| cmp_scalar_key(&pair[0].0, &pair[1].0) != Some(Ordering::Greater));
            if sorted {
                for (key, value) in entries {
                    key.write(out);
                    value.write(out);
                }
            } else if entries.len() <= 16 {
                let mut order = [0usize; 16];
                for (slot, index) in order[..entries.len()].iter_mut().enumerate() {
                    *index = slot;
                }
                order[..entries.len()].sort_by(|&a, &b| {
                    cmp_scalar_key(&entries[a].0, &entries[b].0).unwrap_or(Ordering::Equal)
                });
                for &index in &order[..entries.len()] {
                    entries[index].0.write(out);
                    entries[index].1.write(out);
                }
            } else {
                let mut order: Vec<usize> = (0..entries.len()).collect();
                order.sort_by(|&a, &b| {
                    cmp_scalar_key(&entries[a].0, &entries[b].0).unwrap_or(Ordering::Equal)
                });
                for index in order {
                    entries[index].0.write(out);
                    entries[index].1.write(out);
                }
            }
        }
        _ => {
            let mut key_buf = Vec::new();
            let mut spans = Vec::with_capacity(entries.len());
            let mut sorted = true;
            let mut prev_start = 0;
            let mut prev_end = 0;
            for (index, (key, value)) in entries.iter().enumerate() {
                let start = key_buf.len();
                key.write(&mut key_buf);
                let end = key_buf.len();
                if index > 0 && key_buf[prev_start..prev_end] > key_buf[start..end] {
                    sorted = false;
                }
                prev_start = start;
                prev_end = end;
                spans.push((start, end, value));
            }
            if !sorted {
                spans.sort_by(|a, b| key_buf[a.0..a.1].cmp(&key_buf[b.0..b.1]));
            }
            for (start, end, value) in spans {
                out.extend_from_slice(&key_buf[start..end]);
                value.write(out);
            }
        }
    }
}

fn head_len(value: u64) -> usize {
    if value <= 23 {
        1
    } else if value <= u64::from(u8::MAX) {
        2
    } else if value <= u64::from(u16::MAX) {
        3
    } else if value <= u64::from(u32::MAX) {
        5
    } else {
        9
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
        let left = (bytes.len() - self.position) as u64;
        let mut entries: Vec<(Value, Value)> =
            Vec::with_capacity(count.min(left / 2).min(4096) as usize);
        let mut names: Option<HashSet<String>> = None;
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
            if let Value::Text(text) = &key {
                if let Some(seen) = &mut names {
                    if !seen.insert(canonical(text).into_owned()) {
                        return None;
                    }
                } else if !text.is_ascii() {
                    let mut seen = HashSet::with_capacity(entries.len() + 1);
                    for (prev_key, _) in &entries {
                        if let Value::Text(prev_text) = prev_key {
                            seen.insert(prev_text.clone());
                        }
                    }
                    if !seen.insert(canonical(text).into_owned()) {
                        return None;
                    }
                    names = Some(seen);
                }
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
