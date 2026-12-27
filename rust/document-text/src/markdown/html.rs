use super::text::{push_letter, starts_with};
use crate::scan::find;

#[derive(Clone, Copy, Eq, PartialEq)]
enum Tag {
    Pre,
    Breaking,
    Cell,
    Script,
    Style,
    Other,
}

const LONGEST_NAME: usize = 64;
const LONGEST_REFERENCE: usize = 32;
const LONGEST_NAMED_REFERENCE: usize = 8;

#[rustfmt::skip]
fn tag(name: &[u8]) -> Tag {
    const LONGEST: usize = 16;
    let mut lowercase = [0; LONGEST];
    let Some(lowercase) = lowercase.get_mut(..name.len()) else {
        return Tag::Other;
    };
    lowercase.copy_from_slice(name);
    lowercase.make_ascii_lowercase();
    match &*lowercase {
        b"pre" => Tag::Pre,
        b"address" | b"article" | b"aside" | b"blockquote" | b"br" | b"caption" | b"center" | b"dd" | b"details"
        | b"dialog" | b"div" | b"dl" | b"dt" | b"fieldset" | b"figcaption" | b"figure" | b"footer" | b"form" | b"h1"
        | b"h2" | b"h3" | b"h4" | b"h5" | b"h6" | b"header" | b"hr" | b"li" | b"main" | b"nav" | b"ol" | b"p"
        | b"section" | b"summary" | b"table" | b"tbody" | b"tfoot" | b"thead" | b"tr" | b"ul" => Tag::Breaking,
        b"td" | b"th" => Tag::Cell,
        b"script" => Tag::Script,
        b"style" => Tag::Style,
        _ => Tag::Other,
    }
}

fn letter(name: &[u8]) -> Option<char> {
    Some(match name {
        b"amp" => '&',
        b"lt" => '<',
        b"gt" => '>',
        b"quot" => '"',
        b"apos" => '\'',
        b"nbsp" => '\u{a0}',
        b"copy" => '©',
        b"reg" => '®',
        b"trade" => '™',
        b"mdash" => '—',
        b"ndash" => '–',
        b"hellip" => '…',
        b"middot" => '·',
        b"bull" => '•',
        b"times" => '×',
        b"deg" => '°',
        b"larr" => '←',
        b"rarr" => '→',
        b"laquo" => '«',
        b"raquo" => '»',
        b"lsquo" => '‘',
        b"rsquo" => '’',
        b"ldquo" => '“',
        b"rdquo" => '”',
        _ => return None,
    })
}

fn is_space(byte: u8) -> bool {
    matches!(byte, b' ' | b'\n' | b'\t' | b'\r' | b'\x0c')
}

struct Writer<Emit> {
    text: Vec<u8>,
    has_space: bool,
    is_code: bool,
    emit: Emit,
}

impl<Emit: FnMut(&[u8], bool)> Writer<Emit> {
    fn flush(&mut self) {
        if self.is_code {
            let end = self.text.iter().rposition(|byte| !b"\r\n".contains(byte));
            self.text.truncate(end.map_or(0, |last| last + 1));
        }
        if !self.text.is_empty() {
            (self.emit)(&self.text, self.is_code);
            self.text.clear();
        }
        self.has_space = false;
    }

    fn push(&mut self, byte: u8) {
        if self.is_code {
            if !self.text.is_empty() || !b"\r\n".contains(&byte) {
                self.text.push(byte);
            }
        } else if is_space(byte) {
            self.has_space = !self.text.is_empty();
        } else {
            self.push_space();
            self.text.push(byte);
        }
    }

    fn push_space(&mut self) {
        if self.has_space && !self.is_code {
            self.text.push(b' ');
            self.has_space = false;
        }
    }
}

struct Ends(Vec<(usize, Option<usize>)>);

impl Ends {
    fn new(html: &[u8]) -> Self {
        let mut ends: Vec<(usize, Option<usize>)> = Vec::new();
        let mut close = None;
        let mut double = None;
        let mut single = None;
        for (index, &byte) in html.iter().enumerate().rev() {
            let next = ends.last().and_then(|&(_, end)| end);
            let end = match byte {
                b'>' => {
                    close = Some(index + 1);
                    close
                }
                b'"' => double.replace(next).unwrap_or(close),
                b'\'' => single.replace(next).unwrap_or(close),
                _ => continue,
            };
            ends.push((index, end));
        }
        Self(ends)
    }

    fn after(&mut self, index: usize) -> Option<usize> {
        while self.0.last().is_some_and(|&(place, _)| place < index) {
            self.0.pop();
        }
        self.0.last()?.1
    }
}

