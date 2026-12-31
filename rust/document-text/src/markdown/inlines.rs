use std::{collections::HashMap, ops::Range};

use super::{
    autolinks,
    delimiters::{Delimiters, Wrap},
    links::{self, LONGEST_LABEL, References},
    output::{Output, Place},
    style,
    tags::{self, Missing},
    text::{
        Budget, after_letter, escaped, is_blank, is_space, letter_at, letter_before, push_decoded, push_reference,
        reference, run_end, starts_with, trimmed,
    },
};
use crate::{Refused, scan::find};

const MOST_CODE_MARKS: usize = 80;
const IS_WRAPPED: u16 = 1 << 15;
const PICTURE: &[u8] = "\u{fffc}".as_bytes();

static IS_SPECIAL: [bool; 256] = {
    let mut special = [false; 256];
    let marks = b"\n`\\&<*_~[]!^w:";
    let mut index = 0;
    while index < marks.len() {
        special[marks[index] as usize] = true;
        index += 1;
    }
    special
};

#[derive(Default)]
struct Token {
    start: usize,
    end: usize,
    style: u16,
    starts: u16,
    ends: u16,
    is_text: bool,
    target: Option<usize>,
}

struct Target {
    end: usize,
    destination: Range<usize>,
    title: Range<usize>,
    is_image: bool,
}

#[derive(Clone, Copy, Eq, PartialEq)]
enum BracketKind {
    Link,
    Image,
    Attribute,
}

struct Bracket {
    kind: BracketKind,
    token: usize,
    delimiters: usize,
    label: usize,
    blocks_links: bool,
    has_inner: bool,
}

#[derive(Default)]
pub(super) struct Inlines {
    output: Vec<u8>,
    tokens: Vec<Token>,
    delimiters: Delimiters,
    brackets: Vec<Bracket>,
    targets: Vec<Target>,
    strings: Vec<u8>,
    is_after_link: bool,
    code_marks: Vec<usize>,
    has_all_code_marks: bool,
    parentheses: Option<HashMap<usize, usize>>,
    missing: Missing,
}

impl Inlines {
    pub(super) fn read(
        &mut self,
        content: &[u8],
        references: &mut References,
        budget: &mut Budget,
    ) -> Result<(), Refused> {
        self.output.clear();
        self.tokens.clear();
        self.delimiters.clear();
        self.brackets.clear();
        self.targets.clear();
        self.strings.clear();
        self.is_after_link = false;
        self.code_marks.clear();
        self.has_all_code_marks = false;
        self.parentheses = None;
        self.missing = Missing::default();

        let bytes = &content[..trimmed(content, 0..content.len()).end];
        budget.spend(bytes.len())?;
        let mut index = 0;
        while index < bytes.len() {
            let plain = plain_end(bytes, index);
            if plain == index {
                index = match self.special(bytes, index, references, budget)? {
                    Some(next) => next,
                    None => {
                        self.add_text(&bytes[index..=index]);
                        index + 1
                    }
                };
                continue;
            }
            let mut text = &bytes[index..plain];
            if bytes.get(plain) == Some(&b'\n') {
                let kept = text.iter().rposition(|&byte| !is_space(byte));
                text = &text[..kept.map_or(0, |last| last + 1)];
            }
            if !text.is_empty() {
                self.add_text(text);
            }
            index = plain;
        }
        self.resolve(0, budget)
    }

    fn special(
        &mut self,
        bytes: &[u8],
        index: usize,
        references: &mut References,
        budget: &mut Budget,
    ) -> Result<Option<usize>, Refused> {
        let next = bytes.get(index + 1);
        let blocks_links = self.brackets.last().is_some_and(|bracket| bracket.blocks_links);
        Ok(match bytes[index] {
            b'\n' => Some(self.line_break(bytes, index)),
            b'`' => Some(self.code(bytes, index)),
            b'\\' if next == Some(&b'\n') => {
                self.add_token(b"\n", style::HARD_BREAK);
                Some(index + 2)
            }
            b'\\' => escaped(bytes, index).map(|escaped| {
                self.add_text(&[escaped]);
                index + 2
            }),
            b'&' => reference(bytes, index).map(|(decoded, end)| {
                self.start_text();
                push_reference(&mut self.output, decoded);
                self.end_token();
                end
            }),
            b'<' => return self.angle(bytes, index, budget),
            b'*' | b'_' | b'~' => Some(self.delimiter(bytes, index)),
            b'[' => Some(self.open(BracketKind::Link, bytes, index)),
            b'!' if next == Some(&b'[') && bytes.get(index + 2) != Some(&b'^') => {
                Some(self.open(BracketKind::Image, bytes, index))
            }
            b'^' if next == Some(&b'[') => Some(self.open(BracketKind::Attribute, bytes, index)),
            b']' => return self.close(bytes, index, references, budget),
            b'w' if !blocks_links => autolinks::web(bytes, index, budget)?.inspect(|&end| {
                self.add_link(&bytes[index..end], b"http://");
            }),
            b':' if !blocks_links => autolinks::address(bytes, index, budget)?.map(|Range { start, end }| {
                self.output.truncate(self.output.len() - (index - start));
                self.end_token();
                self.add_link(&bytes[start..end], b"");
                end
            }),
            _ => None,
        })
    }

