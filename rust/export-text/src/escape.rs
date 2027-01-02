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
    block.iter().fold(0u8, |found, &byte| found | u8::from(is_mark(byte))) != 0
}

#[inline(always)]
fn find_block(text: &[u8], is_mark: impl Fn(u8) -> bool) -> Option<usize> {
    let (blocks, rest) = text.as_chunks::<BLOCK>();
    for (index, block) in blocks.iter().enumerate() {
        if has(block, &is_mark) {
            return Some(index * BLOCK);
        }
    }
    let has_rest = rest.iter().fold(0u8, |found, &byte| found | u8::from(is_mark(byte))) != 0;
    has_rest.then_some(text.len() - rest.len())
}

#[inline(always)]
fn block_has_ls(block: &[u8; BLOCK]) -> bool {
    let mut found = 0u8;
    for i in 0..BLOCK - 2 {
        found |= u8::from(
            (block[i] == 0xE2) & (block[i + 1] == 0x80) & ((block[i + 2] == 0xA8) | (block[i + 2] == 0xA9)),
        );
    }
    found != 0
}

#[inline(always)]
fn find_first_script(bytes: &[u8]) -> Option<usize> {
    let (blocks, rest) = bytes.as_chunks::<BLOCK>();
    for (index, block) in blocks.iter().enumerate() {
        if has(block, |b| is_script_mark(b) | (b == 0xE2)) {
            let start = index * BLOCK;
            if has(block, is_script_mark) || block_has_ls(block) {
                return Some(start);
            }
            if (block[BLOCK - 2] == 0xE2 && line_sep_at(bytes, start + BLOCK - 2).is_some())
                || (block[BLOCK - 1] == 0xE2 && line_sep_at(bytes, start + BLOCK - 1).is_some())
            {
                return Some(start);
            }
        }
    }
    let start = bytes.len() - rest.len();
    rest.iter()
        .enumerate()
        .any(|(offset, &byte)| is_script_mark(byte) || (byte == 0xE2 && line_sep_at(bytes, start + offset).is_some()))
        .then_some(start)
}

#[inline(always)]
fn find_seq(
    bytes: &[u8],
    lead: u8,
    width: usize,
    match_at: impl Fn(&[u8], usize) -> Option<&'static str>,
) -> Option<(usize, usize, &'static str)> {
    let mut from = 0;
    while let Some(end) = bytes.len().checked_sub(width - 1).filter(|&end| from < end) {
        let Some(block) = find_block(&bytes[from..end], |b| b == lead) else {
            return None;
        };
        let search = from + block;
        let at = search + bytes[search..end].iter().position(|&b| b == lead)?;
        if let Some(replacement) = match_at(bytes, at) {
            return Some((at, width, replacement));
        }
        from = at + 1;
    }
    None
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

#[inline(always)]
fn is_page_mark(byte: u8) -> bool {
    (byte == b'&') | (byte == b'<') | (byte == b'>') | (byte == b'"')
}

#[inline(always)]
fn is_lines_mark(byte: u8) -> bool {
    is_page_mark(byte) | (byte == b'\n')
}

#[inline(always)]
fn is_rich_mark(byte: u8) -> bool {
    (byte == b'&') | (byte == b'<') | (byte == b'>')
}

#[inline(always)]
fn is_attribute_mark(byte: u8) -> bool {
    is_page_mark(byte) | (byte == b'\'')
}

#[inline(always)]
fn is_path_mark(byte: u8) -> bool {
    is_page_mark(byte) | (byte == b'%') | (byte == b'#')
}

#[inline(always)]
fn is_script_mark(byte: u8) -> bool {
    (byte == b'\\') | (byte == b'\'') | (byte == b'"') | (byte == b'\n') | (byte == b'\r') | (byte == b'<') | (byte == b'>')
}

#[inline(always)]
fn is_json_mark(byte: u8) -> bool {
    (byte < 0x20) | (byte == b'"') | (byte == b'\\') | (byte == b'/')
}

#[inline(always)]
fn line_sep_at(bytes: &[u8], at: usize) -> Option<&'static str> {
    if bytes.get(at + 1) != Some(&0x80) {
        return None;
    }
    match bytes.get(at + 2) {
        Some(0xA8) => Some("\\u2028"),
        Some(0xA9) => Some("\\u2029"),
        _ => None,
    }
}

