use crate::memory::Error;
use crate::scan::{below, byte, equal, find, find_byte, find_word, is_digit, prefix, starts};
use std::borrow::Cow;

#[derive(Clone, Copy)]
pub struct Attribute<'a> {
    pub name: &'a [u8],
    pub value: &'a [u8],
    pub is_escaped: bool,
}

impl<'a> Attribute<'a> {
    pub fn decoded(&self) -> Cow<'a, [u8]> {
        if self.is_escaped { decoded(self.value, true) } else { Cow::Borrowed(self.value) }
    }
}

pub trait Visitor<'a> {
    fn start(&mut self, name: &'a [u8], attributes: &[Attribute<'a>]) -> Result<(), Error>;
    fn text(&mut self, text: &'a [u8], is_escaped: bool) -> Result<(), Error>;
    fn end(&mut self, name: &'a [u8]) -> Result<(), Error>;
}

const DEPTH: usize = 256;
const LONGEST_REFERENCE: usize = 63;
const MOST_COMPARED_NAMES: usize = 16;

pub fn read<'a>(text: &'a [u8], visitor: &mut impl Visitor<'a>) -> Result<(), Error> {
    let text = text.strip_prefix(b"\xEF\xBB\xBF").unwrap_or(text);
    Reader::new(text).read(visitor)
}

pub fn decoded(text: &[u8], is_escaped: bool) -> Cow<'_, [u8]> {
    let mark = if is_escaped { b'&' } else { b'\r' };
    if find(text, 0, |word| equal(word, b'\r') | equal(word, mark)).is_none() {
        return Cow::Borrowed(text);
    }
    let mut result = Vec::with_capacity(text.len());
    let mut index = 0;
    while let Some(&next) = text.get(index) {
        if next == b'\r' {
            result.push(b'\n');
            index += if byte(text, index + 1) == b'\n' { 2 } else { 1 };
        } else if is_escaped
            && next == b'&'
            && let Some(end) = find_byte(text, index, b';')
            && let Some(value) = reference(&text[index + 1..end])
        {
            result.extend_from_slice(value.encode_utf8(&mut [0; 4]).as_bytes());
            index = end + 1;
        } else {
            result.push(next);
            index += 1;
        }
    }
    Cow::Owned(result)
}

fn reference(name: &[u8]) -> Option<char> {
    if let Some(digits) = name.strip_prefix(b"#") {
        let (digits, radix) = match digits.strip_prefix(b"x") {
            Some(digits) => (digits, 16),
            None => (digits, 10),
        };
        if digits.is_empty() {
            return None;
        }
        let code = digits.iter().try_fold(0u32, |code, &digit| {
            let digit = char::from(digit).to_digit(radix)?;
            code.checked_mul(radix)?.checked_add(digit)
        })?;
        return char::from_u32(code).filter(|scalar| {
            matches!(scalar, '\t' | '\n' | '\r' | ' '..) && !matches!(scalar, '\u{FFFE}' | '\u{FFFF}')
        });
    }
    match name {
        b"amp" => Some('&'),
        b"lt" => Some('<'),
        b"gt" => Some('>'),
        b"quot" => Some('"'),
        b"apos" => Some('\''),
        _ => None,
    }
}

fn is_space(byte: u8) -> bool {
    matches!(byte, b' ' | b'\t' | b'\n' | b'\r')
}

const fn starts_name(byte: u8) -> bool {
    byte >= 128 || byte.is_ascii_alphabetic() || byte == b'_' || byte == b':'
}

const CONTINUES_NAME: [bool; 256] = {
    let mut result = [false; 256];
    let mut byte = 0;
    while byte < 256 {
        let next = byte as u8;
        result[byte] = starts_name(next) || is_digit(next) || next == b'-' || next == b'.';
        byte += 1;
    }
    result
};

fn continues_name(byte: u8) -> bool {
    CONTINUES_NAME[usize::from(byte)]
}

fn is_name(name: &[u8]) -> bool {
    name.first().is_some_and(|&byte| starts_name(byte)) && name.iter().all(|&byte| continues_name(byte))
}

fn check(passes: bool) -> Result<(), Error> {
    if passes { Ok(()) } else { Err(Error::Refused) }
}

fn check_plain(text: &[u8]) -> Result<(), Error> {
    let mut index = 0;
    while let Some(place) = find(text, index, |word| below(word, b' ')) {
        check(is_space(text[place]))?;
        index = place + 1;
    }
    Ok(())
}

struct Reader<'a> {
    text: &'a [u8],
    index: usize,
    open: Vec<&'a [u8]>,
    attributes: Vec<Attribute<'a>>,
    names: Vec<&'a [u8]>,
    has_root: bool,
    has_doctype: bool,
    knows_entities: bool,
}

