use crate::markup::{Attribute, Visitor, decoded, read};
use crate::memory::{Error, most_text};
use crate::scan::{find_byte, find_in_any_case, is_blank, is_digit, skip};
use std::borrow::Cow;
use std::collections::HashMap;
use std::ops::Range;

const MOST_SLOTS: usize = 4096;
const CLASS: &[u8] = b"class=\"";
const STYLE: &[u8] = b"style=\"";

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Slot {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

#[derive(Default)]
struct Class {
    parts: Vec<Range<usize>>,
    units: usize,
}

pub struct Styles<'a> {
    most_text: usize,
    sheets: Vec<u8>,
    start: usize,
    units: usize,
    classes: HashMap<Vec<u8>, Class>,
    element: Option<&'a [u8]>,
    pattern_depth: usize,
    slots: Vec<Slot>,
    slot_count: usize,
}

impl<'a> Styles<'a> {
    pub fn read(text: &'a [u8], limit: Option<usize>) -> Result<Self, Error> {
        let mut styles = Self {
            most_text: most_text(limit),
            sheets: Vec::new(),
            start: 0,
            units: 0,
            classes: HashMap::new(),
            element: None,
            pattern_depth: 0,
            slots: Vec::new(),
            slot_count: 0,
        };
        read(text, &mut styles)?;
        if styles.slot_count > MOST_SLOTS {
            return Err(Error::Refused);
        }
        Ok(styles)
    }

    pub fn take_slots(&mut self) -> Vec<Slot> {
        std::mem::take(&mut self.slots)
    }

    pub fn check_size(&self, units: usize) -> Result<(), Error> {
        if units > self.most_text { Err(Error::MemoryLimit) } else { Ok(()) }
    }

    fn read_sheet(&mut self) {
        let sheet = &self.sheets[self.start..];
        let mut place = self.start;
        for rule in sheet.split(|&byte| byte == b'}') {
            let rule_start = place;
            place += rule.len() + 1;
            let Some(brace) = find_byte(rule, 0, b'{') else {
                continue;
            };
            let declarations = rule_start + brace + 1..rule_start + rule.len();
            let units = units(&rule[brace + 1..]);
            let mut names = Vec::new();
            for selector in rule[..brace].split(|&byte| byte == b',') {
                if let Some(dot) = selector.iter().rposition(|&byte| byte == b'.') {
                    names.push(trimmed(&selector[dot + 1..]));
                }
            }
            names.sort_unstable();
            names.dedup();
            for name in names {
                let class = self.classes.entry(name.to_vec()).or_default();
                class.units += units + usize::from(!class.parts.is_empty());
                class.parts.push(declarations.clone());
            }
        }
        self.start = self.sheets.len();
    }

    pub fn applied<'t>(&self, text: &'t [u8]) -> Result<Cow<'t, [u8]>, Error> {
        let mut size = units(text);
        self.check_size(size)?;
        if self.classes.is_empty() {
            return Ok(Cow::Borrowed(text));
        }
        let mut result = Vec::with_capacity(text.len());
        let mut done = 0;
        let mut index = 0;
        while let Some(open) = next_class(text, index) {
            let start = open + CLASS.len();
            let Some(close) = find_byte(text, start, b'"') else {
                break;
            };
            index = close;
            let name = &text[start..close];
            if let Some(class) = self.classes.get(name) {
                size = size - units(name) + class.units;
                self.check_size(size)?;
                result.extend_from_slice(&text[done..open]);
                result.extend_from_slice(STYLE);
                for (index, part) in class.parts.iter().enumerate() {
                    if index > 0 {
                        result.push(b';');
                    }
                    result.extend_from_slice(&self.sheets[part.clone()]);
                }
                done = close;
            }
        }
        result.extend_from_slice(&text[done..]);
        Ok(Cow::Owned(result))
    }
}

