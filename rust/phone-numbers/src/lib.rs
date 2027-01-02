#![forbid(unsafe_code)]

mod pattern;
mod shown;
mod table;
mod typed;

pub use shown::shown;

use pattern::Program;
use std::sync::OnceLock;
use table::ROWS;
use typed::Typed;

const CODE_TO_ROW: [u8; 1000] = {
    let mut map = [u8::MAX; 1000];
    let mut index = 0;
    while index < ROWS.len() {
        let code = ROWS[index].0 as usize;
        if code < 1000 {
            map[code] = index as u8;
        }
        index += 1;
    }
    map
};

#[derive(Clone, Copy)]
struct RowFields {
    regions: &'static str,
    prefix: &'static str,
    transform: &'static str,
    valid: &'static str,
    ext: &'static str,
    formats: &'static str,
}

struct RowCache {
    fields: RowFields,
    prefix: OnceLock<Option<Program>>,
    valid: OnceLock<Option<Program>>,
    regions: OnceLock<Box<[(&'static str, Program)]>>,
    formats: OnceLock<Box<[(Program, Program, &'static str)]>>,
}

static ROW_CACHE: [OnceLock<RowCache>; ROWS.len()] = [const { OnceLock::new() }; ROWS.len()];

fn row_cache(index: u8) -> &'static RowCache {
    let slot = &ROW_CACHE[usize::from(index)];
    slot.get_or_init(|| {
        let raw = ROWS[usize::from(index)].1;
        let fields = row_fields(raw);
        RowCache {
            fields,
            prefix: OnceLock::new(),
            valid: OnceLock::new(),
            regions: OnceLock::new(),
            formats: OnceLock::new(),
        }
    })
}

fn compile_optional(pattern: &str) -> Option<Program> {
    if pattern.is_empty() { None } else { Some(Program::compile(pattern)) }
}

fn row_fields(raw: &'static str) -> RowFields {
    let bytes = raw.as_bytes();
    let mut stops = [0usize; 5];
    let mut found = 0;
    let mut index = 0;
    while index < bytes.len() && found < 5 {
        if bytes[index] == b';' {
            stops[found] = index;
            found += 1;
        }
        index += 1;
    }
    let s0 = stops[0];
    let s1 = stops[1];
    let s2 = stops[2];
    let s3 = stops[3];
    let s4 = if found == 5 { stops[4] } else { bytes.len() };
    let formats = if found == 5 { &raw[s4 + 1..] } else { "" };
    RowFields {
        regions: &raw[..s0],
        prefix: &raw[s0 + 1..s1],
        transform: &raw[s1 + 1..s2],
        valid: &raw[s2 + 1..s3],
        ext: &raw[s3 + 1..s4],
        formats,
    }
}

#[derive(Clone, Debug)]
pub struct PhoneNumber {
    calling_code: u16,
    row_index: u8,
    national: String,
    extension: Option<String>,
}

impl PhoneNumber {
    pub fn new(text: &str) -> Option<Self> {
        let Typed { digits, extension } = Typed::new(text)?;
        if digits.len() < 3 || digits.starts_with('0') {
            return None;
        }
        let bytes = digits.as_bytes();
        let mut code = 0usize;
        let mut matched = None;
        for length in 1..=3 {
            code = code * 10 + usize::from(bytes[length - 1] - b'0');
            let row_index = CODE_TO_ROW[code];
            if row_index != u8::MAX {
                matched = Some((length, code as u16, row_index));
                break;
            }
        }
        let (length, calling_code, row_index) = matched?;
        let rest = &digits[length..];
        if rest.len() < 2 {
            return None;
        }
        let cache = row_cache(row_index);
        let national = without_national_prefix(cache, rest);
        if !(2..=16).contains(&national.len()) {
            return None;
        }
        Some(Self { calling_code, row_index, national: with_single_leading_zero(national), extension })
    }

    pub fn calling_code(&self) -> u16 {
        self.calling_code
    }

    pub fn international(&self) -> String {
        let cache = row_cache(self.row_index);
        let mut text = String::with_capacity(self.national.len() + 16);
        text.push('+');
        push_code(&mut text, self.calling_code);
        text.push(' ');
        self.push_formatted(cache, &mut text);
        if let Some(extension) = &self.extension {
            text.push_str(if cache.fields.ext.is_empty() { " ext. " } else { cache.fields.ext });
            text.push_str(extension);
        }
        text
    }

    pub fn region_code(&self) -> Option<&'static str> {
        let cache = row_cache(self.row_index);
        let field = cache.fields.regions;
        if !field.contains('/') {
            return Some(field);
        }
        let regions = cache.regions.get_or_init(|| {
            let mut list = Vec::new();
            let mut fields = field.split('/');
            while let (Some(region), Some(pattern)) = (fields.next(), fields.next()) {
                list.push((region, Program::compile(pattern)));
            }
            list.into_boxed_slice()
        });
        for (region, program) in regions {
            if program.matches_whole(&self.national) {
                return Some(region);
            }
        }
        None
    }

    fn push_formatted(&self, cache: &RowCache, text: &mut String) {
        let number = &self.national;
        if cache.fields.formats.is_empty() {
            text.push_str(number);
            return;
        }
        let formats = cache.formats.get_or_init(|| {
            let mut list = Vec::new();
            let mut parts = cache.fields.formats.split(';');
            while let (Some(lead), Some(pattern), Some(format)) = (parts.next(), parts.next(), parts.next()) {
                list.push((Program::compile(lead), Program::compile(pattern), format));
            }
            list.into_boxed_slice()
        });
        for (lead, pattern, format) in formats {
            if !lead.matches_start(number) {
                continue;
            }
            let Some(found) = pattern.whole(number) else {
                continue;
            };
            let groups = found.groups;
            let mut pieces = format.split('$');
            text.push_str(pieces.next().unwrap_or_default());
            for piece in pieces {
                let (group, rest) = piece.split_at(1);
                let group = group.as_bytes()[0]
                    .checked_sub(b'1')
                    .filter(|&index| index < 9)
                    .and_then(|index| groups.get(usize::from(index)));
                if let Some(range) = group {
                    text.push_str(&number[range]);
                }
                text.push_str(rest);
            }
            return;
        }
        text.push_str(number);
    }
}

fn push_code(text: &mut String, code: u16) {
    if code >= 100 {
        text.push(char::from(b'0' + (code / 100) as u8));
        text.push(char::from(b'0' + ((code / 10) % 10) as u8));
        text.push(char::from(b'0' + (code % 10) as u8));
    } else if code >= 10 {
        text.push(char::from(b'0' + (code / 10) as u8));
        text.push(char::from(b'0' + (code % 10) as u8));
    } else {
        text.push(char::from(b'0' + code as u8));
    }
}

fn without_national_prefix(cache: &RowCache, number: &str) -> String {
    let Some(prefix) = cache.prefix.get_or_init(|| compile_optional(cache.fields.prefix)) else {
        return number.to_owned();
    };
    let Some(found) = prefix.at_start(number) else { return number.to_owned() };
    let rest = &number[found.end..];
    let result = match found.groups.get(0) {
        Some(group) if !group.is_empty() => [cache.fields.transform, &number[group], rest].concat(),
        _ => rest.to_owned(),
    };
    let Some(valid) = cache.valid.get_or_init(|| compile_optional(cache.fields.valid)) else {
        return result;
    };
    if valid.matches_whole(number) && !valid.matches_whole(&result) { number.to_owned() } else { result }
}

fn with_single_leading_zero(mut national: String) -> String {
    let zeros = national[..national.len() - 1].bytes().take_while(|&digit| digit == b'0').count();
    if zeros > 1 {
        national.drain(1..zeros);
    }
    national
}
