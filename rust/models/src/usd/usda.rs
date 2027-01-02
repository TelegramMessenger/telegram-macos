use super::bulk::{self, Run};
use super::layer::{Budget, Layer, MAX_DEPTH, MAX_PRIMS, Specifier, SymMap};
use super::symbols::{EMPTY, Sym, Symbols};
use super::value::{Numbers, Reference, Value};
use crate::Error;
use crate::numbers::{POWERS, decimal, is_space, swift_double};

fn odd_number(word: &[u8]) -> bool {
    let head = word.split(|&byte| byte == 0).next().unwrap_or(word);
    let head = head.strip_prefix(b"-").or_else(|| head.strip_prefix(b"+")).unwrap_or(head).to_ascii_lowercase();
    head.starts_with(b"0x") || head.starts_with(b"snan") || head.starts_with(b"nan(")
}

use std::borrow::Cow;
use std::ops::Range;
use std::rc::Rc;

#[derive(Clone, PartialEq)]
enum Token {
    Punctuation(u8),
    Word(Range<usize>),
    Str(Range<usize>),
    Asset(Range<usize>),
    Path(Range<usize>),
    End,
}

const LIST_OPERATIONS: [&str; 5] = ["add", "prepend", "append", "delete", "reorder"];

pub(super) enum Hint {
    Double,
    Int,
}

pub(super) struct Builder {
    pub(super) numbers: Numbers,
}

impl Builder {
    pub(super) fn new(hint: &Hint) -> Builder {
        Builder {
            numbers: match hint {
                Hint::Double => Numbers::F64(Vec::new()),
                Hint::Int => Numbers::I32(Vec::new()),
            },
        }
    }

    pub(super) fn truncate(&mut self, length: usize) {
        match &mut self.numbers {
            Numbers::F32(values) => values.truncate(length),
            Numbers::F64(values) => values.truncate(length),
            Numbers::I32(values) => values.truncate(length),
        }
    }

    pub(super) fn len(&self) -> usize {
        self.numbers.len()
    }

    pub(super) fn push(&mut self, value: f64) {
        match &mut self.numbers {
            Numbers::F32(values) => values.push(value as f32),
            Numbers::F64(values) => values.push(value),
            Numbers::I32(values) => {
                let narrow = value as i32;
                if f64::from(narrow) == value && !(value == 0.0 && value.is_sign_negative()) {
                    values.push(narrow);
                } else {
                    let mut wide: Vec<f64> = values.iter().map(|&entry| f64::from(entry)).collect();
                    wide.push(value);
                    self.numbers = Numbers::F64(wide);
                }
            }
        }
    }
}

const fn breaks() -> [bool; 256] {
    let mut table = [false; 256];
    let mut byte = 0;
    while byte < 256 {
        let value = byte as u8;
        table[byte] = value == 32
            || matches!(value, 9..=13)
            || matches!(
                value,
                b'(' | b')' | b'[' | b']' | b'{' | b'}' | b'=' | b',' | b':' | b';' | b'"' | b'@' | b'<' | b'#'
            );
        byte += 1;
    }
    table
}

static BREAKS: [bool; 256] = breaks();

pub(super) fn blanks(bytes: &[u8], mut at: usize) -> usize {
    while at < bytes.len() && is_space(bytes[at]) {
        at += 1;
    }
    at
}

#[inline(always)]
fn scale_pow10(mantissa: u64, exponent: i64, negative: bool) -> f64 {
    let size = if exponent < 0 {
        mantissa as f64 / POWERS[(-exponent) as usize]
    } else {
        mantissa as f64 * POWERS[exponent as usize]
    };
    if negative { -size } else { size }
}

