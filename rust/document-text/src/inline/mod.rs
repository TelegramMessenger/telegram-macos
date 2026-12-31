mod lockdown;
mod page;

use crate::{
    Order, Span,
    address::is_safe,
    letters::{is_alone, is_blank, utf16_length},
    utf16,
};
pub use lockdown::{Labels, mask as mask_unclosed_links, sanitize as sanitize_lockdown};
pub use page::{has_formula, inline_formula, wants_page};
use std::{borrow::Cow, collections::HashMap};
use telegram_characters::cluster_end;

const LIMIT: usize = 400_000;
const MOST: usize = 20_000;

pub trait Links {
    fn safe(&mut self, address: &str) -> bool;
    fn host(&mut self, address: &str) -> Option<String>;
    fn detect(&mut self, text: &str) -> Vec<(Span, String)>;
}

pub struct Inline {
    pub text: String,
    pub entities: Vec<Entity>,
    pub strings: String,
    pub wants_page: bool,
}

pub struct Entity {
    pub range: Span,
    pub kind: Kind,
}

#[derive(Clone, Copy)]
pub enum Kind {
    Bold,
    Italic,
    Code,
    Strikethrough,
    Spoiler,
    Pre(Option<Span>),
    BlockQuote,
    TextUrl(Span),
}

const PAIRS: [(&str, Kind); 4] =
    [("**", Kind::Bold), ("__", Kind::Italic), ("~~", Kind::Strikethrough), ("||", Kind::Spoiler)];

pub fn read(
    data: &[u8],
    arriving: bool,
    display: bool,
    labels: Option<Labels<'_>>,
    links: &mut impl Links,
) -> Option<Inline> {
    if data.is_empty() || data.len() > 2_097_152 {
        return None;
    }
    let bytes = match data {
        [0xff, 0xfe, tail @ ..] => Cow::Owned(utf16(tail, Order::Little)?),
        [0xfe, 0xff, tail @ ..] => Cow::Owned(utf16(tail, Order::Big)?),
        _ => Cow::Borrowed(data),
    };
    let input = match bytes {
        Cow::Borrowed(data) => std::str::from_utf8(utf8_body(data)).ok()?,
        Cow::Owned(ref converted) => std::str::from_utf8(converted).ok()?,
    };
    if input.len() > LIMIT && utf16_length(input.as_bytes()) > LIMIT {
        return None;
    }
    let input = match labels {
        Some(labels) => lockdown::sanitize(input, labels, |address| links.host(address))?,
        None => Cow::Borrowed(input),
    };
    let mut out = scan(&input, arriving, display, |written| translated(written, links))?;
    if out.text.contains('\u{fffc}') {
        return None;
    }
    let taken = out.entities.len();
    let mut units = None;
    let mut last_closer = None;
    for (range, url) in links.detect(&out.text) {
        let i = out.entities[..taken].partition_point(|e| e.range.end <= range.start);
        if i < taken && out.entities[i].range.start < range.end {
            continue;
        }
        let Some(safe) = translated(&url, links) else { continue };
        if arriving && prefix(&safe, "tg:") {
            let text = units.get_or_insert_with(|| out.text.encode_utf16().collect::<Vec<_>>());
            let start = range.start as usize;
            if range.end as usize == text.len() {
                continue;
            }
            if prefix(&url, "tg:")
                && start >= 2
                && text.get(start - 2..start) == Some(&[93, 40])
                && last_closer
                    .get_or_insert_with(|| text.iter().rposition(|&u| u == 41))
                    .is_none_or(|i| i < range.end as usize)
            {
                continue;
            }
        }
        let span = out.store(&safe);
        out.entities.push(Entity { range, kind: Kind::TextUrl(span) });
        if out.entities.len() > MOST {
            return None;
        }
    }
    if labels.is_some() {
        out.entities.retain(|e| !matches!(e.kind, Kind::TextUrl(_)))
    }
    if out.entities.len() > MOST {
        return None;
    }
    if taken < out.entities.len() {
        out.entities.sort_by_key(|e| e.range.start);
        let mut cursor = 0;
        let mut chars = out.text.chars();
        for e in &out.entities {
            if e.range.start >= e.range.end {
                return None;
            }
            for position in [e.range.start, e.range.end] {
                while cursor < position {
                    cursor += chars.next()?.len_utf16() as u32
                }
                if cursor != position {
                    return None;
                }
            }
        }
    }
    out.wants_page = labels.is_none() && wants_page(&input);
    Some(out)
}