impl Marks {
    #[cfg(test)]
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

    fn find_long(self, bytes: &[u8]) -> Option<(usize, usize, &'static str)> {
        match self {
            Self::Lines => find_seq(bytes, b'\r', 2, |b, at| (b[at + 1] == b'\n').then_some("<br>")),
            Self::Script => find_seq(bytes, 0xE2, 3, line_sep_at),
            _ => None,
        }
    }

    fn first_mark(self, bytes: &[u8]) -> Option<usize> {
        match self {
            Self::Page => find_block(bytes, is_page_mark),
            Self::Lines => find_block(bytes, is_lines_mark),
            Self::Rich => find_block(bytes, is_rich_mark),
            Self::Attribute => find_block(bytes, is_attribute_mark),
            Self::Path => find_block(bytes, is_path_mark),
            Self::Script => find_first_script(bytes),
        }
    }

    fn write_short(self, text: &[u8], out: &mut Vec<u8>) {
        let table = match self {
            Self::Page => &PAGE,
            Self::Lines => &LINES,
            Self::Rich => &RICH,
            Self::Attribute => &ATTRIBUTE,
            Self::Path => &PATH,
            Self::Script => &SCRIPT,
        };
        match self {
            Self::Page => replace(text, table, is_page_mark, out),
            Self::Lines => replace(text, table, is_lines_mark, out),
            Self::Rich => replace(text, table, is_rich_mark, out),
            Self::Attribute => replace(text, table, is_attribute_mark, out),
            Self::Path => replace(text, table, is_path_mark, out),
            Self::Script => replace(text, table, is_script_mark, out),
        }
    }

    fn write_bytes(self, mut bytes: &[u8], out: &mut Vec<u8>) {
        while let Some((at, length, replacement)) = self.find_long(bytes) {
            self.write_short(&bytes[..at], out);
            out.extend_from_slice(replacement.as_bytes());
            bytes = &bytes[at + length..];
        }
        self.write_short(bytes, out);
    }

    pub(crate) fn write(self, text: &str, out: &mut Vec<u8>) {
        self.write_bytes(text.as_bytes(), out);
    }
}

pub fn escape(text: &str, marks: Marks) -> Cow<'_, [u8]> {
    let bytes = text.as_bytes();
    let Some(first) = marks.first_mark(bytes) else {
        return bytes.into();
    };
    let first = if marks == Marks::Lines && first > 0 && bytes[first - 1] == b'\r' {
        first - 1
    } else {
        first
    };
    let mut out = Vec::with_capacity(bytes.len().saturating_add((bytes.len() >> 4).max(16)));
    out.extend_from_slice(&bytes[..first]);
    marks.write_bytes(&bytes[first..], &mut out);
    out.into()
}

pub(crate) fn write_json(text: &str, out: &mut Vec<u8>) {
    out.push(b'"');
    let bytes = text.as_bytes();
    if let Some(first) = find_block(bytes, is_json_mark) {
        out.extend_from_slice(&bytes[..first]);
        replace(&bytes[first..], &JSON, is_json_mark, out);
    } else {
        out.extend_from_slice(bytes);
    }
    out.push(b'"');
}

#[cfg(test)]
mod tests {
    use super::*;

    fn reference_escape(text: &str, marks: Marks) -> Vec<u8> {
        let mut out = Vec::with_capacity(text.len());
        let mut rest = text;
        let table = marks.table();
        let find_old = |s: &str| match marks {
            Marks::Lines => s.find("\r\n").map(|at| (at, 2, "<br>")),
            Marks::Script => s.find(['\u{2028}', '\u{2029}']).map(|at| {
                let is_line = s[at..].starts_with('\u{2028}');
                (at, 3, if is_line { "\\u2028" } else { "\\u2029" })
            }),
            _ => None,
        };
        while let Some((at, len, repl)) = find_old(rest) {
            for &b in rest[..at].as_bytes() {
                let l = usize::from(table.lengths[usize::from(b)]);
                out.extend_from_slice(&table.slots[usize::from(b)][..l]);
            }
            out.extend_from_slice(repl.as_bytes());
            rest = &rest[at + len..];
        }
        for &b in rest.as_bytes() {
            let l = usize::from(table.lengths[usize::from(b)]);
            out.extend_from_slice(&table.slots[usize::from(b)][..l]);
        }
        out
    }

