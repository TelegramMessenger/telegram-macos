use std::borrow::Cow;

use super::{
    after_cr,
    css::{Css, Display},
    element::{Element, HIDDEN, IN_HEAD, Look, Name, kind},
    gutters,
    is_name_byte, is_space,
    list::Marker,
    sheet::Sheet,
    style, word,
};
use crate::{
    Span,
    address::is_safe,
    letters::count_letters,
    names::{Place, long_reference, reference},
    scan::{find, find_byte, has_any},
};

const LONGEST_NAME: usize = 64;
const LONGEST_KEY: usize = 64;
const LONGEST_VALUE: usize = 8_192;

#[derive(Clone, Copy, PartialEq)]
pub(super) enum Target {
    Unchanged,
    To(Option<Span>),
}

#[derive(Clone, Copy)]
pub(super) struct Tag<'a> {
    pub name: Name<'a>,
    pub traits: u16,
    pub look: Look,
    pub target: Target,
    pub is_hidden: bool,
    pub display: Display,
    pub alt: Option<&'a [u8]>,
    pub column_span: Option<u16>,
    pub row_span: Option<u16>,
    pub marker: Option<Marker>,
    pub ordinal: Option<i32>,
    pub reversed: bool,
    pub makes_marker: bool,
    pub checkbox: Option<bool>,
    pub task_item: bool,
    pub indent: u8,
    pub quill_indent: u8,
}

impl Tag<'_> {
    pub const UNNAMED: Self = Self {
        name: Name { element: Element::Unnamed, written: b"" },
        traits: 0,
        look: Look::NONE,
        target: Target::Unchanged,
        is_hidden: false,
        display: Display::Inline,
        alt: None,
        column_span: None,
        row_span: None,
        marker: None,
        ordinal: None,
        reversed: false,
        makes_marker: true,
        checkbox: None,
        task_item: false,
        indent: 0,
        quill_indent: 0,
    };

    pub fn flags(&self, outside: u8) -> u8 {
        self.look.change(outside) | if self.is_hidden { style::NOT_DISPLAYED } else { 0 }
    }

    pub fn has(&self, traits: u16) -> bool {
        self.traits & traits != 0
    }
}

pub(super) struct Found<'a> {
    pub tag: Tag<'a>,
    pub is_closing: bool,
    pub end: usize,
}

pub(super) struct Tags<'a, Ask> {
    bytes: &'a [u8],
    is_sanitized: bool,
    ask: Ask,
    pub can_close: bool,
    css: Css,
    sheet: Sheet,
}

// KaTeX and MathJax 2 draw a formula and put a second, visually clipped copy of it next to the drawing.
fn is_extra_copy_class(class: &[u8]) -> bool {
    class == b"katex-mathml" || class == b"MJX_Assistive_MathML"
}

impl<'a, Ask: FnMut(&[u8]) -> bool> Tags<'a, Ask> {
    pub fn new(bytes: &'a [u8], is_sanitized: bool, ask: Ask) -> Self {
        Self { bytes, is_sanitized, ask, can_close: true, css: Css::default(), sheet: Sheet::default() }
    }

