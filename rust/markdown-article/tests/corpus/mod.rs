pub mod limits;
pub mod message;
pub mod random;

use message::*;
use random::Random;

const WORDS: [&str; 62] = [
    "a",
    "word ",
    "text",
    " and ",
    "Привет",
    "漢字",
    "😀",
    "👨‍👩‍👧",
    "e\u{301}",
    "é",
    "É",
    "\u{301}",
    "\u{200D}x",
    "Σ",
    "ΑΣ",
    "İ",
    "ß",
    "K",
    "_",
    "-",
    " — ",
    "1",
    "2.0",
    "٣",
    " \u{11DE3}",
    "!",
    "?",
    "...",
    " ",
    "  ",
    "\n",
    "\t",
    "\r",
    "\r\n",
    "\u{A0}",
    "\u{85}",
    "\u{200B}",
    "\u{2028}",
    "\u{FEFF}",
    "\0",
    "[ ] ",
    "[x] ",
    "[X] ",
    "[ ]",
    "[x]",
    "[X]",
    "[]",
    "[",
    "x",
    "] ",
    "[ ",
    "TGMDMATH1TGMD",
    "TGMDMATH2TGMD",
    "TGMDMATH3TGMD",
    "TGMDMATH4TGMD",
    "TGMDMATH٣TGMD",
    "TGMDMATHTGMD",
    "TGMDMATH1",
    "TGMD",
    "TGMDMATH1TGMDMATH2TGMD",
    "TGMDMATH",
    "\u{202E}",
];
const PLAIN_WORDS: [&str; 12] =
    ["one ", "two ", "three", "four, ", "Пять ", "шесть", "七", "eight. ", "nine ", "ten", "🦆 ", "TGMDMATH1TGMD"];
const TAGS: [&str; 24] = [
    "<u>",
    "</u>",
    "<sub>",
    "</sub>",
    "<sup>",
    "</sup>",
    "<mark>",
    "</mark>",
    "<br>",
    "<br/>",
    "<br />",
    " <BR/> ",
    "<U>",
    "</SUB>\n",
    "<mar\u{212A}>",
    "<b>",
    "</b>",
    "<u >",
    "</br>",
    "<>",
    "<",
    "<br >",
    "\u{A0}<u>\u{200B}",
    "<sup>\u{301}",
];
const LINKS: [&str; 10] = [
    "https://example.org/a",
    "http://example.org",
    "https://example.org/a#b",
    "tg://settings",
    "HTTPS://Example.ORG:80/%20?q=1",
    "tg:resolve?domain=a",
    "https://blocked.example/",
    "https://shown.example/",
    "https://xn--e1afmkfd.xn--p1ai/%D0%BF",
    "https://user@example.org:/",
];
const UNSAFE_LINKS: [&str; 5] = ["file:///tmp/guide.md#intro", "#intro", "", "javascript:a", "https://a b.org"];
const HINTS: [Option<&str>; 9] = [
    None,
    None,
    Some("swift"),
    Some(" Swift\n"),
    Some(" "),
    Some(""),
    Some("ΟΔΟΣ"),
    Some("C++ İ"),
    Some("\u{200B}é\u{85}"),
];
const COLUMNS: [&[u32]; 8] = [&[], &[0], &[0, 1, 2], &[2, 1], &[1; 5], &[0; 32], &[2, 2, 2], &[1]];
const LATEX: [&str; 7] = ["x^2", "[ ] a", "[x]", " ", "\\frac{a}{b}", "é", "\u{301}"];

pub struct Case {
    pub has_filter: bool,
    pub message: Vec<u8>,
}

struct Page<'r> {
    draft: Draft,
    random: &'r mut Random,
    identity: u32,
    words: &'static [&'static str],
    oddity: usize,
}

