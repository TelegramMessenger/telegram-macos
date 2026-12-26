use super::snippets::SNIPPETS;

pub struct Random(u64);

impl Random {
    pub fn new(seed: u64) -> Self {
        Self(seed)
    }

    pub fn below(&mut self, bound: usize) -> usize {
        self.0 = self.0.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
        ((self.0 >> 33) % bound as u64) as usize
    }

    pub fn one<'a, T: ?Sized>(&mut self, items: &[&'a T]) -> &'a T {
        items[self.below(items.len())]
    }
}

pub struct Group {
    pub name: String,
    pub count: u32,
    pub cases: Vec<u8>,
}

fn data(cases: &mut Vec<u8>, bytes: &[u8]) {
    cases.extend_from_slice(&(bytes.len() as u32).to_le_bytes());
    cases.extend_from_slice(bytes);
}

impl Group {
    pub fn new(name: &str) -> Self {
        Self { name: name.to_owned(), count: 0, cases: Vec::new() }
    }

    fn case(&mut self, operation: u8, parts: &[&[u8]]) {
        self.count += 1;
        self.cases.push(operation);
        parts.iter().for_each(|part| data(&mut self.cases, part));
    }

    pub fn grammars(&mut self, bytes: &[u8]) {
        self.case(1, &[bytes]);
    }

    pub fn tokenize(&mut self, language: &str, code: &str) {
        self.case(2, &[language.as_bytes(), code.as_bytes()]);
    }

    pub fn request(&mut self, payload: &[u8]) {
        self.case(3, &[payload]);
    }

    pub fn language(&mut self, name: &str) {
        self.case(4, &[name.as_bytes()]);
    }

    pub fn decode(&mut self, reply: &[u8], code: &str) {
        self.case(5, &[reply, code.as_bytes()]);
    }

    pub fn recovery(&mut self, actions: &[[u8; 7]]) {
        self.count += 1;
        self.cases.push(6);
        data(&mut self.cases, &[]);
        let at = self.cases.len() - 4;
        self.cases[at..].copy_from_slice(&(actions.len() as u32).to_le_bytes());
        self.cases.extend_from_slice(actions.as_flattened());
    }

    pub fn write(&self, file: &mut Vec<u8>) {
        data(file, self.name.as_bytes());
        file.extend_from_slice(&self.count.to_le_bytes());
        data(file, &self.cases);
    }
}

pub struct Rules<'a> {
    pub name: &'a str,
    pub patterns: Vec<usize>,
}

pub fn grammar(patterns: &[Vec<u8>], grammars: &[Vec<Rules>], languages: &[(&str, usize)]) -> Vec<u8> {
    let mut bytes = Vec::new();
    let word = |bytes: &mut Vec<u8>, value: usize| bytes.extend_from_slice(&(value as u16).to_le_bytes());
    let text = |bytes: &mut Vec<u8>, value: &[u8]| {
        if value.len() < 254 {
            bytes.push(value.len() as u8);
        } else {
            bytes.push(255);
            bytes.extend_from_slice(&(value.len() as u32).to_le_bytes()[..3]);
        }
        bytes.extend_from_slice(value);
    };
    word(&mut bytes, patterns.len());
    patterns.iter().for_each(|pattern| text(&mut bytes, pattern));
    word(&mut bytes, grammars.len());
    for rules in grammars {
        bytes.push(rules.len() as u8);
        for rule in rules {
            text(&mut bytes, rule.name.as_bytes());
            bytes.push(rule.patterns.len() as u8);
            rule.patterns.iter().for_each(|&pattern| word(&mut bytes, pattern));
        }
    }
    word(&mut bytes, languages.len());
    for &(name, grammar) in languages {
        text(&mut bytes, name.as_bytes());
        text(&mut bytes, name.as_bytes());
        word(&mut bytes, grammar);
    }
    bytes
}

pub fn single(pattern: &str) -> Vec<u8> {
    grammar(&[pattern.into()], &[vec![Rules { name: "keyword", patterns: vec![0] }]], &[("javascript", 0)])
}

