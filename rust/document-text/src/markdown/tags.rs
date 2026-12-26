use super::text::{Budget, is_space, starts_with};
use crate::{Refused, scan::find};

#[derive(Clone, Copy)]
pub(super) enum End {
    Comment,
    Instruction,
    Data,
    Declaration,
    Literal,
    Blank,
}

impl End {
    fn marks(self) -> &'static [&'static [u8]] {
        match self {
            Self::Comment => &[b"-->"],
            Self::Instruction => &[b"?>"],
            Self::Data => &[b"]]>"],
            Self::Declaration => &[b">"],
            Self::Literal => &[b"</script>", b"</pre>", b"</style>", b"</textarea>"],
            Self::Blank => &[],
        }
    }

    pub(super) fn is_in(self, rest: &[u8], budget: &mut Budget) -> Result<bool, Refused> {
        let marks = self.marks();
        if marks.is_empty() {
            return Ok(false);
        }
        budget.spend(rest.len())?;
        Ok((0..rest.len()).any(|index| {
            matches!(rest[index], b'<' | b'-' | b'>' | b'?' | b']')
                && marks.iter().any(|mark| {
                    let part = rest.get(index..index + mark.len());
                    part.is_some_and(|part| part.eq_ignore_ascii_case(mark))
                })
        }))
    }
}

fn is_literal(name: &[u8]) -> bool {
    matches!(name, b"script" | b"pre" | b"style" | b"textarea")
}

#[rustfmt::skip]
fn is_block(name: &[u8]) -> bool {
    matches!(
        name,
        b"address" | b"article" | b"aside" | b"base" | b"basefont" | b"blockquote" | b"body" | b"caption" | b"center"
        | b"col" | b"colgroup" | b"dd" | b"details" | b"dialog" | b"dir" | b"div" | b"dl" | b"dt" | b"fieldset"
        | b"figcaption" | b"figure" | b"footer" | b"form" | b"frame" | b"frameset" | b"h1" | b"h2" | b"h3" | b"h4"
        | b"h5" | b"h6" | b"head" | b"header" | b"hr" | b"html" | b"iframe" | b"legend" | b"li" | b"link" | b"main"
        | b"menu" | b"menuitem" | b"nav" | b"noframes" | b"ol" | b"optgroup" | b"option" | b"p" | b"param"
        | b"section" | b"source" | b"summary" | b"table" | b"tbody" | b"td" | b"tfoot" | b"th" | b"thead" | b"title"
        | b"tr" | b"track" | b"ul"
    )
}

pub(super) fn block(
    line: &[u8],
    start: usize,
    interrupts_paragraph: bool,
    budget: &mut Budget,
) -> Result<Option<End>, Refused> {
    const LONGEST_NAME: usize = 11;
    let rest = &line[start..];
    if rest.first() != Some(&b'<') {
        return Ok(None);
    }
    if rest.starts_with(b"<!--") {
        return Ok(Some(End::Comment));
    }
    if rest.starts_with(b"<?") {
        return Ok(Some(End::Instruction));
    }
    if rest.starts_with(b"<!") && starts_data(rest, 2) {
        return Ok(Some(End::Data));
    }
    if rest.starts_with(b"<!") && rest.get(2).is_some_and(u8::is_ascii_uppercase) {
        return Ok(Some(End::Declaration));
    }
    let closes = rest.get(1) == Some(&b'/');
    let name = &rest[1 + usize::from(closes)..];
    let length = name.iter().take(LONGEST_NAME).take_while(|byte| byte.is_ascii_alphanumeric()).count();
    let (name, after) = name.split_at(length);
    let name = name.to_ascii_lowercase();
    let ends = after.first().is_none_or(|&byte| is_space(byte) || byte == b'>');
    if !closes && ends && is_literal(&name) {
        return Ok(Some(End::Literal));
    }
    if (ends || after.starts_with(b"/>")) && is_block(&name) {
        return Ok(Some(End::Blank));
    }
    if interrupts_paragraph {
        return Ok(None);
    }
    let close = end(line, start, budget)?;
    let is_alone = close.is_some_and(|close| line[close..].iter().all(|&byte| is_space(byte)));
    Ok(is_alone.then_some(End::Blank))
}