    pub fn read(&mut self, start: usize, links: &mut Vec<u8>) -> Option<Found<'a>> {
        let is_closing = self.bytes.get(start + 1) == Some(&b'/');
        let name_start = start + 1 + usize::from(is_closing);
        let written = name(self.bytes, name_start)?;
        let kind = kind(written);
        let mut tag =
            Tag { name: Name { element: kind.element, written }, traits: kind.traits, look: kind.look, ..Tag::UNNAMED };
        let end = self.read_attributes(&mut tag, name_start + written.len(), links);
        self.can_close = end.is_some();
        Some(Found { tag, is_closing, end: end? })
    }

    fn read_attributes(&mut self, tag: &mut Tag<'a>, start: usize, links: &mut Vec<u8>) -> Option<usize> {
        let bytes = self.bytes;
        let mut css = None;
        let mut styled_classes = None;
        let mut hidden = None;
        let mut is_extra_copy = false;
        let (mut task_class, mut task, mut task_checked) = (false, false, false);
        let mut is_open = false;
        let mut is_gutter = false;
        let (mut is_checkbox, mut is_checked) = (false, false);
        let mut is_short = true;
        let mut is_numbered_code = false;
        let mut geshi_classes = None;
        let mut cursor = start;
        loop {
            cursor = skip(bytes, cursor, |byte| is_space(byte) || byte == b'/');
            if *bytes.get(cursor)? == b'>' {
                break;
            }
            let key_start = cursor;
            cursor = skip(bytes, cursor + 1, |byte| !is_space(byte) && !b"/>=".contains(&byte));
            let key = &bytes[key_start..cursor];
            is_short &= key.len() <= LONGEST_KEY;
            cursor = skip(bytes, cursor, is_space);
            let mut value: &[u8] = b"";
            if bytes.get(cursor) == Some(&b'=') {
                cursor = skip(bytes, cursor + 1, is_space);
                let &quote = bytes.get(cursor)?;
                if quote == b'"' || quote == b'\'' {
                    let end = find_byte(bytes, cursor + 1, quote)?;
                    value = &bytes[cursor + 1..end];
                    cursor = end + 1;
                } else {
                    let end = skip(bytes, cursor, |byte| !is_space(byte) && byte != b'>');
                    value = &bytes[cursor..end];
                    cursor = end;
                }
                is_short = is_short && is_short_value(value);
            }
            if !is_short {
                continue;
            }
            let is_link = tag.name.element == Element::A && tag.target == Target::Unchanged;
            if is_link && key.eq_ignore_ascii_case(b"href") {
                tag.target = Target::To(self.link(value, links));
            } else if tag.alt.is_none()
                && key.eq_ignore_ascii_case(b"alt")
                && tag.name.written.eq_ignore_ascii_case(b"img")
            {
                tag.alt = Some(value);
            } else if matches!(tag.name.element, Element::Td | Element::Th) && key.eq_ignore_ascii_case(b"colspan") {
                tag.column_span.get_or_insert_with(|| span(value, 1000).max(1));
            } else if matches!(tag.name.element, Element::Td | Element::Th) && key.eq_ignore_ascii_case(b"rowspan") {
                tag.row_span.get_or_insert_with(|| span(value, 65_534));
            } else if matches!(tag.name.element, Element::Ol | Element::Ul | Element::Li)
                && key.eq_ignore_ascii_case(b"type")
                && tag.marker.is_none()
            {
                tag.marker = Marker::from_type(&decoded(value));
            } else if tag.name.element == Element::Li && key.eq_ignore_ascii_case(b"data-type") {
                tag.task_item = value == b"taskItem";
            } else if tag.name.element == Element::Ul && key.eq_ignore_ascii_case(b"data-checked") && tag.marker.is_none() {
                tag.marker = match value {
                    b"true" => Some(Marker::Checked),
                    b"false" => Some(Marker::Unchecked),
                    _ => None,
                };
            } else if tag.name.element == Element::Li && key.eq_ignore_ascii_case(b"data-list") && tag.marker.is_none() {
                tag.marker = match value {
                    b"checked" => Some(Marker::Checked),
                    b"unchecked" => Some(Marker::Unchecked),
                    _ => None,
                };
            } else if (tag.name.element == Element::Ol && key.eq_ignore_ascii_case(b"start")
                || tag.name.element == Element::Li && key.eq_ignore_ascii_case(b"value"))
                && tag.ordinal.is_none()
            {
                tag.ordinal = std::str::from_utf8(&decoded(value)).ok().and_then(|value| value.trim().parse().ok());
            } else if tag.name.element == Element::Ol && key.eq_ignore_ascii_case(b"reversed") {
                tag.reversed = true;
            } else if tag.name.written.eq_ignore_ascii_case(b"input") && key.eq_ignore_ascii_case(b"type") {
                is_checkbox |= decoded(value).trim_ascii().eq_ignore_ascii_case(b"checkbox");
            } else if tag.name.written.eq_ignore_ascii_case(b"input") && key.eq_ignore_ascii_case(b"checked") {
                is_checked = true;
            } else if tag.name.written.eq_ignore_ascii_case(b"en-todo") && key.eq_ignore_ascii_case(b"checked") {
                is_checkbox = true;
                is_checked = decoded(value).trim_ascii().eq_ignore_ascii_case(b"true");
            } else if css.is_none() && key.eq_ignore_ascii_case(b"style") {
                css = Some(value);
            } else if key.eq_ignore_ascii_case(b"class") {
                let classes = decoded(value);
                if !self.sheet.is_empty() {
                    styled_classes.get_or_insert(value);
                }
                is_gutter |= gutters::has_gutter_class(&classes);
                if matches!(tag.name.element, Element::Ol | Element::Li) {
                    is_numbered_code |= super::numbered::is_code_number(tag.name.element, &classes);
                    geshi_classes = (tag.name.element == Element::Li).then_some(value);
                }
                for class in classes.split(|&byte| is_space(byte)) {
                    is_extra_copy |= is_extra_copy_class(class) || word::is_comment_mark(class);
                    task_class |= class == b"task-list-item";
                    if tag.name.element == Element::Li
                        && let Some(&[digit @ b'1'..=b'8']) = class.strip_prefix(b"ql-indent-")
                    {
                        tag.quill_indent = digit - b'0';
                    }
                }
            } else if tag.name.element == Element::Li && key.eq_ignore_ascii_case(b"data-task") {
                task = matches!(value, b"" | b"true");
            } else if tag.name.element == Element::Li && key.eq_ignore_ascii_case(b"data-task-checked") {
                task_checked = matches!(value, b"" | b"true");
            } else if key.eq_ignore_ascii_case(b"open") {
                is_open = true;
            } else if key.eq_ignore_ascii_case(b"data-line-number")
                && matches!(tag.name.element, Element::Td | Element::Th)
            {
                is_gutter = true;
            } else if hidden.is_none() && key.eq_ignore_ascii_case(b"hidden") {
                hidden = Some(!decoded(value).eq_ignore_ascii_case(b"until-found"));
            }
        }
        if task && task_class {
            tag.marker = Some(if task_checked { Marker::Checked } else { Marker::Unchecked });
        }
        if let Some(classes) = styled_classes {
            self.sheet.apply(tag.name.written, &decoded(classes), &mut tag.look);
        }
        let (displayed, makes_marker) =
            css.map(|css| self.css.apply(&decoded(css), &mut tag.look, &mut tag.marker)).unwrap_or((None, true));
        tag.is_hidden = displayed.map(|display| display == Display::Hidden).or(hidden).or(is_extra_copy.then_some(true)).unwrap_or(false);
        if tag.name.written.eq_ignore_ascii_case(b"dialog") && !is_open && displayed.is_none() {
            tag.is_hidden = true;
        }
        tag.is_hidden |= is_gutter || css.is_some_and(word::is_comment_list);
        tag.display = displayed.unwrap_or(Display::Inline);
        tag.makes_marker = makes_marker;
        is_checkbox |= tag.name.written.eq_ignore_ascii_case(b"en-todo");
        tag.checkbox = is_checkbox.then_some(is_checked);
        is_numbered_code |= geshi_classes
            .is_some_and(|classes| super::numbered::is_geshi_line(&decoded(classes), &bytes[cursor + 1..]));
        if is_numbered_code {
            match tag.name.element {
                Element::Li => tag.makes_marker = false,
                _ => tag.marker = Some(Marker::None),
            }
        }
        Some(cursor + 1)
    }

    fn link(&mut self, value: &[u8], links: &mut Vec<u8>) -> Option<Span> {
        let address = decoded(value);
        let is_accepted = match self.is_sanitized {
            true => is_safe(&address, &mut self.ask),
            false => address.len() <= LONGEST_VALUE,
        };
        is_accepted.then(|| {
            let start = links.len();
            links.extend_from_slice(&address);
            Span::from(start..links.len())
        })
    }

    pub fn markup_end(&self, start: usize) -> Option<usize> {
        let bytes = self.bytes;
        let &first = bytes.get(start + 1)?;
        if bytes[start..].starts_with(b"<!--") {
            return Some(comment_end(bytes, start + 4));
        }
        let closes_nothing = first == b'/' && bytes.get(start + 2).is_some_and(|byte| !byte.is_ascii_alphabetic());
        (first == b'!' || first == b'?' || closes_nothing)
            .then(|| find_byte(bytes, start + 2, b'>').map_or(bytes.len(), |end| end + 1))
    }

    pub fn hidden_end(&mut self, tag: &Tag, start: usize, links: &mut Vec<u8>) -> usize {
        match tag.name.element {
            Element::Head => self.head_end(start, links),
            _ => self.closing(tag.name.written, start),
        }
    }

    fn head_end(&mut self, start: usize, links: &mut Vec<u8>) -> usize {
        let mut cursor = start;
        while self.can_close
            && let Some(open) = find_byte(self.bytes, cursor, b'<')
        {
            if let Some(end) = self.markup_end(open) {
                cursor = end;
                continue;
            }
            let Some(found) = self.read(open, links) else {
                cursor = open + 1;
                continue;
            };
            let is_head = found.tag.name.element == Element::Head;
            if found.is_closing && is_head {
                return found.end;
            }
            if !found.is_closing && !found.tag.has(IN_HEAD) {
                return open;
            }
            cursor = match !found.is_closing && !is_head && found.tag.has(HIDDEN) {
                true => self.closing(found.tag.name.written, found.end),
                false => found.end,
            };
        }
        self.bytes.len()
    }

    pub fn inner_text(&mut self, name: &[u8], start: usize, longest: usize) -> Option<(Vec<u8>, usize)> {
        let bytes = self.bytes;
        let mut links = Vec::new();
        let mut text = Vec::new();
        let mut depth = 1;
        let mut cursor = start;
        let mut tags = 0;
        while tags < 32
            && let Some(open) = find_byte(bytes, cursor, b'<') {
            text.extend_from_slice(&bytes[cursor..open]);
            if text.len() > longest {
                return None;
            }
            if let Some(end) = self.markup_end(open) {
                cursor = end;
                continue;
            }
            tags += 1;
            let found = self.read(open, &mut links)?;
            cursor = found.end;
            if found.tag.name.written.eq_ignore_ascii_case(name) {
                if found.is_closing {
                    depth -= 1;
                    if depth == 0 {
                        return Some((text, cursor));
                    }
                } else {
                    depth += 1;
                }
            }
        }
        None
    }

    fn closing(&mut self, name: &[u8], start: usize) -> usize {
        let bytes = self.bytes;
        let mut cursor = start;
        while let Some(open) = find_byte(bytes, cursor, b'<') {
            cursor = open + 1;
            let name_end = open + 2 + name.len();
            let Some(&next) = bytes.get(name_end) else {
                break;
            };
            if bytes[open + 1] == b'/'
                && bytes[open + 2..name_end].eq_ignore_ascii_case(name)
                && (is_space(next) || next == b'>' || next == b'/')
            {
                if name.eq_ignore_ascii_case(b"style") {
                    self.sheet.read(&bytes[start..open]);
                }
                return find_byte(bytes, name_end, b'>').map_or(bytes.len(), |end| end + 1);
            }
        }
        self.can_close = false;
        bytes.len()
    }
}