impl<'a> Reader<'a> {
    fn new(text: &'a [u8]) -> Self {
        Self {
            text,
            index: 0,
            open: Vec::new(),
            attributes: Vec::new(),
            names: Vec::new(),
            has_root: false,
            has_doctype: false,
            knows_entities: false,
        }
    }

    fn read(&mut self, visitor: &mut impl Visitor<'a>) -> Result<(), Error> {
        while self.index < self.text.len() {
            if self.next() != b'<' {
                self.characters(visitor)?;
                continue;
            }
            self.index += 1;
            match self.next() {
                b'?' => self.instruction()?,
                b'!' => self.declaration(visitor)?,
                b'/' => {
                    self.index += 1;
                    let name = self.name();
                    self.space();
                    check(self.next() == b'>' && self.open.last() == Some(&name))?;
                    visitor.end(name)?;
                    self.open.pop();
                    self.index += 1;
                }
                _ => self.element(visitor)?,
            }
        }
        check(self.has_root && self.open.is_empty())
    }

    fn next(&self) -> u8 {
        byte(self.text, self.index)
    }

    fn starts(&self, word: &[u8]) -> bool {
        starts(self.text, self.index, word)
    }

    fn space(&mut self) -> bool {
        let start = self.index;
        while is_space(self.next()) {
            self.index += 1;
        }
        self.index > start
    }

