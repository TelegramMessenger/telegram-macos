use telegram_characters::{extends_the_last, joins_the_last, joins_the_next};

const LO: u64 = 0x0101_0101_0101_0101;
const HI: u64 = 0x8080_8080_8080_8080;
const LOW7: u64 = 0x7f7f_7f7f_7f7f_7f7f;

const SPECIAL: [bool; 256] = {
    let mut table = [false; 256];
    table[b'&' as usize] = true;
    table[b' ' as usize] = true;
    table[9] = true;
    table[10] = true;
    table[11] = true;
    table[12] = true;
    table[13] = true;
    table[0xc2] = true;
    table[0xe1] = true;
    table[0xe2] = true;
    table[0xe3] = true;
    table
};

const ALNUM: [bool; 256] = {
    let mut table = [false; 256];
    let mut i = 0usize;
    while i < 256 {
        table[i] = (i as u8).is_ascii_alphanumeric();
        i += 1;
    }
    table
};

const HEX_DIGIT: [u8; 256] = {
    let mut table = [0xff; 256];
    let mut i = 0u8;
    while i <= 9 {
        table[(b'0' + i) as usize] = i;
        i += 1;
    }
    let mut j = 0u8;
    while j < 6 {
        table[(b'a' + j) as usize] = 10 + j;
        table[(b'A' + j) as usize] = 10 + j;
        j += 1;
    }
    table
};

#[derive(Default)]
pub(super) struct Text {
    pub value: String,
    space: bool,
    skip_marks: bool,
}

impl Text {
    pub fn append(&mut self, mut text: &str) {
        self.value.reserve(text.len());
        while !text.is_empty() {
            let first = text.as_bytes()[0];
            if !self.space && !self.skip_marks && first != b'&' {
                let plain_len = plain_length(text.as_bytes());
                if plain_len > 0 {
                    let (plain, rest) = text.split_at(plain_len);
                    self.value.push_str(plain);
                    text = rest;
                    continue;
                }
            }
            if first == b'&'
                && let Some((decoded, after)) = entity(&text[1..])
            {
                self.push(decoded);
                text = after;
            } else if first < 0x80 {
                self.push_ascii(first);
                text = &text[1..];
            } else {
                let c = text.chars().next().unwrap();
                self.push(c);
                text = &text[c.len_utf8()..];
            }
        }
    }

    #[inline]
    fn ends_with_joiner(&self) -> bool {
        self.value.as_bytes().last().is_some_and(|&b| !b.is_ascii())
            && self.value.ends_with(|last: char| !last.is_ascii() && joins_the_next(last))
    }

    #[inline]
    fn push_ascii(&mut self, b: u8) {
        self.skip_marks = false;
        if matches!(b, b' ' | 9..=13) {
            let control = b != b' ';
            if control || self.space || !self.ends_with_joiner() {
                self.skip_marks = !control;
                self.space = !self.value.is_empty();
                return;
            }
        }
        if self.space {
            self.value.push(' ');
            self.space = false;
        }
        self.value.push(b as char);
    }

    pub fn push(&mut self, c: char) {
        if c.is_ascii() {
            self.push_ascii(c as u8);
            return;
        }
        if self.skip_marks && joins_the_last(c) {
            return;
        }
        self.skip_marks = false;
        if c.is_whitespace() {
            let control = c.is_control() || matches!(c, '\u{2028}' | '\u{2029}');
            if control || self.space || !self.ends_with_joiner() {
                self.skip_marks = !control;
                self.space = !self.value.is_empty();
                return;
            }
        }
        if self.space {
            self.value.push(' ');
            self.space = false;
        }
        self.value.push(c);
    }
}

#[inline]
fn has_zero_byte(word: u64) -> u64 {
    word.wrapping_sub(LO) & !word & HI
}

#[inline]
fn exact_byte_mask(word: u64, needle: u8) -> u64 {
    let x = word ^ (LO * u64::from(needle));
    !(((x & LOW7).wrapping_add(LOW7)) | x) & HI
}

