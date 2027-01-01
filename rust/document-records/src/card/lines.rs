use crate::card::property::{Property, QUOTED_PRINTABLE};
use crate::signs::{Skip, find, trimmed, upper};
use std::borrow::Cow;
use telegram_characters::{extends_the_last, joins_the_next};

const BLOCK: usize = 32;
const UNREAD: [&str; 5] = ["PHOTO", "LOGO", "SOUND", "KEY", "NOTE"];

#[derive(Default)]
struct Line<'a> {
    first: &'a str,
    more: Vec<&'a str>,
}

impl<'a> Line<'a> {
    fn push(&mut self, part: &'a str) {
        if self.first.is_empty() {
            self.first = part;
        } else if !part.is_empty() {
            self.more.push(part);
        }
    }

    fn parts(&self) -> impl DoubleEndedIterator<Item = &'a str> {
        [self.first].into_iter().chain(self.more.iter().copied())
    }

    fn ends_with_a_mark(&self) -> bool {
        let mut signs = self.parts().rev().flat_map(|part| part.chars().rev());
        signs.next() == Some('=') && !signs.next().is_some_and(joins_the_next)
    }

    fn remove_the_last(&mut self) {
        let last = self.more.last_mut().unwrap_or(&mut self.first);
        *last = &last[..last.len() - 1];
        self.more.pop_if(|part| part.is_empty());
    }

    fn is_unread(&self) -> bool {
        let property = Property::read(self.first).filter(|property| !property.value.is_empty());
        property.is_some_and(|property| UNREAD.contains(&&*property.name))
    }

    fn text(&self) -> Cow<'a, str> {
        if self.more.is_empty() {
            return self.first.into();
        }
        let mut text = String::with_capacity(self.parts().map(str::len).sum());
        text.extend(self.parts());
        text.into()
    }
}

pub(crate) struct Lines<'a> {
    rest: &'a str,
}

impl<'a> Lines<'a> {
    pub(crate) fn new(text: &'a str) -> Self {
        Self { rest: text }
    }

    fn line(&mut self) -> Line<'a> {
        let mut line = Line::default();
        let mut has_value = false;
        let mut is_quoted = None;
        while !self.rest.is_empty() {
            let (part, rest) = self.rest.split_at(position(self.rest, *b"\n\r").unwrap_or(self.rest.len()));
            line.push(part);
            has_value = has_value || part.contains(':');
            self.rest = rest.strip_prefix("\r\n").unwrap_or(rest.get(1..).unwrap_or_default());
            let folded = self.rest.strip_prefix([' ', '\t']);
            let may_go_on =
                !rest.is_empty() && has_value && line.ends_with_a_mark() && !folded.is_some_and(starts_with_a_code);
            if may_go_on && *is_quoted.get_or_insert_with(|| is_quoted_printable(&line)) {
                line.remove_the_last();
            } else if let Some(rest) = folded {
                self.rest = rest;
            } else {
                break;
            }
        }
        line
    }
}

impl<'a> Iterator for Lines<'a> {
    type Item = Cow<'a, str>;

    fn next(&mut self) -> Option<Cow<'a, str>> {
        if self.rest.is_empty() {
            return None;
        }
        let line = self.line();
        Some(if !line.more.is_empty() && line.is_unread() { line.first.into() } else { line.text() })
    }
}

fn starts_with_a_code(text: &str) -> bool {
    text.as_bytes().first_chunk::<2>().is_some_and(|digits| digits.iter().all(u8::is_ascii_hexdigit))
}

fn position<const COUNT: usize>(text: &str, signs: [u8; COUNT]) -> Option<usize> {
    let is_a_sign = |byte: u8| signs.iter().fold(0, |found, &sign| found | u8::from(byte == sign));
    let has_a_sign = |block: &[u8; BLOCK]| block.iter().fold(0, |found, &byte| found | is_a_sign(byte)) != 0;
    let (blocks, _) = text.as_bytes().as_chunks();
    let start = blocks.iter().position(has_a_sign).unwrap_or(blocks.len()) * BLOCK;
    text.as_bytes()[start..].iter().position(|byte| signs.contains(byte)).map(|end| start + end)
}

fn is_quoted_printable(line: &Line) -> bool {
    if line.parts().all(|part| position(part, *b"-").is_none()) {
        return false;
    }
    let line = line.text();
    let line = find(&line, b':', 0, Skip::Quoted).map_or(&*line, |colon| &line[..colon.start]);
    let (start, end) = QUOTED_PRINTABLE.split_at(QUOTED_PRINTABLE.find('-').unwrap_or(0));
    line.match_indices('-').any(|(dash, _)| {
        let (before, after) = (&line.as_bytes()[..dash], &line.as_bytes()[dash..]);
        let is_a_name = before.last_chunk().is_some_and(|part: &[u8; 6]| part.eq_ignore_ascii_case(start.as_bytes()))
            && after.get(..end.len()).is_some_and(|part| part.eq_ignore_ascii_case(end.as_bytes()));
        is_a_name && !line[dash + end.len()..].starts_with(extends_the_last)
    })
}

pub(crate) fn is_blank(line: &str) -> bool {
    trimmed(line).is_empty()
}

pub(crate) fn is_boundary(line: &str, name: &str) -> bool {
    let line = line.trim_end_matches([' ', '\t']);
    (name.len()..=2 * name.len()).contains(&line.len()) && line.ends_with(['d', 'D']) && upper(line) == name
}