pub(crate) fn blocks(html: &[u8], emit: impl FnMut(&[u8], bool)) {
    let mut writer = Writer { text: Vec::new(), has_space: false, is_code: false, emit };
    let mut ends = Ends::new(html);
    let mut index = 0;
    while let Some(&byte) = html.get(index) {
        if byte == b'<' {
            if let Some(end) = skipped(html, index) {
                index = end;
                continue;
            }
            let is_closing = html.get(index + 1) == Some(&b'/');
            let name = name(html, index + 1 + usize::from(is_closing));
            if let Some((tag, name_end)) = name
                && let Some(end) = ends.after(name_end)
            {
                index = end;
                match tag {
                    Tag::Script | Tag::Style if !is_closing => index = closing(html, tag, end),
                    Tag::Pre => {
                        writer.flush();
                        writer.is_code = !is_closing;
                    }
                    Tag::Breaking => writer.flush(),
                    Tag::Cell if !is_closing && !writer.is_code => {
                        writer.has_space |= !writer.text.is_empty();
                    }
                    _ => {}
                }
                continue;
            }
        } else if byte == b'&'
            && let Some((letter, end)) = numbered(html, index + 1)
        {
            let mut buffer = [0; 4];
            let bytes = letter.encode_utf8(&mut buffer).as_bytes();
            bytes.iter().for_each(|&byte| writer.push(byte));
            index = end;
            continue;
        } else if byte == b'&'
            && let Some((letter, end)) = named(html, index + 1)
        {
            writer.push_space();
            push_letter(&mut writer.text, letter);
            index = end;
            continue;
        }
        writer.push(byte);
        index += 1;
    }
    writer.flush();
}

fn find_mark(html: &[u8], start: usize, mark: &[u8]) -> usize {
    let rest = html.get(start..).unwrap_or_default();
    let found = rest.windows(mark.len()).position(|part| part == mark);
    found.map_or(html.len(), |place| start + place + mark.len())
}

fn skipped(html: &[u8], index: usize) -> Option<usize> {
    let rest = &html[index..];
    if rest.starts_with(b"<!--") {
        return Some(find_mark(html, index + 4, b"-->"));
    }
    if rest.starts_with(b"<?") {
        return Some(find_mark(html, index + 2, b"?>"));
    }
    if rest.starts_with(b"<![CDATA[") {
        return Some(find_mark(html, index + 9, b"]]>"));
    }
    let is_declaration = rest.starts_with(b"<!") && rest.get(2).is_some_and(u8::is_ascii_alphabetic);
    is_declaration.then(|| find_mark(html, index + 2, b">"))
}

fn name(html: &[u8], start: usize) -> Option<(Tag, usize)> {
    let rest = html.get(start..)?;
    if !rest.first()?.is_ascii_alphabetic() {
        return None;
    }
    let length = rest
        .iter()
        .take(LONGEST_NAME + 1)
        .take_while(|&&byte| byte.is_ascii_alphanumeric() || byte == b'-' || byte == b':')
        .count();
    (length <= LONGEST_NAME).then(|| (tag(&rest[..length]), start + length))
}

fn closing(html: &[u8], tag: Tag, start: usize) -> usize {
    let mut index = start;
    while let Some(mark) = find(html, index, |byte| byte == b'<') {
        index = mark + 1;
        if !starts_with(html, index, b"/") {
            continue;
        }
        index += 1;
        if let Some((found, end)) = name(html, index)
            && found == tag
        {
            return find_mark(html, end, b">");
        }
    }
    html.len()
}

fn numbered(html: &[u8], start: usize) -> Option<(char, usize)> {
    if html.get(start) != Some(&b'#') {
        return None;
    }
    let is_hex = matches!(html.get(start + 1), Some(b'x' | b'X'));
    let radix = if is_hex { 16 } else { 10 };
    let mut digits = start + 1 + usize::from(is_hex);
    digits += usize::from(html.get(digits) == Some(&b'+'));
    let mut value: u32 = 0;
    let mut end = digits;
    while *html.get(end)? != b';' {
        if end >= start + LONGEST_REFERENCE {
            return None;
        }
        let digit = char::from(html[end]).to_digit(radix)?;
        value = value.checked_mul(radix)?.checked_add(digit)?;
        end += 1;
    }
    let letter = char::from_u32(value).filter(|&letter| letter != '\0')?;
    Some((letter, end + 1))
}

fn named(html: &[u8], start: usize) -> Option<(char, usize)> {
    let rest = html.get(start..)?;
    let length = rest.iter().take(LONGEST_NAMED_REFERENCE + 1).position(|&byte| byte == b';')?;
    let first = rest.iter().position(|&byte| byte != 0)?;
    let letter = letter(rest.get(first..length)?)?;
    Some((letter, start + length + 1))
}
