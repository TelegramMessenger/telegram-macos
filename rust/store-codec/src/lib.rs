#![forbid(unsafe_code)]

mod refused;

use std::borrow::Cow;
use std::cmp::Ordering;
use std::ops::Range;
use telegram_characters::composed;

pub const MAX_DEPTH: usize = 16;
pub const MAX_NODES: usize = 100_000;
pub const MAX_STRING: usize = 1 << 20;
const BLOB_MAGIC: &[u8] = b"LST1";

#[derive(Clone, Debug, PartialEq)]
pub enum Value<'a> {
    Null,
    Bool(bool),
    Int(i64),
    Double(f64),
    String(Cow<'a, str>),
    List(Vec<Value<'a>>),
    Record(Vec<(Cow<'a, str>, Value<'a>)>),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Refusal {
    Quota,
    Value,
    Unordered,
}

#[derive(Clone, Copy, Debug)]
pub struct Limits {
    pub max_keys: usize,
    pub max_key_bytes: usize,
}

#[derive(Debug, PartialEq)]
pub struct Entry<'a> {
    pub key: &'a str,
    pub value: Value<'a>,
    pub bytes: Range<usize>,
}

pub fn has_a_fixed_order(key: &str) -> bool {
    key.is_ascii()
        || key.chars().all(|character| {
            composed(character.encode_utf8(&mut [0; 4]))
                .chars()
                .eq([character])
        })
}

fn order(left: &str, right: &str) -> Option<Ordering> {
    if left.is_ascii() && right.is_ascii() {
        return Some(left.cmp(right));
    }
    (has_a_fixed_order(left) && has_a_fixed_order(right))
        .then(|| composed(left).as_bytes().cmp(composed(right).as_bytes()))
}

fn ascends(last: &str, key: &str) -> Result<(), Refusal> {
    match order(last, key) {
        Some(Ordering::Less) => Ok(()),
        Some(_) => Err(Refusal::Value),
        None => Err(Refusal::Unordered),
    }
}

pub fn is_valid_key(key: &str, max_bytes: usize) -> bool {
    !key.is_empty()
        && key.len() <= max_bytes
        && key.chars().all(|character| {
            let scalar = u32::from(character);
            if scalar < 128 {
                return (32..=126).contains(&scalar);
            }
            let next = refused::REFUSED.partition_point(|&(_, last)| last < scalar);
            refused::REFUSED
                .get(next)
                .is_none_or(|&(first, _)| scalar < first)
        })
}

pub fn encode(value: &Value, limit: usize) -> Result<Vec<u8>, Refusal> {
    let mut writer = Writer {
        out: Vec::new(),
        nodes: 0,
        limit,
        unordered: false,
    };
    if writer.value(value, 0) {
        Ok(writer.out)
    } else if writer.unordered {
        Err(Refusal::Unordered)
    } else if writer.out.len() > limit {
        Err(Refusal::Quota)
    } else {
        Err(Refusal::Value)
    }
}

struct Writer {
    out: Vec<u8>,
    nodes: usize,
    limit: usize,
    unordered: bool,
}

impl Writer {
    fn varint(&mut self, mut number: u64) {
        while number >= 0x80 {
            self.out.push((number & 0x7f) as u8 | 0x80);
            number >>= 7;
        }
        self.out.push(number as u8);
    }

    fn string(&mut self, text: &str) {
        self.varint(text.len() as u64);
        self.out.extend_from_slice(text.as_bytes());
    }

    fn value(&mut self, value: &Value, depth: usize) -> bool {
        self.nodes += 1;
        if self.nodes > MAX_NODES || depth > MAX_DEPTH || self.out.len() > self.limit {
            return false;
        }
        match value {
            Value::Null => self.out.push(0),
            Value::Bool(flag) => self.out.push(if *flag { 2 } else { 1 }),
            Value::Int(number) => {
                self.out.push(3);
                self.varint(((number << 1) ^ (number >> 63)) as u64);
            }
            Value::Double(number) => {
                if !number.is_finite() {
                    return false;
                }
                self.out.push(4);
                self.out.extend_from_slice(&number.to_le_bytes());
            }
            Value::String(text) => {
                if text.len() > MAX_STRING {
                    return false;
                }
                self.out.push(5);
                self.string(text);
            }
            Value::List(items) => {
                self.out.push(6);
                self.varint(items.len() as u64);
                if !items.iter().all(|item| self.value(item, depth + 1)) {
                    return false;
                }
            }
            Value::Record(fields) => {
                self.out.push(7);
                self.varint(fields.len() as u64);
                if fields.len() > 1 && !fields.iter().all(|(key, _)| has_a_fixed_order(key)) {
                    self.unordered = true;
                    return false;
                }
                let unsorted = fields
                    .windows(2)
                    .any(|pair| order(&pair[0].0, &pair[1].0) != Some(Ordering::Less));
                if unsorted {
                    let mut sorted: Vec<&(Cow<str>, Value)> = fields.iter().collect();
                    sorted
                        .sort_by(|left, right| order(&left.0, &right.0).unwrap_or(Ordering::Equal));
                    if !sorted
                        .into_iter()
                        .all(|(key, item)| self.field(key, item, depth))
                    {
                        return false;
                    }
                } else if !fields
                    .iter()
                    .all(|(key, item)| self.field(key, item, depth))
                {
                    return false;
                }
            }
        }
        self.out.len() <= self.limit
    }

    fn field(&mut self, key: &str, item: &Value, depth: usize) -> bool {
        if key.len() > MAX_STRING {
            return false;
        }
        self.string(key);
        self.value(item, depth + 1)
    }
}

struct Reader<'a> {
    data: &'a [u8],
    offset: usize,
    nodes: usize,
}

