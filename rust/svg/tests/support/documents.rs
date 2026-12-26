use super::random::Random;

pub const DOCUMENTS: &[&str] = &[
    r#"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="100" height="80"><path d="M10 10L60 12h5v7H20V40l-4-4C1 2 3 4 5 6s7 8 9 10q3-4 8 2t6 6S70 60 80 20T90 30z"/></svg>"#,
    r#"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="100" height="80"><path fill-rule="evenodd" d="M10 10h50v50H10zM20 20h30v30H20zm5 5 10 0 0 10"/></svg>"#,
    r#"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="100" height="80"><path d="M10 40A30 20 30 0 1 70 40A30 20 -15 1 0 10 40a5 5 0 1 1 9 3a200 1 0 0 0 4 4a0 5 0 0 1 3 3"/></svg>"#,
    r#"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="100" height="80"><path d="M1e1.5-.25-3L+4 5.e0,6.25 7.123456789 1E-1l99999999999999999999 0 0.00000000000000000001 1"/></svg>"#,
    r#"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="100" height="80"><path d="M1 L 2 3 4 C1 2 3 L 9 9 b 5 6 e 7 z 3 4 L 5 6"/></svg>"#,
    r#"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="100" height="80"><rect x="5" y="6" width="40" height="30" rx="9"/><rect width="20" height="20" ry="50" x="60"/><rect x="1" width="0" height="4"/></svg>"#,
    r#"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="100" height="80"><circle cx="20" cy="20" r="12.5"/><ellipse cx="60" cy="40" rx="9" ry="20"/><circle r="-3"/></svg>"#,
    r##"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="100" height="80"><line x1="1" y1="2" x2="30" y2="40" stroke="red"/><polyline points="1,2 3,4 5,6 " stroke="#000" fill="none"/><polygon points="10 10 50 10 30 40 7"/></svg>"##,
    r#"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="100" height="80"><g transform="translate(5) scale(1.5 0.5)"><path transform="rotate(30 10 20) skewX(10)" d="M0 0h10v10"/></g><g transform="matrix(1 .2 .3 1 4 5),skewY(5) rotate(-20)"><path d="M0 0h10v10z"/></g></svg>"#,
    r#"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="100" height="80"><rect x="1" width="5" height="5" transform="translate(1 0)"/></svg>"#,
    r#"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="100" height="80"><g style="fill:none; stroke : #123;stroke-width:3px"><path style="stroke-linecap:round;stroke-linejoin:bevel;stroke-miterlimit:2" d="M1 1h9"/></g><path opacity=".5" display="none" d="M1 1h9v9"/><path style="fill;opacity:0.3" d="M1 1h9v9"/></svg>"#,
    r#"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="50mm" height="40mm" viewBox="0 0 200 100"><g font-size="10"><rect x="1mm" y="1cm" width="10%" height="1in"/><rect x="2pt" y="1pc" width="2em" height="3ex"/></g></svg>"#,
    r##"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="100" height="80" viewBox="5 6 50 20"><path d="M0 0h10v10z" stroke="#000"/></svg>"##,
    r##"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="100" height="80" viewBox="5 6 50 20" preserveAspectRatio="xMidYMax meet"><path d="M0 0h10v10z" stroke="#000"/></svg>"##,
    r#"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="100" height="80" viewBox="5 6 50 20" preserveAspectRatio="xMaxYMid slice"><path d="M0 0h10v10z"/></svg>"#,
    r#"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" ><path d="M5 5C5 50 90 60 40 2z"/><circle cx="50" cy="60" r="7"/></svg>"#,
    r#"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0,0,33.5,21.25"><path d="M5 5h20v9z"/></svg>"#,
    r##"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="100" height="80"><defs><linearGradient id="a"><stop offset="0"/><stop offset="1"/></linearGradient><radialGradient id="b" xlink:href="#a"/><linearGradient id="empty"/></defs><rect width="9" height="9" fill="url(#b)" stroke="url(#missing)"/><rect width="8" height="8" fill="url(#empty)" stroke="url(#a)"/></svg>"##,
    r#"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="100" height="80"><!-- <rect/> --><title>a</title><path d='M1 1h5v5' fill = '#fff'/></svg>"#,
    r#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16"><path d="M0 0C10 20 30 40 50 60S70 80 90 10Q5 5 15 25T35 15A10 20 30 1 0 50 50Z"/></svg>"#,
    r#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16"><style>.a{fill:#f0f;stroke:#123456;stroke-width:2}</style><g class="a" transform="translate(1 2) rotate(30) scale(2)"><rect width="10" height="10" rx="2"/></g></svg>"#,
    r##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16"><g id="GiftPatterns"><rect x="1" y="2" width="9" height="9" fill="#ff00ff"/><rect x="20" y="2" width="9" height="9" fill="#f0f"/></g></svg>"##,
    r##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16"><radialGradient id="r"><stop stop-color="#fff"/><stop offset="1"/></radialGradient><clipPath id="c"><circle cx="3" cy="2" r="2"/></clipPath><g clip-path="url(#c)"><path d="M0 0C2 4 4 0 6 4z" fill="url(#r)" stroke="#123"/></g></svg>"##,
    r#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 9 9"></svg>"#,
    "\u{FEFF}<?xml version='1.0' encoding=\"utf-8\" standalone='no'?><!-- a --><!DOCTYPE svg><svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 9 9\"></svg>\n<!-- b --><?end?>",
    r#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 9 9"><a b='&lt;&#x41;&#0000000065;&amp;'/><![CDATA[ <b> ]]></svg >"#,
    "",
    r#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 9 9">"#,
    r#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 9 9"></svg></svg>"#,
    r#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 9 9"></svg><g/>"#,
    r#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 9 9"></svg>a"#,
    r#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 9 9"><g></a></svg>"#,
    r#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 9 9"><g a=1/></svg>"#,
    r#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 9 9"><g a='1' a='1'/></svg>"#,
    r#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 9 9"><g a='1'b='1'/></svg>"#,
    r#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 9 9"><g a='<'/></svg>"#,
    r#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 9 9">&unknown;</svg>"#,
    r#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 9 9">& </svg>"#,
    r#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 9 9">&#0;</svg>"#,
    r#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 9 9">]]></svg>"#,
    r#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 9 9"><!-- a -- b --></svg>"#,
    r#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 9 9"><!-- </svg>"#,
    r#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 9 9"><![CDATA[ </svg>"#,
    r#" <?xml version='1.0'?><svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 9 9"></svg>"#,
    r#"<?xml?><svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 9 9"></svg>"#,
    "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 9 9\">\u{1}</svg>",
    r#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><style>.st0{fill:none;stroke:#000;stroke-width:4}</style><rect class="st0" x="20" y="30" width="50" height="40"/></svg>"#,
    "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 100 100\"><style>\n .cls-1 {\n fill: none;\n stroke: #000;\n stroke-width: 4;\n }\n</style><rect class=\"cls-1\" x=\"20\" y=\"30\" width=\"50\" height=\"40\"/></svg>",
    r#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><style>.st0,.st1{fill:none;stroke:#000;stroke-width:4}</style><rect class="st1" x="20" y="30" width="50" height="40"/></svg>"#,
    r#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><style>.cls-1, .cls-2 { fill:none;stroke:#000;stroke-width:4 }</style><rect class="cls-2" x="20" y="30" width="50" height="40"/></svg>"#,
    r#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><style>.a,.b{fill:none}.a{stroke:#000;stroke-width:4}</style><rect class="a" x="20" y="30" width="50" height="40"/></svg>"#,
    r#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><style>.st0{fill:red}.st0{fill:none;stroke:#000;stroke-width:4}</style><rect class="st0" x="20" y="30" width="50" height="40"/></svg>"#,
    r#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><style>/* v1.2 */ .st0{fill:none;stroke:#000;stroke-width:4}</style><rect class="st0" x="20" y="30" width="50" height="40"/></svg>"#,
    r#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><style>rect.st0{fill:none;stroke:#000;stroke-width:4}</style><rect class="st0" x="20" y="30" width="50" height="40"/></svg>"#,
    r#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><style><![CDATA[.st0{fill:none;stroke:#000;stroke-width:4}]]></style><rect class="st0" x="20" y="30" width="50" height="40"/></svg>"#,
    r#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><style>.other{fill:none;stroke:#000;stroke-width:4}</style><rect class="st0" x="20" y="30" width="50" height="40"/></svg>"#,
    r##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><g id="GiftPatterns"><rect width="100" height="100" FILL="#Ff00fF" fill="#F0f"/></g></svg>"##,
    r##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><g id="giftpatterns"><rect width="100" height="100" FILL="#Ff00fF" fill="#F0f"/></g></svg>"##,
    r##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><g id="other"><rect width="100" height="100" FILL="#Ff00fF" fill="#F0f"/></g></svg>"##,
    r#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1 9"><path d="M0 0h5v5"/></svg>"#,
    r#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1440 9"><path d="M0 0h5v5"/></svg>"#,
    r#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 2147483647 9"><path d="M0 0h5v5"/></svg>"#,
    r#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 2147483648 9"><path d="M0 0h5v5"/></svg>"#,
    r#"<svg viewBox="0 0 50 50"><path transform="rotate(7 20 5)" d="M10 10a9 7 20 1 0 5 3A40 25 -8 0 1 12 40a4 6 0 0 0 1 9z"/></svg>"#,
    r#"<svg viewBox="0 0 50 50"><g transform="skewX(12) skewY(-3)"><circle cx="9" cy="8" r="7"/></g><path d="M1 2a30 30 1 1 1 9 9"/></svg>"#,
];

