#![forbid(unsafe_code)]

mod text;

use std::borrow::Cow;
use text::Text;

const LIMIT: usize = 4 << 20;

pub struct Summary {
    pub text: String,
    pub widget: bool,
}

pub fn summarize(bytes: &[u8]) -> Summary {
    let bytes = &bytes[..bytes.len().min(LIMIT)];
    let source = str::from_utf8(bytes).map_or_else(|_| String::from_utf8_lossy(bytes), Cow::Borrowed);
    let bounded = if source.len() > LIMIT {
        String::from_utf8_lossy(&source.as_bytes()[..LIMIT])
    } else {
        Cow::Borrowed(source.as_ref())
    };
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
        let mut index = 0;
        loop {
            index += tail.as_bytes()[index..].iter().position(|b| matches!(b, b'"' | b'\'' | b'<' | b'>'))?;
            match tail.as_bytes()[index] {
                b'>' => {
                    let (attributes, after) = (&tail.as_bytes()[..index], &tail[index + 1..]);
                    return Some(Tag { before, name, attributes, after });
                }
                b'<' => {
                    cursor += end + index;
                    continue 'scan;
                }
                quote => index += 2 + tail[index + 1..].find(char::from(quote))?,
            }
        }
    }
    None
}

fn after_block<'a>(mut html: &'a str, name: &str) -> &'a str {
    while let Some(start) = html.find('<') {
        html = &html[start + 1..];
        let Some(rest) = html.strip_prefix('/') else {
            continue;
        };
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