fn pattern(random: &mut Random, depth: usize) -> String {
    let atoms = [
        "a",
        "b",
        "c",
        "ab",
        "bc",
        " ",
        "\\w",
        "\\W",
        "\\s",
        "\\S",
        "\\d",
        ".",
        "[ab]",
        "[^a]",
        "[a-c]",
        "[^\\s\\w]",
        "[\\s\\S]",
        "[A-C]",
        "\\n",
        "\\r",
        "é",
        "\\u00e9",
        "[\\u00e9a]",
        "[^\\u00e9b]",
        "[\\ud800-\\udbff][\\udc00-\\udfff]",
        "[\\uD800-\\uDFFF]{2}",
        "\\ud83d\\ude00",
        "[\\x80-\\xff]",
        "\\(",
        "[(\\-]",
        "[)-]",
        "_",
        "1",
    ];
    if depth == 0 {
        return random.one(&atoms).to_owned();
    }
    let inner = |random: &mut Random| pattern(random, depth - 1);
    match random.below(16) {
        0..=2 => random.one(&atoms).to_owned(),
        3..=6 => (0..2 + random.below(3)).map(|_| inner(random)).collect(),
        7 => format!("(?:{})", (0..2 + random.below(7)).map(|_| inner(random)).collect::<Vec<_>>().join("|")),
        8 => format!("({}|{})", inner(random), inner(random)),
        9 | 10 => {
            let count = random.one(&["*", "+", "?", "{2}", "{1,3}", "{0,2}", "{2,}", "*", "+"]);
            format!("(?:{}{}){count}{}", random.one(&["", "a", "b", "\\w", "[ab]"]), inner(random), random.one(&["", "", "", "?", "+"]))
        }
        11 => format!("{}{}{}", random.one(&atoms), random.one(&["*", "+", "?", "{2,5}", "{0,}"]), random.one(&["", "", "?", "+"])),
        12 => format!("(?{}{})", random.one(&["=", "!"]), inner(random)),
        13 => format!("({})", inner(random)),
        14 => random.one(&["^", "$", "\\b", "\\B", "\\b", "(?!\\w)", "(?=\\s)", ""]).to_owned(),
        _ => format!("({}){}\\1", inner(random), inner(random)),
    }
}

const PIECES: [&str; 29] = [
    "a",
    "b",
    "c",
    "ab",
    " ",
    "a",
    "b",
    "abc",
    "\n",
    "A",
    "B",
    "C",
    "\r\n",
    "\r",
    "\u{c}",
    "(",
    ")",
    "-",
    "_",
    "1",
    "\0",
    "swift",
    "é",
    "😀",
    "e\u{301}",
    "\u{fffd}",
    "名",
    "👩🏽‍💻",
    "\u{feff}",
];

fn piece(random: &mut Random, most: usize) -> &'static str {
    random.one(&PIECES[..most])
}

fn random_grammar(random: &mut Random) -> Vec<u8> {
    let names = ["keyword", "string", "comment", "unknown", "number", "keyword", "embedded-language", "embedded-language-name", "tag"];
    let grammars = 1 + random.below(4);
    let mut patterns: Vec<Vec<u8>> = (0..1 + random.below(8))
        .map(|_| {
            let depth = random.below(4);
            let flags: String = ["i", "m", "l", "y"].iter().filter(|_| random.below(3) == 0).copied().collect();
            let kind = random.one(&["", "", "number", "unknown", "function"]);
            let inside = if random.below(3) == 0 { random.below(grammars).to_string() } else { String::new() };
            format!("/{}/{flags},{kind},{inside}", pattern(random, depth)).into_bytes()
        })
        .collect();
    if random.below(12) == 0 {
        let index = random.below(patterns.len());
        let at = random.below(patterns[index].len());
        patterns[index][at] = random.below(256) as u8;
    }
    let grammars: Vec<Vec<Rules>> = (0..grammars)
        .map(|_| {
            let rules = 1 + random.below(5);
            let rule = |random: &mut Random| Rules {
                name: random.one(&names),
                patterns: (0..1 + random.below(3)).map(|_| random.below(patterns.len())).collect(),
            };
            (0..rules).map(|_| rule(random)).collect()
        })
        .collect();
    let last = grammars.len() - 1;
    grammar(&patterns, &grammars, &[("javascript", 0), ("swift", last), ("arm", 0), ("asm", last), ("diff", 0), ("c", last / 2)])
}