pub(super) fn attribute<'a>(tag: &'a [u8], key: &[u8]) -> Option<&'a [u8]> {
    let mut rest = &tag[tag.iter().position(|&byte| is_space(byte) || byte == b'/')?..];
    loop {
        rest = &rest[rest.iter().position(|&byte| !is_space(byte) && byte != b'/')?..];
        let end = rest.iter().skip(1).position(|&byte| is_space(byte) || b"/>=".contains(&byte))? + 1;
        let (found, after) = rest.split_at(end);
        if found == b">" {
            return None;
        }
        rest = &after[after.iter().position(|&byte| !is_space(byte))?..];
        let mut value: &[u8] = b"";
        if rest[0] == b'=' {
            rest = &rest[1 + rest[1..].iter().position(|&byte| !is_space(byte))?..];
            let quote = rest[0];
            if quote == b'"' || quote == b'\'' {
                let close = rest[1..].iter().position(|&byte| byte == quote)? + 1;
                value = &rest[1..close];
                rest = &rest[close + 1..];
            } else {
                let close = rest.iter().position(|&byte| is_space(byte) || byte == b'>')?;
                value = &rest[..close];
                rest = &rest[close..];
            }
        }
        if found.eq_ignore_ascii_case(key) {
            return Some(value);
        }
    }
}

