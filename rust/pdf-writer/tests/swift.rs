mod cases;

use cases::{ALIGNMENTS, Case, LAYOUT, TestFont};
use telegram_characters::cluster_end;
use telegram_pdf_writer::{Layout, Run, Style};

const PIECES: [&str; 3] = [
    "a|b|c| | | |я|-|.|\n|\r\n|\t|漢|字|\u{301}|\u{200D}|\u{FEFF}|\0|\u{FFFC}|👨\u{200D}👩\u{200D}👧|e\u{301}|",
    "\u{A0}|한|é|\u{212B}|\u{2028}|\u{85}|\u{1100}\u{1161}|\u{1E9B}\u{323}|q\u{307}\u{323}|ﬁ|\u{2ADC}|",
    "\u{344}|\u{F900}|\u{3000}|\u{202F}|\u{2007}|\u{AD}|🇩🇪|\u{1D15E}|ab |word |\u{FE0F}|x\u{200B}",
];
const LETTERS: &str = "abcя-. éex漢字한\u{C5}\u{301}\u{307}\u{323}q\u{F900}\u{8C48}wordﬁ👨👩👧\u{1E69}\u{1E9B}";
const CASES_PER_LINE: usize = 64;

struct Random(u64);

impl Random {
    fn next(&mut self) -> u64 {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        self.0.wrapping_mul(0x2545_F491_4F6C_DD1D)
    }

    fn below(&mut self, limit: usize) -> usize {
        (self.next() >> 33) as usize % limit
    }

    fn of<Value: Copy>(&mut self, values: &[Value]) -> Value {
        values[self.below(values.len())]
    }

    fn font(&mut self) -> TestFont {
        let letters = distinct(LETTERS);
        let (mut characters, mut start) = (String::from(" a"), 0);
        while start < letters.len() {
            let end = cluster_end(&letters, start);
            if self.below(5) > 0 {
                characters.push_str(&letters[start..end]);
            }
            start = end;
        }
        let is_composite = self.below(3) == 0;
        let angle = if self.below(4) == 0 { self.of(&[-786_432, 65_536, 1]) } else { 0 };
        TestFont {
            characters: distinct(&characters),
            name: "Test",
            style: "",
            is_composite,
            angle,
            advance: self.of(&[500, 500, 333, 1000, 7, 65_000]),
            descent: self.of(&[-200, 200, 0, -5000]),
            embedding: self.of(&[0, 0, 0, 0, 4, 8, 2]),
        }
    }

    fn style(&mut self) -> Style {
        let named = self.below(4);
        let size = self.of(&[1200, 1200, 1400, 750, 1333, 0, -5, 200_000, 9000]);
        let flags = if self.below(3) == 0 { self.below(32) } else { 0 };
        let mut color = |chance| if self.below(chance) == 0 { Some(components(self.below(1 << 24))) } else { None };
        let (ink, background) = (color(3), color(4));
        let rise = if self.below(6) == 0 { self.below(4000) as f64 - 2000.0 } else { 0.0 };
        let kern = if self.below(6) == 0 { self.below(1000) as f64 - 300.0 } else { 0.0 };
        styled(named, size, flags, ink, background, [rise, kern], self.below(3))
    }

    fn case(&mut self, pieces: &[&str]) -> Case {
        let fonts: Vec<TestFont> = (0..=self.below(3)).map(|_| self.font()).collect();
        let others = self.below(4);
        let mut layout = LAYOUT;
        if self.below(2) == 0 {
            layout.width = (7300 + self.below(50_000)) as f64 / 100.0;
            layout.height = (9000 + self.below(70_000)) as f64 / 100.0;
        }
        layout.maximum_pages = self.of(&[1, 3, 1000, 1000]);
        layout.maximum_bytes = self.of(&[1 << 24, 1 << 24, 1 << 24, 5000]);
        let text: String = (0..self.of(&[3, 40, 200])).map(|_| self.of(pieces)).collect();
        let (length, mut end, mut runs) = (text.encode_utf16().count(), 0, Vec::new());
        while end < length {
            let limit = self.of(&[1000, 30, 4]);
            end = length.min(end + 1 + self.below(limit));
            runs.push(Run { end, style: self.style() });
        }
        Case { layout, others, runs, ..Case::new(&text, &fonts) }
    }