pub fn random_patterns(seed: u64, count: usize) -> Group {
    let mut random = Random::new(seed);
    let mut group = Group::new(&format!("random patterns {seed}"));
    for _ in 0..count {
        group.grammars(&random_grammar(&mut random));
        for _ in 0..6 {
            let length = [4, 12, 40, 150][random.below(4)];
            let most = [9, 9, 22, PIECES.len()][random.below(4)];
            let code: String = (0..random.below(length)).map(|_| piece(&mut random, most)).collect();
            let language = random.one(&["javascript", "javascript", "swift", "arm-asm", "diff-swift", "diff-c", "python", "C"]);
            group.tokenize(language, &code);
        }
    }
    group
}

fn mixed(random: &mut Random, codes: &[&str], length: usize) -> String {
    let mut code = String::new();
    while code.len() < length {
        if random.below(4) == 0 {
            code.push_str(piece(random, PIECES.len()));
            continue;
        }
        let source = random.one(codes);
        let letters: Vec<char> = source.chars().collect();
        let start = random.below(letters.len());
        let count = 1 + random.below(30);
        code.extend(letters[start..].iter().take(count));
    }
    code
}

pub fn random_code(seed: u64, language: &str, count: usize, length: usize) -> Group {
    let mut random = Random::new(seed);
    let codes = SNIPPETS.map(|(_, code, _)| code);
    let own: Vec<&str> = SNIPPETS.iter().filter(|snippet| snippet.0 == language).map(|snippet| snippet.1).collect();
    let mut group = Group::new(&format!("random code {seed} {language}"));
    for index in 0..count {
        let codes = if own.is_empty() || index % 3 == 0 { &codes[..] } else { &own[..] };
        let most = 1 + random.below(length);
        let mut code = mixed(&mut random, codes, most);
        if index % 5 == 0 {
            let mut bytes = code.into_bytes();
            for _ in 0..1 + random.below(4) {
                let at = random.below(bytes.len());
                bytes[at] = random.below(256) as u8;
            }
            code = String::from_utf8_lossy(&bytes).into_owned();
        }
        group.tokenize(language, &code);
    }
    group
}

pub fn languages(names: &[&str]) -> Vec<Group> {
    let extras = ["🐻👩🏽‍💻e\u{301}\u{0} // Привет 🚀\n\"名\" 'é' #😀\n", "\u{fffd}\u{fffd}\"\u{feff}a\u{fffd}\"", "", "\r\n\r\r\n\n", " "];
    let group = |name: &&str| {
        let mut group = Group::new(&format!("language {name}"));
        SNIPPETS.iter().map(|snippet| snippet.1).chain(extras).for_each(|code| group.tokenize(name, code));
        group.tokenize(&format!("Diff-{name}"), "@@ -1 +1 @@\n let a = \"b\"\n-// c 😀\n+/* d\n e */ f(1)\n");
        group
    };
    names.iter().map(group).collect()
}

pub fn cuts() -> Vec<Group> {
    let group = |(language, code, _): &(&str, &str, &str)| {
        let mut group = Group::new(&format!("cuts {language}"));
        for (at, letter) in code.char_indices() {
            group.tokenize(language, &code[..at]);
            group.tokenize(language, &code[at..]);
            group.tokenize(language, &format!("{}{}", &code[..at], &code[at + letter.len_utf8()..]));
            group.tokenize(language, &format!("{}😀\u{301}{}", &code[..at], &code[at..]));
        }
        group
    };
    SNIPPETS.iter().map(group).collect()
}

