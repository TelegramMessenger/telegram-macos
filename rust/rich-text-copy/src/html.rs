use super::{Active, LIMIT, Link};

const FLOW: usize = usize::MAX;
const TAGS: [(&str, &str); 8] = [
    ("<blockquote style=\"white-space:pre-wrap\">", "</blockquote>"),
    ("<pre><code>", "</code></pre>"),
    ("<a href=\"", "</a>"),
    ("<b>", "</b>"),
    ("<i>", "</i>"),
    ("<u>", "</u>"),
    ("<s>", "</s>"),
    ("<code>", "</code>"),
];

pub(super) struct Html {
    out: String,
    open: Active,
    left: usize,
    linked: bool,
    line_break: &'static str,
    held: bool,
    ends_text: bool,
    block_has_text: bool,
    empty: bool,
    broken: bool,
}

impl Html {
    pub fn new(size: usize) -> Self {
        let mut out = String::with_capacity(size);
        out.push_str("<meta charset=\"utf-8\">");
        Self {
            out,
            open: [None; 8],
            left: LIMIT,
            linked: false,
            line_break: "<br>",
            held: false,
            ends_text: false,
            block_has_text: false,
            empty: true,
            broken: false,
        }
    }

    fn close(&mut self, from: usize) {
        for depth in (from..8).rev() {
            match self.open[depth] {
                None => (),
                Some(FLOW) => self.out.push_str("</span>"),
                Some(_) if depth == 2 && !self.linked => (),
                Some(_) => self.out.push_str(TAGS[depth].1),
            }
        }
    }

    pub fn set_marks(&mut self, mut marks: Active, link: Option<Link<'_>>) {
        if marks[0].is_none() && marks[1].is_none() {
            marks[0] = Some(FLOW);
        }
        let Some(first) = self.open.iter().zip(marks).position(|(&a, b)| a != b) else { return };
        if first < 2 {
            if self.held && !self.ends_text {
                self.out.push_str(self.line_break);
            }
            self.broken = !self.held && !self.empty;
            self.held = false;
            self.ends_text = false;
            self.block_has_text = false;
            self.empty = true;
            self.line_break = if marks[1].is_some() { "\n" } else { "<br>" };
        }
        if self.held && self.block_has_text && link.is_some() && self.open[1].is_none() && self.open[2].is_none() {
            self.out.push_str(self.line_break);
            self.held = false;
        }
        self.close(first);
        for depth in first..8 {
            match marks[depth] {
                None => (),
                Some(FLOW) => self.out.push_str("<span style=\"white-space:pre-wrap\">"),
                Some(_) if depth == 2 => {
                    self.linked = false;
                    if let Some(link) = link.filter(|l| l.bytes <= self.left) {
                        self.left -= link.bytes;
                        self.out.push_str(TAGS[depth].0);
                        link.append(&mut self.out, true);
                        self.out.push_str("\">");
                        self.linked = true;
                    }
                }
                Some(_) => self.out.push_str(TAGS[depth].0),
            }
        }
        self.open = marks;
    }

    #[inline]
    pub fn push_newline(&mut self) {
        if !self.broken {
            if self.held {
                self.out.push_str(self.line_break);
            }
            self.held = true;
            self.ends_text = !self.empty || (self.open[0] == Some(FLOW) && self.ends_text);
        }
        self.empty = true;
        self.broken = false;
    }

    #[inline]
    fn start_text(&mut self) {
        if self.held {
            self.out.push_str(self.line_break);
            self.held = false;
        }
        self.empty = false;
        self.block_has_text = true;
        self.broken = false;
    }

    #[inline]
    pub fn push_escape(&mut self, byte: u8) {
        self.start_text();
        let escaped = match byte {
            b'&' => "&amp;",
            b'<' => "&lt;",
            b'>' => "&gt;",
            b'"' => "&quot;",
            _ => return,
        };
        self.out.push_str(escaped);
    }

    #[inline]
    pub fn push_ascii(&mut self, byte: u8) {
        self.start_text();
        self.out.push(byte as char);
    }

    #[inline]
    pub fn plain(&mut self, text: &str) {
        self.start_text();
        self.out.push_str(text);
    }

    pub fn finish(mut self) -> String {
        if self.held {
            self.out.push_str(self.line_break);
        }
        self.close(0);
        self.out
    }
}
