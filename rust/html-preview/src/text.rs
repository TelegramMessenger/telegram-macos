use telegram_characters::{extends_the_last, joins_the_last, joins_the_next};

#[derive(Default)]
pub(super) struct Text {
    pub value: String,
    space: bool,
    skip_marks: bool,
}

impl Text {
    pub fn append(&mut self, mut text: &str) {
        self.value.reserve(text.len());
        while let Some(c) = text.chars().next() {
            if c == '&'
                && let Some((decoded, after)) = entity(&text[1..])
            {
                self.push(decoded);
                text = after;
            } else {
                self.push(c);
                text = &text[c.len_utf8()..];
            }
            if !self.space && !self.skip_marks {
                let (plain, rest) = text.split_at(plain_length(text));
                self.value.push_str(plain);
                text = rest;
            }
        }
    }

    pub fn push(&mut self, c: char) {
        if self.skip_marks && !c.is_ascii() && joins_the_last(c) {
            return;
        }
        self.skip_marks = false;
        if c.is_whitespace() {
            let control = c.is_control() || matches!(c, '\u{2028}' | '\u{2029}');
            if control || self.space || !self.value.ends_with(|last: char| !last.is_ascii() && joins_the_next(last)) {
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

fn plain_length(text: &str) -> usize {
    let bytes = text.as_bytes();
    let mut length = 0;
    while let Some(offset) = bytes[length..].iter().position(|&byte| is_special(byte)) {
        length += offset;
        if !is_lone_space(bytes, length) {
            return length;
        }
        length += 2;
    }
    bytes.len()
}

fn is_special(byte: u8) -> bool {
    matches!(byte, b'&' | b' ' | 9..=13 | 0xc2 | 0xe1..=0xe3)
}

fn is_lone_space(bytes: &[u8], at: usize) -> bool {
    bytes[at] == b' '
        && matches!(bytes[..at], [.., 0..=0x7f] | [.., 0xc3..=0xd3, _])
        && matches!(bytes.get(at + 1), Some(&next) if (next.is_ascii() || matches!(next, 0xd0 | 0xd1)) && !is_special(next))
}

const NAMED: [(&str, char); 63] = [
    ("nbsp", ' '), ("lt", '<'), ("gt", '>'), ("quot", '"'), ("amp", '&'), ("apos", '\''), ("LT", '<'), ("GT", '>'),
    ("QUOT", '"'), ("AMP", '&'), ("copy", '©'), ("COPY", '©'), ("reg", '®'), ("REG", '®'), ("trade", '™'),
    ("hellip", '…'), ("ndash", '–'), ("mdash", '—'), ("lsquo", '‘'), ("rsquo", '’'), ("sbquo", '‚'), ("ldquo", '“'),
    ("rdquo", '”'), ("bdquo", '„'), ("laquo", '«'), ("raquo", '»'), ("bull", '•'), ("middot", '·'), ("deg", '°'),
    ("plusmn", '±'), ("times", '×'), ("divide", '÷'), ("euro", '€'), ("pound", '£'), ("yen", '¥'), ("cent", '¢'),
    ("sect", '§'), ("para", '¶'), ("micro", 'µ'), ("frac12", '½'), ("frac14", '¼'), ("frac34", '¾'), ("permil", '‰'),
    ("frasl", '⁄'), ("minus", '−'), ("prime", '′'), ("Prime", '″'), ("larr", '←'), ("rarr", '→'), ("uarr", '↑'),
    ("darr", '↓'), ("ensp", '\u{2002}'), ("emsp", '\u{2003}'), ("thinsp", '\u{2009}'), ("zwnj", '\u{200c}'),
    ("zwj", '\u{200d}'), ("shy", '\u{ad}'), ("iexcl", '¡'), ("iquest", '¿'), ("sup2", '²'), ("sup3", '³'),
    ("check", '✓'), ("hearts", '♥'),
];

fn entity(input: &str) -> Option<(char, &str)> {
    let (value, tail) = match input.strip_prefix('#') {
        Some(digits) => number(digits)?,
        None => {
            let length = input.find(|c: char| !c.is_ascii_alphanumeric()).unwrap_or(input.len());
            let (_, value) = NAMED.iter().find(|entry| entry.0 == &input[..length])?;
            (*value, &input[length..])
        }
    };
    let after = tail.strip_prefix([';', '\u{37e}'])?;
    (!after.chars().next().is_some_and(|c| !c.is_ascii() && extends_the_last(c))).then_some((value, after))
}

fn number(input: &str) -> Option<(char, &str)> {
    const WINDOWS: [u16; 32] = [
        0x20ac, 0x81, 0x201a, 0x192, 0x201e, 0x2026, 0x2020, 0x2021, 0x2c6, 0x2030, 0x160, 0x2039, 0x152, 0x8d, 0x17d,
        0x8f, 0x90, 0x2018, 0x2019, 0x201c, 0x201d, 0x2022, 0x2013, 0x2014, 0x2dc, 0x2122, 0x161, 0x203a, 0x153, 0x9d,
        0x17e, 0x178,
    ];
    let (digits, radix) = match input.strip_prefix(['x', 'X']) {
        Some(digits) => (digits, 16),
        None => (input, 10),
    };
    let length = digits.find(|c: char| !c.is_digit(radix)).unwrap_or(digits.len());
    if length == 0 {
        return None;
    }
    let code = digits[..length]
        .chars()
        .filter_map(|c| c.to_digit(radix))
        .fold(0u32, |code, digit| code.saturating_mul(radix).saturating_add(digit).min(0x11_0000));
    let code = match code {
        0x80..0xa0 => u32::from(WINDOWS[code as usize - 0x80]),
        code => code,
    };
    let letter = char::from_u32(code).filter(|&letter| letter != '\0').unwrap_or(char::REPLACEMENT_CHARACTER);
    Some((letter, &digits[length..]))
}
