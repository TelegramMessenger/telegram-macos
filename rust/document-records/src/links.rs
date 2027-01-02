use crate::limits::LINK_BYTES;
use std::borrow::Cow;
use telegram_host_names::to_ascii;

const HOST_BYTES: usize = 255;
const SCHEMES: [&str; 3] = ["http", "https", "tg"];
const SCHEMES_WITH_NAMES: [&str; 6] = ["http", "https", "ws", "wss", "ftp", "file"];

const fn is_unreserved(byte: u8) -> bool {
    byte.is_ascii_alphanumeric() || matches!(byte, b'-' | b'.' | b'_' | b'~')
}

const fn is_in_a_host(byte: u8) -> bool {
    is_unreserved(byte) || matches!(byte, b'!' | b'$' | b'&' | b'\'' | b'(' | b')' | b'*' | b'+' | b',' | b';' | b'=')
}

const fn is_in_an_address(byte: u8) -> bool {
    byte == b':' || is_in_a_host(byte)
}

const IN_A_PLAIN_TAIL: [bool; 256] = {
    let mut table = [false; 256];
    let mut byte = 0;
    while byte < 0x80 {
        table[byte as usize] = is_in_an_address(byte) || matches!(byte, b'@' | b'/' | b'?' | b'#');
        byte += 1;
    }
    table
};

fn is_separator(character: char) -> bool {
    if character.is_ascii() {
        return matches!(character, '\0'..=' ' | '\u{7F}');
    }
    matches!(
        character,
        '\u{80}'..='\u{A0}'
            | '\u{AD}'
            | '\u{600}'..='\u{605}'
            | '\u{61C}'
            | '\u{6DD}'
            | '\u{70F}'
            | '\u{890}'..='\u{891}'
            | '\u{8E2}'
            | '\u{1680}'
            | '\u{180E}'
            | '\u{2000}'..='\u{200F}'
            | '\u{2028}'..='\u{202F}'
            | '\u{205F}'..='\u{2064}'
            | '\u{2066}'..='\u{206F}'
            | '\u{3000}'
            | '\u{FEFF}'
            | '\u{FFF9}'..='\u{FFFB}'
            | '\u{110BD}'
            | '\u{110CD}'
            | '\u{13430}'..='\u{1343F}'
            | '\u{1BCA0}'..='\u{1BCA3}'
            | '\u{1D173}'..='\u{1D17A}'
            | '\u{E0001}'
            | '\u{E0020}'..='\u{E007F}'
    )
}

fn has_name(schemes: &[&str], scheme: &str) -> bool {
    schemes.iter().any(|name| name.eq_ignore_ascii_case(scheme))
}

fn are_escaped(bytes: &[u8], is_allowed: impl Fn(u8) -> bool) -> bool {
    let mut rest = bytes;
    while let Some(at) = rest.iter().position(|&byte| !is_allowed(byte)) {
        rest = match rest[at..] {
            [b'%', high, low, ref rest @ ..] if high.is_ascii_hexdigit() && low.is_ascii_hexdigit() => rest,
            _ => return false,
        };
    }
    true
}

fn is_plain_host(host: &[u8]) -> bool {
    let (mut before, mut has_a_letter) = (b'.', false);
    let follows = |&byte: &u8| {
        let is_expected = match byte {
            b'a'..=b'z' | b'0'..=b'9' => true,
            b'-' => before != b'.',
            b'.' => !matches!(before, b'.' | b'-'),
            _ => false,
        };
        has_a_letter |= byte.is_ascii_lowercase();
        before = byte;
        is_expected
    };
    host.len() <= HOST_BYTES && host.iter().all(follows) && has_a_letter && !matches!(before, b'.' | b'-')
}

pub fn is_plain_link(link: &[u8]) -> bool {
    let starts = [&b"https://"[..], b"http://", b"tg://"];
    let Some(rest) = starts.into_iter().find_map(|start| link.strip_prefix(start)) else { return false };
    let end = rest.iter().position(|byte| matches!(byte, b'/' | b'?' | b'#')).unwrap_or(rest.len());
    let (host, tail) = rest.split_at(end);
    link.len() <= LINK_BYTES
        && is_plain_host(host)
        && tail.iter().filter(|&&byte| byte == b'#').count() <= 1
        && are_escaped(tail, |byte| IN_A_PLAIN_TAIL[usize::from(byte)])
}