pub(super) fn end(bytes: &[u8], start: usize, budget: &mut Budget) -> Result<Option<usize>, Refused> {
    let skip = |index: usize, accept: fn(u8) -> bool| find(bytes, index, |byte| !accept(byte)).unwrap_or(bytes.len());
    let is_name = |byte: u8| byte.is_ascii_alphanumeric() || matches!(byte, b'_' | b':' | b'.' | b'-');
    let mut index = start + 1;
    let closes = bytes.get(index) == Some(&b'/');
    index += usize::from(closes);
    if !bytes.get(index).is_some_and(u8::is_ascii_alphabetic) {
        return Ok(None);
    }
    let name = skip(index, |byte| byte.is_ascii_alphanumeric() || byte == b'-');
    index = skip(name, is_space);
    let mut is_spaced = index > name;
    while !closes
        && is_spaced
        && let Some(&first) = bytes.get(index)
        && (first.is_ascii_alphabetic() || first == b'_' || first == b':')
    {
        let named = skip(index, is_name);
        index = skip(named, is_space);
        is_spaced = index > named;
        if bytes.get(index) != Some(&b'=') {
            continue;
        }
        let value = skip(index + 1, is_space);
        let found = match bytes.get(value) {
            None => None,
            Some(&quote @ (b'"' | b'\'')) => find(bytes, value + 1, |byte| byte == quote).map(|end| end + 1),
            _ => Some(skip(value, |byte| !is_space(byte) && !b"\"'=<>`".contains(&byte))),
        };
        let valued = found.unwrap_or(bytes.len());
        if found.is_none() || valued == value {
            budget.spend(valued - start)?;
            return Ok(None);
        }
        index = skip(valued, is_space);
        is_spaced = index > valued;
    }
    budget.spend(index - start)?;
    if !closes && bytes.get(index) == Some(&b'/') {
        index += 1;
    }
    Ok((bytes.get(index) == Some(&b'>')).then_some(index + 1))
}

#[derive(Default)]
pub(super) struct Missing {
    question: bool,
    dashes: bool,
    brackets: bool,
    declaration: bool,
}

pub(super) fn markup(
    bytes: &[u8],
    start: usize,
    missing: &mut Missing,
    budget: &mut Budget,
) -> Result<Option<usize>, Refused> {
    let rest = &bytes[start..];
    let (mark, count, from, missing) = match rest.get(1) {
        Some(b'?') => (b'?', 1, 2, &mut missing.question),
        Some(b'!') if missing.dashes => return Ok(None),
        Some(b'!') if starts_with(rest, 2, b"--") => {
            if starts_with(rest, 4, b">") {
                return Ok(Some(start + 5));
            }
            if starts_with(rest, 4, b"->") {
                return Ok(Some(start + 6));
            }
            (b'-', 2, 4, &mut missing.dashes)
        }
        Some(b'!') if starts_data(rest, 2) => (b']', 2, 9, &mut missing.brackets),
        Some(b'!') => {
            let name = rest.iter().skip(2).take_while(|byte| byte.is_ascii_uppercase());
            let length = name.count();
            if length == 0 || !rest.get(2 + length).is_some_and(|&byte| is_space(byte)) {
                return Ok(None);
            }
            (0, 0, 3, &mut missing.declaration)
        }
        _ => return end(bytes, start, budget),
    };
    if *missing {
        return Ok(None);
    }
    let mut marks: usize = 0;
    let mut index = from;
    while index < rest.len() {
        let is_closing = rest[index] == b'>' && marks >= count;
        if is_closing && (marks - count).is_multiple_of(count + 1) {
            break;
        }
        marks = if rest[index] == mark { marks + 1 } else { 0 };
        index += 1;
    }
    budget.spend(index - from)?;
    *missing = index >= rest.len();
    Ok((!*missing).then_some(start + index + 1))
}

fn starts_data(rest: &[u8], index: usize) -> bool {
    let part = rest.get(index..index + 7);
    part.is_some_and(|part| part.eq_ignore_ascii_case(b"[CDATA["))
}