pub fn long(limit: usize) -> Group {
    let mut group = Group::new("long code");
    let mut add = |language: &str, line: &str, count: usize| {
        let mut code = line.repeat(count);
        while code.len() > limit {
            code.pop();
        }
        group.tokenize(language, &code);
    };
    for (language, code, _) in SNIPPETS {
        add(language, code, 400);
        add(language, &code.replace('\n', " "), 400);
    }
    for count in [8191, 8192, 8193, 16383, 16384, 16385] {
        add("swift", "1 ", count);
        add("json", "1,", count);
    }
    for (language, line) in [
        ("javascript", "("),
        ("markup", "<a b='c'>"),
        ("markdown", "[*_`"),
        ("bash", "\"$("),
        ("swift", "\"\\("),
        ("json", "[{\"a\":1},"),
        ("css", "a{b:url("),
        ("swift", "a"),
        ("swift", "/*"),
        ("swift", "*/ \"😀"),
        ("python", "'"),
        ("cpp", "\\\n"),
        ("sql", "''"),
        ("yaml", "- a: "),
        ("latex", "\\a{"),
        ("ruby", "#{\""),
        ("php", "<?php ?>"),
        ("regex", "(?:["),
    ] {
        add(language, line, 65536);
    }
    for depth in [1, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 31, 32, 33, 200] {
        add("javascript", &format!("{}1{}", "`${".repeat(depth), "}`".repeat(depth)), 1);
        add("markup", &format!("{}{}", "<script>a`${<b>".repeat(depth), "\"</b>}`</script>".repeat(depth)), 1);
    }
    for extra in [0, 1, 2] {
        group.tokenize("swift", &"x".repeat(65535 + extra));
        group.tokenize("swift", &format!("{}😀", "x".repeat(65531 + extra)));
    }
    group
}

pub const EDGES: [(&str, &str, &str, &[usize], usize); 10] = [
    ("/(?:a|aa)+$/,,", "a", "!", &[29, 27, 18, 12, 9, 6, 3, 2, 2], 5),
    ("/(a+)+$/,,", "a", "!", &[22, 19, 18, 14, 11, 9, 8, 5, 4, 2, 2], 33),
    ("/(?:a*)*[^a]{2}/,,", "a", "!", &[20, 18, 16, 15, 14, 11, 10, 6, 4, 2], 1),
    ("/(a|aa)+$/y,,", "a", "!", &[29, 27, 18, 12, 9, 6, 3, 2, 2], 5),
    ("/(?=(?:a|b|ab)+$)a/,,", "ab", "!", &[20, 15, 14, 13, 12, 10, 6, 4, 2], 0),
    ("/(?:a+?)+?$/,,", "a", "!", &[22, 19, 18, 14, 11, 9, 8, 5, 4, 2, 2], 33),
    ("/(?:(a+)\\1?)+$/,,", "a", "!", &[17, 15, 14, 13, 13, 10, 9, 7, 6, 6, 2], 0),
    ("/(?:(?=(a+))a|aa)+$/,,", "a", "!", &[27, 22, 19, 17, 14, 12, 9, 6, 5], 67),
    ("/^(?:\\w|a\\w)+$/m,,", "a", "!\n", &[30, 27, 22, 20, 18, 12, 10, 6, 4], 12),
    ("/(?:a{1,3}+|\\ba|a)+$/,,", "a", "!", &[32, 29, 24, 21, 17, 14, 4], 61),
];

pub fn edge(unit: &str, tail: &str, counts: &[usize], ones: usize) -> String {
    let counts = counts.iter().copied().chain(std::iter::repeat_n(1, ones));
    counts.map(|count| unit.repeat(count) + tail).collect()
}