    fn start_text(&mut self) {
        if !self.tokens.last().is_some_and(|token| token.is_text) {
            self.tokens.push(Token { start: self.output.len(), is_text: true, ..Token::default() });
        }
    }

    fn end_token(&mut self) {
        if let Some(token) = self.tokens.last_mut() {
            token.end = self.output.len();
        }
    }

    fn add_text(&mut self, text: &[u8]) {
        self.start_text();
        self.output.extend_from_slice(text);
        self.end_token();
    }

    fn add_token(&mut self, text: &[u8], style: u16) {
        self.tokens.push(Token { start: self.output.len(), style, ..Token::default() });
        self.output.extend_from_slice(text);
        self.end_token();
    }

    fn add_link(&mut self, text: &[u8], scheme: &[u8]) {
        let start = self.strings.len();
        self.strings.extend_from_slice(scheme);
        self.strings.extend_from_slice(text);
        self.add_token(text, 0);
        let end = self.tokens.len();
        self.aim(end - 1, Target { end, destination: start..self.strings.len(), title: 0..0, is_image: false });
    }

    fn aim(&mut self, token: usize, target: Target) {
        self.tokens[token].target = Some(self.targets.len());
        self.targets.push(target);
    }

    fn line_break(&mut self, bytes: &[u8], index: usize) -> usize {
        match bytes[..index].ends_with(b"  ") {
            true => self.add_token(b"\n", style::HARD_BREAK),
            false => self.add_token(b" ", style::SOFT_BREAK),
        }
        find(bytes, index + 1, |byte| !is_blank(byte)).unwrap_or(bytes.len())
    }

    fn code(&mut self, bytes: &[u8], index: usize) -> usize {
        let start = run_end(bytes, index, b'`');
        let Some(close) = self.closing_code(bytes, start - index, start) else {
            self.add_text(&bytes[index..start]);
            return start;
        };
        let is_padding = |byte: u8| byte == b' ' || byte == b'\n';
        let text = match &bytes[start..close] {
            [first, inner @ .., last]
                if is_padding(*first) && is_padding(*last) && !inner.iter().all(|&byte| is_padding(byte)) =>
            {
                inner
            }
            text => text,
        };
        self.add_token(text, style::CODE);
        let written = self.output.len() - text.len();
        for byte in &mut self.output[written..] {
            if *byte == b'\n' {
                *byte = b' ';
            }
        }
        close + start - index
    }

    fn closing_code(&mut self, bytes: &[u8], length: usize, start: usize) -> Option<usize> {
        if length > MOST_CODE_MARKS {
            return None;
        }
        self.code_marks.resize(MOST_CODE_MARKS + 1, 0);
        if self.has_all_code_marks && self.code_marks[length] <= start {
            return None;
        }
        let mut end = start;
        while let Some(mark) = find(bytes, end, |byte| byte == b'`') {
            end = run_end(bytes, mark, b'`');
            if let Some(last) = self.code_marks.get_mut(end - mark) {
                *last = mark;
            }
            if end - mark == length {
                return Some(mark);
            }
        }
        self.has_all_code_marks = true;
        None
    }

    fn angle(&mut self, bytes: &[u8], index: usize, budget: &mut Budget) -> Result<Option<usize>, Refused> {
        if let Some((range, is_mail)) = autolinks::bracketed(bytes, index) {
            let end = range.end + 1;
            let mut text = Vec::new();
            push_decoded(&mut text, bytes, range);
            self.add_link(&text, if is_mail { b"mailto:" } else { b"" });
            return Ok(Some(end));
        }
        let end = tags::markup(bytes, index, &mut self.missing, budget)?;
        if let Some(end) = end {
            self.add_token(&bytes[index..end], style::HTML);
        }
        Ok(end)
    }

