use std::borrow::Cow;
use std::ops::Range;

use crate::letters::{letters, turns_direction};

const LONGEST: usize = 8192;

pub struct Address {
    pub text: Vec<u8>,
    pub is_safe: bool,
}

pub(crate) enum Known {
    Refused,
    Same { is_safe: bool },
    Unknown,
}

pub(crate) fn judge(address: &[u8]) -> Known {
    let is_short = address.len() <= LONGEST;
    let colon = address.iter().position(|byte| b":/?#".contains(byte));
    let scheme = match colon {
        Some(colon) if address[colon] == b':' => &address[..colon],
        _ if address.is_empty() => return Known::Refused,
        _ if address.starts_with(b"//") => return Known::Unknown,
        _ => return Known::Same { is_safe: false },
    };
    let is_scheme = scheme.first().is_some_and(u8::is_ascii_alphabetic)
        && scheme.iter().all(|byte| byte.is_ascii_alphanumeric() || b"+-.".contains(byte));
    if !is_scheme {
        return Known::Unknown;
    }
    let is_telegram = scheme.eq_ignore_ascii_case(b"tg");
    let is_web = scheme.eq_ignore_ascii_case(b"http") || scheme.eq_ignore_ascii_case(b"https");
    let has_host = match authority(address) {
        None => false,
        Some(range) => match host(address, range) {
            Some(host) => !host.is_empty(),
            None => return Known::Unknown,
        },
    };
    Known::Same { is_safe: is_short && (is_telegram || is_web && has_host) }
}

fn host(address: &[u8], authority: Range<usize>) -> Option<Range<usize>> {
    let part = &address[authority.clone()];
    let length = part.iter().position(|&byte| byte == b':').unwrap_or(part.len());
    let (host, port) = part.split_at(length);
    let is_plain = host.iter().all(|&byte| is_allowed(byte) && byte != b'@');
    let is_port = port.iter().skip(1).all(u8::is_ascii_digit);
    (is_plain && is_port).then_some(authority.start..authority.start + length)
}

pub(crate) fn is_safe(address: &[u8], ask: impl FnOnce(&[u8]) -> bool) -> bool {
    let starts_well = matches!(address.first(), Some(b'h' | b'H' | b't' | b'T'));
    // Without an early exit, so the scan can run over whole vectors.
    let has_separator =
        |address: &[u8]| address.iter().fold(false, |found, &byte| found | (byte <= b' ') | (byte == 0x7f));
    if !starts_well || address.len() > LONGEST || has_separator(address) {
        return false;
    }
    let path = authority(address).map_or(0, |range| range.end);
    if !address.is_ascii() || needs_escape(&address[path..]) {
        return ask(address);
    }
    match judge(address) {
        Known::Refused => false,
        Known::Same { is_safe } => is_safe,
        Known::Unknown => ask(address),
    }
}

/// Whether a byte in the path, query or fragment would have to be written as `%XX`.
fn needs_escape(mut rest: &[u8]) -> bool {
    let mut has_fragment = false;
    while let Some(plain) = rest.iter().position(|&byte| !is_allowed(byte)) {
        let byte = rest[plain];
        rest = &rest[plain + 1..];
        let is_escape = byte == b'%' && starts_escape(rest);
        let starts_fragment = byte == b'#' && !has_fragment;
        has_fragment |= starts_fragment;
        if !is_escape && !starts_fragment {
            return true;
        }
    }
    false
}

pub fn encoded(written: &[u8]) -> Vec<u8> {
    let visible: Cow<'_, [u8]> = match written.is_ascii() {
        true => written.into(),
        false => letters(written).filter(|letter| !turns_direction(*letter)).collect::<String>().into_bytes().into(),
    };
    let authority = authority(&visible);
    let path = authority.map_or(0, |range| range.end);
    let mut output = Vec::with_capacity(visible.len() + 16);
    output.extend_from_slice(&visible[..path]);
    let mut rest = &visible[path..];
    let mut has_fragment = false;
    while let Some(plain) = rest.iter().position(|&byte| !ALLOWED[usize::from(byte)]) {
        output.extend_from_slice(&rest[..plain]);
        let byte = rest[plain];
        rest = &rest[plain + 1..];
        let is_escape = byte == b'%' && starts_escape(rest);
        let starts_fragment = byte == b'#' && !has_fragment;
        has_fragment |= starts_fragment;
        if is_escape || starts_fragment {
            output.push(byte);
        } else {
            const DIGITS: &[u8; 16] = b"0123456789ABCDEF";
            let digits = [byte >> 4, byte & 15].map(|digit| DIGITS[usize::from(digit)]);
            output.extend_from_slice(&[b'%', digits[0], digits[1]]);
        }
    }
    output.extend_from_slice(rest);
    output
}

fn starts_escape(after_percent: &[u8]) -> bool {
    after_percent.get(..2).is_some_and(|digits| digits.iter().all(u8::is_ascii_hexdigit))
}

fn authority(address: &[u8]) -> Option<Range<usize>> {
    let scheme = address.iter().position(|byte| b":/?#".contains(byte))?;
    let start = match address.get(scheme..scheme + 3) {
        Some(b"://") => scheme + 3,
        _ if address.starts_with(b"//") => 2,
        _ => return None,
    };
    let length = address[start..].iter().position(|byte| b"/?#".contains(byte));
    Some(start..length.map_or(address.len(), |length| start + length))
}

const ALLOWED: [bool; 256] = {
    let mut allowed = [false; 256];
    let mut byte = 0u8;
    while byte < 128 {
        allowed[byte as usize] = byte.is_ascii_alphanumeric();
        byte += 1;
    }
    let marks = b"-._~!$&'()*+,;=:@/?";
    let mut index = 0;
    while index < marks.len() {
        allowed[marks[index] as usize] = true;
        index += 1;
    }
    allowed
};

fn is_allowed(byte: u8) -> bool {
    ALLOWED[usize::from(byte)]
}