    #[test]
    fn fast_scan_borrows_clean_and_false_positive_inputs() {
        let clean = "a".repeat(80);
        let cr_only = format!("{}\r{}\r", "a".repeat(31), "b".repeat(40));
        let e2_only = format!("{}—{}…{}“”", "a".repeat(30), "b".repeat(31), "c".repeat(31));
        for marks in [Marks::Page, Marks::Lines, Marks::Rich, Marks::Attribute, Marks::Path, Marks::Script] {
            assert!(matches!(escape("", marks), Cow::Borrowed(b"")));
            assert!(matches!(escape("plain", marks), Cow::Borrowed(b"plain")));
            assert!(matches!(escape(&clean, marks), Cow::Borrowed(_)));
        }
        assert!(matches!(escape(&cr_only, Marks::Lines), Cow::Borrowed(_)));
        assert!(matches!(escape(&e2_only, Marks::Script), Cow::Borrowed(_)));
    }

    #[test]
    fn fast_scan_matches_reference_across_block_boundaries() {
        let mut inputs = vec![
            "".to_string(),
            "\r".to_string(),
            "\r\n".to_string(),
            "\r\r\n".to_string(),
            "—".to_string(),
            "\u{2028}".to_string(),
            "\u{2029}".to_string(),
            format!("{}\r\n{}", "a".repeat(31), "b".repeat(40)),
            format!("{}\r{}\r\n{}", "a".repeat(31), "b".repeat(40), "c".repeat(10)),
            format!("{}\u{2028}{}", "a".repeat(30), "b".repeat(35)),
            format!("{}\u{2029}{}", "a".repeat(31), "b".repeat(35)),
            format!("{}—{}\u{2028}{}", "a".repeat(30), "b".repeat(32), "c".repeat(35)),
            format!("{}…{}\u{2029}{}", "a".repeat(31), "b".repeat(31), "c".repeat(5)),
        ];
        for place in [0, 15, 29, 30, 31, 32, 33, 62, 63, 64] {
            inputs.push(format!("{}<{}&", "й".repeat(place), "🌍".repeat(3)));
            inputs.push(format!("{}\r\n", "й".repeat(place)));
            inputs.push(format!("{}\r\n{}", "a".repeat(place), "b".repeat(place)));
            inputs.push(format!("{}\u{2028}{}\u{2029}", "й".repeat(place), "x".repeat(5)));
            inputs.push(format!("{}\u{2028}{}", "a".repeat(place), "b".repeat(place)));
            inputs.push(format!("{}<&>'\"%#\\\n\r\x01/{}", "a".repeat(place), "z".repeat(place)));
        }
        for marks in [Marks::Page, Marks::Lines, Marks::Rich, Marks::Attribute, Marks::Path, Marks::Script] {
            for input in &inputs {
                let got = escape(input, marks);
                let expected = reference_escape(input, marks);
                assert_eq!(got.as_ref(), expected.as_slice(), "{marks:?} {input:?}");
                if got.as_ref() == input.as_bytes() {
                    assert!(matches!(got, Cow::Borrowed(_)), "{marks:?} {input:?}");
                }
            }
        }
        for input in ["", "plain", &"a".repeat(64), &"й".repeat(40), "a\"b\\c/d\n\x00\x1f", &format!("{}<\"\\/", "a".repeat(33))] {
            let mut got = Vec::new();
            write_json(input, &mut got);
            let mut expected = vec![b'"'];
            for &b in input.as_bytes() {
                let l = usize::from(JSON.lengths[usize::from(b)]);
                expected.extend_from_slice(&JSON.slots[usize::from(b)][..l]);
            }
            expected.push(b'"');
            assert_eq!(got, expected, "{input:?}");
        }
    }
}