impl<'a> Reader<'a> {
    fn new(data: &'a [u8]) -> Self {
        Self {
            data,
            offset: 0,
            nodes: 0,
        }
    }

    fn left(&self) -> usize {
        self.data.len() - self.offset
    }

    fn byte(&mut self) -> Result<u8, Refusal> {
        let byte = *self.data.get(self.offset).ok_or(Refusal::Value)?;
        self.offset += 1;
        Ok(byte)
    }

    fn take(&mut self, count: usize) -> Result<&'a [u8], Refusal> {
        let end = self.offset.checked_add(count).ok_or(Refusal::Value)?;
        let bytes = self.data.get(self.offset..end).ok_or(Refusal::Value)?;
        self.offset += count;
        Ok(bytes)
    }

    fn varint(&mut self) -> Result<u64, Refusal> {
        let mut result = 0;
        for shift in (0..70).step_by(7) {
            let byte = self.byte()?;
            if shift == 63 && byte > 1 {
                return Err(Refusal::Value);
            }
            result |= u64::from(byte & 0x7f) << shift;
            if byte & 0x80 == 0 {
                return Ok(result);
            }
        }
        Err(Refusal::Value)
    }

    fn count(&mut self, most: usize) -> Result<usize, Refusal> {
        usize::try_from(self.varint()?)
            .ok()
            .filter(|&count| count <= most)
            .ok_or(Refusal::Value)
    }

    fn string(&mut self) -> Result<&'a str, Refusal> {
        let count = self.count(MAX_STRING.min(self.left()))?;
        std::str::from_utf8(self.take(count)?).map_err(|_| Refusal::Value)
    }

    fn value(&mut self, depth: usize) -> Result<Value<'a>, Refusal> {
        self.nodes += 1;
        if self.nodes > MAX_NODES || depth > MAX_DEPTH {
            return Err(Refusal::Value);
        }
        Ok(match self.byte()? {
            0 => Value::Null,
            1 => Value::Bool(false),
            2 => Value::Bool(true),
            3 => {
                let zigzag = self.varint()?;
                Value::Int((zigzag >> 1) as i64 ^ -((zigzag & 1) as i64))
            }
            4 => {
                let bytes = self.take(8)?.try_into().map_err(|_| Refusal::Value)?;
                let number = f64::from_le_bytes(bytes);
                if !number.is_finite() {
                    return Err(Refusal::Value);
                }
                Value::Double(number)
            }
            5 => Value::String(Cow::Borrowed(self.string()?)),
            6 => {
                let count = self.count(self.left())?;
                let mut items = Vec::with_capacity(count.min(1024));
                for _ in 0..count {
                    items.push(self.value(depth + 1)?);
                }
                Value::List(items)
            }
            7 => {
                let count = self.count(self.left())?;
                let mut fields: Vec<(Cow<str>, Value)> = Vec::with_capacity(count.min(1024));
                for _ in 0..count {
                    let key = self.string()?;
                    if let Some((last, _)) = fields.last() {
                        ascends(last, key)?;
                    }
                    let item = self.value(depth + 1)?;
                    fields.push((Cow::Borrowed(key), item));
                }
                Value::Record(fields)
            }
            _ => return Err(Refusal::Value),
        })
    }
}

pub fn decode(data: &[u8]) -> Result<Value<'_>, Refusal> {
    let mut reader = Reader::new(data);
    let value = reader.value(0)?;
    (reader.left() == 0).then_some(value).ok_or(Refusal::Value)
}

pub fn decode_blob(data: &[u8], limits: Limits) -> Result<Vec<Entry<'_>>, Refusal> {
    let mut reader = Reader::new(data);
    if reader.take(BLOB_MAGIC.len())? != BLOB_MAGIC {
        return Err(Refusal::Value);
    }
    let count = reader.count(limits.max_keys)?;
    let mut entries: Vec<Entry> = Vec::new();
    for _ in 0..count {
        let key = reader.string()?;
        if !is_valid_key(key, limits.max_key_bytes) {
            return Err(Refusal::Value);
        }
        if let Some(previous) = entries.last() {
            ascends(previous.key, key)?;
        }
        let start = reader.offset;
        reader.nodes = 0;
        let value = reader.value(0)?;
        entries.push(Entry {
            key,
            value,
            bytes: start..reader.offset,
        });
    }
    (reader.left() == 0)
        .then_some(entries)
        .ok_or(Refusal::Value)
}
