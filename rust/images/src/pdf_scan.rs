use std::ops::Range;

const HIDDEN_FILTER: &[u8] = b"FilteX";

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Filter {
    None,
    Flate,
    Other,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Structure {
    pub start: usize,
    pub filter: Filter,
    pub length: Option<i64>,
}

#[derive(Clone, Debug, Default)]
pub struct PdfStreamScan {
    pub structures: Vec<Structure>,
    filter_names: Vec<usize>,
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Name {
    Filter,
    Length,
    Parms,
    Flate,
    Structure,
    Other,
}

struct Entry {
    structure: bool,
    filter: Filter,
    length: Option<i64>,
}

pub fn hides_filter(data: &[u8]) -> bool {
    find(data, HIDDEN_FILTER).is_some()
}

pub fn encoded_bytes(structure: Structure, data: &[u8]) -> usize {
    encoded_after(structure, data, &mut 0)
}

pub(crate) fn encoded_after(structure: Structure, data: &[u8], terminator: &mut usize) -> usize {
    let rest = data.len() - structure.start;
    let Some(length) = structure.length else { return rest };
    if *terminator < structure.start {
        *terminator = find(&data[structure.start..], b"endstream").map_or(data.len(), |at| structure.start + at);
    }
    let length = usize::try_from(length).unwrap_or(0);
    rest.min(length.max(*terminator - structure.start))
}

fn find(data: &[u8], needle: &[u8]) -> Option<usize> {
    let first = *needle.first()?;
    let mut from = 0;
    let len = needle.len();
    let last_off = len - 1;
    if data.len() >= 32 + last_off {
        let mid_off = len / 3;
        let mid = needle[mid_off];
        let last = needle[last_off];
        while from + 32 + last_off <= data.len() {
            let window = &data[from..from + 32 + last_off];
            let a = &window[..32];
            let b = &window[mid_off..mid_off + 32];
            let c = &window[last_off..last_off + 32];
            let mut any = false;
            for at in 0..32 {
                any |= (a[at] == first) & (b[at] == mid) & (c[at] == last);
            }
            if any {
                for at in 0..32 {
                    if a[at] == first && b[at] == mid && c[at] == last && &window[at..at + len] == needle {
                        return Some(from + at);
                    }
                }
            }
            from += 32;
        }
    }
    while let Some(found) = data[from..].iter().position(|&byte| byte == first) {
        let at = from + found;
        if data[at..].starts_with(needle) {
            return Some(at);
        }
        from = at + 1;
    }
    None
}

impl PdfStreamScan {
    pub fn parse(data: &[u8]) -> Option<Self> {
        let mut scan = Self::default();
        let mut cursor = 0;
        let mut previous = 0;
        let mut names = Vec::new();
        while let Some(found) = keyword(data, cursor) {
            cursor = found.end;
            if !follows_dictionary(data, &found) {
                continue;
            }
            let header = header(data, previous..found.start)?;
            names.clear();
            let entry = entry(data, header..found.start, &mut names)?;
            let start = body(data, found.end)?;
            previous = found.end;
            if entry.structure {
                scan.structures.push(Structure { start, filter: entry.filter, length: entry.length });
            } else {
                scan.filter_names.extend_from_slice(&names);
            }
        }
        Some(scan)
    }

    pub fn hide(&self, data: &mut [u8]) {
        for &name in &self.filter_names {
            if let Some(byte) = data.get_mut(name + 5) {
                *byte = b'X';
            }
        }
    }

    pub fn hides(&self, range: Range<usize>) -> bool {
        let at = self.filter_names.partition_point(|&name| name < range.start);
        self.filter_names.get(at).is_some_and(|&name| name < range.end)
    }

    pub fn filter_names(&self) -> &[usize] {
        &self.filter_names
    }
}

fn keyword(bytes: &[u8], start: usize) -> Option<Range<usize>> {
    let mut from = start;
    while from + 6 <= bytes.len() {
        let block = |offset| bytes.get(from + offset..).and_then(<[u8]>::first_chunk::<32>);
        if let (Some(first), Some(fifth), Some(sixth)) = (block(0), block(4), block(5)) {
            let found = |any, at| any | (first[at] == b's') & (fifth[at] == b'a') & (sixth[at] == b'm');
            if !(0..32).fold(false, found) {
                from += 32;
                continue;
            }
        }
        let last = (from + 32).min(bytes.len() - 5);
        if let Some(at) = (from..last).find(|&at| &bytes[at..at + 6] == b"stream") {
            return Some(at..at + 6);
        }
        from = last;
    }
    None
}

fn space(byte: u8) -> bool {
    matches!(byte, 0 | 9 | 10 | 12 | 13 | 32)
}

fn regular(byte: u8) -> bool {
    !space(byte) && !b"()<>[]{}/%".contains(&byte)
}

fn follows_dictionary(bytes: &[u8], keyword: &Range<usize>) -> bool {
    if keyword.end >= bytes.len() || regular(bytes[keyword.end]) {
        return false;
    }
    let mut line = false;
    let mut index = keyword.start;
    while index > 0 && space(bytes[index - 1]) {
        line = line || bytes[index - 1] == 10 || bytes[index - 1] == 13;
        index -= 1;
    }
    if index == 0 {
        return false;
    }
    index -= 1;
    if index > 0 && bytes[index] == b'>' && bytes[index - 1] == b'>' {
        return true;
    }
    if !line {
        return false;
    }
    loop {
        if bytes[index] == 10 || bytes[index] == 13 {
            return false;
        }
        if bytes[index] == b'%' {
            return true;
        }
        if index == 0 {
            return false;
        }
        index -= 1;
    }
}

fn header(bytes: &[u8], range: Range<usize>) -> Option<usize> {
    let mut index = range.end.checked_sub(3)?;
    while index >= range.start + 2 {
        if &bytes[index..index + 3] == b"obj" && space(bytes[index - 1]) && bytes[index - 2].is_ascii_digit() {
            return Some(index + 3);
        }
        index = index.checked_sub(1)?;
    }
    None
}

fn body(bytes: &[u8], keyword: usize) -> Option<usize> {
    let mut index = keyword;
    while index < bytes.len() && (bytes[index] == 32 || bytes[index] == 9) {
        index += 1;
    }
    let first = *bytes.get(index)?;
    if first != 10 && first != 13 {
        return None;
    }
    Some(index + if first == 13 && bytes.get(index + 1) == Some(&10) { 2 } else { 1 })
}

fn hex(byte: u8) -> Option<u8> {
    char::from(byte).to_digit(16).map(|digit| digit as u8)
}

fn escape(part: &[u8]) -> Option<(u8, usize)> {
    let digits = match part {
        [b'+', rest @ ..] | [b'-', rest @ ..] if !rest.is_empty() => &rest[..1],
        _ => &part[..part.len().min(2)],
    };
    let skipped = if matches!(part.first(), Some(b'+' | b'-')) { 2 } else { digits.len() };
    let mut value = 0u8;
    for &digit in digits {
        value = value << 4 | hex(digit)?;
    }
    if part.first() == Some(&b'-') && value != 0 {
        return None;
    }
    Some((value, skipped.min(part.len())))
}

fn classify(name: &[u8]) -> Name {
    if name.len() > 64 || !name.is_ascii() {
        return Name::Other;
    }
    let mut buffer = [0u8; 64];
    let mut length = 0;
    let mut parts = name.split(|&byte| byte == b'#');
    let first = parts.next().unwrap_or_default();
    buffer[..first.len()].copy_from_slice(first);
    length += first.len();
    for part in parts {
        match escape(part) {
            Some((value, skipped)) => {
                buffer[length] = value;
                length += 1;
                buffer[length..length + part.len() - skipped].copy_from_slice(&part[skipped..]);
                length += part.len() - skipped;
            }
            None => {
                buffer[length] = b'#';
                length += 1;
                buffer[length..length + part.len()].copy_from_slice(part);
                length += part.len();
            }
        }
        if buffer[..length].iter().any(|&byte| byte >= 0x80) {
            return Name::Other;
        }
    }
    match &buffer[..length] {
        b"Filter" => Name::Filter,
        b"Length" => Name::Length,
        b"DecodeParms" | b"DP" => Name::Parms,
        b"FlateDecode" | b"Fl" => Name::Flate,
        b"First" | b"W" | b"ObjStm" | b"XRef" => Name::Structure,
        _ => Name::Other,
    }
}

fn integer(token: &[u8]) -> Option<i64> {
    let (negative, digits) = match token {
        [b'-', rest @ ..] => (true, rest),
        [b'+', rest @ ..] => (false, rest),
        _ => (false, token),
    };
    if digits.is_empty() || !digits.iter().all(u8::is_ascii_digit) {
        return None;
    }
    let mut value = 0i64;
    for &digit in digits {
        value = value.checked_mul(10)?;
        let digit = i64::from(digit - b'0');
        value = if negative { value.checked_sub(digit)? } else { value.checked_add(digit)? };
    }
    Some(value)
}

fn entry(bytes: &[u8], range: Range<usize>, names: &mut Vec<usize>) -> Option<Entry> {
    let mut structure = false;
    let mut filters = 0usize;
    let mut first_flate = false;
    let mut direct = true;
    let mut started = false;
    let mut open: Vec<u8> = Vec::new();
    let mut key: Option<Name> = None;
    let mut lengths = 0usize;
    let mut first_length = None;
    let mut measures_length = false;
    let mut index = range.start;
    let pair = |index: usize, byte: u8| index + 1 < range.end && bytes[index + 1] == byte;
    while index < range.end {
        let byte = bytes[index];
        if space(byte) {
            index += 1;
            continue;
        }
        if byte == b'%' {
            while index < range.end && bytes[index] != 10 && bytes[index] != 13 {
                index += 1;
            }
            continue;
        }
        if open.is_empty() && !(!started && byte == b'<' && pair(index, byte)) {
            return None;
        }
        match byte {
            b'<' if pair(index, byte) || byte == b'[' => {
                if key == Some(Name::Filter) && (byte == b'<' || open.len() > 1) {
                    direct = false;
                }
                open.push(byte);
                index += 2;
                started = true;
                continue;
            }
            b'[' => {
                if key == Some(Name::Filter) && open.len() > 1 {
                    direct = false;
                }
                open.push(byte);
                index += 1;
                started = true;
                continue;
            }
            b'>' if pair(index, byte) => {
                if open.pop() != Some(b'<') {
                    return None;
                }
                index += 2;
                if open.len() == 1 {
                    key = None;
                }
                continue;
            }
            b']' => {
                if open.pop() != Some(b'[') {
                    return None;
                }
                index += 1;
                if open.len() == 1 {
                    key = None;
                }
                continue;
            }
            b'/' => {
                let start = index + 1;
                index = start;
                while index < range.end && regular(bytes[index]) {
                    index += 1;
                }
                let escaped = bytes[start..index].contains(&b'#');
                let name = classify(&bytes[start..index]);
                structure = structure || open.len() == 1 && name == Name::Structure;
                if open.len() == 1 && key.is_none() {
                    key = Some(name);
                    measures_length = name == Name::Length;
                    if name == Name::Filter {
                        if escaped {
                            direct = false;
                        } else {
                            names.push(start);
                        }
                    }
                    continue;
                }
                if key == Some(Name::Filter) {
                    if filters == 0 {
                        first_flate = name == Name::Flate;
                    }
                    filters += 1;
                }
            }
            b'(' => {
                let mut nested = 0i32;
                loop {
                    match bytes[index] {
                        b'\\' => index += 1,
                        b'(' => nested += 1,
                        b')' => nested -= 1,
                        _ => {}
                    }
                    index += 1;
                    if nested <= 0 || index >= range.end {
                        break;
                    }
                }
                if nested != 0 {
                    return None;
                }
            }
            b'<' => {
                while index < range.end && bytes[index] != b'>' {
                    index += 1;
                }
                index += 1;
            }
            _ => {
                if !regular(byte) {
                    return None;
                }
                let start = index;
                while index < range.end && regular(bytes[index]) {
                    index += 1;
                }
                let token = &bytes[start..index];
                let number = integer(token);
                if key == Some(Name::Filter)
                    || key == Some(Name::Parms)
                        && (token == b"R" || number.is_some_and(|number| open.len() == 1 || number > 512))
                {
                    direct = false;
                }
                if measures_length {
                    if lengths == 0 {
                        first_length = number;
                    }
                    lengths += 1;
                }
            }
        }
        if open.len() == 1 {
            key = None;
        }
    }
    if !open.is_empty() || !started || index != range.end {
        return None;
    }
    let filter = if !direct || names.len() > 1 || filters > 1 {
        Filter::Other
    } else if filters == 0 {
        Filter::None
    } else if first_flate {
        Filter::Flate
    } else {
        Filter::Other
    };
    Some(Entry { structure, filter, length: if lengths == 1 { first_length } else { None } })
}
