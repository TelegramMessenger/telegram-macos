use std::ops::Range;

use super::text::{Budget, is_space, letter_at};
use crate::{Refused, letters::is_punctuation, scan::find};

const TRUSTED_DOTS: usize = 10;

pub(super) fn bracketed(bytes: &[u8], open: usize) -> Option<(Range<usize>, bool)> {
    const LONGEST_LABEL: usize = 63;
    let start = open + 1;
    let is_name = |byte: u8| byte.is_ascii_alphanumeric() || b".!#$%&'*+/=?^_`{|}~-".contains(&byte);
    let mut index = find(bytes, start, |byte| !is_name(byte))?;
    let name = &bytes[start..index];
    let is_scheme = |byte: &u8| byte.is_ascii_alphanumeric() || b"+-.".contains(byte);
    if bytes[index] == b':'
        && name.first().is_some_and(u8::is_ascii_alphabetic)
        && (2..=32).contains(&name.len())
        && name.iter().all(is_scheme)
    {
        let end = find(bytes, index, |byte| byte <= b' ' || byte == b'<' || byte == b'>')?;
        return (bytes[end] == b'>').then_some((start..end, false));
    }
    if name.is_empty() || bytes[index] != b'@' {
        return None;
    }
    loop {
        let label = index + 1;
        index = find(bytes, label, |byte| !byte.is_ascii_alphanumeric() && byte != b'-')?;
        let is_label = (1..=LONGEST_LABEL).contains(&(index - label));
        if !is_label || bytes[label] == b'-' || bytes[index - 1] == b'-' {
            return None;
        }
        if bytes[index] != b'.' {
            return (bytes[index] == b'>').then_some((start..index, true));
        }
    }
}

pub(super) fn web(bytes: &[u8], start: usize, budget: &mut Budget) -> Result<Option<usize>, Refused> {
    let follows_text =
        start > 0 && !is_space(bytes[start - 1]) && !matches!(bytes[start - 1], b'*' | b'_' | b'~' | b'(');
    if follows_text || !bytes[start..].starts_with(b"www.") {
        return Ok(None);
    }
    match dots(bytes, start) {
        Some(1..) => end(bytes, start, start, budget),
        _ => Ok(None),
    }
}

pub(super) fn address(bytes: &[u8], colon: usize, budget: &mut Budget) -> Result<Option<Range<usize>>, Refused> {
    if !bytes[colon..].starts_with(b"://") {
        return Ok(None);
    }
    let before = bytes[..colon].iter().rev().take(6);
    let length = before.take_while(|byte| byte.is_ascii_alphabetic()).count();
    let start = colon - length;
    let scheme = &bytes[start..colon];
    let is_known = [&b"http"[..], b"https", b"ftp"].iter().any(|known| scheme.eq_ignore_ascii_case(known));
    let host = colon + 3;
    if !is_known || host >= bytes.len() || !is_host(letter_at(bytes, host)) {
        return Ok(None);
    }
    if dots(bytes, host).is_none() {
        return Ok(None);
    }
    Ok(end(bytes, host, start, budget)?.map(|end| start..end))
}

fn is_host(letter: char) -> bool {
    !crate::letters::is_space(letter) && !is_punctuation(letter)
}

fn end(bytes: &[u8], host: usize, start: usize, budget: &mut Budget) -> Result<Option<usize>, Refused> {
    let end = find(bytes, host, |byte| is_space(byte) || byte == b'<').unwrap_or(bytes.len());
    budget.spend(end - start)?;
    let end = trimmed(bytes, start..end);
    Ok((end > start).then_some(end))
}

fn dots(bytes: &[u8], host: usize) -> Option<usize> {
    let mut dots = 0;
    let mut has_underscore = false;
    let mut had_underscore = false;
    let mut index = host + 1;
    while index + 1 < bytes.len() && dots <= TRUSTED_DOTS {
        if bytes[index] == b'\\' && index + 2 < bytes.len() {
            index += 1;
        }
        match bytes[index] {
            b'_' => has_underscore = true,
            b'.' => {
                had_underscore = has_underscore;
                has_underscore = false;
                dots += 1;
            }
            b'-' => {}
            byte if byte.is_ascii() && is_host(byte.into()) => {}
            _ => break,
        }
        index += 1;
    }
    (dots > TRUSTED_DOTS || !had_underscore && !has_underscore).then_some(dots)
}

fn trimmed(bytes: &[u8], range: Range<usize>) -> usize {
    let count = |mark: u8| bytes[range.clone()].iter().filter(|&&byte| byte == mark).count();
    let mut unopened = count(b')') as isize - count(b'(') as isize;
    let mut end = range.end;
    while end > range.start {
        match bytes[end - 1] {
            b')' if unopened <= 0 => return end,
            b')' => unopened -= 1,
            b';' => {
                let name = bytes[range.start..end - 1].iter().rev();
                let length = name.take_while(|byte| byte.is_ascii_alphabetic()).count();
                let name = end - 1 - length;
                if length > 0 && name > range.start && bytes[name - 1] == b'&' {
                    end = name;
                }
            }
            byte if !b"?!.,:*_~'\"".contains(&byte) => return end,
            _ => {}
        }
        end -= 1;
    }
    end
}

pub(super) struct Mail {
    pub(super) range: Range<usize>,
    pub(super) has_scheme: bool,
}

pub(super) fn mail(text: &[u8], start: usize) -> Option<Mail> {
    let mut searched = start;
    let mut has_scheme = false;
    let mut has_path = false;
    let mut has_dot = false;
    loop {
        let at = find(text, searched, |byte| byte == b'@')?;
        searched = at + 1;
        let mut name = at;
        while name > start {
            let before = text[name - 1];
            if before == b':'
                && let Some(scheme) = scheme(&text[start..name], text[..start].last())
            {
                has_scheme = true;
                has_path |= scheme == b"xmpp:";
            } else if !before.is_ascii_alphanumeric() && !b".+-_".contains(&before) {
                break;
            }
            name -= 1;
        }
        if name == at {
            continue;
        }
        let mut end = at + 1;
        while let Some(&byte) = text.get(end) {
            let next = text.get(end + 1);
            if byte == b'.' && next.is_some_and(u8::is_ascii_alphanumeric) {
                has_dot = true;
            } else if !byte.is_ascii_alphanumeric() && byte != b'-' && byte != b'_' && !(has_path && byte == b'/') {
                break;
            }
            end += 1;
        }
        if text.get(end) == Some(&b'@') {
            continue;
        }
        if !has_dot || !text[end - 1].is_ascii_alphabetic() {
            (has_scheme, has_path, has_dot) = (false, false, false);
            continue;
        }
        return Some(Mail { range: name..trimmed(text, name..end), has_scheme });
    }
}

fn scheme(text: &[u8], before: Option<&u8>) -> Option<&'static [u8]> {
    [&b"mailto:"[..], b"xmpp:"].into_iter().find(|scheme| {
        text.strip_suffix(*scheme).is_some_and(|rest| {
            let previous = rest.last().or(before);
            !previous.is_some_and(u8::is_ascii_alphanumeric)
        })
    })
}
