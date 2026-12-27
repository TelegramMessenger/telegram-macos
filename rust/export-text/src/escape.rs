use std::borrow::Cow;

const BLOCK: usize = 32;
const SLOT: usize = 8;

struct Table {
    slots: [[u8; SLOT]; 256],
    lengths: [u8; 256],
}

impl Table {
    const fn new(marks: &[(u8, &str)]) -> Self {
        let mut table = Self { slots: [[0; SLOT]; 256], lengths: [1; 256] };
        let mut byte = 0;
        while byte < 256 {
            table.slots[byte][0] = byte as u8;
            byte += 1;
        }
        let mut index = 0;
        while index < marks.len() {
            let (mark, replacement) = (marks[index].0 as usize, marks[index].1.as_bytes());
            let mut offset = 0;
            while offset < replacement.len() {
                table.slots[mark][offset] = replacement[offset];
                offset += 1;
            }
            table.lengths[mark] = replacement.len() as u8;
            index += 1;
        }
        table
    }
}

#[inline(always)]
fn has(block: &[u8; BLOCK], is_mark: impl Fn(u8) -> bool) -> bool {
    block.iter().fold(0, |found, &byte| found | u8::from(is_mark(byte))) != 0
}

#[inline(always)]
fn replace(text: &[u8], table: &Table, is_mark: impl Fn(u8) -> bool, out: &mut Vec<u8>) {
    let (blocks, rest) = text.as_chunks::<BLOCK>();
    let mut copied = 0;
    for (index, block) in blocks.iter().enumerate() {
        if has(block, &is_mark) {
            let start = index * BLOCK;
            out.extend_from_slice(&text[copied..start]);
            rewrite(block, table, out);
            copied = start + BLOCK;
        }
    }
    out.extend_from_slice(&text[copied..text.len() - rest.len()]);
    rewrite(rest, table, out);
}