impl Inline {
    fn store(&mut self, value: &str) -> Span {
        let start = self.strings.len();
        self.strings.push_str(value);
        (start..self.strings.len()).into()
    }
}

fn utf8_body(data: &[u8]) -> &[u8] {
    if cfg!(target_vendor = "apple") {
        return data;
    }
    data.strip_prefix(b"\xef\xbb\xbf").unwrap_or(data)
}

fn starts_line(before: &str) -> bool {
    let trimmed = before.trim_end_matches([' ', '\t']);
    trimmed.is_empty() || trimmed.ends_with('\n')
}

fn bare_url(text: &str) -> bool {
    if text.len() <= 8
        || !(text.starts_with("http://") && is_alone(text.as_bytes(), 6)
            || text.starts_with("https://") && is_alone(text.as_bytes(), 7))
    {
        return false;
    }
    let mut i = 0;
    let mut n = 0;
    while i < text.len() {
        if text[i..].starts_with(char::is_whitespace) {
            return false;
        }
        i = cluster_end(text, i);
        n += 1;
    }
    n > 8
}

#[derive(Default)]
struct Source {
    found: [Option<(usize, bool)>; 7],
    label: Option<(usize, Option<usize>)>,
    through: usize,
    ends: HashMap<usize, usize>,
}

impl Source {
    fn find(&mut self, s: &str, slot: usize, start: usize, token: &str) -> Option<usize> {
        if let Some((end, matched)) = self.found[slot]
            && end >= start
        {
            return matched.then_some(end);
        }
        let bytes = s.as_bytes();
        let mut i = start;
        while i + token.len() <= s.len() {
            if slot != 0 && bytes[i] == 10 {
                break;
            }
            if bytes[i..].starts_with(token.as_bytes())
                && (token != "__" || !bytes.get(i + 2).is_some_and(u8::is_ascii_alphanumeric))
            {
                self.found[slot] = Some((i, true));
                return Some(i);
            }
            i += 1;
        }
        self.found[slot] = Some((i, false));
        None
    }

    fn label_start(&mut self, b: &[u8], start: usize, end: usize) -> Option<usize> {
        if let Some((last, pos)) = self.label
            && last == end
        {
            return pos;
        }
        let mut opens = Vec::new();
        let mut code = true;
        let mut i = start;
        while i < end {
            match b[i] {
                b'\\' => i += 1,
                b'`' if code => match b[i + 1..end].iter().position(|&c| c == b'`') {
                    Some(n) if n > 0 => i += n + 1,
                    None => code = false,
                    _ => {}
                },
                b'[' => opens.push(i),
                b']' => {
                    opens.pop();
                }
                _ => {}
            }
            i += 1;
        }
        let pos = opens.last().copied();
        self.label = Some((end, pos));
        pos
    }

    fn link_end(&mut self, s: &str, open: usize) -> Option<usize> {
        let b = s.as_bytes();
        if open >= self.through {
            let mut opens = vec![open];
            let mut i = open + 1;
            while i < b.len() && !opens.is_empty() {
                match b[i] {
                    0..=32 | 127 => break,
                    192..=255 if s[i..].starts_with(separator) => break,
                    b'\\' if escaped(b, i) => i += 1,
                    b'(' => opens.push(i),
                    b')' => {
                        let start = opens.pop()?;
                        if b[start - 1] == b']' {
                            self.ends.insert(start, i);
                        }
                    }
                    _ => {}
                }
                i += 1;
            }
            self.through = i;
        }
        self.ends.remove(&open)
    }
}

