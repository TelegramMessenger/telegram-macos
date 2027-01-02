use crate::words;
use std::collections::HashSet;

pub enum Matched<'a> {
    Component(&'a str),
    Handler(&'a str),
    Modifier(&'a str, Option<Literal<'a>>),
    Path(&'a str, &'a str),
}

pub struct Literal<'a> {
    pub content: &'a str,
    pub source: &'a str,
}

pub struct Matches<'a> {
    text: &'a str,
    offset: usize,
    handled: usize,
    failed_string: bool,
    utf8: bool,
}

impl<'a> Matches<'a> {
    pub fn new(text: &'a str) -> Self {
        Self {
            text,
            offset: 0,
            handled: 0,
            failed_string: false,
            utf8: false,
        }
    }

    pub fn new_utf8(text: &'a str) -> Self {
        Self {
            text,
            offset: 0,
            handled: 0,
            failed_string: false,
            utf8: true,
        }
    }
}

fn start(byte: u8) -> bool {
    byte.is_ascii_alphabetic() || byte == b'_'
}

fn word(byte: u8) -> bool {
    const IS_WORD: [bool; 256] = {
        let mut is_word = [false; 256];
        let mut byte = 0;
        while byte < 256 {
            is_word[byte] = (byte as u8).is_ascii_alphanumeric() || byte as u8 == b'_';
            byte += 1;
        }
        is_word
    };
    IS_WORD[usize::from(byte)]
}

fn word_end(text: &[u8], from: usize) -> usize {
    let mut end = from;
    while text.get(end).is_some_and(|byte| word(*byte)) {
        end += 1;
    }
    end
}

pub fn prelude_components(prelude: &str) -> HashSet<&str> {
    prelude
        .split([
            '\n', '\r', '\u{b}', '\u{c}', '\u{85}', '\u{2028}', '\u{2029}',
        ])
        .filter_map(|line| {
            let tail = line
                .trim_start_matches([' ', '\t'])
                .strip_prefix("component ")?;
            let bytes = tail.as_bytes();
            bytes
                .first()?
                .is_ascii_uppercase()
                .then(|| &tail[..word_end(bytes, 1)])
        })
        .collect()
}

fn word_start(text: &[u8], end: usize) -> usize {
    let mut from = end;
    while from > 0 && word(text[from - 1]) {
        from -= 1;
    }
    from
}

fn spaces(text: &[u8], mut from: usize) -> usize {
    while text.get(from) == Some(&b' ') {
        from += 1;
    }
    from
}

fn string_end(text: &[u8], start: usize) -> Option<usize> {
    let mut index = start + 1;
    while let Some(place) = words::next_quote(text, index) {
        if text[place] == b'"' {
            return Some(place + 1);
        }
        if place + 1 == text.len() {
            return None;
        }
        index = place + 2;
    }
    Some(text.len())
}

enum StringEnd {
    Found(usize),
    BadEscape,
    TrailingSlash,
}

fn string_end_utf8(text: &str, start: usize) -> StringEnd {
    let bytes = text.as_bytes();
    let mut index = start + 1;
    while let Some(place) = words::next_quote(bytes, index) {
        if bytes[place] == b'"' {
            return StringEnd::Found(place + 1);
        }
        let next_pos = place + 1;
        if next_pos == bytes.len() {
            return StringEnd::TrailingSlash;
        }
        let next = bytes[next_pos];
        if next.is_ascii() {
            if matches!(next, b'\n' | b'\r') {
                return StringEnd::BadEscape;
            }
            index = next_pos + 1;
        } else {
            let Some(ch) = text[next_pos..].chars().next() else {
                return StringEnd::TrailingSlash;
            };
            if matches!(ch, '\u{0085}' | '\u{2028}' | '\u{2029}') {
                return StringEnd::BadEscape;
            }
            index = next_pos + ch.len_utf8();
        }
    }
    StringEnd::Found(bytes.len())
}

fn literal(text: &str, from: usize, paren: usize) -> Option<Literal<'_>> {
    let bytes = text.as_bytes();
    let quote = spaces(bytes, paren + 1);
    if bytes.get(quote) != Some(&b'"') {
        return None;
    }
    let start = quote + 1;
    for (count, &byte) in bytes[start..].iter().take(49).enumerate() {
        match byte {
            b'"' if count > 0 => {
                return Some(Literal {
                    content: &text[start..start + count],
                    source: &text[from..start + count],
                });
            }
            b'"' | b'\\' => return None,
            _ => {}
        }
    }
    None
}