pub(super) fn number_at(bytes: &[u8], start: usize) -> Option<(f64, usize)> {
    let mut index = start;
    let negative = bytes.get(index) == Some(&b'-');
    if negative {
        index += 1;
    }
    let whole = index;
    let mut mantissa: u64 = 0;
    while let Some(&byte) = bytes.get(index) {
        let digit = byte.wrapping_sub(b'0');
        if digit >= 10 {
            break;
        }
        mantissa = mantissa.wrapping_mul(10).wrapping_add(u64::from(digit));
        index += 1;
    }
    let mut count = index - whole;
    if count == 0 {
        return None;
    }
    let next = bytes.get(index).copied();
    if next.is_none_or(|byte| BREAKS[usize::from(byte)]) {
        if count > 18 || mantissa > 1 << 53 {
            return None;
        }
        let value = mantissa as f64;
        return Some((if negative { -value } else { value }, index));
    }
    let mut exponent: i64 = 0;
    if next == Some(b'.') {
        index += 1;
        let part = index;
        while let Some(&byte) = bytes.get(index) {
            let digit = byte.wrapping_sub(b'0');
            if digit >= 10 {
                break;
            }
            mantissa = mantissa.wrapping_mul(10).wrapping_add(u64::from(digit));
            index += 1;
        }
        exponent = part as i64 - index as i64;
        count += index - part;
        if exponent >= 0 || count > 18 || mantissa > 1 << 53 {
            return None;
        }
        if bytes.get(index).is_none_or(|&byte| BREAKS[usize::from(byte)]) {
            let size = mantissa as f64 / POWERS[(-exponent) as usize];
            return Some((if negative { -size } else { size }, index));
        }
    } else if count > 18 || mantissa > 1 << 53 {
        return None;
    }
    if bytes.len() - index >= 4 && bytes[index] | 32 == b'e' {
        let sign = bytes[index + 1];
        let tens = bytes[index + 2].wrapping_sub(b'0');
        let ones = bytes[index + 3].wrapping_sub(b'0');
        if !(sign == b'-' || sign == b'+') || tens >= 10 || ones >= 10 {
            return None;
        }
        let power = i64::from(tens) * 10 + i64::from(ones);
        exponent += if sign == b'-' { -power } else { power };
        index += 4;
    }
    if bytes.get(index).is_some_and(|&byte| !BREAKS[usize::from(byte)]) || exponent.abs() > 22 {
        return None;
    }
    Some((scale_pow10(mantissa, exponent, negative), index))
}

pub fn is_float_family(type_name: &str) -> bool {
    matches!(
        type_name.strip_suffix("[]").unwrap_or(type_name),
        "float"
            | "float2"
            | "float3"
            | "float4"
            | "point3f"
            | "normal3f"
            | "vector3f"
            | "color3f"
            | "color4f"
            | "texCoord2f"
            | "texCoord3f"
            | "quatf"
            | "half"
            | "half2"
            | "half3"
            | "half4"
            | "point3h"
            | "normal3h"
            | "vector3h"
            | "color3h"
            | "color4h"
            | "texCoord2h"
            | "texCoord3h"
            | "quath"
    )
}

fn hint_of(type_name: &str) -> Hint {
    match type_name {
        "int" | "int2" | "int3" | "int4" => Hint::Int,
        _ => Hint::Double,
    }
}

struct Parser<'a, 's> {
    hint: Hint,
    narrow: Vec<(u32, Sym)>,
    bytes: &'a [u8],
    offset: usize,
    peeked: Option<Token>,
    layer: Layer,
    budget: Budget,
    symbols: &'s mut Symbols,
    threads: usize,
    scanned: usize,
}

pub fn parse(bytes: &[u8], symbols: &mut Symbols) -> Result<Layer, Error> {
    parse_with_threads(bytes, symbols, 0)
}

pub fn parse_with_threads(bytes: &[u8], symbols: &mut Symbols, threads: usize) -> Result<Layer, Error> {
    let mut parser = Parser {
        hint: Hint::Double,
        narrow: Vec::new(),
        bytes,
        offset: 0,
        peeked: None,
        layer: Layer::new(),
        budget: Budget::standard(),
        symbols,
        threads,
        scanned: 0,
    };
    parser.parse()?;
    Ok(parser.layer)
}

