#![forbid(unsafe_code)]

mod html;
mod rtf;

use std::ops::Range;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Style<'a> {
    Quote,
    Pre,
    Link(&'a str),
    Bold,
    Italic,
    Underline,
    Strikethrough,
    Code,
}

impl Style<'_> {
    fn depth(self) -> usize {
        match self {
            Self::Quote => 0,
            Self::Pre => 1,
            Self::Link(_) => 2,
            Self::Bold => 3,
            Self::Italic => 4,
            Self::Underline => 5,
            Self::Strikethrough => 6,
            Self::Code => 7,
        }
    }
}

pub struct RichTextCopy {
    pub html: String,
    pub rtf: String,
    pub is_styled: bool,
}

const LIMIT: usize = 1 << 20;
type Active = [Option<usize>; 8];
type Mark<'a> = (Range<isize>, Style<'a>);

struct Entry {
    index: usize,
    previous: Option<usize>,
    link_bytes: Option<usize>,
}

fn allowed(byte: u8) -> bool {
    byte.is_ascii_graphic() && !b"\"<>\\^\x60{|}".contains(&byte)
}

fn valid_scheme(url: &str) -> bool {
    let Some(colon) = url.bytes().take(8).position(|b| b == b':') else { return false };
    ["http", "https", "tg", "ton", "tonsite", "mailto", "tel"].iter().any(|s| url[..colon].eq_ignore_ascii_case(s))
}

fn encoded_len(url: &str) -> usize {
    if url.len() > LIMIT {
        return LIMIT + 1;
    }
    url.len() + 2 * url.bytes().filter(|&b| !allowed(b)).count()
}

#[derive(Clone, Copy)]
struct Link<'a> {
    url: &'a str,
    bytes: usize,
}

impl Link<'_> {
    fn append(self, out: &mut String, html: bool) {
        if self.bytes == self.url.len() && (!html || !self.url.contains('&')) {
            out.push_str(self.url);
            return;
        }
        const HEX: &[u8] = b"0123456789ABCDEF";
        for byte in self.url.bytes() {
            if html && byte == b'&' {
                out.push_str("&amp;");
            } else if allowed(byte) {
                out.push(byte as char);
            } else {
                out.push('%');
                out.push(HEX[(byte >> 4) as usize] as char);
                out.push(HEX[(byte & 15) as usize] as char);
            }
        }
    }
}

pub fn copy(text: &str, marks: &[Mark<'_>]) -> RichTextCopy {
    let mut entries = Vec::new();
    for (index, (range, style)) in marks.iter().enumerate() {
        if range.is_empty() || range.end <= 0 || range.start >= text.len() as isize {
            continue;
        }
        if matches!(style, Style::Link(url) if !valid_scheme(url)) {
            continue;
        }
        entries.push(Entry { index, previous: None, link_bytes: None });
    }
    entries.sort_unstable_by_key(|e| (marks[e.index].0.start, e.index));

    let mut html = html::Html::new(text.len());
    let mut rtf = rtf::Rtf::new(text.len());
    let mut active: Active = [None; 8];
    let mut next = 0;
    let mut boundary = entries.first().map_or(isize::MAX, |e| marks[e.index].0.start);
    let mut offset = 0;
    let mut after_cr = false;
    let mut changed = true;
    let mut styled = false;
    let mut link = None;
    let mut chars = text.chars();
    while let Some(scalar) = chars.next() {
        if offset >= boundary {
            let old = active;
            while let Some(entry) = entries.get_mut(next) {
                let (range, style) = &marks[entry.index];
                if range.start > offset {
                    break;
                }
                entry.previous = active[style.depth()].replace(next);
                next += 1;
            }
            boundary = entries.get(next).map_or(isize::MAX, |e| marks[e.index].0.start);
            for slot in &mut active {
                while let Some(id) = *slot {
                    let end = marks[entries[id].index].0.end;
                    if end > offset {
                        boundary = boundary.min(end);
                        break;
                    }
                    *slot = entries[id].previous;
                }
            }
            if old != active {
                rtf.end_group();
                changed = true;
            }
        }
        offset += scalar.len_utf16() as isize;
        let skip_lf = after_cr && scalar == '\n';
        after_cr = scalar == '\r';
        let c = match scalar {
            '\n' if skip_lf => continue,
            '\n' | '\u{b}' | '\u{c}' | '\r' | '\u{85}' | '\u{2028}' | '\u{2029}' => '\n',
            '\t' | ' '..='~' | '\u{a0}'.. => scalar,
            _ => continue,
        };
        if changed {
            styled |= active.iter().any(Option::is_some);
            link = active[2].and_then(|id| {
                let entry = &mut entries[id];
                match marks[entry.index].1 {
                    Style::Link(url) => {
                        Some(Link { url, bytes: *entry.link_bytes.get_or_insert_with(|| encoded_len(url)) })
                    }
                    _ => None,
                }
            });
            html.set_marks(active, link);
            changed = false;
        }
        html.push(c);
        rtf.push(c, &active, link);
        if c.is_ascii_graphic() && boundary - offset >= 8 {
            let rest = chars.as_str();
            let limit = rest.len().min((boundary - offset) as usize);
            let len = rest.as_bytes()[..limit]
                .iter()
                .take_while(|&&byte| {
                    matches!(byte, b' '..=b'~') && !matches!(byte, b'"' | b'&' | b'<' | b'>' | b'\\' | b'{' | b'}')
                })
                .count();
            if len > 0 {
                html.plain(&rest[..len]);
                rtf.plain(&rest[..len]);
                offset += len as isize;
                chars = rest[len..].chars();
            }
        }
    }
    RichTextCopy { html: html.finish(), rtf: rtf.finish(), is_styled: styled }
}
