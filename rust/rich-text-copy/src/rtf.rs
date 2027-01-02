use super::{Active, LIMIT, Link};

const WORDS: [&str; 8] = ["", "\\f1", "", "\\b", "\\i", "\\ul", "\\strike", "\\f1"];
const DIGITS: &[u8; 200] = b"\
0001020304050607080910111213141516171819\
2021222324252627282930313233343536373839\
4041424344454647484950515253545556575859\
6061626364656667686970717273747576777879\
8081828384858687888990919293949596979899";

#[inline]
fn encode_unit(buf: &mut [u8], pos: usize, unit: i16) -> usize {
    buf[pos] = b'\\';
    buf[pos + 1] = b'u';
    let mut i = pos + 2;
    let value = if unit < 0 {
        buf[i] = b'-';
        i += 1;
        unit.unsigned_abs()
    } else {
        unit as u16
    };
    if value >= 10_000 {
        let top = (value / 10_000) as u8;
        let rem = value - u16::from(top) * 10_000;
        let mid = (rem / 100) as usize;
        let lo = (rem % 100) as usize;
        buf[i] = b'0' + top;
        buf[i + 1] = DIGITS[mid * 2];
        buf[i + 2] = DIGITS[mid * 2 + 1];
        buf[i + 3] = DIGITS[lo * 2];
        buf[i + 4] = DIGITS[lo * 2 + 1];
        i += 5;
    } else if value >= 1_000 {
        let mid = (value / 100) as usize;
        let lo = (value % 100) as usize;
        buf[i] = DIGITS[mid * 2];
        buf[i + 1] = DIGITS[mid * 2 + 1];
        buf[i + 2] = DIGITS[lo * 2];
        buf[i + 3] = DIGITS[lo * 2 + 1];
        i += 4;
    } else if value >= 100 {
        let top = (value / 100) as u8;
        let lo = (value % 100) as usize;
        buf[i] = b'0' + top;
        buf[i + 1] = DIGITS[lo * 2];
        buf[i + 2] = DIGITS[lo * 2 + 1];
        i += 3;
    } else if value >= 10 {
        let lo = value as usize;
        buf[i] = DIGITS[lo * 2];
        buf[i + 1] = DIGITS[lo * 2 + 1];
        i += 2;
    } else {
        buf[i] = b'0' + value as u8;
        i += 1;
    }
    buf[i] = b'?';
    i + 1
}

pub(super) struct Rtf {
    out: String,
    left: usize,
    link: Option<usize>,
    indented: bool,
    starts_line: bool,
    group: bool,
}

impl Rtf {
    pub fn new(size: usize) -> Self {
        let mut out = String::with_capacity(size.saturating_add(96));
        out.push_str(
            "{\\rtf1\\ansi\\ansicpg1252\\deff0\\uc1{\\fonttbl{\\f0\\fswiss Arial;}{\\f1\\fmodern Courier New;}}\n",
        );
        Self { out, left: LIMIT, link: None, indented: false, starts_line: true, group: false }
    }

    #[inline]
    pub fn end_group(&mut self) {
        if self.group {
            self.out.push('}');
            self.group = false;
        }
    }

    fn end_link(&mut self) {
        if self.link.take().is_some() {
            self.out.push_str("}}");
        }
    }

    fn open_group(&mut self, marks: &Active, link: Option<Link<'_>>) {
        if self.link != marks[2] {
            self.end_link();
            if let Some(link) = link.filter(|l| l.bytes <= self.left) {
                self.left -= link.bytes;
                self.out.push_str("{\\field{\\*\\fldinst{HYPERLINK \"");
                link.append(&mut self.out, false);
                self.out.push_str("\"}}{\\fldrslt ");
                self.link = marks[2];
            }
        }
        self.out.push('{');
        let start = self.out.len();
        for (mark, word) in marks.iter().zip(WORDS) {
            if mark.is_some() {
                self.out.push_str(word);
            }
        }
        if self.out.len() != start {
            self.out.push(' ');
        }
        self.group = true;
    }