fn separator(c: char) -> bool {
    is_blank(c)
        || c.is_control()
        || matches!(c as u32,0xad|0x600..=0x605|0x61c|0x6dd|0x70f|0x890..=0x891|0x8e2|0x180e|0x200c..=0x200f|0x202a..=0x202e|0x2060..=0x2064|0x2066..=0x206f|0xfeff|0xfff9..=0xfffb|0x110bd|0x110cd|0x13430..=0x1343f|0x1bca0..=0x1bca3|0x1d173..=0x1d17a|0xe0001|0xe0020..=0xe007f)
}

fn escaped(b: &[u8], i: usize) -> bool {
    b[i] == b'\\' && matches!(b.get(i + 1), Some(b'(' | b')' | b'\\'))
}

fn unescape(s: &str) -> Cow<'_, str> {
    if !s.contains('\\') {
        return Cow::Borrowed(s);
    }
    let mut chars = s.chars().peekable();
    let mut out = String::with_capacity(s.len());
    while let Some(c) = chars.next() {
        if c == '\\' && matches!(chars.peek(), Some('(' | ')' | '\\')) {
            out.push(chars.next().unwrap());
            continue;
        }
        out.push(c)
    }
    out.into()
}

fn prefix(s: &str, part: &str) -> bool {
    s.get(..part.len()).is_some_and(|v| v.eq_ignore_ascii_case(part))
}

fn translated<'a>(s: &'a str, links: &mut impl Links) -> Option<Cow<'a, str>> {
    if !prefix(s, "tg://chat") && !prefix(s, "tg://user") {
        return is_safe(s.as_bytes(), |_| links.safe(s)).then_some(Cow::Borrowed(s));
    }
    let chat = prefix(s, "tg://chat?id=");
    if !chat && !prefix(s, "tg://user?id=") {
        return None;
    }
    let number = |field: &str| {
        if field.len() > 18 || !field.bytes().all(|c| c.is_ascii_digit()) {
            return None;
        }
        field.parse::<u64>().ok().filter(|&n| n != 0)
    };
    let mut fields = s[13..].split('&');
    let packed = number(fields.next()?)?;
    let namespace = (packed >> 32) & 7;
    let id = ((packed >> 35) << 32) | (packed & 0xffff_ffff);
    if id == 0 || packed >> 35 >= 1 << 24 {
        return None;
    }
    let (path, key) = match (namespace, chat) {
        (0, false) => ("user?id", ""),
        (0, true) => ("openmessage?user_id", "message_id"),
        (1, true) => ("openmessage?chat_id", "message_id"),
        (2, true) => ("privatepost?channel", "post"),
        _ => return None,
    };
    let mut url = format!("tg://{path}={id}");
    if let Some(field) = fields.next() {
        if !chat || !prefix(field, "message=") || fields.next().is_some() {
            return None;
        }
        let message = i32::try_from(number(&field[8..])?).ok()?;
        url.push_str(&format!("&{key}={message}"));
    }
    Some(url.into())
}

