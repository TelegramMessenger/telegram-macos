use telegram_characters::extends_the_last;

const LIMIT: usize = 249;
const BUFFER_LIMIT: usize = LIMIT + 1;
const CONTEXT: &[u8] = b";phone-context=";
const SUBADDRESS: &[u8] = b";isub=";
const SCHEME: &[u8] = b"tel:";
const EXTENSION: &[u16] = &[b';' as u16, b'e' as u16, b'x' as u16, b't' as u16, b'=' as u16];
const KEYPAD: &[u8; 26] = b"22233344455566677778889999";

const WORDS_T: &[&[u16]] = &[
    &[b'e' as u16, b'x' as u16, b't' as u16],
    &[b'i' as u16, b'n' as u16, b't' as u16],
    &[b'x' as u16, b't' as u16],
];
const WORDS_N: &[&[u16]] = &[
    &[
        b'e' as u16, b'x' as u16, b't' as u16, b'e' as u16, b'n' as u16, b's' as u16, b'i' as u16, b'o' as u16,
        0x301, b'n' as u16,
    ],
    &[
        b'e' as u16, b'x' as u16, b't' as u16, b'e' as u16, b'n' as u16, b's' as u16, b'i' as u16, b'o' as u16,
        b'n' as u16,
    ],
    &[b'e' as u16, b'x' as u16, b't' as u16, b'e' as u16, b'n' as u16, b's' as u16, b'i' as u16, 0xF3, b'n' as u16],
    &[b'x' as u16, b't' as u16, b'e' as u16, b'n' as u16, b's' as u16, b'i' as u16, b'o' as u16, 0x301, b'n' as u16],
    &[b'x' as u16, b't' as u16, b'e' as u16, b'n' as u16, b's' as u16, b'i' as u16, b'o' as u16, b'n' as u16],
    &[b'x' as u16, b't' as u16, b'e' as u16, b'n' as u16, b's' as u16, b'i' as u16, 0xF3, b'n' as u16],
    &[b'e' as u16, b'x' as u16, b't' as u16, b'n' as u16],
    &[b'x' as u16, b't' as u16, b'n' as u16],
];
const WORDS_O: &[&[u16]] = &[
    &[b'e' as u16, b'x' as u16, b't' as u16, b'e' as u16, b'n' as u16, b's' as u16, b'i' as u16, b'o' as u16],
    &[b'x' as u16, b't' as u16, b'e' as u16, b'n' as u16, b's' as u16, b'i' as u16, b'o' as u16],
    &[b'a' as u16, b'n' as u16, b'e' as u16, b'x' as u16, b'o' as u16],
];
const WORDS_ACUTE: &[&[u16]] = &[
    &[b'e' as u16, b'x' as u16, b't' as u16, b'e' as u16, b'n' as u16, b's' as u16, b'i' as u16, b'o' as u16, 0x301],
    &[b'x' as u16, b't' as u16, b'e' as u16, b'n' as u16, b's' as u16, b'i' as u16, b'o' as u16, 0x301],
];
const WORDS_O_ACUTE: &[&[u16]] = &[
    &[b'e' as u16, b'x' as u16, b't' as u16, b'e' as u16, b'n' as u16, b's' as u16, b'i' as u16, 0xF3],
    &[b'x' as u16, b't' as u16, b'e' as u16, b'n' as u16, b's' as u16, b'i' as u16, 0xF3],
];
const WORDS_FF54: &[&[u16]] = &[&[0xFF45, 0xFF58, 0xFF54], &[0xFF49, 0xFF4E, 0xFF54], &[0xFF58, 0xFF54]];
const WORDS_FF4E: &[&[u16]] = &[&[0xFF45, 0xFF58, 0xFF54, 0xFF4E], &[0xFF58, 0xFF54, 0xFF4E]];

const ASCII_SEPARATOR: [bool; 128] = {
    let mut table = [false; 128];
    let bytes = b"-x ().[]/~*";
    let mut index = 0;
    while index < bytes.len() {
        table[bytes[index] as usize] = true;
        index += 1;
    }
    table
};

pub(crate) struct Typed {
    pub(crate) digits: String,
    pub(crate) extension: Option<String>,
}

impl Typed {
    pub(crate) fn new(text: &str) -> Option<Self> {
        let mut units = [0u16; BUFFER_LIMIT];
        units[0] = u16::from(b'+');
        let len = if text.is_ascii() {
            if text.len() > LIMIT {
                return None;
            }
            for (slot, &byte) in units[1..1 + text.len()].iter_mut().zip(text.as_bytes()) {
                *slot = u16::from(byte);
            }
            1 + text.len()
        } else {
            let mut len = 1;
            for unit in text.encode_utf16() {
                if len == BUFFER_LIMIT {
                    return None;
                }
                units[len] = if unit == 0xA0 { u16::from(b' ') } else { unit };
                len += 1;
            }
            len
        };
        let mut scratch = [0u16; BUFFER_LIMIT];
        let number = candidate(&units[..len], &mut scratch);
        if !is_viable(number) {
            return None;
        }
        let (number, extension) = split_extension(number);
        Some(Self {
            digits: normalized(number),
            extension: extension.and_then(|digits| String::from_utf16(digits).ok()),
        })
    }
}

