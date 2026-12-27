#![forbid(unsafe_code)]

mod text;

use std::borrow::Cow;
use text::Text;

const LIMIT: usize = 4 << 20;

pub struct Summary {
    pub text: String,
    pub widget: bool,
}

fn bounded(bytes: &[u8]) -> Cow<'_, str> {
    let source = String::from_utf8_lossy(&bytes[..bytes.len().min(LIMIT)]);
    if source.len() > LIMIT {
        Cow::Owned(String::from_utf8_lossy(&source.as_bytes()[..LIMIT]).into_owned())
    } else {
        source
    }
}

fn find_byte(haystack: &[u8], needle: u8) -> Option<usize> {
    haystack.iter().position(|&byte| byte == needle)
}

fn find_bytes(haystack: &[u8], needle: &[u8]) -> Option<usize> {
    haystack.windows(needle.len()).position(|window| window == needle)
}

struct ByteTag<'a> {
    before: &'a [u8],
    name: &'a [u8],
    attributes: &'a [u8],
    after: &'a [u8],
}

fn next_byte_tag(html: &[u8]) -> Option<ByteTag<'_>> {
    let mut cursor = 0;
    'scan: while let Some(offset) = find_byte(&html[cursor..], b'<') {
        let start = cursor + offset;
        let before = &html[..start];
        cursor = start + 1;
        let rest = &html[cursor..];
        if let Some(comment) = rest.strip_prefix(b"!--") {
            let close = find_bytes(comment, b"-->")?;
            return Some(ByteTag { before, name: b"!", attributes: &[], after: &comment[close + 3..] });
        }
        let first = *rest.first()?;
        if !first.is_ascii_alphabetic() && first != b'!' && first != b'/' {
            continue;
        }
        let end = 1 + rest[1..].iter().position(|b| space(b) || matches!(b, b'/' | b'<' | b'>'))?;
        let (name, tail) = rest.split_at(end);
        let mut quote = None;
        for (index, &byte) in tail.iter().enumerate() {
            if let Some(active) = quote {
                if byte == active {
                    quote = None;
                }
            } else {
                match byte {
                    b'"' | b'\'' => quote = Some(byte),
                    b'>' => {
                        return Some(ByteTag {
                            before,
                            name,
                            attributes: &tail[..index],
                            after: &tail[index + 1..],
                        });
                    }
                    b'<' => {
                        cursor += end + index;
                        continue 'scan;
                    }
                    _ => {}
                }
            }
        }
        return None;
    }
    None
}

fn after_byte_block<'a>(mut html: &'a [u8], name: &[u8]) -> &'a [u8] {
    while let Some(pos) = find_bytes(html, b"</") {
        let rest = &html[pos + 2..];
        html = rest;
        if let Some(prefix) = rest.get(..name.len())
            && prefix.eq_ignore_ascii_case(name)
            && let Some(after) = trim(&rest[name.len()..]).strip_prefix(b">")
        {
            return after;
        }
    }
    &[]
}

pub fn has_markup(bytes: &[u8]) -> bool {
    if bytes.len() < LIMIT {
        return next_byte_tag(bytes).is_some();
    }
    next_tag(&bounded(bytes)).is_some()
}

pub fn is_widget(bytes: &[u8]) -> bool {
    if bytes.len() < LIMIT {
        let mut html = bytes;
        while let Some(tag) = next_byte_tag(html) {
            if !tag.before.iter().all(space) {
                return false;
            }
            html = tag.after;
            if tag.name.eq_ignore_ascii_case(b"script") || tag.name.eq_ignore_ascii_case(b"style") {
                html = after_byte_block(html, tag.name);
            } else if !tag.name.starts_with(b"!") {
                return !tag.name.starts_with(b"/") && widget_class(tag.attributes);
            }
        }
        return false;
    }
    let source = bounded(bytes);
    let mut html = source.as_ref();
    while let Some(tag) = next_tag(html) {
        if !tag.before.as_bytes().iter().all(space) {
            return false;
        }
        html = tag.after;
        if tag.name.eq_ignore_ascii_case("script") || tag.name.eq_ignore_ascii_case("style") {
            html = after_block(html, tag.name);
        } else if !tag.name.starts_with('!') {
            return !tag.name.starts_with('/') && widget_class(tag.attributes);
        }
    }
    false
}