    fn delimiter(&mut self, bytes: &[u8], index: usize) -> usize {
        let mark = bytes[index];
        let end = run_end(bytes, index, mark);
        if mark == b'~' && end - index > 2 {
            self.add_text(&bytes[index..end]);
            return end;
        }
        self.add_token(&bytes[index..end], 0);
        let before = bytes[..index].iter().rposition(|&byte| byte != b'~');
        let sides =
            [letter_before(bytes, before.map_or(0, |last| last + 1)), letter_at(bytes, run_end(bytes, end, b'~'))];
        self.delimiters.add(mark, end - index, sides, self.tokens.len() - 1);
        end
    }

    fn open(&mut self, kind: BracketKind, bytes: &[u8], index: usize) -> usize {
        let label = index + if kind == BracketKind::Link { 1 } else { 2 };
        self.add_token(&bytes[index..label], 0);
        self.is_after_link &= kind == BracketKind::Image;
        let mut blocks_links = kind != BracketKind::Attribute;
        if let Some(outer) = self.brackets.last_mut() {
            outer.has_inner = true;
            blocks_links |= outer.blocks_links;
        }
        self.brackets.push(Bracket {
            kind,
            token: self.tokens.len() - 1,
            delimiters: self.delimiters.count(),
            label,
            blocks_links,
            has_inner: false,
        });
        label
    }

    fn close(
        &mut self,
        bytes: &[u8],
        index: usize,
        references: &mut References,
        budget: &mut Budget,
    ) -> Result<Option<usize>, Refused> {
        let Some(bracket) = self.brackets.pop() else {
            return Ok(None);
        };
        if bracket.kind == BracketKind::Link && self.is_after_link {
            return Ok(None);
        }
        if bracket.kind == BracketKind::Attribute {
            return self.close_attribute(&bracket, bytes, index, references, budget);
        }
        let target = self.target(&bracket, bytes, index, references, budget)?;
        let Some((links::Target { destination, title }, end)) = target else {
            return Ok(None);
        };
        self.close_token(&bracket, budget)?;
        self.aim(
            bracket.token,
            Target { end: self.tokens.len(), destination, title, is_image: bracket.kind == BracketKind::Image },
        );
        self.is_after_link |= bracket.kind == BracketKind::Link;
        Ok(Some(end))
    }

    fn close_token(&mut self, bracket: &Bracket, budget: &mut Budget) -> Result<(), Refused> {
        self.tokens[bracket.token].end = self.tokens[bracket.token].start;
        self.resolve(bracket.delimiters, budget)?;
        self.add_token(b"", 0);
        Ok(())
    }

    fn close_attribute(
        &mut self,
        bracket: &Bracket,
        bytes: &[u8],
        index: usize,
        references: &References,
        budget: &mut Budget,
    ) -> Result<Option<usize>, Refused> {
        let end = if let Some(label) = links::label(bytes, index + 1) {
            budget.spend(label.len())?;
            let end = label.end + 1;
            if !references.has_attribute(&bytes[label]) {
                self.add_text(b"]");
                return Ok(Some(end));
            }
            end
        } else {
            if bytes.get(index + 1) != Some(&b'(') {
                return Ok(None);
            }
            let Some(close) = self.closing_parenthesis(bytes, index + 1) else {
                return Ok(None);
            };
            let end = links::label(bytes, close + 1).map_or(close, |label| label.end) + 1;
            budget.spend(end - close)?;
            end
        };
        self.close_token(bracket, budget)?;
        self.wrap(&Wrap { opener: bracket.token, closer: self.tokens.len() - 1, style: 0, length: 0 });
        Ok(Some(end))
    }

    fn target(
        &mut self,
        bracket: &Bracket,
        bytes: &[u8],
        close: usize,
        references: &mut References,
        budget: &mut Budget,
    ) -> Result<Option<(links::Target, usize)>, Refused> {
        if let Some(found) = links::inline(bytes, close + 1, &mut self.strings, budget) {
            return Ok(Some(found));
        }
        let mut label = bracket.label..close;
        let mut end = close + 1;
        if let Some(full) = links::label(bytes, close + 1) {
            end = full.end + 1;
            if !bytes[full.clone()].iter().all(|&byte| is_space(byte)) {
                label = full;
            }
        }
        if label.start <= close && bracket.has_inner || label.len() > LONGEST_LABEL {
            return Ok(None);
        }
        budget.spend(label.len())?;
        let Some((destination, title)) = references.target(&bytes[label]) else {
            return Ok(None);
        };
        let start = self.strings.len();
        self.strings.extend_from_slice(destination);
        let middle = self.strings.len();
        self.strings.extend_from_slice(title);
        let target = links::Target { destination: start..middle, title: middle..self.strings.len() };
        Ok(Some((target, end)))
    }