struct Url<'a> {
    scheme: &'a str,
    host: Option<Cow<'a, str>>,
}

impl<'a> Url<'a> {
    fn read(link: &'a str) -> Option<Self> {
        let is_in_a_scheme = |byte: u8| byte.is_ascii_alphanumeric() || matches!(byte, b'+' | b'-' | b'.');
        let is_a_scheme = |scheme: &str| {
            scheme.bytes().all(is_in_a_scheme) && scheme.bytes().next().is_none_or(|byte| byte.is_ascii_alphabetic())
        };
        let parts = link.split_once(':').filter(|(scheme, _)| is_a_scheme(scheme));
        let (scheme, rest) = parts.unwrap_or(("", link));
        let authority = rest.strip_prefix("//").and_then(|rest| rest.split(['/', '?', '#']).next());
        let Some(authority) = authority.filter(|authority| !authority.is_empty()) else {
            return Some(Self { scheme, host: None });
        };
        let place = &authority[authority.rfind('@').map_or(0, |at| at + 1)..];
        let end_of_address = place.find(']').filter(|_| place.starts_with('[')).map_or(0, |end| end + 1);
        let end = place[end_of_address..].find(':').map_or(place.len(), |colon| end_of_address + colon);
        let port = place[end..].strip_prefix(':').unwrap_or_default();
        if scheme != "addressbook" && !port.bytes().all(|byte| byte.is_ascii_digit()) {
            return None;
        }
        let is_an_address = end == end_of_address && end > 0;
        let host = if is_an_address { address(&place[1..end - 1])? } else { name(&place[..end], scheme)? };
        Some(Self { scheme, host })
    }
}

fn address(address: &str) -> Option<Option<Cow<'_, str>>> {
    let Some(end) = address.bytes().position(|byte| !is_in_an_address(byte)) else {
        return Some(Some(address.into()));
    };
    let zone = address[end..].strip_prefix('%')?;
    let is_escaped = zone.strip_prefix("25").is_some_and(|zone| are_escaped(zone.as_bytes(), is_unreserved));
    Some(if is_escaped { unescaped(address) } else { Some(without_zeros(address)) })
}

fn name<'a>(name: &'a str, scheme: &str) -> Option<Option<Cow<'a, str>>> {
    if are_escaped(name.as_bytes(), is_in_a_host) {
        return Some(unescaped(name));
    }
    if !has_name(&SCHEMES_WITH_NAMES, scheme) {
        return (!name.starts_with('[')).then(|| unescaped(name));
    }
    let has_other_signs = name.bytes().any(|byte| byte.is_ascii() && !is_in_a_host(byte));
    if has_other_signs { None } else { to_ascii(name).map(|name| Some(name.into())) }
}

fn without_zeros(text: &str) -> Cow<'_, str> {
    if text.contains('\0') { text.replace('\0', "%00").into() } else { text.into() }
}

fn unescaped(text: &str) -> Option<Cow<'_, str>> {
    let text = without_zeros(text);
    if !text.contains('%') {
        return Some(text);
    }
    let digit = |byte: &u8| char::from(*byte).to_digit(16);
    let mut bytes = Vec::with_capacity(text.len());
    let mut rest = text.as_bytes();
    while let Some((&byte, after)) = rest.split_first() {
        let escape = match after {
            [high, low, ..] if byte == b'%' => digit(high).zip(digit(low)).map(|(high, low)| (high << 4 | low) as u8),
            _ => None,
        };
        bytes.push(escape.filter(|&escape| escape != 0).unwrap_or(byte));
        rest = if escape.is_some_and(|escape| escape != 0) { &after[2..] } else { after };
    }
    String::from_utf8(bytes).ok().map(Cow::Owned)
}