fn plain_length(bytes: &[u8]) -> usize {
    let len = bytes.len();
    let mut i = 0;
    while i < len {
        if i + 8 <= len && bytes[i] < 0x80 {
            let start_i = i;
            let mut prev_space: u64 = if i == 0 || bytes[i - 1] > 0x7f || bytes[i - 1] == b' ' { 0x80 } else { 0 };
            for chunk in bytes[i..].chunks_exact(8) {
                let word = u64::from_le_bytes([
                    chunk[0], chunk[1], chunk[2], chunk[3], chunk[4], chunk[5], chunk[6], chunk[7],
                ]);
                let non_plain =
                    (word & HI) | (word.wrapping_sub(LO * 0x20) & HI) | has_zero_byte(word ^ (LO * u64::from(b'&')));
                let spaces = exact_byte_mask(word, b' ');
                if (non_plain | (spaces & ((spaces << 8) | prev_space))) != 0 {
                    break;
                }
                prev_space = spaces >> 56;
                i += 8;
            }
            if prev_space != 0 && i > start_i {
                i -= 1;
            }
            if i == len {
                return len;
            }
        }
        let b = bytes[i];
        if b == 0xd0 || b == 0xd1 {
            i += 2;
            while i + 1 < len {
                let c = bytes[i];
                if c == 0xd0 || c == 0xd1 {
                    i += 2;
                } else if c == b' ' && i + 2 < len && (bytes[i + 1] == 0xd0 || bytes[i + 1] == 0xd1) {
                    i += 3;
                } else {
                    break;
                }
            }
            continue;
        }
        if SPECIAL[b as usize] {
            if !is_lone_space(bytes, i) {
                return i;
            }
            i += 2;
        } else {
            i += 1;
        }
    }
    len
}

#[inline]
fn is_lone_space(bytes: &[u8], at: usize) -> bool {
    bytes[at] == b' '
        && matches!(bytes[..at], [.., 0..=0x7f] | [.., 0xc3..=0xd3, _])
        && matches!(bytes.get(at + 1), Some(&next) if (next.is_ascii() || matches!(next, 0xd0 | 0xd1)) && !SPECIAL[next as usize])
}

const LATIN: [&[u8]; 64] = [
    b"Agrave", b"Aacute", b"Acirc", b"Atilde", b"Auml", b"Aring", b"AElig", b"Ccedil", b"Egrave", b"Eacute", b"Ecirc",
    b"Euml", b"Igrave", b"Iacute", b"Icirc", b"Iuml", b"ETH", b"Ntilde", b"Ograve", b"Oacute", b"Ocirc", b"Otilde",
    b"Ouml", b"times", b"Oslash", b"Ugrave", b"Uacute", b"Ucirc", b"Uuml", b"Yacute", b"THORN", b"szlig", b"agrave",
    b"aacute", b"acirc", b"atilde", b"auml", b"aring", b"aelig", b"ccedil", b"egrave", b"eacute", b"ecirc", b"euml",
    b"igrave", b"iacute", b"icirc", b"iuml", b"eth", b"ntilde", b"ograve", b"oacute", b"ocirc", b"otilde", b"ouml",
    b"divide", b"oslash", b"ugrave", b"uacute", b"ucirc", b"uuml", b"yacute", b"thorn", b"yuml",
];