    fn closing_parenthesis(&mut self, bytes: &[u8], open: usize) -> Option<usize> {
        let parentheses = self.parentheses.get_or_insert_with(|| {
            let mut pairs = HashMap::new();
            let mut opened = Vec::new();
            let mut index = 0;
            while index < bytes.len() {
                match bytes[index] {
                    b'(' => opened.push(index),
                    b')' => pairs.extend(opened.pop().map(|open| (open, index))),
                    _ => {}
                }
                index = after_letter(bytes, index);
            }
            pairs
        });
        parentheses.get(&open).copied()
    }

    fn resolve(&mut self, bottom: usize, budget: &mut Budget) -> Result<(), Refused> {
        let mut delimiters = std::mem::take(&mut self.delimiters);
        let result = delimiters.resolve(bottom, budget, |wrap| self.wrap(&wrap));
        self.delimiters = delimiters;
        result
    }

    fn wrap(&mut self, wrap: &Wrap) {
        self.tokens[wrap.opener].end -= wrap.length;
        self.tokens[wrap.closer].start += wrap.length;
        self.tokens[wrap.opener + 1].starts |= wrap.style | IS_WRAPPED;
        self.tokens[wrap.closer].ends |= wrap.style | IS_WRAPPED;
    }

    pub(super) fn write(&self, output: &mut Output) -> Result<(), Refused> {
        let has_at = self.output.contains(&b'@');
        let mut plain: Vec<u8> = Vec::new();
        let mut plain_style = 0;
        let mut wrapped = 0;
        let mut index = 0;
        while let Some(token) = self.tokens.get(index) {
            let target = token.target.map(|target| &self.targets[target]);
            let end = target.map_or(index + 1, |target| target.end);
            if (token.starts | token.ends) & IS_WRAPPED != 0 {
                wrapped = wrapped & !token.ends | token.starts & !IS_WRAPPED;
                write_plain(&mut plain, plain_style, output)?;
            }
            let style = token.style | wrapped;
            let is_plain = target.is_none() && token.style == 0;
            if is_plain && has_at {
                plain_style = style;
                plain.extend_from_slice(&self.output[token.start..token.end]);
                index = end;
                continue;
            }
            let Some(target) = target else {
                let text = &self.output[token.start..token.end];
                if !text.is_empty() {
                    write_plain(&mut plain, plain_style, output)?;
                    output.add(text, style, None)?;
                }
                index = end;
                continue;
            };
            let place = Place {
                destination: &self.strings[target.destination.clone()],
                title: &self.strings[target.title.clone()],
                is_image: target.is_image,
            };
            let parts = self.tokens[index..end]
                .iter()
                .filter(|token| end == index + 1 || token.style & (style::SOFT_BREAK | style::HARD_BREAK) == 0);
            let text: Vec<u8> = parts.flat_map(|token| &self.output[token.start..token.end]).copied().collect();
            let text = match text.is_empty() && target.is_image {
                true => PICTURE,
                false => &text,
            };
            if !text.is_empty() {
                write_plain(&mut plain, plain_style, output)?;
                output.add(text, style, Some(&place))?;
            }
            index = end;
        }
        write_plain(&mut plain, plain_style, output)
    }
}

fn plain_end(bytes: &[u8], start: usize) -> usize {
    let mut end = start;
    while let Some(&byte) = bytes.get(end) {
        let is_plain = !IS_SPECIAL[usize::from(byte)]
            || match byte {
                b'w' => !starts_with(bytes, end, b"www."),
                b':' => !starts_with(bytes, end, b"://"),
                b'!' | b'^' => bytes.get(end + 1) != Some(&b'['),
                _ => false,
            };
        if !is_plain {
            break;
        }
        end += 1;
    }
    end
}

fn write_plain(text: &mut Vec<u8>, style: u16, output: &mut Output) -> Result<(), Refused> {
    let mut start = 0;
    while let Some(mail) = autolinks::mail(text, start) {
        output.add(&text[start..mail.range.start], style, None)?;
        let address = &text[mail.range.clone()];
        let scheme: &[u8] = if mail.has_scheme { b"" } else { b"mailto:" };
        let place = Place { destination: &[scheme, address].concat(), title: b"", is_image: false };
        output.add(address, style, Some(&place))?;
        start = mail.range.end;
    }
    output.add(&text[start..], style, None)?;
    text.clear();
    Ok(())
}
