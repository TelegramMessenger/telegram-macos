use super::{Active, LIMIT, Link};

const WORDS: [&str; 8] = ["", "\\f1", "", "\\b", "\\i", "\\ul", "\\strike", "\\f1"];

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
        let mut out = String::with_capacity(size);
        out.push_str(
            "{\\rtf1\\ansi\\ansicpg1252\\deff0\\uc1{\\fonttbl{\\f0\\fswiss Arial;}{\\f1\\fmodern Courier New;}}\n",
        );
        Self { out, left: LIMIT, link: None, indented: false, starts_line: true, group: false }
    }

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

    pub fn push(&mut self, c: char, marks: &Active, link: Option<Link<'_>>) {
        let quoted = marks[0].is_some();
        if self.starts_line && self.indented != quoted {
            self.out.push_str(if quoted { "\\pard\\li720 " } else { "\\pard " });
            self.indented = quoted;
        }
        self.starts_line = c == '\n';
        if self.starts_line {
            self.end_group();
            self.end_link();
            self.out.push_str("\\par\n");
            return;
        }
        if !self.group {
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
        match c {
            '\\' | '{' | '}' => {
                self.out.push('\\');
                self.out.push(c);
            }
            '\t' => self.out.push_str("\\tab "),
            ' '..='~' => self.out.push(c),
            _ => {
                for &unit in c.encode_utf16(&mut [0; 2]).iter() {
                    self.unit(unit as i16);
                }
            }
        }
    }

    fn unit(&mut self, unit: i16) {
        self.out.push_str(if unit < 0 { "\\u-" } else { "\\u" });
        let value = unit.unsigned_abs();
        for place in [10000, 1000, 100, 10, 1] {
            if place == 1 || value >= place {
                self.out.push((b'0' + (value / place % 10) as u8) as char);
            }
        }
        self.out.push('?');
    }

    pub fn plain(&mut self, text: &str) {
        self.out.push_str(text);
    }

    pub fn finish(mut self) -> String {
        self.end_group();
        self.end_link();
        self.out.push('}');
        self.out
    }
}