pub fn summarize(bytes: &[u8]) -> Summary {
    let bounded = bounded(bytes);
    let mut html = bounded.as_ref();
    let mut text = Text::default();
    let mut widget = None;
    while let Some(tag) = next_tag(html) {
        text.append(tag.before);
        text.push(' ');
        html = tag.after;
        if widget.is_none() && !tag.before.as_bytes().iter().all(space) {
            widget = Some(false);
        }
        if tag.name.eq_ignore_ascii_case("script") || tag.name.eq_ignore_ascii_case("style") {
            html = after_block(html, tag.name);
        } else if widget.is_none() && !tag.name.starts_with('!') {
            widget = Some(!tag.name.starts_with('/') && widget_class(tag.attributes));
        }
    }
    text.append(html);
    Summary { text: text.value, widget: widget.unwrap_or(false) }
}

fn space(byte: &u8) -> bool {
    matches!(*byte, 9..=13 | b' ')
}

struct Tag<'a> {
    before: &'a str,
    name: &'a str,
    attributes: &'a [u8],
    after: &'a str,
}

fn next_tag(html: &str) -> Option<Tag<'_>> {
    let mut cursor = 0;
    'scan: while let Some(offset) = html[cursor..].find('<') {
        let start = cursor + offset;
        let before = &html[..start];
        cursor = start + 1;
        let rest = &html[cursor..];
        if let Some(comment) = rest.strip_prefix("!--") {
            let (_, after) = comment.split_once("-->")?;
            return Some(Tag { before, name: "!", attributes: &[], after });
        }
        let first = *rest.as_bytes().first()?;
        if !first.is_ascii_alphabetic() && first != b'!' && first != b'/' {
            continue;
        }
        let end = 1 + rest.as_bytes()[1..].iter().position(|b| space(b) || matches!(b, b'/' | b'<' | b'>'))?;
        let (name, tail) = rest.split_at(end);
        let mut quote = None;
        for (index, byte) in tail.bytes().enumerate() {
            if let Some(active) = quote {
                if byte == active {
                    quote = None;
                }
            } else {
                match byte {
                    b'"' | b'\'' => quote = Some(byte),
                    b'>' => {
                        return Some(Tag {
                            before,
                            name,
                            attributes: &tail.as_bytes()[..index],
                            after: &tail[index + 1..],
                        });
                    }
                    b'<' => {
                        cursor += end + index;
                        continue 'scan;
                    }
                    _ => {}
                }
            }
        }
        return None;
    }
    None
}

fn after_block<'a>(mut html: &'a str, name: &str) -> &'a str {
    while let Some((_, rest)) = html.split_once("</") {
        html = rest;
        if let Some(prefix) = rest.get(..name.len())
            && prefix.eq_ignore_ascii_case(name)
            && let Some(after) =
                rest[name.len()..].trim_start_matches(|c| matches!(c, '\t'..='\r' | ' ')).strip_prefix('>')
        {
            return after;
        }
    }
    ""
}

fn trim(mut bytes: &[u8]) -> &[u8] {
    while bytes.first().is_some_and(space) {
        bytes = &bytes[1..];
    }
    bytes
}

fn widget_class(mut attributes: &[u8]) -> bool {
    while let Some((&first, rest)) = attributes.split_first() {
        if space(&first) || matches!(first, b'/' | b'=') {
            attributes = rest;
            continue;
        }
        let end = attributes.iter().position(|b| space(b) || matches!(b, b'/' | b'=')).unwrap_or(attributes.len());
        let class = attributes[..end].eq_ignore_ascii_case(b"class");
        attributes = trim(&attributes[end..]);
        if let Some(value) = attributes.strip_prefix(b"=") {
            attributes = trim(value);
            if let Some((&quote, value)) = attributes.split_first()
                && matches!(quote, b'"' | b'\'')
            {
                let end = value.iter().position(|b| *b == quote).unwrap_or(value.len());
                if class {
                    return end <= 4096 && value[..end].split(space).any(|word| word.eq_ignore_ascii_case(b"widget"));
                }
                attributes = value.get(end + 1..).unwrap_or_default();
            } else {
                let end = attributes.iter().position(space).unwrap_or(attributes.len());
                attributes = &attributes[end..];
            }
        }
        if class {
            return false;
        }
    }
    false
}