pub const HEADERS: &[&str] = &[
    "\u{FEFF}",
    " ",
    "\r\n",
    "\t",
    "\u{A0}",
    "\u{2003}",
    "\u{200B}",
    "\u{85}",
    "\u{2028}",
    "a",
    "\0",
    "<?xml",
    "<?xml version='1.0'",
    "<?xml version=\"1.0\" encoding=\"UTF-8\"?>",
    "<?XML",
    "?>",
    "encoding",
    "encoding=",
    "encoding = ",
    "=",
    "\"",
    "'",
    "utf-8",
    "UTF-8",
    "'utf-8'",
    "\"utf8\"",
    "'us-ascii'",
    "'ASCII'",
    "'utf-16'",
    "<!DOCTYPE svg>",
    "<!DOCTYPE",
    "<!ENTITY",
    "<!entity",
    "<!ENTIT\u{301}Y",
    "é",
    "😀",
];

pub const TOKENS: &[&str] = &[
    "<",
    ">",
    "\"",
    "'",
    "&",
    ";",
    "/",
    "=",
    " ",
    "\r\n",
    "\r",
    "\t",
    "\u{B}",
    "\u{1}",
    "\0",
    "\u{FEFF}",
    "\u{A0}",
    "é",
    "😀",
    "&amp;",
    "&lt;",
    "&#65;",
    "&#x41;",
    "&#xD;",
    "&#128512;",
    "&a;",
    "&#0;",
    "&#xFFFF;",
    "]]>",
    "--",
    "<!--",
    "-->",
    "<![CDATA[",
    "<?a b?>",
    "<?xml?>",
    "<!DOCTYPE a>",
    "<g>",
    "</g>",
    "<g/>",
    "<g />",
    "</svg>",
    "<svg>",
    "<defs>",
    "</defs>",
    "<defs />",
    "<style>",
    "</style>",
    ".a{",
    "}",
    ".a,.b{fill:none}",
    "class=\"a\"",
    " class=\"b\" ",
    " class='a' ",
    "class=\"",
    "style=\"",
    " fill='none' ",
    " fill=\"#f0f\" ",
    " id=\"GiftPatterns\" ",
    " id='GiftPatterns' ",
    "<g id=\"GiftPatterns\">",
    "<rect fill='#F0F' x='3' width='4' height='5'/>",
    "<stop/>",
    "<linearGradient id='a'>",
    "</linearGradient>",
    " xlink:href='#a' ",
    "url(#a)",
    " transform='scale(2)' ",
    "rotate(",
    ")",
    ",",
    ".",
    "-",
    "+",
    "e",
    "E5",
    "1e400",
    "1e-400",
    "99999999999999999999",
    "%",
    "em",
    "ex",
    "z",
    "M1 1",
    "a1 1 0 0 1 5 5",
    " d='",
    " points='1 2 3 4 5 6 7 8' ",
    " display='none' ",
    " viewBox='1 2 30 40' ",
    " preserveAspectRatio='xMinYMax slice' ",
];

