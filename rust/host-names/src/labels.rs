use crate::letters::LETTERS;
use telegram_characters::combining_class;

const NON_JOINER: char = '\u{200C}';
const JOINER: char = '\u{200D}';
const VIRAMA: u8 = 9;
const LOW_LIMIT: u32 = 0x880;

#[derive(Clone, Copy, PartialEq, Eq)]
pub(crate) enum Direction {
    Left,
    LeftMark,
    Right,
    ArabicDigit,
    Digit,
    Neutral,
    Mark,
    Space,
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub(crate) enum Joining {
    Alone,
    Before,
    After,
    Both,
    Through,
}

#[derive(Clone, Copy)]
pub(crate) struct Letter {
    direction: Direction,
    joining: Joining,
}

const fn pack_letter(direction: Direction, joining: Joining) -> u8 {
    0x80 | ((direction as u8) << 4) | (joining as u8)
}

const fn unpack_direction(bits: u8) -> Direction {
    match (bits >> 4) & 7 {
        0 => Direction::Left,
        1 => Direction::LeftMark,
        2 => Direction::Right,
        3 => Direction::ArabicDigit,
        4 => Direction::Digit,
        5 => Direction::Neutral,
        6 => Direction::Mark,
        _ => Direction::Space,
    }
}

const fn unpack_joining(bits: u8) -> Joining {
    match bits & 7 {
        0 => Joining::Alone,
        1 => Joining::Before,
        2 => Joining::After,
        3 => Joining::Both,
        _ => Joining::Through,
    }
}

const fn build_letter_low() -> [u8; (LOW_LIMIT - 0x80) as usize] {
    let mut table = [0u8; (LOW_LIMIT - 0x80) as usize];
    let mut i = 0usize;
    while i < LETTERS.len() {
        let (first, last, direction, joining) = LETTERS[i];
        if first >= LOW_LIMIT {
            break;
        }
        let packed = pack_letter(direction, joining);
        let mut cp = if first < 0x80 { 0x80 } else { first };
        let end = if last >= LOW_LIMIT { LOW_LIMIT - 1 } else { last };
        while cp <= end {
            table[(cp - 0x80) as usize] = packed;
            cp += 1;
        }
        i += 1;
    }
    table
}

const fn build_letter_bmp() -> [(u16, u16); 256] {
    let mut index = [(0u16, 0u16); 256];
    let mut lo = 0usize;
    let mut hi = 0usize;
    let mut page = 0usize;
    while page < 256 {
        let p_start = (page as u32) << 8;
        let p_end = p_start | 0xFF;
        while lo < LETTERS.len() && LETTERS[lo].1 < p_start {
            lo += 1;
        }
        if hi < lo {
            hi = lo;
        }
        while hi < LETTERS.len() && LETTERS[hi].0 <= p_end {
            hi += 1;
        }
        index[page] = (lo as u16, hi as u16);
        page += 1;
    }
    index
}

const LETTER_LOW: [u8; (LOW_LIMIT - 0x80) as usize] = build_letter_low();
const LETTER_BMP: [(u16, u16); 256] = build_letter_bmp();
const LETTER_SMP_START: usize = LETTER_BMP[255].1 as usize;

impl Letter {
    #[inline]
    pub(crate) fn of(character: char) -> Option<Self> {
        let value = u32::from(character);
        if value < 0x80 {
            let (direction, joining) = match value as u8 {
                b'a'..=b'z' | b'A'..=b'Z' => (Direction::Left, Joining::Alone),
                b'0'..=b'9' => (Direction::Digit, Joining::Alone),
                0..=b' ' => (Direction::Space, Joining::Alone),
                _ => (Direction::Neutral, Joining::Alone),
            };
            return Some(Self { direction, joining });
        }
        if value < LOW_LIMIT {
            let packed = LETTER_LOW[(value - 0x80) as usize];
            return (packed != 0).then(|| Self {
                direction: unpack_direction(packed),
                joining: unpack_joining(packed),
            });
        }
        if character == NON_JOINER || character == JOINER {
            return Some(Self { direction: Direction::Neutral, joining: Joining::Alone });
        }
        let slice = if value <= 0xFFFF {
            let (lo, hi) = LETTER_BMP[(value >> 8) as usize];
            &LETTERS[lo as usize..hi as usize]
        } else {
            &LETTERS[LETTER_SMP_START..]
        };
        if slice.is_empty() {
            return None;
        }
        let idx = slice.partition_point(|entry| entry.1 < value);
        let entry = slice.get(idx)?;
        (entry.0 <= value).then_some(Self { direction: entry.2, joining: entry.3 })
    }
}

pub(crate) struct Directions {
    pub(crate) is_right_to_left: bool,
    pub(crate) are_valid: bool,
}

fn directions(letters: &[Letter]) -> Directions {
    use Direction::*;
    let first = letters.first().map_or(Neutral, |letter| letter.direction);
    let mut last = first;
    let mut seen_non_mark = false;
    let mut has_left = false;
    let mut has_right = false;
    let mut has_digit = false;
    let mut has_arabic_digit = false;
    let mut has_space = false;
    for letter in letters.iter().rev() {
        let direction = letter.direction;
        if !seen_non_mark && direction != Mark {
            last = direction;
            seen_non_mark = true;
        }
        match direction {
            Left | LeftMark => has_left = true,
            Right => has_right = true,
            ArabicDigit => {
                has_right = true;
                has_arabic_digit = true;
            }
            Digit => has_digit = true,
            Space => has_space = true,
            Neutral | Mark => {}
        }
    }
    let are_valid = match first {
        Left => matches!(last, Left | LeftMark | Digit) && !has_right,
        Right => matches!(last, Right | Digit | ArabicDigit) && !has_left && !(has_digit && has_arabic_digit),
        _ => false,
    };
    Directions { is_right_to_left: has_right, are_valid: are_valid && !has_space }
}

fn joins_chars(chars: &[char], place: usize, letters: &[Letter]) -> bool {
    let follows_a_virama = place > 0 && combining_class(chars[place - 1]) == VIRAMA;
    if follows_a_virama {
        return true;
    }
    if chars[place] != NON_JOINER {
        return false;
    }
    let left = letters[..place].iter().rev().find(|letter| letter.joining != Joining::Through);
    let right = letters[place + 1..].iter().find(|letter| letter.joining != Joining::Through);
    left.is_some_and(|letter| matches!(letter.joining, Joining::After | Joining::Both))
        && right.is_some_and(|letter| matches!(letter.joining, Joining::Before | Joining::Both))
}

fn ascii_direction(byte: u8) -> Direction {
    match byte {
        b'a'..=b'z' | b'A'..=b'Z' => Direction::Left,
        b'0'..=b'9' => Direction::Digit,
        0..=b' ' => Direction::Space,
        _ => Direction::Neutral,
    }
}

pub(crate) fn checked_ascii_bytes(bytes: &[u8]) -> Option<Directions> {
    let (&first, &last) = (bytes.first()?, bytes.last()?);
    let third_and_fourth = bytes.get(2..4).is_some_and(|pair| pair == b"--");
    if first == b'-' || last == b'-' || third_and_fourth {
        return None;
    }
    let has_space = bytes.iter().any(|&byte| byte <= b' ');
    let is_valid = ascii_direction(first) == Direction::Left
        && matches!(ascii_direction(last), Direction::Left | Direction::Digit);
    Some(Directions { is_right_to_left: false, are_valid: is_valid && !has_space })
}

pub(crate) fn checked_chars(chars: &[char], letters: &[Letter]) -> Option<Directions> {
    let first = letters.first()?;
    if matches!(first.direction, Direction::Mark | Direction::LeftMark) {
        return None;
    }
    let last_char = *chars.last()?;
    if chars[0] == '-' || last_char == '-' {
        return None;
    }
    let mut utf16_pos = 0usize;
    let mut has_dash_2 = false;
    let mut has_dash_3 = false;
    for &ch in chars {
        let len = ch.len_utf16();
        if len == 1 {
            if utf16_pos == 2 && ch == '-' {
                has_dash_2 = true;
            } else if utf16_pos == 3 && ch == '-' {
                has_dash_3 = true;
            }
        }
        utf16_pos += len;
        if utf16_pos >= 4 {
            break;
        }
    }
    if has_dash_2 && has_dash_3 {
        return None;
    }
    for (place, &sign) in chars.iter().enumerate() {
        if matches!(sign, NON_JOINER | JOINER) && !joins_chars(chars, place, letters) {
            return None;
        }
    }
    Some(directions(letters))
}

pub(crate) fn checked(label: &str) -> Option<Directions> {
    if label.is_ascii() {
        return checked_ascii_bytes(label.as_bytes());
    }
    let mut chars = ['\0'; 64];
    let mut letters = [Letter { direction: Direction::Neutral, joining: Joining::Alone }; 64];
    let mut len = 0usize;
    let mut has_joiner = false;
    for ch in label.chars() {
        let letter = Letter::of(ch)?;
        if len >= 64 {
            return checked_long(label);
        }
        chars[len] = ch;
        letters[len] = letter;
        has_joiner |= matches!(ch, NON_JOINER | JOINER);
        len += 1;
    }
    if has_joiner {
        return checked_chars(&chars[..len], &letters[..len]);
    }
    let first = letters[0];
    if matches!(first.direction, Direction::Mark | Direction::LeftMark) {
        return None;
    }
    if chars[0] == '-' || chars[len - 1] == '-' {
        return None;
    }
    let mut utf16_pos = 0usize;
    let mut has_dash_2 = false;
    let mut has_dash_3 = false;
    for &ch in &chars[..len] {
        let ulen = ch.len_utf16();
        if ulen == 1 {
            if utf16_pos == 2 && ch == '-' {
                has_dash_2 = true;
            } else if utf16_pos == 3 && ch == '-' {
                has_dash_3 = true;
            }
        }
        utf16_pos += ulen;
        if utf16_pos >= 4 {
            break;
        }
    }
    if has_dash_2 && has_dash_3 {
        return None;
    }
    Some(directions(&letters[..len]))
}

fn checked_long(label: &str) -> Option<Directions> {
    let chars: Vec<char> = label.chars().collect();
    let letters: Vec<Letter> = chars.iter().copied().map(Letter::of).collect::<Option<Vec<_>>>()?;
    checked_chars(&chars, &letters)
}
