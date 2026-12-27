#![forbid(unsafe_code)]

#[derive(Clone, Copy, Debug)]
pub enum Kind<'a> {
    Url,
    Email,
    TextUrl(&'a str),
    Other,
}

#[derive(Clone, Copy, Debug)]
pub struct Mark<'a> {
    pub start: i64,
    pub end: i64,
    pub kind: Kind<'a>,
}

#[derive(Debug, PartialEq)]
pub struct Link {
    pub url: String,
    pub label: String,
    pub is_email: bool,
}

fn split_at_utf16(text: &str, mut units: usize) -> Option<(&str, &str)> {
    let mut rest = text;
    while units >= 64 {
        let mut bytes = units;
        if bytes > rest.len() {
            return None;
        }
        while !rest.is_char_boundary(bytes) {
            bytes -= 1;
        }
        let prefix = &rest[..bytes];
        let surrogate_pairs = prefix.as_bytes().iter().filter(|&&byte| byte >= 0xf0).count();
        units -= prefix.chars().count() + surrogate_pairs;
        rest = &rest[bytes..];
    }
    if rest.as_bytes().get(..units)?.is_ascii() {
        return Some(text.split_at(text.len() - rest.len() + units));
    }
    let mut chars = rest.chars();
    while units != 0 {
        units = units.checked_sub(chars.next()?.len_utf16())?;
    }
    Some(text.split_at(text.len() - chars.as_str().len()))
}

pub fn links(text: &str, marks: &[Mark]) -> Vec<Link> {
    if let [first, .., last] = marks
        && first.start > last.start
    {
        let mut links = collect(text, marks.iter().rev());
        links.reverse();
        return links;
    }
    collect(text, marks.iter())
}

fn collect<'a>(text: &str, marks: impl Iterator<Item = &'a Mark<'a>>) -> Vec<Link> {
    let (mut position, mut remaining) = (0, text);
    let mut units = None;
    marks
        .filter_map(|mark| {
            let mut label = || {
                let start = usize::try_from(mark.start).ok()?;
                let end = usize::try_from(mark.end).ok()?;
                if start >= end || end > text.len() {
                    return None;
                }
                if units.is_none()
                    && start >= position
                    && let Some((_, tail)) = split_at_utf16(remaining, start - position)
                    && let Some((part, rest)) = split_at_utf16(tail, end - start)
                {
                    remaining = rest;
                    position = end;
                    return Some(part.to_owned());
                }
                let units = units.get_or_insert_with(|| text.encode_utf16().collect::<Vec<_>>());
                Some(String::from_utf16_lossy(units.get(start..end)?))
            };
            let link = |url: String, label: String, is_email| Link { url, label, is_email };
            match mark.kind {
                Kind::TextUrl(url) => {
                    let label = label().unwrap_or_else(|| url.to_owned());
                    Some(link(url.to_owned(), label, false))
                }
                Kind::Url | Kind::Email => {
                    let label = label()?;
                    let is_email = matches!(mark.kind, Kind::Email);
                    Some(link(label.clone(), label, is_email))
                }
                Kind::Other => None,
            }
        })
        .collect()
}