const NUMBERS: &[&str] = &[
    "0",
    "1",
    "-1",
    "+4",
    ".5",
    "-.25",
    "5.",
    "1e1",
    "1E-1",
    "2.5e+1",
    "1e",
    "3e5.5",
    "-0",
    "1000000",
    "0.00000001",
    "123456789012345678",
    "9007199254740993",
    "12345678901234567890",
    ".1234567890123456789012345",
    "1e30",
    "3e38",
    "1e39",
    "1e400",
    "0e999",
    "1e-400",
    "--1",
    "+-2",
    "- 3",
    "nan",
    "inf",
    "0x10",
    "1,5",
    "e",
    "",
];

const COLORS: &[&str] = &[
    "none",
    "#000",
    "red",
    "#f0f",
    "#F0F",
    "#ff00ff",
    " #fF00Ff ",
    "url(#a)",
    "url(#b)",
    "url(#c",
    "url(a)",
    "url( #a)",
    "url(#missing)",
    "None",
    "none ",
    "",
    "#f0f\u{200B}",
    "&#35;f0f",
    "#f0f0",
    "currentColor",
];

const TRANSFORMS: &[&str] = &[
    "translate(",
    "scale(",
    "rotate(",
    "skewX(",
    "skewY(",
    "matrix(",
    "matri(",
    "translate (",
    "scalerotate(",
    "skewx(",
    " , ",
];