#[inline]
fn lookup_named(name: &[u8]) -> Option<char> {
    match name {
        b"lt" | b"LT" => Some('<'),
        b"gt" | b"GT" => Some('>'),
        b"amp" | b"AMP" => Some('&'),
        b"shy" => Some('\u{ad}'),
        b"reg" | b"REG" => Some('®'),
        b"deg" => Some('°'),
        b"yen" => Some('¥'),
        b"zwj" => Some('\u{200d}'),
        b"nbsp" => Some(' '),
        b"quot" | b"QUOT" => Some('"'),
        b"apos" => Some('\''),
        b"copy" | b"COPY" => Some('©'),
        b"bull" => Some('•'),
        b"euro" => Some('€'),
        b"cent" => Some('¢'),
        b"sect" => Some('§'),
        b"para" => Some('¶'),
        b"larr" => Some('←'),
        b"rarr" => Some('→'),
        b"uarr" => Some('↑'),
        b"darr" => Some('↓'),
        b"ensp" => Some('\u{2002}'),
        b"emsp" => Some('\u{2003}'),
        b"zwnj" => Some('\u{200c}'),
        b"sup2" => Some('²'),
        b"sup3" => Some('³'),
        b"trade" => Some('™'),
        b"ndash" => Some('–'),
        b"mdash" => Some('—'),
        b"lsquo" => Some('‘'),
        b"rsquo" => Some('’'),
        b"sbquo" => Some('‚'),
        b"ldquo" => Some('“'),
        b"rdquo" => Some('”'),
        b"bdquo" => Some('„'),
        b"laquo" => Some('«'),
        b"raquo" => Some('»'),
        b"times" => Some('×'),
        b"pound" => Some('£'),
        b"micro" => Some('µ'),
        b"frasl" => Some('⁄'),
        b"minus" => Some('−'),
        b"prime" => Some('′'),
        b"Prime" => Some('″'),
        b"iexcl" => Some('¡'),
        b"check" => Some('✓'),
        b"hellip" => Some('…'),
        b"middot" => Some('·'),
        b"plusmn" => Some('±'),
        b"divide" => Some('÷'),
        b"frac12" => Some('½'),
        b"frac14" => Some('¼'),
        b"frac34" => Some('¾'),
        b"permil" => Some('‰'),
        b"thinsp" => Some('\u{2009}'),
        b"iquest" => Some('¿'),
        b"hearts" => Some('♥'),
        b"OElig" => Some('Œ'),
        b"oelig" => Some('œ'),
        _ => LATIN.iter().position(|&known| known == name).and_then(|at| char::from_u32(0xc0 + at as u32)),
    }
}

fn entity(input: &str) -> Option<(char, &str)> {
    let (value, tail) = match input.as_bytes().first() {
        Some(&b'#') => number(&input[1..])?,
        Some(_) => {
            let bytes = input.as_bytes();
            let mut length = 0;
            while length < bytes.len() && ALNUM[bytes[length] as usize] {
                length += 1;
            }
            let value = lookup_named(&bytes[..length])?;
            (value, &input[length..])
        }
        None => return None,
    };
    let tail_bytes = tail.as_bytes();
    let after = if tail_bytes.first() == Some(&b';') {
        &tail[1..]
    } else if tail_bytes.len() >= 2 && tail_bytes[0] == 0xcd && tail_bytes[1] == 0xbe {
        &tail[2..]
    } else {
        return None;
    };
    let blocked =
        after.as_bytes().first().is_some_and(|&b| !b.is_ascii()) && after.chars().next().is_some_and(extends_the_last);
    (!blocked).then_some((value, after))
}

fn number(input: &str) -> Option<(char, &str)> {
    const WINDOWS: [u16; 32] = [
        0x20ac, 0x81, 0x201a, 0x192, 0x201e, 0x2026, 0x2020, 0x2021, 0x2c6, 0x2030, 0x160, 0x2039, 0x152, 0x8d, 0x17d,
        0x8f, 0x90, 0x2018, 0x2019, 0x201c, 0x201d, 0x2022, 0x2013, 0x2014, 0x2dc, 0x2122, 0x161, 0x203a, 0x153, 0x9d,
        0x17e, 0x178,
    ];
    let bytes = input.as_bytes();
    let (start, hex) = match bytes.first() {
        Some(b'x' | b'X') => (1, true),
        _ => (0, false),
    };
    let mut index = start;
    let mut code = 0u32;
    if hex {
        while index < bytes.len() {
            let digit = HEX_DIGIT[bytes[index] as usize];
            if digit == 0xff {
                break;
            }
            code = code.saturating_mul(16).saturating_add(u32::from(digit)).min(0x11_0000);
            index += 1;
        }
    } else {
        while index < bytes.len() {
            let b = bytes[index];
            if !b.is_ascii_digit() {
                break;
            }
            code = code.saturating_mul(10).saturating_add(u32::from(b - b'0')).min(0x11_0000);
            index += 1;
        }
    }
    if index == start {
        return None;
    }
    let code = match code {
        0x80..0xa0 => u32::from(WINDOWS[code as usize - 0x80]),
        code => code,
    };
    let letter = char::from_u32(code).filter(|&letter| letter != '\0').unwrap_or(char::REPLACEMENT_CHARACTER);
    Some((letter, &input[index..]))
}