impl Page<'_> {
    fn part(&mut self, kind: u32, value: u32) -> Part {
        self.identity += 1;
        let identity = if self.random.one_in(self.oddity) { self.random.below(9) as u32 } else { self.identity };
        Part { identity, kind, value, hint: None, columns: &[] }
    }

    fn line(&mut self, parts: &[Part]) {
        let mut style = 0;
        let mut link = None;
        for _ in 0..1 + self.random.below(7) {
            if self.random.one_in(3) {
                let styles = [0, 0, EMPHASIS, STRONG, INLINE_CODE, STRIKETHROUGH, EMPHASIS | STRONG, 0x18, SOFT_BREAK];
                style = self.random.pick(&styles);
            }
            if self.random.one_in(4) {
                link = if self.random.one_in(2) { Some(self.random.pick(&LINKS)) } else { None };
                link = if self.random.one_in(self.oddity) { Some(self.random.pick(&UNSAFE_LINKS)) } else { link };
            }
            let title = if self.random.one_in(9) { Some("title") } else { None };
            let look = Look { style, link, image: None, title };
            let look = Look { image: self.random.one_in(self.oddity).then_some("https://example.org/a.png"), ..look };
            match self.random.below(9) {
                0 => {
                    let tag = self.random.pick(&TAGS);
                    self.draft.run(tag, Look { style: style | HTML, ..look }, parts);
                }
                1 => self.draft.run(" ", Look { style: SOFT_BREAK, ..look }, parts),
                2 => {
                    let text = self.random.pick(&["\n", "\n", "\n", "x", "  ", "TGMDMATH1TGMD!"]);
                    self.draft.run(text, Look { style: style | HARD_BREAK, ..look }, parts);
                }
                _ => {
                    let words: String = (0..1 + self.random.below(3)).map(|_| self.random.pick(self.words)).collect();
                    self.draft.run(&words, look, parts);
                }
            }
        }
    }

    fn blocks(&mut self, parts: &[Part], depth: usize) {
        for _ in 0..1 + self.random.below(3) {
            self.block(parts, depth);
        }
    }

    fn block(&mut self, parts: &[Part], depth: usize) {
        let kinds =
            [PARAGRAPH, PARAGRAPH, PARAGRAPH, HEADING, HEADING, CODE, DIVIDER, QUOTE, NUMBERS, BULLETS, BULLETS, TABLE];
        let kind = kinds[self.random.below(if depth == 0 { 7 } else { kinds.len() })];
        let value = if kind == HEADING { 1 + self.random.below(6) as u32 } else { 0 };
        let mut block = self.part(kind, value);
        if kind == CODE {
            block.hint = self.random.pick(&HINTS);
        }
        if kind == TABLE {
            block.columns = self.random.pick(&COLUMNS);
        }
        let parts = [&[block], parts].concat();
        match kind {
            QUOTE => self.blocks(&parts, depth - 1),
            NUMBERS | BULLETS => {
                for number in 0..1 + self.random.below(4) as u32 {
                    let item = self.part(ITEM, 7 + number);
                    self.blocks(&[&[item], &parts[..]].concat(), depth - 1);
                }
            }
            TABLE => {
                for number in 0..1 + self.random.below(3) as u32 {
                    let row = self.part(if number == 0 { HEADER_ROW } else { ROW }, number);
                    let mut column = 0;
                    for _ in 0..1 + self.random.below(4) {
                        column += self.random.pick(&[0, 1, 1, 1, 2]);
                        let cell = self.part(CELL, column);
                        self.line(&[&[cell, row], &parts[..]].concat());
                    }
                }
            }
            _ => self.line(&parts),
        }
    }

    fn formulas(&mut self) {
        for number in 1..1 + self.random.below(5) {
            let is_drawn = !self.random.one_in(3);
            let height = 1 + self.random.below(3) as u32;
            let size = [2.5, f64::from(height) + 0.25];
            let ascent = if self.random.one_in(self.oddity) { 9.0 } else { 0.5 };
            let picture = is_drawn.then_some((2, height, [size[0], size[1], 20.0, ascent, 0.75]));
            let latex = self.random.pick(&LATEX);
            let is_block = self.random.one_in(2);
            self.draft.formula(&format!("TGMDMATH{number}TGMD"), latex, is_block, picture);
        }
    }

    fn wild_parts(&mut self) -> Vec<Part> {
        let mut parts = Vec::new();
        let mut identity = 0;
        for _ in 0..self.random.below(7) {
            identity = identity * 3 + 1 + self.random.below(3) as u32;
            identity = if self.random.one_in(self.oddity) { 5 } else { identity };
            let mut own = Random::new(identity.into());
            let columns = own.pick(&COLUMNS);
            let hint = if own.one_in(2) && self.random.one_in(5) { "e\u{301}" } else { "é" };
            let kind =
                own.pick(&[PARAGRAPH, HEADING, NUMBERS, BULLETS, ITEM, ITEM, ITEM, CODE, QUOTE, TABLE, ROW, CELL]);
            parts.push(Part { identity, kind, value: 1 + own.below(6) as u32, hint: Some(hint), columns });
        }
        parts.reverse();
        parts
    }
}

fn page<'r>(random: &'r mut Random, words: &'static [&'static str], oddity: usize) -> Page<'r> {
    Page { draft: Draft::default(), random, identity: 0, words, oddity }
}

fn document(random: &mut Random, words: &'static [&'static str], oddity: usize) -> Vec<u8> {
    let mut page = page(random, words, oddity);
    let depth = page.random.below(4);
    for _ in 0..1 + page.random.below(5) {
        page.block(&[], depth);
    }
    page.formulas();
    page.draft.message()
}

fn wild_document(random: &mut Random) -> Vec<u8> {
    let mut page = page(random, &WORDS, 300);
    for _ in 0..1 + page.random.below(8) {
        let parts = page.wild_parts();
        page.line(&parts);
    }
    page.formulas();
    page.draft.message()
}

fn damaged(random: &mut Random) -> Vec<u8> {
    let mut message = document(random, &PLAIN_WORDS, 1000);
    match random.below(4) {
        0 => message.truncate(random.below(message.len())),
        1 => message.push(0),
        _ => {
            for _ in 0..1 + random.below(3) {
                let place = random.below(message.len());
                message[place] = random.pick(&[0, 1, 2, 3, 4, 0x20, 0x31, 0x80, 0xC3, 0xFF]);
            }
        }
    }
    message
}

pub fn cases(seed: u64, share: usize) -> impl Iterator<Item = Case> {
    let limits = limits::limits().into_iter().flat_map(|limit| [limit.within, limit.beyond]);
    let limits = limits.map(|message| Case { has_filter: false, message });
    limits.chain(random_cases(seed, share))
}

fn random_cases(seed: u64, share: usize) -> impl Iterator<Item = Case> {
    (0..share * 12_000).map(move |index| {
        let mut random = Random::new(seed << 32 | index as u64);
        let message = match index % 6 {
            0 | 1 => document(&mut random, &PLAIN_WORDS, 1000),
            2 | 3 => document(&mut random, &WORDS, 200),
            4 => wild_document(&mut random),
            _ => damaged(&mut random),
        };
        Case { has_filter: random.one_in(3), message }
    })
}