pub(crate) fn percent_decoded(text: &str) -> Cow<'_, str> {
    let is_escaped = are_escaped(text.as_bytes(), |byte| byte != b'%');
    Some(text).filter(|_| is_escaped).and_then(unescaped).unwrap_or(text.into())
}

pub fn host(link: &str) -> Option<Cow<'_, str>> {
    Url::read(link)?.host
}

fn escaped(text: &str, is_allowed: impl Fn(u8) -> bool) -> Option<Cow<'_, str>> {
    if are_escaped(text.as_bytes(), &is_allowed) {
        return Some(text.into());
    }
    if text.contains('%') {
        return None;
    }
    let mut out = String::with_capacity(text.len());
    for byte in text.bytes() {
        match is_allowed(byte) {
            true => out.push(byte.into()),
            false => out.push_str(&format!("%{byte:02X}")),
        }
    }
    Some(out.into())
}

pub fn absolute_link(link: &str) -> Option<String> {
    let Some((scheme, rest)) = link.split_once("://").filter(|(scheme, _)| has_name(&SCHEMES, scheme)) else {
        let in_a_scheme = |byte: u8| byte.is_ascii_alphanumeric() || matches!(byte, b'+' | b'-' | b'.');
        let is_named = link.find([':', '/', '?', '#']).is_none_or(|at| {
            !link[at..].starts_with(':') || are_escaped(&link.as_bytes()[..at], in_a_scheme)
        });
        return (is_named && !link.is_empty() && Url::read(link).is_some()).then(|| link.into());
    };
    let (authority, tail) = rest.split_at(rest.find(['/', '?', '#']).unwrap_or(rest.len()));
    let (user, place) = authority.split_at(authority.rfind('@').map_or(0, |at| at + 1));
    let end_of_address = place.find(']').filter(|_| place.starts_with('[')).map_or(0, |end| end + 1);
    let end = place[end_of_address..].find(':').map_or(place.len(), |colon| end_of_address + colon);
    let (name, port) = place.split_at(end);
    if !port.bytes().skip(1).all(|byte| byte.is_ascii_digit()) {
        return None;
    }
    let host = if place.starts_with('[') {
        let inside = name.strip_prefix('[')?.strip_suffix(']')?;
        let is_zone_escaped = inside.find('%').is_none_or(|at| inside[at..].starts_with("%25"));
        (is_zone_escaped && address(inside).is_some()).then_some(Cow::Borrowed(name))?
    } else if scheme.eq_ignore_ascii_case("tg") {
        escaped(name, is_in_a_host)?
    } else if are_escaped(name.as_bytes(), is_in_a_host) {
        name.into()
    } else if name.is_ascii() || name.bytes().any(|byte| byte.is_ascii() && !is_in_a_host(byte)) {
        return None;
    } else {
        to_ascii(name)?.into()
    };
    let user = match user.strip_suffix('@') {
        Some(user) => format!("{}@", escaped(user, is_in_an_address)?),
        None => String::new(),
    };
    Some(format!("{scheme}://{user}{host}{port}{tail}"))
}

pub fn web_host(link: &str) -> Option<String> {
    let url = Url::read(link).filter(|url| has_name(&["http", "https"], url.scheme))?;
    let host = url.host.filter(|host| !host.is_empty())?;
    let has_www = host.get(..4).is_some_and(|start| start.eq_ignore_ascii_case("www."));
    Some(host[if has_www { 4 } else { 0 }..].into())
}

pub fn is_safe_link(link: &str) -> bool {
    let may_be_safe = link.len() <= LINK_BYTES && matches!(link.as_bytes().first(), Some(b'h' | b'H' | b't' | b'T'));
    if !may_be_safe || is_plain_link(link.as_bytes()) {
        return may_be_safe;
    }
    let has_a_host = |url: Url| {
        has_name(&SCHEMES, url.scheme)
            && (url.scheme.eq_ignore_ascii_case("tg") || url.host.is_some_and(|host| !host.is_empty()))
    };
    !link.chars().any(is_separator) && Url::read(link).is_some_and(has_a_host)
}