    fn damage(&mut self, bytes: &mut Vec<u8>) {
        for _ in 0..=self.below(3) {
            let is_head = self.below(3) > 0;
            match self.below(6) {
                0 => bytes.truncate(bytes.len().saturating_sub(self.below(9))),
                1 => bytes.truncate(bytes.len() - self.below(bytes.len() + 1)),
                2 => bytes.extend((0..1 + self.below(40)).map(|_| (self.next() >> 40) as u8)),
                _ if bytes.is_empty() => {}
                _ => {
                    let place = self.below(if is_head { bytes.len().min(160) } else { bytes.len() });
                    let (byte, other) = (bytes[place], self.below(256) as u8);
                    bytes[place] = self.of(&[0, 1, 127, 128, 255, byte ^ 1, byte ^ 128, other]);
                }
            }
        }
    }
}

fn distinct(text: &str) -> String {
    let mut known = String::new();
    for scalar in text.chars() {
        if !known.contains(scalar) {
            known.push(scalar);
        }
    }
    known
}

fn components(value: usize) -> [f64; 3] {
    [16, 8, 0].map(|shift| (value >> shift & 255) as f64 / 255.0)
}

fn styled(
    named: usize,
    size: i32,
    flags: usize,
    ink: Option<[f64; 3]>,
    background: Option<[f64; 3]>,
    [rise, kern]: [f64; 2],
    alignment: usize,
) -> Style {
    Style {
        font: named * 8 + (flags & 1) + (flags >> 2 & 6),
        size: f64::from(size) / 100.0,
        is_bold: false,
        is_italic: flags & 1 != 0,
        color: ink.unwrap_or_default(),
        background,
        is_underlined: flags & 2 != 0,
        is_struck: flags & 4 != 0,
        rise: rise / 100.0,
        kern: kern / 100.0,
        alignment: ALIGNMENTS[alignment],
    }
}