pub fn scan(
    input: &str,
    arriving: bool,
    display: bool,
    mut resolve: impl FnMut(&str) -> Option<Cow<'_, str>>,
) -> Option<Inline> {
    let mut s = input;
    if display && arriving {
        let line = s.trim_end_matches('`');
        if matches!(s.len() - line.len(), 1 | 2) && starts_line(line) {
            s = line
        }
    }
    let mut out = Inline {
        text: String::with_capacity(s.len()),
        entities: Vec::new(),
        strings: String::new(),
        wants_page: false,
    };
    let b = s.as_bytes();
    let mut source = Source::default();
    let mut i = 0;
    let mut units = 0;
    let mut line = true;
    let mut in_link = false;
    while i < b.len() {
        let start = i;
        let mut wide = false;
        while i < b.len() && !matches!(b[i], b'`' | b'#' | b'[' | b'>' | b'*' | b'_' | b'~' | b'|') {
            if b[i] >= 128 {
                wide = true;
                in_link = false
            } else if b[i] <= 32 {
                in_link = false
            } else if b[i] == b':' && b[i..].starts_with(b"://") {
                in_link = true
            }
            i += 1;
        }
        if i > start {
            out.text.push_str(&s[start..i]);
            if i == b.len() {
                break;
            }
            units += if wide { utf16_length(&b[start..i]) } else { i - start };
            line = b[i - 1] == 10;
            continue;
        }
        let mut part = i..i + 1;
        let mut next = i + 1;
        let mut kind = None;
        let mut matched = false;
        if b[i..].starts_with(b"```") {
            let closing = source.find(s, 0, i + 3, "```");
            if closing.is_some() || display && starts_line(&s[..i]) {
                let close = closing.unwrap_or(s.len());
                let mut from = i + 3;
                let mut language = None;
                if let Some(n) = s[from..close].find('\n') {
                    let name = s[from..from + n].trim_matches(is_blank);
                    if !page::contains_mark(name, b" ") {
                        if !name.is_empty() {
                            language = Some(name)
                        }
                        from += n + 1;
                    }
                } else if closing.is_none() {
                    from = close
                }
                let mut end = close;
                while end > from && b[end - 1] == 10 {
                    end -= 1;
                    if end > from && b[end - 1] == 13 {
                        end -= 1
                    }
                }
                if from < end {
                    if language.is_some_and(|v| v.len() > 256) {
                        return None;
                    }
                    kind = Some(Kind::Pre(language.map(|v| out.store(v))));
                }
                part = from..end;
                next = closing.map_or(s.len(), |pos| pos + 3);
                matched = true;
            }
        }
        if !matched {
            match b[i] {
                b'#' if line => {
                    let rest = s[i..].trim_start_matches('#');
                    if rest.starts_with(' ') {
                        let from = s.len() - rest.len() + 1;
                        next = from + s[from..].find('\n').unwrap_or(s.len() - from);
                        part = from..next;
                        kind = Some(Kind::Bold);
                    }
                }
                b'`' => {
                    if let Some(close) = source.find(s, 1, i + 1, "`")
                        && close > i + 1
                    {
                        part = i + 1..close;
                        next = close + 1;
                        if !bare_url(&s[part.clone()]) {
                            kind = Some(Kind::Code)
                        }
                    }
                }
                b'>' if line && s[i..].starts_with("> ") => {
                    let end = i + s[i..].find('\n').unwrap_or(s.len() - i);
                    if end > i + 2 {
                        part = i + 2..end;
                        next = end;
                        kind = Some(Kind::BlockQuote)
                    }
                }
                b'[' => {
                    if let Some(middle) = source.find(s, 2, i + 1, "](")
                        && middle > i + 1
                        && source.label_start(b, i, middle) == Some(i)
                        && let Some(close) = source.link_end(s, middle + 1)
                    {
                        let written = unescape(&s[middle + 2..close]);
                        part = i + 1..middle;
                        next = close + 1;
                        kind = resolve(&written).map(|url| Kind::TextUrl(out.store(&url)));
                    }
                }
                _ => {
                    if let Some((n, (mark, style))) = PAIRS.iter().enumerate().find(|(_, p)| s[i..].starts_with(p.0))
                        && (*mark != "__" || !in_link && (i == 0 || !b[i - 1].is_ascii_alphanumeric()))
                        && let Some(close) = source.find(s, n + 3, i + 2, mark)
                        && close > i + 2
                    {
                        part = i + 2..close;
                        next = close + 2;
                        kind = Some(*style);
                    }
                }
            }
        }
        let start = units;
        out.text.push_str(&s[part.clone()]);
        units += utf16_length(&b[part]);
        if let Some(kind) = kind
            && units > start
        {
            out.entities.push(Entity { range: (start..units).into(), kind });
        }
        line = false;
        i = next;
    }
    Some(out)
}