fn span(value: &[u8], limit: u16) -> u16 {
    let value = decoded(value);
    let value = &value[skip(&value, 0, is_space)..];
    let digits = value.strip_prefix(b"+").unwrap_or(value);
    if !digits.first().is_some_and(u8::is_ascii_digit) {
        return 1;
    }
    digits
        .iter()
        .take_while(|digit| digit.is_ascii_digit())
        .fold(0u16, |n, digit| n.saturating_mul(10).saturating_add(u16::from(digit - b'0')))
        .min(limit)
}

fn skip(bytes: &[u8], start: usize, accept: impl Fn(u8) -> bool) -> usize {
    find(bytes, start, |byte| !accept(byte)).unwrap_or(bytes.len())
}

fn name(bytes: &[u8], start: usize) -> Option<&[u8]> {
    let rest = bytes.get(start..)?;
    if !rest.first()?.is_ascii_alphabetic() {
        return None;
    }
    let length = rest.iter().take(LONGEST_NAME + 1).take_while(|&&byte| is_name_byte(byte)).count();
    (length <= LONGEST_NAME).then(|| &rest[..length])
}

fn is_short_value(value: &[u8]) -> bool {
    if value.len() <= LONGEST_VALUE {
        return true;
    }
    if value.len() > LONGEST_VALUE * 4 {
        return false;
    }
    let pairs = value.windows(2).filter(|pair| *pair == b"\r\n").count();
    count_letters(value) - pairs <= LONGEST_VALUE
}

