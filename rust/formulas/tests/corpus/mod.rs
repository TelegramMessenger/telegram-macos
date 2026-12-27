use std::fmt::Write;

const FORMULAS: &str = include_str!("../formulas.txt");
const EDGES: &str = include_str!("../edges.txt");
const NAMES: &str = include_str!("../names.txt");

const ENVIRONMENTS: [&str; 25] = [
    "matrix",
    "pmatrix",
    "bmatrix",
    "Bmatrix",
    "vmatrix",
    "Vmatrix",
    "matrix*",
    "pmatrix*",
    "bmatrix*",
    "Bmatrix*",
    "vmatrix*",
    "Vmatrix*",
    "smallmatrix",
    "array",
    "eqalign",
    "split",
    "aligned",
    "align",
    "align*",
    "displaylines",
    "gather",
    "gather*",
    "equation",
    "eqnarray",
    "cases",
];

const CHARACTERS: [char; 46] = [
    'a',
    'e',
    'z',
    'Z',
    'K',
    '1',
    ' ',
    '-',
    '\r',
    '\n',
    '\u{300}',
    '\u{301}',
    '\u{308}',
    '\u{30A}',
    '\u{327}',
    '\u{31B}',
    '\u{338}',
    '\u{323}',
    '\u{200D}',
    '\u{200C}',
    '\u{200B}',
    '\u{FE0F}',
    '\u{903}',
    '\u{600}',
    '\u{1100}',
    '\u{1161}',
    '\u{11A8}',
    '\u{AC00}',
    '\u{AC01}',
    '\u{1F1E6}',
    '\u{1F1E7}',
    '\u{1F468}',
    '\u{2764}',
    '\u{915}',
    '\u{937}',
    '\u{94D}',
    '\u{93C}',
    '\u{4E00}',
    '\u{436}',
    '\u{439}',
    '\u{42F}',
    '\u{44F}',
    '\u{212A}',
    '\u{E9}',
    '\u{37E}',
    '\u{E000}',
];

const PIECES: [&str; 58] = [
    "{",
    "}",
    "^",
    "_",
    "&",
    "\\\\",
    "\\",
    "[",
    "]",
    "(",
    ")",
    " ",
    "$",
    "%",
    "#",
    "~",
    "|",
    ".",
    "x",
    "1",
    "'",
    "\\left(",
    "\\right)",
    "\\left",
    "\\right",
    "\\begin{",
    "\\end{",
    "\\begin{matrix}",
    "\\end{matrix}",
    "\\begin{cases}",
    "\\end{cases}",
    "\\cr",
    "\\over",
    "\\choose",
    "\\frac",
    "\\sqrt[",
    "\\text{",
    "\\mathbf",
    "\\limits",
    "\\nolimits",
    "\\sum",
    "\\not",
    "\\color{red}",
    "\\hat",
    "\\overset",
    "\\operatorname{",
    "\\pmod",
    "\\substack{",
    "\\cfrac[l]",
    "\\xrightarrow[",
    "\\big",
    "\\displaystyle",
    "[2pt]",
    "\u{301}",
    "\u{200D}",
    "\u{436}",
    "\n",
    "*",
];

const PLAIN: &[u8] = b"abcxyzABCXYZ0123456789+-*/=<>()[],.;:!?'|\"@` ";

pub struct Generator {
    state: u64,
    names: Vec<&'static str>,
}

impl Generator {
    pub fn new(seed: u64) -> Self {
        Self { state: seed, names: NAMES.lines().collect() }
    }