fn number(random: &mut Random, is_strange: bool) -> String {
    if random.one_in(if is_strange { 5 } else { 60 }) {
        return random.pick(NUMBERS).into();
    }
    let value = random.below(100_000) as f64 / [1000.0, 1000.0, 100.0, 10_000.0][random.below(4)];
    let value = if random.one_in(4) { -value } else { value };
    match random.below(5) {
        0 => format!("{}", value.trunc()),
        1 => format!("{value:.2}"),
        2 => format!("{value:.1}").replacen("0.", ".", 1),
        3 if is_strange => format!("{value:e}"),
        _ => format!("{value}"),
    }
}

fn length(random: &mut Random, is_strange: bool) -> String {
    let units = ["", "", "", "px", "pt", "pc", "mm", "cm", "in", "%", "em", "ex", " px", "e", "ch"];
    let unit = units[random.below(if is_strange { 15 } else { 12 })];
    number(random, is_strange) + unit
}

fn list(random: &mut Random, is_strange: bool, count: usize) -> String {
    let mut result = String::new();
    for _ in 0..count {
        result += &number(random, is_strange);
        result += [" ", ",", ", ", "\n", " ", ","][random.below(6)];
        if is_strange && random.one_in(30) {
            result += random.pick(&["%", "x", ",,", "", "e", "\u{B}"]);
        }
    }
    result
}

fn outline(random: &mut Random, is_strange: bool) -> String {
    let mut result = String::new();
    if !is_strange || !random.one_in(9) {
        result += "M";
        result += &list(random, is_strange, 2);
    }
    for _ in 0..random.below(12) {
        let command = b"MmLlHhVvCcSsQqTtAaZz"[random.below(20)];
        let command = if is_strange && random.one_in(20) { b"bRe;#%"[random.below(6)] } else { command };
        result.push(command.into());
        let count = match command | 32 {
            b'h' | b'v' => 1,
            b'm' | b'l' | b't' => 2,
            b's' | b'q' => 4,
            b'c' => 6,
            b'a' => 7,
            _ => 0,
        };
        for _ in 0..1 + random.below(3) {
            if command | 32 == b'a' {
                result += &list(random, is_strange, 3);
                result += ["0 0 ", "0,1,", "1 0 ", "1 1 "][random.below(4)];
                result += &list(random, is_strange, 2);
            } else {
                let extra = if is_strange && random.one_in(10) { random.below(4) } else { 0 };
                result += &list(random, is_strange, count + extra);
            }
        }
    }
    result
}

fn transform(random: &mut Random, is_strange: bool) -> String {
    let mut result = String::new();
    for _ in 0..1 + random.below(3) {
        let kind = random.below(if is_strange { TRANSFORMS.len() } else { 6 });
        result += TRANSFORMS[kind];
        let count = [2, 2, 3, 1, 1, 6][kind.min(5)];
        let count = if random.one_in(3) { random.below(8) } else { count };
        result += &list(random, is_strange, count);
        result += if is_strange && random.one_in(12) { " " } else { ") " };
    }
    result
}