fn candidate<'a>(text: &'a [u16], scratch: &'a mut [u16; BUFFER_LIMIT]) -> &'a [u16] {
    let mut number = match find(text, CONTEXT) {
        Some(context) => number_before(text, context, scratch),
        None => first_number(text),
    };
    if let Some(end) = find(number, SUBADDRESS) {
        number = &number[..end];
    }
    number
}

fn first_number(text: &[u16]) -> &[u16] {
    let Some(last) = text.iter().rposition(|&unit| digit(unit).is_some() || is_letter(unit) || is(unit, b'#')) else {
        return &[];
    };
    let mut place = 1;
    let mut second = None;
    while place < text.len() {
        let unit = text[place];
        if is(unit, b'\\') || is(unit, b'/') {
            let mut next = place + 1;
            while next < text.len() && is(text[next], b' ') {
                next += 1;
            }
            if text.get(next).is_some_and(|&value| is(value, b'x')) {
                second = Some(place);
                break;
            }
            place = next;
        } else {
            place += 1;
        }
    }
    &text[..second.map_or(last + 1, |place| place - 1)]
}

fn number_before<'a>(text: &'a [u16], context: usize, scratch: &'a mut [u16; BUFFER_LIMIT]) -> &'a [u16] {
    let start = find(text, SCHEME).map_or(SCHEME.len() - 1, |scheme| scheme + SCHEME.len());
    let Some(number) = text.get(start..context) else { return &[] };
    let prefix = text[context + CONTEXT.len()..].split(|&unit| is(unit, b';')).next().unwrap_or_default();
    if prefix.first().is_some_and(|&unit| is(unit, b'+')) {
        let prefix_len = prefix.len();
        scratch[..prefix_len].copy_from_slice(prefix);
        scratch[prefix_len..prefix_len + number.len()].copy_from_slice(number);
        &scratch[..prefix_len + number.len()]
    } else {
        number
    }
}

fn find(text: &[u16], label: &[u8]) -> Option<usize> {
    if label.len() > text.len() {
        return None;
    }
    let first = label[0];
    let first_is_semi = first == b';';
    let last_place = text.len() - label.len();
    let mut place = 0;
    while place <= last_place {
        let unit = text[place];
        if is(unit, first) || (first_is_semi && unit == 0x37E) {
            let mut matched = true;
            let mut offset = 1;
            while offset < label.len() {
                let value = text[place + offset];
                let byte = label[offset];
                if !is(value, byte) && !(byte == b';' && value == 0x37E) {
                    matched = false;
                    break;
                }
                offset += 1;
            }
            if matched {
                let end = place + label.len();
                let extended = char::decode_utf16(text[end..].iter().copied())
                    .next()
                    .is_some_and(|next| next.is_ok_and(extends_the_last));
                if !extended {
                    return Some(place);
                }
            }
        }
        place += 1;
    }
    None
}

#[inline]
fn is(unit: u16, byte: u8) -> bool {
    unit == u16::from(byte)
}

#[inline]
fn is_letter(unit: u16) -> bool {
    unit < 128 && (unit as u8).is_ascii_alphabetic()
}

#[inline]
fn digit(unit: u16) -> Option<u8> {
    let zero = if unit <= 0x39 {
        if unit >= 0x30 {
            return Some((unit - 0x30) as u8);
        }
        return None;
    } else if (0x660..=0x669).contains(&unit) {
        0x660
    } else if (0x6F0..=0x6F9).contains(&unit) {
        0x6F0
    } else if (0xFF10..=0xFF19).contains(&unit) {
        0xFF10
    } else {
        return None;
    };
    Some((unit - zero) as u8)
}

#[inline]
fn is_separator(unit: u16) -> bool {
    if unit < 128 {
        return ASCII_SEPARATOR[usize::from(unit)];
    }
    matches!(
        unit,
        0x2010..=0x2015 | 0x2212 | 0x30FC | 0xFF0D..=0xFF0F | 0xAD | 0x200B | 0x2060 | 0x3000
            | 0xFF08 | 0xFF09 | 0xFF3B | 0xFF3D | 0x2053 | 0x223C | 0xFF5E
    )
}

fn is_viable(number: &[u16]) -> bool {
    let mut place = number.iter().take_while(|&&unit| is(unit, b'+') || unit == 0xFF0B).count();
    if place == 0 {
        return false;
    }
    for _ in 0..3 {
        while place < number.len() && is_separator(number[place]) {
            place += 1;
        }
        if number.get(place).is_none_or(|&unit| digit(unit).is_none()) {
            return false;
        }
        place += 1;
    }
    let mut end = place;
    while end < number.len() {
        let unit = number[end];
        if is_separator(unit) || is_letter(unit) || digit(unit).is_some() {
            end += 1;
        } else {
            break;
        }
    }
    end == number.len()
        || Extension::new(number)
            .is_some_and(|extension| extension.start(place, false).is_some_and(|start| start <= end))
}