pub fn limits() -> Vec<Group> {
    let mut edges = Group::new("work limit");
    for (pattern, unit, tail, counts, ones) in EDGES {
        edges.grammars(&single(pattern));
        for ones in [ones, ones + 1, ones + 2] {
            edges.tokenize("javascript", &edge(unit, tail, counts, ones));
        }
    }
    let mut nested = Group::new("depth and node limits");
    let text = |pattern: &str| pattern.as_bytes().to_vec();
    nested.grammars(&grammar(
        &[text("/a[^]+/,,0"), text("/a/,,")],
        &[vec![Rules { name: "string", patterns: vec![0] }]],
        &[("javascript", 0)],
    ));
    let every = [text("/a/,number,1"), text("/a/,string,2"), text("/a/,,")];
    let rules = |pattern: usize| vec![Rules { name: "keyword", patterns: vec![pattern] }];
    for code in ["a", "ab", "aab", "baaa"] {
        nested.tokenize("javascript", code);
    }
    for depth in 1..40 {
        let patterns: Vec<Vec<u8>> = (0..depth).map(|next| text(&format!("/a.+/,,{}", (next + 1).min(depth - 1)))).collect();
        let grammars: Vec<Vec<Rules>> = (0..depth).map(rules).collect();
        nested.grammars(&grammar(&patterns, &grammars, &[("javascript", 0)]));
        nested.tokenize("javascript", "aab");
        let patterns: Vec<Vec<u8>> =
            (0..depth).map(|next| if next + 1 < depth { text(&format!("/a.*/,,{}", next + 1)) } else { text("/a/,,") }).collect();
        nested.grammars(&grammar(&patterns, &(0..depth).map(rules).collect::<Vec<_>>(), &[("javascript", 0)]));
        nested.tokenize("javascript", "xab");
    }
    nested.grammars(&grammar(&every, &(0..3).map(rules).collect::<Vec<_>>(), &[("javascript", 0)]));
    for count in [100, 5461, 5462, 8191, 8192, 10922, 10923, 13107, 16383, 16384, 16385, 21845, 21846, 32767, 32768, 65535, 65536] {
        nested.tokenize("javascript", &"a".repeat(count));
        nested.tokenize("javascript", &"ab".repeat(count / 2));
    }
    nested.grammars(&grammar(
        &[text("/(?:)/,,"), text("/b*/,,")],
        &[vec![Rules { name: "tag", patterns: vec![0, 1] }]],
        &[("javascript", 0)],
    ));
    for code in ["", "a", "ab", "bab", "aaaa", "abba😀"] {
        nested.tokenize("javascript", code);
    }
    nested.grammars(&grammar(
        &[text("/[\\x80-\\xbf]/,,"), text("/\\xf0/,,")],
        &[vec![Rules { name: "tag", patterns: vec![0, 1] }]],
        &[("javascript", 0)],
    ));
    for code in ["a", "é", "a😀", "名b"] {
        nested.tokenize("javascript", code);
    }
    let names = ["embedded-language", "keyword"];
    let empty: Vec<Vec<Rules>> = (0..2).map(|index| vec![Rules { name: names[index], patterns: vec![index] }]).collect();
    nested.grammars(&grammar(&[text("/(?=a)/,,"), text("/zz/,,")], &empty, &[("diff", 0), ("swift", 1)]));
    for count in [1, 32767, 32768, 43690, 52428, 52429, 65536] {
        nested.tokenize("diff-swift", &"a".repeat(count));
    }
    for groups in [14, 15, 16, 31] {
        let pattern = format!("/(aa){}(b)c/l,,", "()".repeat(groups));
        nested.grammars(&grammar(&[pattern.into()], &[rules(0)], &[("javascript", 0)]));
        nested.tokenize("javascript", "xaabcx aabc");
    }
    vec![edges, nested, work()]
}