fn is_punctuation(byte: u8) -> bool {
    matches!(byte, b'(' | b')' | b'[' | b']' | b'{' | b'}' | b'=' | b',' | b':' | b';')
}

impl<'a> Parser<'a, '_> {
    fn parse(&mut self) -> Result<(), Error> {
        if !self.bytes.starts_with(b"#usda") {
            return Err(Error::Malformed);
        }
        if self.skip(b'(')? {
            self.layer.metadata = self.metadata(0)?;
        }
        while self.peek()? != Token::End {
            self.statement(0, 0)?;
        }
        self.narrow_floats();
        Ok(())
    }

    fn narrow_floats(&mut self) {
        fn narrow(value: &mut Rc<Value>) {
            if let Some(Value::Numbers(numbers, _)) = Rc::get_mut(value)
                && let Numbers::F64(values) = numbers
            {
                *numbers = Numbers::F32(values.iter().map(|&entry| entry as f32).collect());
            }
        }
        let mut narrowed = std::mem::take(&mut self.narrow);
        narrowed.sort_unstable();
        narrowed.dedup();
        for (prim, key) in narrowed {
            let Some(property) = self.layer.prims[prim as usize].properties.get_mut(key) else { continue };
            if !is_float_family(self.symbols.text(property.type_name)) {
                continue;
            }
            if let Some(value) = &mut property.value {
                narrow(value);
            }
            for sample in &mut property.samples {
                narrow(&mut sample.1);
            }
        }
    }

    fn peek(&mut self) -> Result<Token, Error> {
        if let Some(token) = &self.peeked {
            return Ok(token.clone());
        }
        let token = self.scan()?;
        self.peeked = Some(token.clone());
        Ok(token)
    }

    fn next(&mut self) -> Result<Token, Error> {
        let token = self.peek()?;
        self.peeked = None;
        Ok(token)
    }

    fn skip_space(&mut self) {
        let bytes = self.bytes;
        while self.offset < bytes.len() {
            let byte = bytes[self.offset];
            let following = bytes.get(self.offset + 1).copied().unwrap_or(0);
            if is_space(byte) {
                self.offset += 1;
            } else if byte == b'#' || (byte == b'/' && following == b'/') {
                while self.offset < bytes.len() && bytes[self.offset] != 10 && bytes[self.offset] != 13 {
                    self.offset += 1;
                }
            } else if byte == b'/' && following == b'*' {
                self.offset += 2;
                while self.offset + 1 < bytes.len() && !(bytes[self.offset] == b'*' && bytes[self.offset + 1] == b'/') {
                    self.offset += 1;
                }
                self.offset = bytes.len().min(self.offset + 2);
            } else {
                return;
            }
        }
    }

    fn scan(&mut self) -> Result<Token, Error> {
        self.skip_space();
        let bytes = self.bytes;
        if self.offset >= bytes.len() {
            return Ok(Token::End);
        }
        let byte = bytes[self.offset];
        if is_punctuation(byte) {
            self.offset += 1;
            return Ok(Token::Punctuation(byte));
        }
        if byte == b'"' || byte == b'\'' {
            let repeats = if self.starts(3, byte) { 3 } else { 1 };
            return Ok(Token::Str(self.delimited(byte, repeats, true)?));
        }
        if byte == b'@' {
            let repeats = if self.starts(3, byte) { 3 } else { 1 };
            return Ok(Token::Asset(self.delimited(byte, repeats, false)?));
        }
        if byte == b'<' {
            return Ok(Token::Path(self.delimited(b'>', 1, false)?));
        }
        let start = self.offset;
        while self.offset < bytes.len() {
            let next = bytes[self.offset];
            if is_space(next)
                || (is_punctuation(next) && !(next == b':' && self.is_namespace(start)))
                || next == b'"'
                || next == b'@'
                || next == b'<'
                || next == b'#'
            {
                break;
            }
            self.offset += 1;
        }
        if self.offset == start {
            return Err(Error::Malformed);
        }
        Ok(Token::Word(start..self.offset))
    }

    fn is_namespace(&self, start: usize) -> bool {
        let first = self.bytes[start];
        let is_letter = (first | 32) >= b'a' && (first | 32) <= b'z';
        is_letter && self.offset + 1 < self.bytes.len() && !is_space(self.bytes[self.offset + 1])
    }

    fn is_namespace_at(&self, start: usize, at: usize) -> bool {
        let first = self.bytes[start];
        let is_letter = (first | 32) >= b'a' && (first | 32) <= b'z';
        is_letter && at + 1 < self.bytes.len() && !is_space(self.bytes[at + 1])
    }

    fn starts(&self, count: usize, byte: u8) -> bool {
        self.offset + count <= self.bytes.len()
            && self.bytes[self.offset..self.offset + count].iter().all(|&value| value == byte)
    }

    fn delimited(&mut self, closing: u8, repeats: usize, escapes: bool) -> Result<Range<usize>, Error> {
        self.offset += repeats;
        let start = self.offset;
        while self.offset < self.bytes.len() {
            if escapes && self.bytes[self.offset] == b'\\' {
                self.offset += 2;
                continue;
            }
            if self.bytes[self.offset] == closing && self.starts(repeats, closing) {
                let range = start..self.offset;
                self.offset += repeats;
                return Ok(range);
            }
            self.offset += 1;
        }
        Err(Error::Malformed)
    }

    fn text(&self, range: Range<usize>) -> Cow<'a, str> {
        let slice = &self.bytes[range];
        if !slice.contains(&b'\\') {
            return String::from_utf8_lossy(slice);
        }
        let mut result = Vec::with_capacity(slice.len());
        let mut escaped = false;
        for &byte in slice {
            if escaped {
                result.push(match byte {
                    b'n' => 10,
                    b't' => 9,
                    other => other,
                });
                escaped = false;
            } else if byte == b'\\' {
                escaped = true;
            } else {
                result.push(byte);
            }
        }
        Cow::Owned(String::from_utf8_lossy(&result).into_owned())
    }

    fn sym(&mut self, range: Range<usize>) -> Sym {
        let text = self.text(range);
        self.symbols.intern(&text)
    }

    fn expect(&mut self, character: u8) -> Result<(), Error> {
        if self.next()? != Token::Punctuation(character) {
            return Err(Error::Malformed);
        }
        Ok(())
    }

    fn skip(&mut self, character: u8) -> Result<bool, Error> {
        if self.peeked.is_none() {
            self.skip_space();
            if self.offset < self.bytes.len() && self.bytes[self.offset] == character {
                self.offset += 1;
                return Ok(true);
            }
            return Ok(false);
        }
        if self.peek()? != Token::Punctuation(character) {
            return Ok(false);
        }
        self.peeked = None;
        Ok(true)
    }

    fn skip_either(&mut self, first: u8, second: u8) -> Result<bool, Error> {
        Ok(self.skip(first)? || self.skip(second)?)
    }

    fn word(&mut self) -> Result<Range<usize>, Error> {
        match self.next()? {
            Token::Word(range) => Ok(range),
            _ => Err(Error::Malformed),
        }
    }

    fn name(&mut self) -> Result<Sym, Error> {
        match self.next()? {
            Token::Str(range) | Token::Word(range) => Ok(self.sym(range)),
            _ => Err(Error::Malformed),
        }
    }

    fn statement(&mut self, parent: u32, depth: usize) -> Result<(), Error> {
        if self.skip(b';')? {
            return Ok(());
        }
        let range = self.word()?;
        let mut keyword = self.text(range).into_owned();
        match keyword.as_str() {
            "def" | "over" | "class" => self.prim(&keyword, parent, depth + 1),
            "variantSet" => self.variant_set(parent, depth + 1),
            _ => {
                let mut operation: Option<String> = None;
                loop {
                    if LIST_OPERATIONS.contains(&keyword.as_str()) {
                        operation = Some(keyword.clone());
                    } else if keyword != "custom" && keyword != "uniform" && keyword != "varying" && keyword != "config"
                    {
                        break;
                    }
                    let range = self.word()?;
                    keyword = self.text(range).into_owned();
                }
                if operation.as_deref() == Some("reorder") {
                    self.expect(b'=')?;
                    self.value(depth)?;
                    return Ok(());
                }
                self.property(&keyword, operation.as_deref(), parent, depth)
            }
        }
    }

    fn prim(&mut self, specifier: &str, parent: u32, depth: usize) -> Result<(), Error> {
        if depth >= MAX_DEPTH {
            return Err(Error::TooComplex);
        }
        let mut type_name = EMPTY;
        if let Token::Word(range) = self.peek()? {
            type_name = self.sym(range);
            self.peeked = None;
        }
        let Token::Str(range) = self.next()? else { return Err(Error::Malformed) };
        let name = self.sym(range);
        let index = self.layer.child(parent, name, self.symbols, MAX_PRIMS)?;
        let prim = &mut self.layer.prims[index as usize];
        prim.specifier = match specifier {
            "def" => Specifier::Define,
            "class" => Specifier::Abstract,
            _ => Specifier::Over,
        };
        prim.type_name = type_name;
        if self.skip(b'(')? {
            let metadata = self.metadata(depth)?;
            self.layer.prims[index as usize].metadata = metadata;
        }
        self.body(index, depth)
    }

    fn body(&mut self, index: u32, depth: usize) -> Result<(), Error> {
        self.expect(b'{')?;
        while !self.skip(b'}')? {
            self.statement(index, depth)?;
        }
        Ok(())
    }

    fn variant_set(&mut self, parent: u32, depth: usize) -> Result<(), Error> {
        if depth >= MAX_DEPTH {
            return Err(Error::TooComplex);
        }
        let set = self.name()?;
        self.expect(b'=')?;
        self.expect(b'{')?;
        while !self.skip(b'}')? {
            let name = self.name()?;
            let index = self.layer.variant(parent, set, name, MAX_PRIMS)?;
            if self.skip(b'(')? {
                let metadata = self.metadata(depth)?;
                self.layer.prims[index as usize].metadata = metadata;
            }
            self.body(index, depth)?;
        }
        Ok(())
    }

    fn property(&mut self, first: &str, operation: Option<&str>, prim: u32, depth: usize) -> Result<(), Error> {
        let mut type_name = first.to_string();
        let is_relationship = first == "rel";
        if !is_relationship && self.skip(b'[')? {
            self.expect(b']')?;
            type_name.push_str("[]");
        }
        let range = self.word()?;
        let mut name = self.text(range).into_owned();
        let mut suffix = "";
        for candidate in [".connect", ".timeSamples", ".default"] {
            if name.ends_with(candidate) {
                name.truncate(name.len() - candidate.len());
                suffix = candidate;
            }
        }
        let key = self.symbols.intern(&name);
        let mut property = std::mem::take(self.layer.prims[prim as usize].properties.entry_or_default(key));
        property.is_relationship = property.is_relationship || is_relationship;
        if !is_relationship {
            property.type_name = self.symbols.intern(&type_name);
        }
        if self.skip(b'=')? {
            self.hint = if is_relationship { Hint::Double } else { hint_of(first) };
            if suffix == ".timeSamples" {
                property.samples = self.samples(depth)?;
            } else {
                let parsed = self.value(depth)?;
                if is_relationship || suffix == ".connect" {
                    if operation != Some("delete") {
                        let targets: Vec<Sym> = match &parsed {
                            Value::References(list) => list.iter().map(|reference| reference.prim_path).collect(),
                            other => other.names().to_vec(),
                        };
                        let mut earlier =
                            property.targets.take().unwrap_or_else(|| Rc::new(Value::Strings(Vec::new())));
                        self.budget.take(earlier.names().len())?;
                        if let Value::Strings(list) = Rc::make_mut(&mut earlier) {
                            list.extend(targets);
                        }
                        property.targets = Some(earlier);
                    }
                } else {
                    property.value = Some(Rc::new(parsed));
                }
            }
        }
        self.hint = Hint::Double;
        if self.skip(b'(')? {
            for (key, value) in self.metadata(depth)?.iter() {
                let key = self.symbols.text(*key).to_string();
                property.apply_metadata(&key, value, self.symbols);
            }
        }
        if !is_relationship && is_float_family(first) && (property.value.is_some() || !property.samples.is_empty()) {
            self.narrow.push((prim, key));
        }
        *self.layer.prims[prim as usize].properties.entry_or_default(key) = property;
        Ok(())
    }

    fn metadata(&mut self, depth: usize) -> Result<SymMap<Rc<Value>>, Error> {
        let mut result: SymMap<Rc<Value>> = SymMap::default();
        while !self.skip(b')')? {
            if self.skip_either(b';', b',')? {
                continue;
            }
            if let Token::Str(_) = self.peek()? {
                self.next()?;
                continue;
            }
            let range = self.word()?;
            let mut key = self.text(range).into_owned();
            let mut operation: Option<String> = None;
            if LIST_OPERATIONS.contains(&key.as_str()) {
                operation = Some(key);
                let range = self.word()?;
                key = self.text(range).into_owned();
            }
            self.expect(b'=')?;
            let parsed = self.value(depth + 1)?;
            if matches!(operation.as_deref(), Some("delete" | "reorder")) {
                continue;
            }
            let key = self.symbols.intern(&key);
            let merged = match (result.get(key).map(|value| &**value), &parsed) {
                (Some(Value::References(old)), Value::References(new)) => {
                    self.budget.take(old.len())?;
                    Some(Value::References(old.iter().chain(new).cloned().collect()))
                }
                (Some(Value::Strings(old)), Value::Strings(new)) => {
                    self.budget.take(old.len())?;
                    Some(Value::Strings(old.iter().chain(new).copied().collect()))
                }
                _ => None,
            };
            result.insert(key, Rc::new(merged.unwrap_or(parsed)));
        }
        Ok(result)
    }

    fn samples(&mut self, depth: usize) -> Result<Vec<(f64, Rc<Value>)>, Error> {
        self.expect(b'{')?;
        let mut result: Vec<(f64, Rc<Value>)> = Vec::new();
        while !self.skip(b'}')? {
            let range = self.word()?;
            let time =
                swift_double(self.text(range).as_bytes()).filter(|time| time.is_finite()).ok_or(Error::Malformed)?;
            self.expect(b':')?;
            let sample = self.value(depth + 1)?;
            self.budget.take(1)?;
            result.push((time, Rc::new(sample)));
            self.skip(b',')?;
        }
        result.sort_by(|left, right| left.0.partial_cmp(&right.0).unwrap_or(std::cmp::Ordering::Equal));
        Ok(result)
    }

    fn dictionary(&mut self, depth: usize) -> Result<Value, Error> {
        let mut result: SymMap<Rc<Value>> = SymMap::default();
        while !self.skip(b'}')? {
            if self.skip_either(b';', b',')? {
                continue;
            }
            let mut key = self.name()?;
            if self.skip(b'[')? {
                self.expect(b']')?;
                key = self.name()?;
            } else if matches!(self.peek()?, Token::Word(_) | Token::Str(_)) {
                key = self.name()?;
            }
            if !self.skip(b':')? {
                self.expect(b'=')?;
            }
            let value = Rc::new(self.value(depth + 1)?);
            result.insert(key, value);
        }
        Ok(Value::Dictionary(result.into_entries()))
    }

    fn decimal_of(&self, word: &Range<usize>) -> Option<f64> {
        let mut index = word.start;
        decimal(self.bytes, &mut index, word.end)
    }

    fn value(&mut self, depth: usize) -> Result<Value, Error> {
        if depth >= MAX_DEPTH {
            return Err(Error::TooComplex);
        }
        self.budget.take(1)?;
        match self.next()? {
            Token::Str(range) => Ok(Value::Str(self.sym(range))),
            Token::Asset(range) => {
                let asset = self.sym(range);
                let reference = self.reference_tail(asset, depth)?;
                Ok(if reference.prim_path == EMPTY {
                    Value::Asset(reference.asset)
                } else {
                    Value::References(vec![reference])
                })
            }
            Token::Path(range) => {
                self.skip_layer_offset(depth)?;
                Ok(Value::References(vec![Reference { asset: EMPTY, prim_path: self.sym(range) }]))
            }
            Token::Word(range) => {
                if let Some(number) = self.decimal_of(&range) {
                    return Ok(Value::Number(number));
                }
                let word = self.text(range);
                match &*word {
                    "None" => Ok(Value::None),
                    "true" => Ok(Value::Bool(true)),
                    "false" => Ok(Value::Bool(false)),
                    other if odd_number(other.as_bytes()) => Err(Error::Malformed),
                    other => Ok(match swift_double(other.as_bytes()) {
                        Some(number) => Value::Number(number),
                        None => Value::Str(self.symbols.intern(other)),
                    }),
                }
            }
            Token::Punctuation(b'{') => self.dictionary(depth),
            Token::Punctuation(b'(') => self.sequence(b')', depth, true),
            Token::Punctuation(b'[') => self.sequence(b']', depth, false),
            _ => Err(Error::Malformed),
        }
    }

    fn reference_tail(&mut self, asset: Sym, depth: usize) -> Result<Reference, Error> {
        let mut reference = Reference { asset, prim_path: EMPTY };
        if let Token::Path(range) = self.peek()? {
            reference.prim_path = self.sym(range);
            self.peeked = None;
        }
        self.skip_layer_offset(depth)?;
        Ok(reference)
    }

    fn skip_layer_offset(&mut self, depth: usize) -> Result<(), Error> {
        if self.peek()? == Token::Punctuation(b'(') {
            let saved = (self.offset, self.peeked.clone());
            self.next()?;
            let matches = match self.peek()? {
                Token::Word(range) => matches!(&*self.text(range), "offset" | "scale" | "customData"),
                _ => false,
            };
            (self.offset, self.peeked) = saved;
            if matches {
                self.skip(b'(')?;
                self.metadata(depth + 1)?;
            }
        }
        Ok(())
    }

    fn number(&mut self) -> Result<Option<f64>, Error> {
        if self.peeked.is_none() {
            self.skip_space();
            let start = self.offset;
            let bytes = self.bytes;
            if start >= bytes.len() {
                return Ok(None);
            }
            let first = bytes[start];
            if is_punctuation(first) || first == b'"' || first == b'\'' || first == b'@' || first == b'<' {
                return Ok(None);
            }
            let mut end = start;
            while end < bytes.len() {
                let next = bytes[end];
                if is_space(next)
                    || (is_punctuation(next) && !(next == b':' && self.is_namespace_at(start, end)))
                    || next == b'"'
                    || next == b'@'
                    || next == b'<'
                    || next == b'#'
                {
                    break;
                }
                end += 1;
            }
            let mut index = start;
            let Some(number) = (end > start).then(|| decimal(bytes, &mut index, end)).flatten() else {
                return Ok(None);
            };
            self.budget.take(1)?;
            self.offset = end;
            return Ok(Some(number));
        }
        let Token::Word(range) = self.peek()? else { return Ok(None) };
        let Some(number) = self.decimal_of(&range) else { return Ok(None) };
        self.budget.take(1)?;
        self.peeked = None;
        Ok(Some(number))
    }

    fn tuple(&mut self, numbers: &mut Builder) -> Result<Option<usize>, Error> {
        if self.peeked.is_none() {
            self.skip_space();
            if self.offset >= self.bytes.len() || self.bytes[self.offset] != b'(' {
                return Ok(None);
            }
            self.offset += 1;
        } else {
            if self.peek()? != Token::Punctuation(b'(') {
                return Ok(None);
            }
            self.peeked = None;
        }
        let start = (self.offset, self.budget.values, numbers.len());
        self.budget.take(1)?;
        while !self.skip(b')')? {
            let Some(number) = self.number()? else {
                numbers.truncate(start.2);
                (self.offset, self.budget.values, self.peeked) = (start.0, start.1, Some(Token::Punctuation(b'(')));
                return Ok(None);
            };
            numbers.push(number);
            if !self.skip(b',')? {
                self.expect(b')')?;
                break;
            }
        }
        Ok(Some(numbers.len() - start.2))
    }

    fn numbers_in_bulk(&mut self, closing: u8, numbers: &mut Builder, width: &mut usize, count: &mut usize) {
        if self.peeked.is_some() {
            return;
        }
        let border = if self.threads == 0 { bulk::PARALLEL_BYTES } else { 1 };
        if self.offset >= self.scanned && self.bytes.len() - self.offset >= border {
            let threads = bulk::threads(self.threads);
            if threads > 1
                && let Some(end) = bulk::array_end(self.bytes, self.offset, closing)
            {
                self.scanned = end;
                if end < self.bytes.len() && end - self.offset >= border {
                    let run =
                        bulk::spread(self.bytes, self.offset..end, &self.hint, threads, self.budget.values, numbers);
                    self.accept(run, width, count);
                    return;
                }
            }
        }
        let run = bulk::run(self.bytes, self.offset, closing, numbers, self.budget.values);
        self.accept(run, width, count);
    }

    fn accept(&mut self, run: Run, width: &mut usize, count: &mut usize) {
        self.offset = run.at;
        self.budget.values = run.remaining;
        *count += run.count;
        if run.count > 0 {
            *width = run.width;
        }
    }

    fn sequence(&mut self, closing: u8, depth: usize, tuple: bool) -> Result<Value, Error> {
        let mut numbers = Builder::new(&self.hint);
        let mut strings: Vec<Sym> = Vec::new();
        let mut references: Vec<Reference> = Vec::new();
        let mut width = 0usize;
        let mut count = 0usize;
        while !self.skip(closing)? {
            if depth + 2 < MAX_DEPTH {
                self.numbers_in_bulk(closing, &mut numbers, &mut width, &mut count);
                if self.skip(closing)? {
                    break;
                }
            }
            count += 1;
            if depth + 2 < MAX_DEPTH
                && let Some(number) = self.number()?
            {
                numbers.push(number);
                width = 1;
            } else if depth + 2 < MAX_DEPTH
                && let Some(size) = self.tuple(&mut numbers)?
            {
                width = size;
            } else {
                match self.value(depth + 1)? {
                    Value::Number(number) => {
                        numbers.push(number);
                        width = 1;
                    }
                    Value::Bool(flag) => {
                        numbers.push(if flag { 1.0 } else { 0.0 });
                        width = 1;
                    }
                    Value::Numbers(values, _) => {
                        width = values.len();
                        for index in 0..values.len() {
                            numbers.push(values.get(index));
                        }
                    }
                    Value::Str(string) => strings.push(string),
                    Value::Asset(asset) => references.push(Reference { asset, prim_path: EMPTY }),
                    Value::References(list) => references.extend(list),
                    _ => {}
                }
            }
            if !self.skip(b',')? {
                self.expect(closing)?;
                break;
            }
        }
        if !references.is_empty() {
            if references.iter().all(|reference| reference.asset == EMPTY) {
                return Ok(Value::Strings(references.iter().map(|reference| reference.prim_path).collect()));
            }
            return Ok(Value::References(references));
        }
        if !strings.is_empty() {
            return Ok(Value::Strings(strings));
        }
        Ok(Value::Numbers(numbers.numbers, if tuple { count } else { width.max(1) }))
    }
}