fn split_extension(number: &[u16]) -> (&[u16], Option<&[u16]>) {
    let Some(extension) = Extension::new(number) else { return (number, None) };
    match extension.start(0, true) {
        Some(start) if is_viable(&number[..start]) => (&number[..start], Some(extension.digits)),
        _ => (number, None),
    }
}

struct Extension<'a> {
    label: &'a [u16],
    digits: &'a [u16],
    has_hash: bool,
}

impl<'a> Extension<'a> {
    fn new(number: &'a [u16]) -> Option<Self> {
        let has_hash = number.last().is_some_and(|&unit| is(unit, b'#'));
        let number = &number[..number.len() - usize::from(has_hash)];
        let count = number.iter().rev().take_while(|&&unit| digit(unit).is_some()).count();
        let (label, digits) = number.split_at(number.len() - count);
        (1..=7).contains(&count).then_some(Self { label, digits, has_hash })
    }

    fn start(&self, from: usize, allow_upper_x: bool) -> Option<usize> {
        let label = self.label.get(from..)?;
        let tail = start_of_space_tab_comma_dash(label);
        let point = tail.checked_sub(1).filter(|&place| matches!(label[place], 0x2E | 0x3A | 0xFF0E));
        let before_point = &label[..point.unwrap_or(tail)];
        let word = word_length(before_point, allow_upper_x);
        let comma = label[tail..].iter().position(|&unit| is(unit, b','));
        let has_comma_and_point = point.is_some() && before_point.last().is_some_and(|&unit| is(unit, b','));
        let is_address = !self.has_hash && label.ends_with(EXTENSION);
        let dash = start_of_dash_space(label);
        let is_dash = self.has_hash && self.digits.len() <= 5 && dash < label.len();
        let starts = [
            word.map(|length| start_of_space_tab_comma(&before_point[..before_point.len() - length])),
            comma.map(|comma| start_of_space_tab(&label[..tail + comma])),
            has_comma_and_point.then(|| start_of_space_tab_comma(before_point)),
            is_address.then(|| label.len() - EXTENSION.len()),
            is_dash.then_some(dash),
        ];
        starts.into_iter().flatten().min().map(|start| from + start)
    }
}

#[inline]
fn start_of_space_tab(text: &[u16]) -> usize {
    let mut len = text.len();
    while len > 0 && matches!(text[len - 1], 0x20 | 0x09) {
        len -= 1;
    }
    len
}

#[inline]
fn start_of_space_tab_comma(text: &[u16]) -> usize {
    let mut len = text.len();
    while len > 0 && matches!(text[len - 1], 0x20 | 0x09 | 0x2C) {
        len -= 1;
    }
    len
}

#[inline]
fn start_of_space_tab_comma_dash(text: &[u16]) -> usize {
    let mut len = text.len();
    while len > 0 && matches!(text[len - 1], 0x20 | 0x09 | 0x2C | 0x2D) {
        len -= 1;
    }
    len
}

#[inline]
fn start_of_dash_space(text: &[u16]) -> usize {
    let mut len = text.len();
    while len > 0 && matches!(text[len - 1], 0x2D | 0x20) {
        len -= 1;
    }
    len
}

#[inline]
fn word_length(text: &[u16], allow_upper_x: bool) -> Option<usize> {
    let last = *text.last()?;
    let candidates: &[&[u16]] = match last {
        0x74 => WORDS_T,
        0x6E => WORDS_N,
        0x6F => WORDS_O,
        0x301 => WORDS_ACUTE,
        0xF3 => WORDS_O_ACUTE,
        0xFF54 => WORDS_FF54,
        0xFF4E => WORDS_FF4E,
        0x78 | 0x23 | 0x7E | 0xFF03 | 0xFF58 | 0xFF5E => return Some(1),
        0x58 if allow_upper_x => return Some(1),
        _ => return None,
    };
    for &word in candidates {
        if text.ends_with(word) {
            return Some(word.len());
        }
    }
    None
}

fn normalized(number: &[u16]) -> String {
    let mut letter_count = 0usize;
    for &unit in number {
        if is_letter(unit) {
            letter_count += 1;
            if letter_count > 2 {
                break;
            }
        }
    }
    let is_vanity = letter_count > 2;
    let mut out = Vec::with_capacity(number.len());
    for &unit in number {
        if let Some(d) = digit(unit) {
            out.push(d + b'0');
        } else if is_vanity && is_letter(unit) {
            let lower = (unit as u8).to_ascii_lowercase();
            out.push(KEYPAD[usize::from(lower - b'a')]);
        }
    }
    String::from_utf8(out).unwrap()
}