#[inline(always)]
fn rewrite(bytes: &[u8], table: &Table, out: &mut Vec<u8>) {
    let mut fixed = [0; BLOCK * SLOT];
    let mut end = 0;
    for &byte in bytes {
        if let Some(slot) = fixed.get_mut(end..end + SLOT) {
            slot.copy_from_slice(&table.slots[usize::from(byte)]);
        }
        end += usize::from(table.lengths[usize::from(byte)]);
    }
    out.extend_from_slice(&fixed[..end]);
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Marks {
    Page,
    Lines,
    Rich,
    Attribute,
    Path,
    Script,
}

static PAGE: Table = Table::new(&[(b'&', "&amp;"), (b'<', "&lt;"), (b'>', "&gt;"), (b'"', "&quot;")]);
static LINES: Table = Table::new(&[(b'&', "&amp;"), (b'<', "&lt;"), (b'>', "&gt;"), (b'"', "&quot;"), (b'\n', "<br>")]);
static RICH: Table = Table::new(&[(b'&', "&amp;"), (b'<', "&lt;"), (b'>', "&gt;")]);
static ATTRIBUTE: Table =
    Table::new(&[(b'&', "&amp;"), (b'<', "&lt;"), (b'>', "&gt;"), (b'"', "&quot;"), (b'\'', "&#39;")]);
static PATH: Table =
    Table::new(&[(b'&', "&amp;"), (b'<', "&lt;"), (b'>', "&gt;"), (b'"', "&quot;"), (b'%', "%25"), (b'#', "%23")]);
static SCRIPT: Table = Table::new(&[
    (b'\\', "\\\\"),
    (b'\'', "\\'"),
    (b'"', "\\\""),
    (b'\n', "\\n"),
    (b'\r', "\\r"),
    (b'<', "\\x3C"),
    (b'>', "\\x3E"),
]);
static JSON: Table = json_table();

const fn json_table() -> Table {
    let mut table = Table::new(&[
        (b'"', "\\\""),
        (b'\\', "\\\\"),
        (b'/', "\\/"),
        (0x08, "\\b"),
        (b'\t', "\\t"),
        (b'\n', "\\n"),
        (0x0C, "\\f"),
        (b'\r', "\\r"),
    ]);
    let mut byte = 0;
    while byte < 0x20 {
        if table.lengths[byte] == 1 {
            let digit = b"0123456789abcdef"[byte % 16];
            table.slots[byte] = [b'\\', b'u', b'0', b'0', b'0' + (byte / 16) as u8, digit, 0, 0];
            table.lengths[byte] = 6;
        }
        byte += 1;
    }
    table
}

fn is_page_mark(byte: u8) -> bool {
    (byte == b'&') | (byte == b'<') | (byte == b'>') | (byte == b'"')
}

fn write_html(text: &[u8], table: &Table, is_mark: impl Fn(u8) -> bool, out: &mut Vec<u8>) {
    let (blocks, rest) = text.as_chunks::<BLOCK>();
    if blocks.iter().any(|block| has(block, &is_mark)) || rest.iter().any(|&b| is_mark(b)) {
        replace(text, table, is_mark, out);
    } else {
        out.extend_from_slice(text);
    }
}

impl Marks {
    fn table(self) -> &'static Table {
        match self {
            Self::Page => &PAGE,
            Self::Lines => &LINES,
            Self::Rich => &RICH,
            Self::Attribute => &ATTRIBUTE,
            Self::Path => &PATH,
            Self::Script => &SCRIPT,
        }
    }

    fn find_long(self, text: &str) -> Option<(usize, usize, &'static str)> {
        match self {
            Self::Lines => {
                let mut returns = text.match_indices('\r').map(|(at, _)| at);
                returns.find(|at| text.as_bytes().get(at + 1) == Some(&b'\n')).map(|at| (at, 2, "<br>"))
            }
            Self::Script => text.find(['\u{2028}', '\u{2029}']).map(|at| {
                let is_line = text[at..].starts_with('\u{2028}');
                (at, 3, if is_line { "\\u2028" } else { "\\u2029" })
            }),
            _ => None,
        }
    }

    fn write_short(self, text: &str, out: &mut Vec<u8>) {
        let (text, table) = (text.as_bytes(), self.table());
        match self {
            Self::Page => write_html(text, table, is_page_mark, out),
            Self::Lines => replace(text, table, |byte| is_page_mark(byte) | (byte == b'\n'), out),
            Self::Rich => replace(text, table, |byte| (byte == b'&') | (byte == b'<') | (byte == b'>'), out),
            Self::Attribute => replace(text, table, |byte| is_page_mark(byte) | (byte == b'\''), out),
            Self::Path => write_html(text, table, |byte| is_page_mark(byte) | (byte == b'%') | (byte == b'#'), out),
            Self::Script => {
                replace(text, table, |byte| matches!(byte, b'\\' | b'\'' | b'"' | b'\n' | b'\r' | b'<' | b'>'), out)
            }
        }
    }

    pub(crate) fn write(self, mut text: &str, out: &mut Vec<u8>) {
        while let Some((at, length, replacement)) = self.find_long(text) {
            self.write_short(&text[..at], out);
            out.extend_from_slice(replacement.as_bytes());
            text = &text[at + length..];
        }
        self.write_short(text, out);
    }
}

pub fn escape(text: &str, marks: Marks) -> Cow<'_, [u8]> {
    let lengths = &marks.table().lengths;
    let length = text.bytes().map(|byte| usize::from(lengths[usize::from(byte)])).sum();
    if length == text.len() && marks.find_long(text).is_none() {
        return text.as_bytes().into();
    }
    let mut out = Vec::with_capacity(length);
    marks.write(text, &mut out);
    out.into()
}

pub(crate) fn write_json(text: &str, out: &mut Vec<u8>) {
    out.push(b'"');
    let is_mark = |byte| (byte < 0x20) | (byte == b'"') | (byte == b'\\') | (byte == b'/');
    replace(text.as_bytes(), &JSON, is_mark, out);
    out.push(b'"');
}