    #[inline]
    fn start_text(&mut self, marks: &Active, link: Option<Link<'_>>) {
        let quoted = marks[0].is_some();
        if self.starts_line && self.indented != quoted {
            self.out.push_str(if quoted { "\\pard\\li720 " } else { "\\pard " });
            self.indented = quoted;
        }
        self.starts_line = false;
        if !self.group {
            self.open_group(marks, link);
        }
    }

    #[inline]
    pub fn push_newline(&mut self, marks: &Active) {
        let quoted = marks[0].is_some();
        if self.starts_line && self.indented != quoted {
            self.out.push_str(if quoted { "\\pard\\li720 " } else { "\\pard " });
            self.indented = quoted;
        }
        self.starts_line = true;
        self.end_group();
        self.end_link();
        self.out.push_str("\\par\n");
    }

    #[inline]
    pub fn push_tab(&mut self, marks: &Active, link: Option<Link<'_>>) {
        self.start_text(marks, link);
        self.out.push_str("\\tab ");
    }

    #[inline]
    pub fn push_ascii(&mut self, byte: u8, marks: &Active, link: Option<Link<'_>>) {
        self.start_text(marks, link);
        self.out.push(byte as char);
    }

    #[inline]
    pub fn push_escape(&mut self, byte: u8, marks: &Active, link: Option<Link<'_>>) {
        self.start_text(marks, link);
        let escaped = [b'\\', byte];
        self.out.push_str(std::str::from_utf8(&escaped).unwrap());
    }

    #[inline]
    pub fn plain(&mut self, text: &str, marks: &Active, link: Option<Link<'_>>) {
        self.start_text(marks, link);
        self.out.push_str(text);
    }

    pub fn mixed(&mut self, text: &str, marks: &Active, link: Option<Link<'_>>) {
        self.start_text(marks, link);
        let mut buf = [0u8; 256];
        let mut len = 0;
        let bytes = text.as_bytes();
        let mut pos = 0;
        while pos < bytes.len() {
            let b0 = bytes[pos];
            if b0 < 0x80 {
                if len == buf.len() {
                    self.out.push_str(std::str::from_utf8(&buf[..len]).unwrap());
                    len = 0;
                }
                buf[len] = b0;
                len += 1;
                pos += 1;
                continue;
            }
            if len + 18 > buf.len() {
                self.out.push_str(std::str::from_utf8(&buf[..len]).unwrap());
                len = 0;
            }
            if b0 < 0xE0 {
                let b1 = bytes[pos + 1];
                let cp = ((u32::from(b0) & 0x1F) << 6) | (u32::from(b1) & 0x3F);
                len = encode_unit(&mut buf, len, cp as u16 as i16);
                pos += 2;
            } else if b0 < 0xF0 {
                let b1 = bytes[pos + 1];
                let b2 = bytes[pos + 2];
                let cp = ((u32::from(b0) & 0x0F) << 12) | ((u32::from(b1) & 0x3F) << 6) | (u32::from(b2) & 0x3F);
                len = encode_unit(&mut buf, len, cp as u16 as i16);
                pos += 3;
            } else {
                let b1 = bytes[pos + 1];
                let b2 = bytes[pos + 2];
                let b3 = bytes[pos + 3];
                let cp = ((u32::from(b0) & 0x07) << 18)
                    | ((u32::from(b1) & 0x3F) << 12)
                    | ((u32::from(b2) & 0x3F) << 6)
                    | (u32::from(b3) & 0x3F);
                let v = cp - 0x10_000;
                let hi = (0xD800 + (v >> 10)) as u16 as i16;
                let lo = (0xDC00 + (v & 0x3FF)) as u16 as i16;
                len = encode_unit(&mut buf, len, hi);
                len = encode_unit(&mut buf, len, lo);
                pos += 4;
            }
        }
        if len > 0 {
            self.out.push_str(std::str::from_utf8(&buf[..len]).unwrap());
        }
    }

    pub fn finish(mut self) -> String {
        self.end_group();
        self.end_link();
        self.out.push('}');
        self.out
    }
}