impl<'a> Visitor<'a> for Styles<'a> {
    fn start(&mut self, name: &'a [u8], attributes: &[Attribute<'a>]) -> Result<(), Error> {
        self.element = Some(name);
        self.sheets.truncate(self.start);
        self.units = 0;
        let value = |name: &[u8]| {
            let (_, value) = attributes.iter().find(|attribute| attribute.0 == name)?;
            Some(decoded(value, true))
        };
        if name == b"g" && (self.pattern_depth > 0 || value(b"id").as_deref() == Some(b"GiftPatterns")) {
            self.pattern_depth += 1;
        }
        if name == b"rect" && self.pattern_depth > 0 {
            let (fill, style) = (value(b"fill"), value(b"style"));
            let color = fill.as_deref().or_else(|| fill_of(style.as_deref()?));
            if color.is_some_and(marks_a_slot) {
                self.slot_count += 1;
                if self.slot_count <= MOST_SLOTS {
                    let side =
                        |name| value(name).map_or(0.0, |value| scanned(str::from_utf8(&value).unwrap_or_default()));
                    self.slots.push(Slot {
                        x: side(b"x"),
                        y: side(b"y"),
                        width: side(b"width"),
                        height: side(b"height"),
                    });
                }
            }
        }
        Ok(())
    }

    fn text(&mut self, text: &'a [u8], is_escaped: bool) -> Result<(), Error> {
        if self.element != Some(b"style") {
            return Ok(());
        }
        let part = decoded(text, is_escaped);
        self.sheets.extend_from_slice(&part);
        self.units += units(&part);
        self.check_size(self.units)
    }

    fn end(&mut self, name: &'a [u8]) -> Result<(), Error> {
        if self.element == Some(b"style") {
            self.read_sheet();
        }
        if name == b"g" {
            self.pattern_depth = self.pattern_depth.saturating_sub(1);
        }
        self.element = None;
        Ok(())
    }
}

fn units(text: &[u8]) -> usize {
    if text.is_ascii() {
        return text.len();
    }
    text.iter().map(|&byte| usize::from(byte & 0xC0 != 0x80) + usize::from(byte >= 0xF0)).sum()
}

fn next_class(text: &[u8], from: usize) -> Option<usize> {
    let mut index = from;
    loop {
        let quote = find_byte(text, index, b'"')?;
        index = quote + 1;
        let open = index.checked_sub(CLASS.len());
        if let Some(open) = open.filter(|&open| open >= from)
            && text[open..].starts_with(CLASS)
        {
            return Some(open);
        }
    }
}

fn trimmed(name: &[u8]) -> &[u8] {
    match str::from_utf8(name) {
        Ok(name) => name.trim_matches(is_blank).as_bytes(),
        Err(_) => name,
    }
}

fn fill_of(style: &[u8]) -> Option<&[u8]> {
    const NAME: &[u8] = b"fill:";
    let start = find_in_any_case(style, 0, NAME)? + NAME.len();
    let end = find_byte(style, start, b';').unwrap_or(style.len());
    Some(&style[start..end])
}

fn marks_a_slot(color: &[u8]) -> bool {
    find_in_any_case(color, 0, b"#ff00ff").or_else(|| find_in_any_case(color, 0, b"#f0f")).is_some()
}

fn scanned(text: &str) -> f64 {
    let is_gap = |scalar| is_blank(scalar) && !matches!(scalar, '\n'..='\r' | '\u{85}' | '\u{2028}' | '\u{2029}');
    let text = text.trim_start_matches(is_gap);
    let (is_negative, text) = match text.strip_prefix(['-', '+']) {
        Some(rest) => (text.starts_with('-'), rest.trim_start_matches(is_gap)),
        None => (false, text),
    };
    let digits = |from| skip(text.as_bytes(), from, is_digit);
    let mut end = digits(0);
    let mut count = end;
    if text[end..].starts_with('.') {
        let start = end + 1;
        end = digits(start);
        count += end - start;
    }
    if count == 0 {
        return 0.0;
    }
    if text[end..].starts_with(['e', 'E']) {
        let start = end + 1 + usize::from(text[end + 1..].starts_with(['-', '+']));
        end = digits(start);
        if end == start {
            return 0.0;
        }
    }
    let value = text[..end].parse().unwrap_or(0.0);
    if is_negative { -value } else { value }
}