fn preceded_by(text: &[u8], index: usize, prefix: &[u8]) -> bool {
    index >= prefix.len() && &text[index - prefix.len()..index] == prefix
}

impl<'a> Matches<'a> {
    fn handler(&mut self) -> Option<Matched<'a>> {
        let bytes = self.text.as_bytes();
        if !bytes.starts_with(b"on ") || !bytes.get(3).is_some_and(|byte| start(*byte)) {
            return None;
        }
        self.offset = word_end(bytes, 4);
        self.handled = self.offset;
        Some(Matched::Handler(&self.text[..self.offset]))
    }

    fn modifier(&mut self, from: usize) -> Option<Matched<'a>> {
        let (text, bytes) = (self.text, self.text.as_bytes());
        if !bytes.get(from + 1).is_some_and(u8::is_ascii_lowercase) {
            return None;
        }
        let end = word_end(bytes, from + 2);
        self.offset = end;
        let paren = spaces(bytes, end);
        if bytes.get(paren) != Some(&b'(') {
            return None;
        }
        let name = &text[from..end];
        let argument = match name {
            ".transition" | ".contentTransition" | ".animation" | ".mask" | ".backdrop"
            | ".glass" => literal(text, from, paren),
            _ => None,
        };
        Some(Matched::Modifier(name, argument))
    }

    fn path(&mut self, first_end: usize) -> Option<Matched<'a>> {
        let (text, bytes) = (self.text, self.text.as_bytes());
        let from = self.name_start(first_end)?;
        let mut end = first_end;
        while bytes.get(end) == Some(&b'.') && bytes.get(end + 1).is_some_and(|byte| start(*byte)) {
            end = word_end(bytes, end + 2);
        }
        if end == first_end {
            return None;
        }
        self.offset = end;
        let is_used =
            bytes.get(spaces(bytes, end)) == Some(&b'(') || preceded_by(bytes, from, b"from ");
        is_used.then(|| Matched::Path(&text[from..end], &text[from..first_end]))
    }

    fn component(&self, sign: usize) -> Option<Matched<'a>> {
        let bytes = self.text.as_bytes();
        let gap = bytes[..sign]
            .iter()
            .rev()
            .take_while(|byte| **byte == b' ')
            .count();
        let end = sign - gap;
        let from = self.name_start(end)?;
        let is_component =
            bytes[from].is_ascii_uppercase() && !preceded_by(bytes, from, b"component ");
        is_component.then(|| Matched::Component(&self.text[from..end]))
    }

    fn name_start(&self, end: usize) -> Option<usize> {
        let bytes = self.text.as_bytes();
        let from = word_start(bytes, end);
        let is_name = from < end
            && from >= self.handled
            && start(bytes[from])
            && (from == 0 || bytes[from - 1] != b'.');
        is_name.then_some(from)
    }
}

impl<'a> Iterator for Matches<'a> {
    type Item = Matched<'a>;

    fn next(&mut self) -> Option<Self::Item> {
        let bytes = self.text.as_bytes();
        if self.offset == 0
            && let Some(handler) = self.handler()
        {
            return Some(handler);
        }
        while let Some(from) = words::next_sign(bytes, self.offset) {
            self.offset = from + 1;
            let found = match bytes[from] {
                b'"' => {
                    if !self.failed_string {
                        let end = if self.utf8 {
                            string_end_utf8(self.text, from)
                        } else {
                            string_end(bytes, from).map_or(StringEnd::TrailingSlash, StringEnd::Found)
                        };
                        match end {
                            StringEnd::Found(end) => self.offset = end,
                            StringEnd::BadEscape => {}
                            StringEnd::TrailingSlash => self.failed_string = true,
                        }
                    }
                    None
                }
                b'.' if from > 0 && word(bytes[from - 1]) => self.path(from),
                b'.' => self.modifier(from),
                _ => self.component(from),
            };
            if found.is_some() {
                return found;
            }
        }
        None
    }
}
