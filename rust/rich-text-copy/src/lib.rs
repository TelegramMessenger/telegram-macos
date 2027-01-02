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

const ALLOWED: [bool; 256] = {
    let mut table = [false; 256];
    let mut b = b'!';
    while b <= b'~' {
        table[b as usize] = !matches!(b, b'"' | b'<' | b'>' | b'\\' | b'^' | b'`' | b'{' | b'|' | b'}');
        b += 1;
    }
    table
};

const PLAIN: [bool; 256] = {
    let mut table = [false; 256];
    let mut b = b' ';
    while b <= b'~' {
        table[b as usize] = !matches!(b, b'"' | b'&' | b'<' | b'>' | b'\\' | b'{' | b'}');
        b += 1;
    }
    table
};

#[inline]
fn valid_scheme(url: &str) -> bool {
    let bytes = url.as_bytes();
    let limit = bytes.len().min(8);
    let Some(colon) = bytes[..limit].iter().position(|&b| b == b':') else { return false };
    match colon {
        2 => bytes[..2].eq_ignore_ascii_case(b"tg"),
        3 => bytes[..3].eq_ignore_ascii_case(b"ton") || bytes[..3].eq_ignore_ascii_case(b"tel"),
        4 => bytes[..4].eq_ignore_ascii_case(b"http"),
        5 => bytes[..5].eq_ignore_ascii_case(b"https"),
        6 => bytes[..6].eq_ignore_ascii_case(b"mailto"),
        7 => bytes[..7].eq_ignore_ascii_case(b"tonsite"),
        _ => false,
    }
}

fn encoded_len(url: &str) -> usize {
    if url.len() > LIMIT {
        return LIMIT + 1;
    }
    url.len() + 2 * url.bytes().filter(|&b| !ALLOWED[b as usize]).count()
}

#[derive(Clone, Copy)]
struct Link<'a> {
    url: &'a str,
    bytes: usize,
}

impl Link<'_> {
    fn append(self, out: &mut String, html: bool) {
        let bytes = self.url.as_bytes();
        if self.bytes == bytes.len() && (!html || !bytes.contains(&b'&')) {
            out.push_str(self.url);
            return;
        }
        const HEX: &[u8; 16] = b"0123456789ABCDEF";
        let mut i = 0;
        while i < bytes.len() {
            let start = i;
            if html {
                while i < bytes.len() && ALLOWED[bytes[i] as usize] && bytes[i] != b'&' {
                    i += 1;
                }
            } else {
                while i < bytes.len() && ALLOWED[bytes[i] as usize] {
                    i += 1;
                }
            }
            if i > start {
                out.push_str(&self.url[start..i]);
            }
            if i >= bytes.len() {
                break;
            }
            let byte = bytes[i];
            if html && byte == b'&' {
                out.push_str("&amp;");
            } else {
                out.push('%');
                out.push(HEX[(byte >> 4) as usize] as char);
                out.push(HEX[(byte & 15) as usize] as char);
            }
            i += 1;
        }
    }
}

#[inline]
fn utf8_non_ascii_step(bytes: &[u8], pos: usize) -> Option<(usize, isize)> {
    let b0 = bytes[pos];
    if b0 < 0x80 {
        return None;
    }
    if b0 < 0xE0 {
        let b1 = bytes[pos + 1];
        if b0 == 0xC2 && b1 < 0xA0 {
            return None;
        }
        Some((2, 1))
    } else if b0 < 0xF0 {
        if b0 == 0xE2 && bytes[pos + 1] == 0x80 && matches!(bytes[pos + 2], 0xA8 | 0xA9) {
            return None;
        }
        Some((3, 1))
    } else {
        Some((4, 2))
    }
}

#[inline]
fn flush_marks<'a>(
    changed: &mut bool,
    styled: &mut bool,
    link: &mut Option<Link<'a>>,
    active: Active,
    entries: &mut [Entry],
    marks: &[Mark<'a>],
    html: &mut html::Html,
) {
    if !*changed {
        return;
    }
    if !*styled {
        *styled = active.iter().any(Option::is_some);
    }
    *link = active[2].and_then(|id| {
        let entry = &mut entries[id];
        match marks[entry.index].1 {
            Style::Link(url) => Some(Link { url, bytes: *entry.link_bytes.get_or_insert_with(|| encoded_len(url)) }),
            _ => None,
        }
    });
    html.set_marks(active, *link);
    *changed = false;
}

