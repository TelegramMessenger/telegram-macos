use telegram_characters::{extends_the_last, joins_the_last, joins_the_next};

const BLOCK: usize = 32;
static KINDS: [Kind; 256] = {
    let mut kinds = [Kind::Other; 256];
    let mut byte = 0;
    while byte < 256 {
        kinds[byte] = kind(byte as u8);
        byte += 1;
    }
    kinds
};

#[derive(Clone, Copy, PartialEq)]
enum Kind {
    Letter,
    Inner,
    Space,
    Other,
}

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
            let first = KINDS[usize::from(text.as_bytes()[0])];
            if first == Kind::Letter || (first == Kind::Inner && !self.skip_marks) {
                let (plain, rest) = text.split_at(plain_length(text.as_bytes()));
                if self.space {
                    self.value.push(' ');
                }
                (self.space, self.skip_marks) = (false, false);
                self.value.push_str(plain);
                text = rest;
            } else if c == '&'
                && let Some((decoded, after)) = entity(&text[1..])
            {
                self.push(decoded);
                text = after;
            } else {
                self.push(c);
                text = &text[c.len_utf8()..];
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

const fn kind(byte: u8) -> Kind {
    match byte {
        b' ' => Kind::Space,
        b'&' | ..=0x1F | 0x7F | 0xC2 | 0xE1..=0xE3 => Kind::Other,
        b'!'..=b'~' | 0xC3..=0xCB | 0xCE..=0xD1 => Kind::Letter,
        _ => Kind::Inner,
    }
}

fn is_plain_block(block: &[u8; BLOCK + 1]) -> bool {
    block.iter().zip(&block[1..]).fold(true, |is_plain, (&byte, &next)| {
        let is_letter = matches!(byte, 0x80..=0xBF) | matches!(byte, 0xC3..=0xCB) | matches!(byte, 0xCE..=0xD1);
        let is_plain_sign = matches!(byte, b' '..=b'~') & (byte != b'&') & !((byte == b' ') & (next == b' '));
        is_plain & (is_letter | is_plain_sign)
    })
}

fn plain_length(text: &[u8]) -> usize {
    let mut start = 0;
    while text[start..].first_chunk().is_some_and(is_plain_block) {
        start += BLOCK;
    }
    let mut end = start;
    let mut before = Kind::Letter;
    let mut last = if start == 0 { Kind::Letter } else { KINDS[usize::from(text[start - 1])] };
    for &byte in &text[start..] {
        let kind = KINDS[usize::from(byte)];
        let is_plain = match kind {
            Kind::Letter => true,
            Kind::Inner => last != Kind::Space,
            Kind::Space => last == Kind::Letter || (last == Kind::Inner && before == Kind::Letter),
            Kind::Other => false,
        };
        if !is_plain {
            break;
        }
        (before, last) = (last, kind);
        end += 1;
    }
    if last == Kind::Space { end - 1 } else { end }
}

fn entity(input: &str) -> Option<(char, &str)> {
    let entities = [("nbsp", ' '), ("lt", '<'), ("gt", '>'), ("quot", '"'), ("#39", '\''), ("amp", '&')];
    for (name, value) in entities {
        if let Some(tail) = input.strip_prefix(name)
            && let Some(after) = tail.strip_prefix([';', '\u{37e}'])
            && !after.chars().next().is_some_and(|c| !c.is_ascii() && extends_the_last(c))
        {
            return Some((value, after));
        }
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;

    fn kind_of(c: char) -> Kind {
        kind(c.encode_utf8(&mut [0; 4]).as_bytes()[0])
    }

    #[test]
    fn letters_stand_alone_and_words_hold_no_space() {
        for c in ('\0'..=char::MAX).filter(|c| matches!(kind_of(*c), Kind::Letter | Kind::Inner)) {
            assert!(!c.is_whitespace(), "{c:?}");
            if kind_of(c) == Kind::Letter {
                assert!(!joins_the_last(c) && !joins_the_next(c), "{c:?}");
            }
        }
    }

    #[test]
    fn stretches_are_copied_as_letter_by_letter() {
        let pieces = [
            "a",
            "~",
            " ",
            " ",
            " ",
            "  ",
            "\n",
            "\t",
            "\0",
            "\x7f",
            "&",
            "&amp;",
            "&nbsp;",
            "word",
            "Привет",
            "я",
            "é",
            "ñ",
            "Ω",
            "\u{85}",
            "\u{a0}",
            "\u{2028}",
            "\u{3000}",
            "\u{301}",
            "\u{489}",
            "\u{600}",
            "\u{903}",
            "漢",
            "か",
            "ก\u{e33}",
            "🙂",
            "\u{200d}",
            "the quick brown fox jumps over",
            "а завтра мы читаем книгу",
        ];
        let mut state = 1u64;
        let mut below = |limit: usize| {
            state = state.wrapping_mul(0x5851_F42D_4C95_7F2D).wrapping_add(0x1405_7B7E_F767_814F);
            (state >> 33) as usize % limit
        };
        for _ in 0..50_000 {
            let (mut quick, mut plain) = (Text::default(), Text::default());
            for _ in 0..1 + below(3) {
                let source: String = (0..below(24)).map(|_| pieces[below(pieces.len())]).collect();
                quick.append(&source);
                let mut rest = source.as_str();
                while let Some(c) = rest.chars().next() {
                    let decoded = if c == '&' { entity(&rest[1..]) } else { None };
                    let (c, after) = decoded.unwrap_or((c, &rest[c.len_utf8()..]));
                    plain.push(c);
                    rest = after;
                }
                assert_eq!(quick.value, plain.value, "{source:?}");
            }
        }
    }
}