fn property(random: &mut Random, is_strange: bool) -> (&'static str, String) {
    let words: &[&str] = &["butt", "round", "square", "miter", "bevel", "evenodd", "nonzero", "inherit"];
    match random.below(if is_strange { 13 } else { 11 }) {
        0 => ("fill", random.pick(&COLORS[..if is_strange { COLORS.len() } else { 9 }]).into()),
        1 => ("stroke", random.pick(&COLORS[..if is_strange { COLORS.len() } else { 9 }]).into()),
        2 => ("opacity", [".5", "1", "0.123", "-1", "7", "nan"][random.below(6)].into()),
        3 => ("stroke-width", length(random, is_strange)),
        4 => ("stroke-linecap", random.pick(words).into()),
        5 => ("stroke-linejoin", random.pick(words).into()),
        6 => ("stroke-miterlimit", number(random, is_strange)),
        7 => ("fill-rule", random.pick(words).into()),
        8 => ("font-size", length(random, is_strange)),
        9 | 10 => ("transform", transform(random, is_strange)),
        11 => ("display", ["none", "inline"][random.below(2)].into()),
        _ => ("fill-opacity", ".5".into()),
    }
}

fn declarations(random: &mut Random, is_strange: bool) -> String {
    let mut result = String::new();
    for _ in 0..1 + random.below(4) {
        let (name, value) = property(random, is_strange);
        result += name;
        result += [":", ": ", " : ", ":"][random.below(4)];
        result += &value;
        result += if is_strange && random.one_in(9) { random.pick(&["", " ;", ";;", ":;", ";"]) } else { ";" };
    }
    result
}

struct Element {
    text: String,
    names: Vec<String>,
}

impl Element {
    fn new(name: &str) -> Self {
        Self { text: format!("<{name}"), names: Vec::new() }
    }

    fn add(&mut self, name: &str, value: &str, random: &mut Random) {
        if self.names.iter().any(|known| known == name) {
            return;
        }
        self.names.push(name.into());
        let quote = if random.one_in(5) { '\'' } else { '"' };
        let equals = if random.one_in(12) { " = " } else { "=" };
        self.text += &format!("{}{name}{equals}{quote}{value}{quote}", [" ", " ", "\n  "][random.below(3)]);
    }
}

fn element(random: &mut Random, is_strange: bool, name: &str) -> String {
    let mut element = Element::new(name);
    let sides: &[&str] = match name {
        "rect" => &["x", "y", "width", "height", "rx", "ry"],
        "circle" => &["cx", "cy", "r"],
        "ellipse" => &["cx", "cy", "rx", "ry"],
        "line" => &["x1", "y1", "x2", "y2"],
        _ => &[],
    };
    if random.one_in(4) {
        element.add("class", ["a", "b", "c", "a b", ""][random.below(5)], random);
    }
    for _ in 0..random.below(3) {
        let (name, value) = property(random, is_strange);
        element.add(name, &value, random);
    }
    for side in sides {
        if !random.one_in(6) {
            let value = length(random, is_strange);
            element.add(side, if is_strange { &value } else { value.trim_start_matches('-') }, random);
        }
    }
    if name == "path" {
        let value = outline(random, is_strange);
        element.add("d", &value, random);
    }
    if name.starts_with("poly") {
        let count = 2 * random.below(9) + usize::from(random.one_in(6));
        let value = list(random, is_strange, count);
        element.add("points", &value, random);
    }
    if random.one_in(4) {
        let value = declarations(random, is_strange);
        element.add("style", &value, random);
    }
    if random.one_in(9) {
        element.add(
            ["id", "xlink:href", "b:é"][random.below(3)],
            random.pick(&["a", "#a", "GiftPatterns", "&lt;&#65;", "é"]),
            random,
        );
    }
    element.text
}

fn gradients(random: &mut Random, is_strange: bool) -> String {
    let mut result = String::new();
    let is_defined = random.one_in(2);
    if is_defined {
        result += "<defs>";
    }
    for id in ["a", "b", "c"] {
        let name = random.pick(&["linearGradient", "radialGradient"]);
        let mut element = Element::new(name);
        element.add("id", id, random);
        if random.one_in(2) {
            element.add("xlink:href", random.pick(&["#a", "#b", "#c", "", "#é"]), random);
        }
        if is_strange && random.one_in(3) {
            let (name, value) = property(random, is_strange);
            element.add(name, &value, random);
        }
        result +=
            &format!("{}>{}</{name}>", element.text, "<stop offset='.5' stop-color=\"red\"/>".repeat(random.below(4)));
    }
    if is_defined {
        result += "<path d='M0 0h9v9'/></defs>";
    }
    result
}