fn fixed() -> Vec<(&'static str, Case)> {
    let mut cases = Vec::new();
    let mut put = |name, case: &Case| cases.push((name, case.clone()));
    let simple = |text: &str, characters: &str| Case::new(text, &[TestFont::new(characters)]);
    for (name, text, characters) in [
        ("ordinary/copy", "Ab я", "Abя "),
        ("ordinary/lines", "aab\nb a", "ab "),
        ("ordinary/empty", "", "a"),
        ("ordinary/normal form", "\u{212B}e\u{301}", "\u{C5}\u{E9}"),
        ("ordinary/missing", "a漢", "a"),
        ("ordinary/hidden", "a\u{200B}", "a"),
        ("ordinary/tabs", "a\tb\t\tc", "abc"),
        ("ordinary/ideographs", &"漢字".repeat(90), "漢字"),
        ("ordinary/breaks", "a\r\nb\u{2028}c\u{2029}d\u{85}e\u{B}f\u{C}g", "abcdefg"),
    ] {
        put(name, &simple(text, characters));
    }
    let shaped = "a שלום|مرحبا|नमस्ते|สวัสดี|ab\u{202E}cd|ab\u{202B}cd|ab\u{2067}cd|\u{10900}|\u{58F}";
    let edges = "\u{590}|\u{8FF}|\u{1100}|\u{FB1C}|\u{FE70}|\u{FEFF}|\u{12000}";
    for text in shaped.split('|').chain(edges.split('|')) {
        put("extreme/shaping", &simple(text, "a"));
    }
    let long = simple(&"word ".repeat(600), "word ");
    for (width, height, pages, bytes) in [
        (200.0, 300.0, 100, 1 << 24),
        (200.0, 300.0, 12, 1 << 24),
        (200.0, 300.0, 3, 1 << 24),
        (612.0, 792.0, 100, 500),
        (612.0, 80.0, 100, 1 << 24),
        (612.0, 792.0, 100, isize::MAX as usize),
        (72.0, 792.0, 9, 1 << 24),
        (72.01, 792.0, 9, 1 << 24),
        (612.0, 792.0, 0, 1 << 24),
        (612.0, 792.0, 9, 0),
    ] {
        let layout = Layout { width, height, margin: 36.0, maximum_pages: pages, maximum_bytes: bytes };
        put("extreme/limits", &Case { layout, ..long.clone() });
    }
    let layout = Layout { width: 172.0, ..LAYOUT };
    put("extreme/wide word", &Case { layout, ..simple(&"a".repeat(100), "a") });
    for embedding in [0, 2, 4, 8, 0x100, 0x200] {
        put("extreme/embedding", &Case::new("a", &[TestFont { embedding, ..TestFont::new("a") }]));
    }
    let composite = [TestFont { is_composite: true, ..TestFont::new("abcd") }];
    put("ordinary/parts", &Case::new("d", &composite));
    let whole = Case::new("abcd", &composite);
    let count = whole.fonts[0];
    for size in 0..count {
        let bytes = [&whole.bytes[..size], b"abcd"].concat();
        put("damaged/cut", &Case { bytes, fonts: vec![size], ..whole.clone() });
    }
    for place in 0..count {
        let byte = whole.bytes[place];
        for value in [0, 255, byte ^ 1, byte ^ 128] {
            let mut case = whole.clone();
            case.bytes[place] = value;
            put("damaged/byte", &case);
        }
    }
    for size in [1, 100, 99_999, 100_000, 100_001] {
        let style = styled(1, size, 7, None, None, [0.0; 2], 0);
        put("extreme/size", &Case { runs: vec![Run { end: 5, style }], ..simple("ab\nba", "ab") });
    }
    cases
}

fn add(state: &mut u64, value: u64) {
    *state = (*state ^ value).wrapping_mul(0x9E37_79B9_7F4A_7C15);
    *state ^= *state >> 32;
}

fn answer(case: &Case) -> (char, u64) {
    let Some(file) = case.document() else { return ('-', 0) };
    let mut state = 0xCBF2_9CE4_8422_2325;
    add(&mut state, file.len() as u64);
    for part in file.chunks(8) {
        add(&mut state, part.iter().rev().fold(0, |word, &byte| word << 8 | u64::from(byte)));
    }
    ('+', state)
}

#[test]
fn files_are_the_ones_of_swift() {
    let mut cases = fixed();
    let pieces: Vec<&str> = PIECES.iter().flat_map(|line| line.trim_end_matches('|').split('|')).collect();
    let mut random = Random(0x9E37_79B9_7F4A_7C15);
    for index in 0..2000 {
        let mut case = random.case(&pieces);
        if index % 3 == 2 {
            random.damage(&mut case.bytes);
        }
        cases.push((if index % 3 == 2 { "damaged/random" } else { "random/random" }, case));
    }
    let mut groups: Vec<(&str, Vec<(char, u64)>)> = Vec::new();
    for (name, case) in &cases {
        let row = answer(case);
        match groups.iter_mut().find(|group| group.0 == *name) {
            Some(group) => group.1.push(row),
            None => groups.push((name, vec![row])),
        }
    }
    let mut expected = include_str!("swift.txt").lines();
    for (name, rows) in groups {
        for (index, part) in rows.chunks(CASES_PER_LINE).enumerate() {
            let outcomes: String = part.iter().map(|row| row.0).collect();
            let mut state = 0xCBF2_9CE4_8422_2325;
            part.iter().for_each(|row| add(&mut state, row.1));
            let line = format!("{name} {} {outcomes} {state:016x}", index * CASES_PER_LINE);
            assert_eq!(Some(&line[..]), expected.next());
        }
    }
    assert_eq!(expected.next(), None);
}