fn work() -> Group {
    let mut group = Group::new("work of long runs");
    let long = |unit: &str, count: usize| unit.repeat(count);
    for (pattern, codes) in [
        ("[a-z][a-z]*!", [long("a", 3000) + " !", long("ab ", 1000) + "!"]),
        ("#?[a-z][a-z]*(?= *:)", [long("abcdefgh", 400) + ".:", long("abcdefghijklmnopqrstuvwxyz ", 90) + ":"]),
        ("(a+)\\1!", [long("a", 200) + " !", long("aaab", 90) + "!"]),
        ("(\\w+) \\1!", [long("a", 900) + " " + &long("a", 900) + " !", long("abcabcabcabcabcabcabc ", 90) + "!"]),
        ("[a-z ]+[x-z]!", [long("abc d", 600) + ".!z", long("abcdefghijklmnopqrstuvw.z", 100) + "!"]),
        ("[a-z]+[ a-z]+[z.]!", [long("abcdefghijklmnop ", 30) + ",!", long("a b", 100) + "?!"]),
    ] {
        group.grammars(&single(&format!("/{pattern}/,,")));
        codes.iter().for_each(|code| group.tokenize("javascript", code));
    }
    let rules = |name, pattern| Rules { name, patterns: vec![pattern] };
    group.grammars(&grammar(
        &[b"/a/,,".to_vec(), b"/b[^c]*c/y,,".to_vec()],
        &[vec![rules("keyword", 0), rules("string", 1), rules("comment", 0)]],
        &[("javascript", 0)],
    ));
    for code in [long("a", 900), "b".to_owned() + &long("a", 900) + "c", long("baac", 200), long("a", 90) + "b" + &long(" a", 900) + "c"] {
        group.tokenize("javascript", &code);
    }
    group
}

pub fn broken() -> Group {
    let mut group = Group::new("broken grammars");
    let whole = grammar(
        &[b"/a[b-d]+(?=x)/iy,number,1".to_vec(), b"/\\u00e9|\\\\(b)\\1/l,,".to_vec(), [b"/".as_slice(), &[b'c'; 300], b"/,,"].concat()],
        &[
            vec![Rules { name: "keyword", patterns: vec![0, 1] }, Rules { name: "string", patterns: vec![2] }],
            vec![Rules { name: "tag", patterns: vec![1] }],
        ],
        &[("javascript", 0), ("swift", 1)],
    );
    let codes = ["abcdx é \\bb", "ABX"];
    for count in 0..=whole.len() {
        group.grammars(&whole[..count]);
    }
    let mut random = Random::new(11);
    for _ in 0..4000 {
        let mut bytes = whole.clone();
        for _ in 0..1 + random.below(2) {
            let at = random.below(80.min(bytes.len()));
            let at = if random.below(2) == 0 { at } else { bytes.len() - 1 - at };
            bytes[at] = random.below(256) as u8;
        }
        group.grammars(&bytes);
        codes.iter().for_each(|code| group.tokenize("javascript", code));
        group.tokenize("swift", codes[0]);
    }
    let deep = |count: usize| format!("/{}a{}/,,", "(".repeat(count), ")".repeat(count));
    let patterns = [
        "/[/,,",
        "/a(/,,",
        "/a)/,,",
        "/*a/,,",
        "/a|+/,,",
        "/^*/,,",
        "/a{3,2}/,,",
        "/[b-a]/,,",
        "/[\\w-.]/,,",
        "/\\2(a)/,,",
        "/\\/,,",
        "/\\xg0/,,",
        "/(?<a>b)/,,",
        "/a/,,0",
        "/a/,,-0",
        "/a/,,+0",
        "/a/,,00",
        "/a/,,-1",
        "/a/,,1",
        "/a/,, 0",
        "/a/,,0,",
        "/a/,",
        "a",
        "/",
        "//,,",
        "///,,",
        "/[]a]/,,",
        "/[^]]/,,",
        "/[^]/,,",
        "/a**/,,",
        "/a?+/,,",
        "/a??/,,",
        "/a?+?/,,",
        "/a{0}/,,",
        "/a{0,0}b/,,",
        "/a{1234567}/,,",
        "/a{123456}/,,",
        "/a{1,1234567}/,,",
        "/a{,3}/,,",
        "/a{/,,",
        "/{/,,",
        "/}/,,",
        "/]/,,",
        "/a||b/,,",
        "/|a/,,",
        "/(|a)b/,,",
        "/()/,,",
        "/[a-]/,,",
        "/[-a]/,,",
        "/[a-b-c]/,,",
        "/[a-b-]/,,",
        "/[[:a]/,,",
        "/[[a]/,,",
        "/[\\b]/,,",
        "/[\\]a]/,,",
        "/\\0/,,",
        "/\\_/,,",
        "/\\é/,,",
        "/\\u12/,,",
        "/\\u0061/,,",
        "/[\\u0061]/,,",
        "/[\\u0061\\u00e9]/,,",
        "/\\\\u0061/,,",
        "/[\\u00e9-\\u00ff]/,,",
        "/[^\\u00e9-\\u00ff]/,,",
        "/[^\\u00e9-\\u00ff^a]/,,",
        "/[\\ud800]/,,",
        "/\\ud800/,,",
        "/[\\ud800-\\udbff]a/,,",
        "/[\\ud800-\\udbff]a\\udc00-\\udfff]/,,",
        "/\\udc00\\ud800/,,",
        "/[\\ud800-\\udfff]{2}+/,,",
        "/[a\\ud800-\\udfff]{2}/,,",
        "/[\\/]/,,",
        "/a/b/,,",
        "/(?:a)(?=b)*/,,",
        "/(?=a)*a/,,",
        "/\\b*/,,",
        "/(?:^)*a/,,",
        "/(\\1a)/,,",
        "/(a)\\1\\1/i,,",
        "/(?*a)/,,",
        "/(*a)/,,",
        "/[z-A]/i,,",
        "/[A-z]/i,,",
        "/[Z-a]/i,,",
        "/[^A]/i,,",
        "/[A]/i,,",
        "/\\x41/i,,",
        "/[\\x41-\\x43]/i,,",
        "/[\\d-a]/,,",
        "/[a-\\d]/,,",
        "/\\cA/,,",
        "/\\p{L}/,,",
        "/a$b/,,",
        "/$a/m,,",
        "/a^/m,,",
    ];
    for pattern in patterns.iter().map(|&pattern| pattern.to_owned()).chain([deep(197), deep(198), deep(199), deep(200), deep(201)]) {
        group.grammars(&single(&pattern));
        for code in ["a", "ab a{,3} {}] aa aab ba A é éé \\u0061 -.^ 😀😀 \n\rb\n\na 0", "u0061u12\\\u{8}c"] {
            group.tokenize("javascript", code);
        }
    }
    group
}