fn slots(random: &mut Random, is_strange: bool) -> String {
    let mut result = String::from(if is_strange && random.one_in(4) {
        "<G ID=\"GiftPatterns\">"
    } else {
        "<g id=\"GiftPatterns\">"
    });
    if is_strange && random.one_in(5) {
        result = "<g class='a' id='GiftPatterns'>".into();
    }
    for _ in 0..1 + random.below(12) {
        let mut element = Element::new("rect");
        for side in ["x", "y", "width", "height"] {
            if !random.one_in(8) {
                let gap = if is_strange { random.pick(&["", "", " ", "\u{A0}", "\t", "\u{200B}"]) } else { "" };
                let value = gap.to_owned() + &length(random, is_strange) + if random.one_in(9) { "é" } else { "" };
                element.add(side, &value, random);
            }
        }
        let color = random.pick(&COLORS[if is_strange { 0 } else { 3 }..if is_strange { COLORS.len() } else { 6 }]);
        if random.one_in(4) {
            let name = random.pick(&["fill:", "FILL: ", "stroke:#000;fill:", "fill:red;fill:"]);
            element.add("style", &format!("{name}{color};x:y"), random);
        } else {
            element.add("fill", color, random);
        }
        result += &element.text;
        result += "/>";
    }
    result + "</g>"
}

fn sheet(random: &mut Random, is_strange: bool) -> String {
    let mut result = String::from("<style>");
    for _ in 0..1 + random.below(4) {
        result += random.pick(&[".a", ".b,.a", "rect.b", " .a , .c ", "\n.c", ".a\u{A0}", "/* 1.5 */ .b", "g", ".é"]);
        result += &format!("{{{}}}", declarations(random, is_strange));
    }
    if is_strange && random.one_in(3) {
        result += random.pick(&[
            "<b/>.a{fill:none}",
            "<![CDATA[.b{fill:red}]]>",
            "&#46;a{opacity:.1}",
            ".a{x:y",
            "}}{{",
            "\r\n.a\r{a:b}",
        ]);
    }
    result + "</style>"
}

fn body(random: &mut Random, is_strange: bool, depth: usize) -> String {
    const SHAPES: &[&str] = &["path", "path", "path", "rect", "circle", "ellipse", "line", "polyline", "polygon"];
    let mut result = String::new();
    for _ in 0..1 + random.below(5) {
        match random.below(16) {
            0 if depth < 4 => {
                let open = element(random, is_strange, "g");
                result += &format!("{open}>{}</g>", body(random, is_strange, depth + 1));
            }
            1 => result += &gradients(random, is_strange),
            2 => result += &sheet(random, is_strange),
            3 => result += &slots(random, is_strange),
            4 => {
                result += random.pick(&[
                    "<!-- <rect/> -->",
                    "<title>a &amp; b</title>",
                    "\n  ",
                    "<a:b c='d'/>",
                    "<![CDATA[ > ]]>",
                    "<g />",
                    "<g/>",
                    "<?a?>",
                ])
            }
            _ => {
                let name = random.pick(SHAPES);
                result += &element(random, is_strange, name);
                result += random.pick(&["/>", "/>", " />", &format!("></{name}>")]);
            }
        }
    }
    result
}

pub fn document(random: &mut Random, is_strange: bool) -> String {
    let mut root = Element::new("svg");
    if random.one_in(2) {
        for side in ["width", "height"] {
            if !random.one_in(5) {
                let value = length(random, is_strange);
                root.add(side, value.trim_start_matches('-'), random);
            }
        }
    }
    if !random.one_in(4) {
        let count = if is_strange && random.one_in(6) { random.below(6) } else { 2 };
        let origin = random.pick(&["0 0 ", "0,0,", "-5 3.5 ", " 1 2 ", "0% 0 "]);
        let sides = list(random, is_strange, count).replace('-', "");
        root.add("viewBox", format!("{origin}{sides}").trim_end(), random);
    }
    if random.one_in(3) {
        let (x, y) = (
            random.pick(&["xMin", "xMid", "xMax", "", "none"]),
            random.pick(&["YMin", "YMid", "yMid", "YMax", "yMax"]),
        );
        root.add("preserveAspectRatio", &format!("{x}{y}{}", random.pick(&["", " meet", " slice"])), random);
    }
    let header = if random.one_in(5) {
        random.pick(&[
            "\u{FEFF}",
            "<?xml version=\"1.0\" encoding='UTF-8'?>\n",
            "<!DOCTYPE svg>",
            "<!DOCTYPE svg [<!ENTITY a \"b\">]>",
            "<!-- a -->",
        ])
    } else {
        ""
    };
    format!("{header}{}>{}</svg>", root.text, body(random, is_strange, 0))
}