    fn name(&mut self) -> &'a [u8] {
        let start = self.index;
        if starts_name(self.next()) {
            self.index += 1;
            while continues_name(self.next()) {
                self.index += 1;
            }
        }
        &self.text[start..self.index]
    }

    fn skip_past(&mut self, mark: &[u8]) -> Result<&'a [u8], Error> {
        let start = self.index;
        let end = find_word(self.text, start, mark).ok_or(Error::Refused)?;
        self.index = end + mark.len();
        Ok(&self.text[start..end])
    }

    fn quoted(&mut self) -> Result<&'a [u8], Error> {
        let quote = self.next();
        check(quote == b'"' || quote == b'\'')?;
        let start = self.index + 1;
        let end = find_byte(self.text, start, quote).ok_or(Error::Refused)?;
        self.index = end + 1;
        Ok(&self.text[start..end])
    }

    fn equals_sign(&mut self) -> Result<(), Error> {
        self.space();
        check(self.next() == b'=')?;
        self.index += 1;
        self.space();
        Ok(())
    }

    fn entity(&self, index: usize, stop: u8) -> Result<usize, Error> {
        let rest = prefix(&self.text[index + 1..], LONGEST_REFERENCE);
        let end = rest.iter().position(|&byte| byte == b';' || byte == stop);
        let end = end.ok_or(Error::Refused)?;
        let name = &rest[..end];
        check(rest[end] == b';')?;
        check(reference(name).is_some() || self.knows_entities && is_name(name))?;
        Ok(index + end + 2)
    }

    fn characters(&mut self, visitor: &mut impl Visitor<'a>) -> Result<(), Error> {
        let start = self.index;
        if self.open.is_empty() {
            self.space();
            return check(self.index == self.text.len() || self.next() == b'<');
        }
        loop {
            let place = find(self.text, self.index, |word| {
                equal(word, b'<') | equal(word, b'&') | equal(word, b']') | below(word, b' ')
            });
            self.index = place.unwrap_or(self.text.len());
            match self.next() {
                b'<' => break,
                b'&' => self.index = self.entity(self.index, b'<')?,
                b']' => {
                    check(!self.starts(b"]]>"))?;
                    self.index += 1;
                }
                _ if place.is_none() => break,
                next => {
                    check(is_space(next))?;
                    self.index += 1;
                }
            }
        }
        visitor.text(&self.text[start..self.index], true)
    }

    fn attribute(&mut self) -> Result<Attribute<'a>, Error> {
        let name = self.name();
        check(!name.is_empty())?;
        self.equals_sign()?;
        let quote = self.next();
        check(quote == b'"' || quote == b'\'')?;
        let start = self.index + 1;
        let mut is_escaped = false;
        self.index = start;
        loop {
            let place = find(self.text, self.index, |word| {
                equal(word, quote) | equal(word, b'<') | equal(word, b'&') | below(word, b' ')
            });
            self.index = place.ok_or(Error::Refused)?;
            let next = self.next();
            if next == quote {
                self.index += 1;
                return Ok(Attribute { name, value: &self.text[start..self.index - 1], is_escaped });
            }
            if next == b'&' {
                is_escaped = true;
                self.index = self.entity(self.index, quote)?;
            } else {
                check(is_space(next))?;
                self.index += 1;
            }
        }
    }

    fn element(&mut self, visitor: &mut impl Visitor<'a>) -> Result<(), Error> {
        let name = self.name();
        check(!name.is_empty() && !(self.has_root && self.open.is_empty()))?;
        check(self.open.len() <= DEPTH)?;
        self.has_root = true;
        self.attributes.clear();
        loop {
            let has_space = self.space();
            let next = self.next();
            if next == b'>' || next == b'/' {
                let closes = next == b'/';
                self.index += usize::from(closes);
                check(self.next() == b'>' && !self.repeats_a_name())?;
                self.index += 1;
                visitor.start(name, &self.attributes)?;
                if closes {
                    return visitor.end(name);
                }
                self.open.push(name);
                return Ok(());
            }
            check(has_space)?;
            let attribute = self.attribute()?;
            self.attributes.push(attribute);
        }
    }

    fn repeats_a_name(&mut self) -> bool {
        if self.attributes.len() <= MOST_COMPARED_NAMES {
            return (1..self.attributes.len()).any(|index| {
                let (known, rest) = self.attributes.split_at(index);
                known.iter().any(|attribute| attribute.name == rest[0].name)
            });
        }
        self.names.clear();
        self.names.extend(self.attributes.iter().map(|attribute| attribute.name));
        self.names.sort_unstable();
        self.names.windows(2).any(|pair| pair[0] == pair[1])
    }

    fn instruction(&mut self) -> Result<(), Error> {
        let is_first = self.index == 1;
        self.index += 1;
        let target = self.name();
        check(!target.is_empty() && (is_space(self.next()) || self.starts(b"?>")))?;
        let content = self.skip_past(b"?>")?;
        check_plain(content)?;
        if target.eq_ignore_ascii_case(b"xml") {
            check(is_first && target == b"xml")?;
            Reader::new(content).xml_declaration()?;
        }
        Ok(())
    }

    fn xml_declaration(&mut self) -> Result<(), Error> {
        const NAMES: [&[u8]; 3] = [b"version", b"encoding", b"standalone"];
        let mut values = [None; 3];
        let mut next = 0;
        loop {
            let has_space = self.space();
            if self.index == self.text.len() {
                break;
            }
            let name = self.name();
            check(has_space)?;
            self.equals_sign()?;
            let value = self.quoted()?;
            let place = NAMES[next..].iter().position(|&known| known == name);
            next += place.ok_or(Error::Refused)?;
            values[next] = Some(value);
            next += 1;
        }
        let [version, encoding, standalone] = values;
        let version = version.and_then(|version| version.strip_prefix(b"1."));
        check(version.is_some_and(|part| !part.is_empty() && part.iter().all(u8::is_ascii_digit)))?;
        check(matches!(standalone, None | Some(b"yes" | b"no")))?;
        check(encoding.is_none_or(|encoding| {
            encoding.first().is_some_and(u8::is_ascii_alphabetic)
                && encoding.iter().all(|&byte| byte.is_ascii() && byte != b':' && continues_name(byte))
        }))
    }

    fn declaration(&mut self, visitor: &mut impl Visitor<'a>) -> Result<(), Error> {
        if self.starts(b"!--") {
            self.index += 3;
            let comment = self.skip_past(b"--")?;
            check(self.next() == b'>')?;
            self.index += 1;
            return check_plain(comment);
        }
        if self.starts(b"![CDATA[") {
            self.index += 8;
            check(!self.open.is_empty())?;
            let text = self.skip_past(b"]]>")?;
            check_plain(text)?;
            return visitor.text(text, false);
        }
        check(self.starts(b"!DOCTYPE") && !self.has_root && !self.has_doctype)?;
        self.has_doctype = true;
        self.index += 8;
        check(self.space() && !self.name().is_empty())?;
        if self.space() {
            let literals = if self.starts(b"SYSTEM") {
                1
            } else if self.starts(b"PUBLIC") {
                2
            } else {
                0
            };
            if literals > 0 {
                self.knows_entities = true;
                self.index += 6;
                for _ in 0..literals {
                    check(self.space())?;
                    self.quoted()?;
                }
                self.space();
            }
        }
        if self.next() == b'[' {
            self.knows_entities = true;
            self.index += 1;
            loop {
                match self.text.get(self.index) {
                    None => return Err(Error::Refused),
                    Some(b']') => break,
                    Some(b'"' | b'\'') => {
                        self.quoted()?;
                    }
                    Some(_) => self.index += 1,
                }
            }
            self.index += 1;
            self.space();
        }
        check(self.next() == b'>')?;
        self.index += 1;
        Ok(())
    }
}