    fn below(&mut self, limit: usize) -> usize {
        self.state = self.state.wrapping_add(0x9E37_79B9_7F4A_7C15);
        let mut value = self.state;
        value = (value ^ (value >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
        value = (value ^ (value >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
        ((value ^ (value >> 31)) % limit as u64) as usize
    }

    fn pick<T: Copy>(&mut self, values: &[T]) -> T {
        values[self.below(values.len())]
    }

    fn name(&mut self) -> &'static str {
        let index = self.below(self.names.len());
        self.names[index]
    }

    fn group(&mut self, text: &mut String, depth: usize) {
        match self.below(6) {
            0 => text.push(char::from(self.pick(PLAIN))),
            1 => write!(text, "\\{} ", self.name()).unwrap(),
            _ => {
                text.push('{');
                self.formula(text, depth);
                text.push('}');
            }
        }
    }

    fn table(&mut self, text: &mut String, depth: usize) {
        let name = self.pick(&ENVIRONMENTS);
        write!(text, "\\begin{{{name}}}").unwrap();
        if name == "array" {
            text.push_str(self.pick(&["{lcr}", "{c|c}", "{}", "{ l r }", "{lcrlcr}", "{lx}", "{c"]));
        } else if name.ends_with('*') {
            text.push_str(self.pick(&["", "[l]", "[ r ]", "[c]", "[x]", "[l"]));
        }
        let columns = match name {
            "equation" | "gather" | "gather*" | "displaylines" => 1 + self.below(8) / 7,
            "eqnarray" => 3 + self.below(8) / 7,
            _ => 1 + self.below(4),
        };
        for row in 0..self.below(4) {
            if row > 0 {
                text.push_str(self.pick(&["\\\\", "\\\\", "\\cr ", "\\\\[2pt]", "\\\\[ -1.5 em ]", "\\\\[x]"]));
            }
            for column in 0..columns {
                if column > 0 {
                    text.push('&');
                }
                self.formula(text, depth);
            }
        }
        let name = if self.below(40) == 0 { self.pick(&ENVIRONMENTS) } else { name };
        write!(text, "\\end{{{name}}}").unwrap();
    }

    fn formula(&mut self, text: &mut String, depth: usize) {
        for _ in 0..1 + self.below(5) {
            match self.below(if depth == 0 { 6 } else { 22 }) {
                0..=2 => text.push(char::from(self.pick(PLAIN))),
                3 => text.push(self.pick(&CHARACTERS)),
                4 | 5 => write!(text, "\\{} ", self.name()).unwrap(),
                6..=8 => {
                    text.push(self.pick(&['^', '_']));
                    self.group(text, depth - 1);
                }
                9 => {
                    text.push_str(self.pick(&[
                        "\\frac",
                        "\\dfrac",
                        "\\tfrac",
                        "\\binom",
                        "\\cfrac",
                        "\\cfrac[r]",
                        "\\braket",
                    ]));
                    self.group(text, depth - 1);
                    self.group(text, depth - 1);
                }
                10 => {
                    text.push_str("\\sqrt");
                    if self.below(2) == 0 {
                        text.push('[');
                        self.formula(text, depth - 1);
                        text.push(']');
                    }
                    self.group(text, depth - 1);
                }
                11 | 12 => {
                    let left = self.pick(&["(", "[", "\\{", "|", "\\|", ".", "<", "\\langle", "/", "\\lfloor "]);
                    let right = self.pick(&[")", "]", "\\}", "|", "\\|", ".", ">", "\\rangle", "/", "\\rceil "]);
                    write!(text, "\\left{left}").unwrap();
                    self.formula(text, depth - 1);
                    write!(text, "\\right{right}").unwrap();
                }
                13 | 14 => self.table(text, depth - 1),
                15 => {
                    text.push('{');
                    self.formula(text, depth - 1);
                    text.push_str(self.pick(&["\\over ", "\\atop ", "\\choose ", "\\brack ", "\\brace "]));
                    self.formula(text, depth - 1);
                    text.push('}');
                }
                16 | 17 => {
                    text.push_str(self.pick(&[
                        "\\text",
                        "\\mathbf",
                        "\\mathrm ",
                        "\\textbf ",
                        "\\bm",
                        "\\cal ",
                        "\\color{red}",
                    ]));
                    self.group(text, depth - 1);
                }
                18 | 19 => {
                    let command = self.pick(&[
                        "\\hat",
                        "\\vec",
                        "\\widehat",
                        "\\overrightarrow",
                        "\\overline",
                        "\\underline",
                        "\\boxed",
                        "\\bra",
                        "\\ket",
                        "\\operatorname",
                        "\\operatorname*",
                        "\\substack",
                        "\\pmod",
                        "\\xrightarrow",
                        "\\xleftarrow[2]",
                    ]);
                    text.push_str(command);
                    self.group(text, depth - 1);
                }
                20 => {
                    text.push_str(self.pick(&["\\overset", "\\underset", "\\stackrel"]));
                    self.group(text, depth - 1);
                    self.group(text, depth - 1);
                }
                _ => {
                    write!(text, "\\{}{}", self.name(), self.pick(&["\\limits", "\\nolimits", ""])).unwrap();
                    text.push('_');
                    self.group(text, depth - 1);
                }
            }
        }
    }

    fn written(&mut self) -> String {
        let mut text = String::new();
        let depth = 1 + self.below(4);
        self.formula(&mut text, depth);
        match self.below(24) {
            0 => format!("${text}$"),
            1 => format!(" $${text}$$\n"),
            2 => format!("\\({text}\\)"),
            3 => format!("\\[{text}\\]"),
            _ => text,
        }
    }

    fn damaged(&mut self, text: &str) -> String {
        let mut characters: Vec<char> = text.chars().collect();
        for _ in 0..1 + self.below(3) {
            let at = self.below(characters.len() + 1);
            match self.below(5) {
                0 => characters.truncate(at),
                1 if at < characters.len() => {
                    characters.remove(at);
                }
                2 => characters.insert(at, self.pick(&CHARACTERS)),
                3 if at < characters.len() => {
                    let end = (at + self.below(8)).min(characters.len());
                    let part = characters[at..end].to_vec();
                    let to = self.below(characters.len() + 1);
                    characters.splice(to..to, part);
                }
                _ => {
                    let piece = self.pick(&PIECES).chars();
                    characters.splice(at..at, piece);
                }
            }
        }
        characters.into_iter().collect()
    }

    fn pieces(&mut self) -> String {
        (0..1 + self.below(12)).map(|_| self.pick(&PIECES)).collect()
    }

    fn character(&mut self) -> char {
        const BLOCKS: [(u32, u32); 12] = [
            (0x300, 0x36F),
            (0x600, 0x6FF),
            (0x900, 0x97F),
            (0x980, 0xDFF),
            (0xE00, 0x11FF),
            (0x1780, 0x18AF),
            (0x1A00, 0x1CFF),
            (0x2000, 0x3099),
            (0xA800, 0xAC40),
            (0x11000, 0x11FFF),
            (0x1F000, 0x1FAFF),
            (0xE0000, 0xE01FF),
        ];
        if self.below(2) == 0 {
            return self.pick(&CHARACTERS);
        }
        let (first, last) = self.pick(&BLOCKS);
        char::from_u32(first + self.below((last - first) as usize) as u32).unwrap()
    }

    fn characters(&mut self) -> String {
        let text: String = (0..1 + self.below(12)).map(|_| self.character()).collect();
        match self.below(6) {
            0 => text,
            1 => format!("\\color{{{text}}}2"),
            2 => format!("x^{text}"),
            3 => format!("\\alpha{text}"),
            _ => format!("\\text{{{text}}}"),
        }
    }

    pub fn random(&mut self, count: usize) -> Vec<String> {
        (0..count)
            .map(|index| match index % 8 {
                0..=2 => self.written(),
                3..=5 => {
                    let text = self.written();
                    self.damaged(&text)
                }
                6 => self.pieces(),
                _ => self.characters(),
            })
            .collect()
    }
}

fn unescaped(line: &str) -> String {
    let mut text = String::new();
    let mut characters = line.chars();
    while let Some(character) = characters.next() {
        text.push(match character {
            '\\' => match characters.next() {
                Some('n') => '\n',
                Some('r') => '\r',
                Some('0') => '\0',
                _ => '\\',
            },
            character => character,
        });
    }
    text
}

fn known() -> Vec<String> {
    let mut cases = vec![String::new()];
    cases.extend(FORMULAS.lines().map(unescaped));
    for edge in EDGES.lines() {
        cases.extend([edge.to_owned(), format!("a{edge}b"), format!("{{{edge}}}^2"), format!("\\mathbf{edge} c")]);
    }
    for name in NAMES.lines() {
        cases.extend([
            format!("\\{name}"),
            format!("a\\{name} x^2_3"),
            format!("a\\{name}{{12}}{{34}}^5"),
            format!("a\\{name}[1]{{2}}"),
            format!("a\\not\\{name} 2+\\not {name}"),
            format!("\\left\\{name} 2\\right\\{name}"),
            format!("\\left{name} 2\\right{name}\\Big\\{name}"),
            format!("{{1\\{name} 2}}^\\{name}_\\{name}"),
            format!("\\text{{a \\{name} b}}\\mathbf\\{name}{{a b}}"),
            format!("\\operatorname{{a\\{name}{{b}}}}_1"),
            format!("\\begin{{{name}}}1&2\\\\3&4\\end{{{name}}}"),
            format!("\\begin{{{name}}}[r]1\\cr 2\\end{{{name}}}"),
        ]);
    }
    for name in ENVIRONMENTS {
        for columns in 0..6 {
            let row = "x&".repeat(columns);
            cases.push(format!("\\begin{{{name}}}{row}y\\\\{row}z\\\\\\end{{{name}}}"));
        }
        cases.push(format!("\\begin{{{name}}}\\end{{{name}}}"));
        cases.push(format!("\\begin{{{name}}}1"));
        cases.push(format!("\\begin{{{name}}}1\\end{{matrix}}"));
        cases.push(format!("\\begin{{ {name} }}1\\end{{\u{436}{name}}}"));
    }
    cases
}

fn deep() -> Vec<String> {
    const NESTED: [(&str, &str); 19] = [
        ("{", "}"),
        ("x^{", "}"),
        ("_", ""),
        ("\\frac{", "}{2}"),
        ("\\frac{1}{", "}"),
        ("\\sqrt[", "]{2}"),
        ("\\sqrt{", "}"),
        ("\\left(", "\\right)"),
        ("\\begin{matrix}", "\\end{matrix}"),
        ("\\begin{cases}1&", "\\\\2\\end{cases}"),
        ("\\text{", "}"),
        ("\\hat{", "}"),
        ("\\overline", ""),
        ("\\operatorname{a", "}"),
        ("\\overset{1}{", "}"),
        ("\\substack{1\\\\", "}"),
        ("\\color{red}", ""),
        ("{1\\over ", "}"),
        ("\\not", ""),
    ];
    let mut cases = Vec::new();
    for (open, close) in NESTED {
        for depth in [5, 20, 31, 32, 33, 61, 62, 63, 64, 65, 100, 10_000] {
            cases.push(format!("{}x{}", open.repeat(depth), close.repeat(depth)));
        }
        cases.push(open.repeat(40));
        cases.push(open.repeat(10_000));
        cases.push(close.repeat(10_000));
    }
    for (index, (open, close)) in NESTED.iter().enumerate() {
        let (inner_open, inner_close) = NESTED[(index + 5) % NESTED.len()];
        for depth in [10, 30, 31, 32, 33] {
            let open = format!("{open}{inner_open}").repeat(depth);
            cases.push(format!("{open}x{}", format!("{inner_close}{close}").repeat(depth)));
        }
    }
    cases
}

fn large() -> Vec<String> {
    let mut cases = Vec::new();
    for count in [99_999, 100_000, 100_001] {
        cases.push("&".repeat(count));
        cases.push("\\\\".repeat(count));
        cases.push(format!("\\begin{{matrix}}{}\\end{{matrix}}", "\\\\".repeat(count)));
    }
    for rows in [315, 316, 317] {
        let row = "1&".repeat(315);
        cases.push(format!("\\begin{{matrix}}{}\\end{{matrix}}", format!("{row}2\\\\").repeat(rows)));
    }
    cases.push("x+1=\\frac{1}{2}".repeat(5_000));
    cases.push("\\alpha\\beta ".repeat(5_000));
    cases.push("\u{436}\u{4E00}e\u{301}".repeat(5_000));
    cases
}

fn letters() -> Vec<String> {
    let characters: Vec<char> = ('\u{80}'..=char::MAX).collect();
    let mut cases = Vec::new();
    for ascii in '\0'..='\u{7F}' {
        cases.extend([
            format!("{ascii}"),
            format!("\\{ascii}"),
            format!("a{ascii}b"),
            format!("\\{ascii} x"),
            format!("\\text{{{ascii}}}"),
            format!("\\left{ascii}1\\right{ascii}"),
            format!("\\not{ascii}"),
            format!("\\sqrt{ascii}[3]2"),
            format!("\\color{{{ascii}}}2"),
            format!("{ascii}$x${ascii}"),
            format!("\\begin{{matrix}}1\\\\[2{ascii}m]\\end{{matrix}}"),
        ]);
    }
    for block in
        characters.chunks(96).take_while(|block| block[0] <= '\u{1FFFF}').chain(characters.chunks(96).rev().take(3))
    {
        let mut text = String::from("\\text{");
        let mut joined = String::from("\\text{");
        let mut plain = String::new();
        for character in block {
            write!(text, "a{character}b {character}\u{301}").unwrap();
            joined.push(*character);
            write!(plain, "x{character}+{character}\u{308}").unwrap();
        }
        cases.extend([text + "}", joined + "}", plain]);
    }
    let edges = [
        '\u{80}'..='\u{FF}',
        '\u{300}'..='\u{30F}',
        '\u{600}'..='\u{61F}',
        '\u{1680}'..='\u{1680}',
        '\u{1800}'..='\u{180F}',
    ]
    .into_iter()
    .chain(['\u{2000}'..='\u{206F}', '\u{3000}'..='\u{3000}']);
    for character in edges.flatten() {
        cases.push(format!("{character}$x{character}$"));
        cases.push(format!("$${character}x$$"));
    }
    for (first, last) in [('A', 'Z'), ('a', 'z'), ('0', '9'), ('\u{400}', '\u{45F}')] {
        for letter in first..=last {
            let mut text = String::new();
            for mark in '\u{300}'..='\u{345}' {
                write!(text, "{letter}{mark}+").unwrap();
                write!(text, "{letter}\u{323}{mark}+").unwrap();
            }
            cases.push(text);
            cases.extend(('\u{300}'..='\u{345}').step_by(3).map(|mark| format!("\\color{{{letter}{mark}}}{letter}")));
        }
    }
    cases
}

fn clusters() -> Vec<String> {
    const KINDS: [char; 17] = [
        'a',
        '\r',
        '\u{AD}',
        '\u{600}',
        '\u{301}',
        '\u{200C}',
        '\u{200D}',
        '\u{903}',
        '\u{1F468}',
        '\u{915}',
        '\u{94D}',
        '\u{1F1E6}',
        '\u{1100}',
        '\u{1161}',
        '\u{11A8}',
        '\u{AC00}',
        '\u{AC01}',
    ];
    let count = KINDS.len();
    let sequences: Vec<String> = (0..count.pow(4))
        .map(|index| [index, index / count, index / count.pow(2), index / count.pow(3)].map(|kind| KINDS[kind % count]))
        .map(|sequence| sequence.iter().collect())
        .collect();
    sequences.chunks(200).map(|chunk| format!("\\text{{{}}}", chunk.join(" "))).collect()
}

pub fn recorded() -> Vec<String> {
    let mut cases = known();
    cases.extend(deep());
    cases.extend(large());
    cases.extend(letters());
    cases.extend(clusters());
    cases.extend(Generator::new(4506).random(10_000));
    cases
}

pub fn fingerprint(bytes: &[u8]) -> u64 {
    bytes.iter().fold(0xCBF2_9CE4_8422_2325, |hash, byte| (hash ^ u64::from(*byte)).wrapping_mul(0x100_0000_01B3))
}