pub(super) fn decoded(value: &[u8]) -> Cow<'_, [u8]> {
    if !has_any(value, *b"&\r") {
        return Cow::Borrowed(value);
    }
    let mut output = Vec::with_capacity(value.len());
    let mut start = 0;
    while let Some(mark) = find(value, start, |byte| matches!(byte, b'&' | b'\r')) {
        output.extend_from_slice(&value[start..mark]);
        start = if value[mark] == b'\r' {
            output.push(b'\n');
            after_cr(value, mark)
        } else if let Some((decoded, end)) = long_reference(value, mark) {
            output.extend_from_slice(decoded.as_bytes());
            end
        } else if let Some((letter, end)) = reference(value, mark, Place::Attribute) {
            output.extend_from_slice(letter.encode_utf8(&mut [0; 4]).as_bytes());
            end
        } else {
            output.push(b'&');
            mark + 1
        };
    }
    output.extend_from_slice(&value[start..]);
    Cow::Owned(output)
}

fn comment_end(bytes: &[u8], start: usize) -> usize {
    if bytes[start..].starts_with(b">") {
        return start + 1;
    }
    if bytes[start..].starts_with(b"->") {
        return start + 2;
    }
    let mut cursor = start;
    while let Some(dash) = find_byte(bytes, cursor, b'-') {
        let rest = &bytes[dash + 1..];
        if rest.starts_with(b"->") {
            return dash + 3;
        }
        if rest.starts_with(b"-!>") {
            return dash + 4;
        }
        cursor = dash + 1;
    }
    bytes.len()
}