pub fn copy(text: &str, marks: &[Mark<'_>]) -> RichTextCopy {
    let mut entries = Vec::with_capacity(marks.len());
    let mut prev_start = isize::MIN;
    let mut sorted = true;
    for (index, (range, style)) in marks.iter().enumerate() {
        if range.is_empty() || range.end <= 0 || range.start >= text.len() as isize {
            continue;
        }
        if matches!(style, Style::Link(url) if !valid_scheme(url)) {
            continue;
        }
        if range.start < prev_start {
            sorted = false;
        }
        prev_start = range.start;
        entries.push(Entry { index, previous: None, link_bytes: None });
    }
    if !sorted {
        entries.sort_unstable_by_key(|e| (marks[e.index].0.start, e.index));
    }

    let mut html = html::Html::new(text.len());
    let mut rtf = rtf::Rtf::new(text.len());
    let mut active: Active = [None; 8];
    let mut next = 0;
    let mut boundary = entries.first().map_or(isize::MAX, |e| marks[e.index].0.start);
    let mut offset = 0isize;
    let mut after_cr = false;
    let mut changed = true;
    let mut styled = false;
    let mut link = None;
    let bytes = text.as_bytes();
    let mut pos = 0usize;
    while pos < bytes.len() {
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
        let b = bytes[pos];
        let first_step = if PLAIN[b as usize] {
            Some((1usize, 1isize, false))
        } else if b >= 0x80 {
            utf8_non_ascii_step(bytes, pos).map(|(len, units)| (len, units, true))
        } else {
            None
        };
        if let Some((len, units, mut non_ascii)) = first_step {
            after_cr = false;
            flush_marks(&mut changed, &mut styled, &mut link, active, &mut entries, marks, &mut html);
            let start = pos;
            pos += len;
            offset += units;
            while pos < bytes.len() && offset < boundary {
                let nb = bytes[pos];
                if PLAIN[nb as usize] {
                    pos += 1;
                    offset += 1;
                } else if nb >= 0x80 {
                    let Some((next_len, next_units)) = utf8_non_ascii_step(bytes, pos) else {
                        break;
                    };
                    non_ascii = true;
                    pos += next_len;
                    offset += next_units;
                } else {
                    break;
                }
            }
            let slice = &text[start..pos];
            html.plain(slice);
            if non_ascii {
                rtf.mixed(slice, &active, link);
            } else {
                rtf.plain(slice, &active, link);
            }
            continue;
        }
        if b < 0x80 {
            offset += 1;
            pos += 1;
            let skip_lf = after_cr && b == b'\n';
            after_cr = b == b'\r';
            if skip_lf {
                continue;
            }
            match b {
                b'\n' | 0x0b | 0x0c | b'\r' => {
                    flush_marks(&mut changed, &mut styled, &mut link, active, &mut entries, marks, &mut html);
                    html.push_newline();
                    rtf.push_newline(&active);
                }
                b'\t' => {
                    flush_marks(&mut changed, &mut styled, &mut link, active, &mut entries, marks, &mut html);
                    html.push_ascii(b);
                    rtf.push_tab(&active, link);
                }
                b'&' | b'<' | b'>' | b'"' => {
                    flush_marks(&mut changed, &mut styled, &mut link, active, &mut entries, marks, &mut html);
                    html.push_escape(b);
                    rtf.push_ascii(b, &active, link);
                }
                b'\\' | b'{' | b'}' => {
                    flush_marks(&mut changed, &mut styled, &mut link, active, &mut entries, marks, &mut html);
                    html.push_ascii(b);
                    rtf.push_escape(b, &active, link);
                }
                _ => {}
            }
            continue;
        }
        after_cr = false;
        if b < 0xE0 {
            let b1 = bytes[pos + 1];
            pos += 2;
            offset += 1;
            if b1 == 0x85 {
                flush_marks(&mut changed, &mut styled, &mut link, active, &mut entries, marks, &mut html);
                html.push_newline();
                rtf.push_newline(&active);
            }
        } else {
            pos += 3;
            offset += 1;
            flush_marks(&mut changed, &mut styled, &mut link, active, &mut entries, marks, &mut html);
            html.push_newline();
            rtf.push_newline(&active);
        }
    }
    RichTextCopy { html: html.finish(), rtf: rtf.finish(), is_styled: styled }
}