pub fn wire(names: &[&str]) -> Vec<Group> {
    let mut random = Random::new(5);
    let mut requests = Group::new("requests");
    let payload = |language: &[u8], count: u32, code: &[u8]| [&[language.len() as u8], language, &count.to_le_bytes(), code].concat();
    let whole = payload(b"swift", 11, "é 😀\r\nab".as_bytes());
    for count in 0..=whole.len() {
        requests.request(&whole[..count]);
    }
    requests.request(&[&whole[..], b"a"].concat());
    for at in 0..whole.len() {
        for value in [0, 1, 9, 0x20, 0x41, 0x7f, 0x80, 0xbf, 0xc0, 0xc3, 0xe0, 0xed, 0xef, 0xf0, 0xf4, 0xf5, 0xfe, 0xff] {
            let mut bytes = whole.clone();
            bytes[at] = value;
            requests.request(&bytes);
        }
    }
    for (count, size) in [(65536, 65536), (65537, 65537), (65535, 65536), (0, 0), (u32::MAX, 3), (1 << 31, 3)] {
        requests.request(&payload(b"c", count, &vec![b'a'; size]));
    }
    for code in [
        &b"\xef\xbb\xbfa"[..],
        b"\xef\xbb\xbf",
        b"\xed\xa0\x80",
        b"\xc0\x80",
        b"\xf4\x90\x80\x80",
        b"\xe2\x82",
        b"a\0b",
        b"\xff\xfea\0",
        b"\xf0\x9f\x98\x80\xcc\x81",
    ] {
        requests.request(&payload(b"c", code.len() as u32, code));
    }
    for language in ["C", "c++", "cpp", "diff-c", "diff-c++", "", "k", "\u{212a}otlin", "diff-diff-c"] {
        requests.request(&payload(language.as_bytes(), 1, b"a"));
    }

    let mut labels = Group::new("language names");
    for name in names {
        for label in [
            name.to_string(),
            name.to_uppercase(),
            format!("diff-{name}"),
            format!("DIFF-{name}"),
            format!("diff-diff-{name}"),
            format!("{name}-"),
            format!(" {name}"),
            name.replace('k', "\u{212a}"),
            name.replace('i', "İ"),
        ] {
            labels.language(&label);
        }
    }
    for label in [
        "",
        "C++",
        "c#",
        "F#",
        "f++",
        "C+++",
        "diff-C++",
        "diff-",
        "diff",
        "diff-diff",
        "diff-\u{301}c",
        "diff-c\u{301}",
        "ﬀ",
        "ß",
        "swift\0",
        "\u{feff}c",
        "diff\u{2010}c",
        "ｃ",
        "Σ",
        "ΑΣ",
    ] {
        labels.language(label);
    }
    for count in [58, 59, 60, 63, 64, 65, 1000] {
        labels.language(&"a".repeat(count));
        labels.language(&format!("diff-{}", "c".repeat(count)));
    }

    let mut replies = Group::new("replies");
    let packet = |words: &[u32]| -> Vec<u8> { words.iter().flat_map(|word| word.to_le_bytes()).collect() };
    let codes = ["", "a", "abcd", "aЖ🐻b", "🐻", "let 🐻 = \"e\u{301}\"\n", "\u{fffd}\u{10000}\u{ffff}"];
    let edges = [0, 1, 2, 3, 4, 5, 16, 31, 32, 0x7fff_ffff, 0x8000_0000, u32::MAX - 1, u32::MAX];
    for code in codes {
        for start in edges {
            for length in edges {
                for kind in [0, 1, 31, 32, u32::MAX] {
                    replies.decode(&packet(&[start, length, kind]), code);
                }
            }
        }
        for _ in 0..2000 {
            let words: Vec<u32> = (0..1 + random.below(4))
                .flat_map(|_| [random.below(9), random.below(5), 1 + random.below(32)])
                .map(|word| word as u32)
                .collect();
            let mut bytes = packet(&words);
            if random.below(8) == 0 {
                bytes.truncate(random.below(bytes.len() + 1));
            }
            replies.decode(&bytes, code);
        }
    }
    let many = |count: u32| packet(&(0..count).flat_map(|index| [index, 1, 1]).collect::<Vec<_>>());
    for count in [16383, 16384, 16385] {
        replies.decode(&many(count), &"a".repeat(65536));
        replies.decode(&many(count), &"é".repeat(16384));
    }
    replies.decode(&[], &"a".repeat(65537));
    replies.decode(&[], &"a".repeat(65536));

    let mut recovery = Group::new("recovery");
    for _ in 0..3000 {
        let mut now = random.below(64) as i32;
        let keys = 1 + random.below(4);
        let actions: Vec<[u8; 7]> = (0..random.below(60))
            .map(|_| {
                now += random.one(&[&0, &1, &8, &16, &64, &640, &6400, &19199, &19200, &38400]);
                let [a, b, c, d] = now.to_le_bytes();
                [random.one(&[&0, &0, &0, &1, &2, &2, &3, &4]).to_owned(), random.below(keys) as u8, random.below(3) as u8, a, b, c, d]
            })
            .collect();
        recovery.recovery(&actions);
    }
    vec![requests, labels, replies, recovery]
}

pub fn recorded(names: &[&str], grammars: &[u8]) -> Vec<Group> {
    let mut first = Group::new("grammars");
    first.grammars(grammars);
    let mut groups = vec![first];
    groups.extend(languages(names));
    groups.extend(cuts());
    groups.extend(SNIPPETS.iter().map(|snippet| random_code(1, snippet.0, 60, 600)));
    groups.push(long(65536));
    groups.extend(wire(names));
    groups.extend(limits());
    groups.push(broken());
    groups.push(random_patterns(1, 3000));
    groups
}
