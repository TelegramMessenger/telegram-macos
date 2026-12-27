use crate::corpus;

const DELIMITERS: [&str; 22] = [
    "(",
    ")",
    "[",
    "]",
    "\\{",
    "\\}",
    "|",
    "\\|",
    "/",
    "\\backslash ",
    "<",
    ">",
    ".",
    "\\lfloor ",
    "\\rceil ",
    "\\uparrow ",
    "\\Downarrow ",
    "\\updownarrow ",
    "\\lgroup ",
    "\\rmoustache ",
    "\\ulcorner ",
    "\\Vert ",
];

const ACCENTS: [&str; 24] = [
    "grave",
    "acute",
    "hat",
    "tilde",
    "bar",
    "breve",
    "dot",
    "ddot",
    "dddot",
    "mathring",
    "check",
    "vec",
    "widehat",
    "widetilde",
    "overleftarrow",
    "overrightarrow",
    "overleftrightarrow",
    "overline",
    "underline",
    "boxed",
    "xrightarrow",
    "xleftarrow",
    "not",
    "sqrt",
];

const OPERATORS: [&str; 24] = [
    "sum",
    "prod",
    "coprod",
    "int",
    "iint",
    "iiint",
    "oint",
    "bigcap",
    "bigcup",
    "bigvee",
    "bigwedge",
    "bigodot",
    "bigotimes",
    "bigoplus",
    "biguplus",
    "bigsqcup",
    "lim",
    "max",
    "limsup",
    "sin",
    "log",
    "gcd",
    "Pr",
    "operatorname*{ab}",
];

const STYLES: [&str; 5] = ["", "\\displaystyle ", "\\textstyle ", "\\scriptstyle ", "\\scriptscriptstyle "];

const FONTS: [&str; 10] =
    ["mathnormal", "mathrm", "mathbf", "mathcal", "mathtt", "mathit", "mathsf", "mathfrak", "mathbb", "bm"];

const BASES: [&str; 30] = [
    "",
    "x",
    "f",
    "i",
    "A",
    "1",
    "12",
    "AB",
    "xyz",
    "ABCDEFGH",
    "x+y",
    "-",
    "=",
    "\\sum",
    "\\int_1",
    "\\lim",
    "\\hat{x}",
    "\\hat{\\vec{x}}",
    "x^2",
    "x_i^2",
    "\\frac{1}{x}",
    "\\sqrt{x}",
    "\\sqrt[3]{x}",
    "\\left(x\\right)",
    "\\begin{matrix}1&2\\\\3&4\\end{matrix}",
    "\\text{ab c}",
    "\\mathrm{sin}",
    "\\overline{x}",
    "\\boxed{x}",
    "\\text{\u{436}\u{4E00}}",
];

fn shapes() -> Vec<String> {
    let mut cases = Vec::new();
    for base in BASES {
        for scripts in ["", "^2", "_2", "_i^2", "^{\\frac{a}{b}}_{\\frac{a}{b}}", "^{x^{y^z}}_{x_{y_z}}", "^{}", "'"] {
            for style in STYLES {
                cases.push(format!("a{style}{{{base}}}{scripts}b"));
            }
            for accent in ACCENTS {
                cases.push(format!("a\\{accent}{{{base}}}{scripts}b"));
            }
        }
        for wrapped in [
            "a^{?}_{?}",
            "\\frac{?}{?}",
            "\\tfrac{?}{x}",
            "\\dfrac{x}{?}",
            "\\cfrac{?}{x}",
            "\\binom{?}{x}",
            "{?\\brace x}",
            "{?\\atop ?}",
            "\\sqrt[?]{?}",
            "\\left[?\\right]",
            "\\left.?\\right|",
            "\\overset{?}{x}",
            "\\underset{x}{?}",
            "\\sum_{?}^{?}?",
            "\\begin{cases}?&x\\\\x&?\\end{cases}",
            "\\begin{pmatrix}?&?\\\\?&?\\end{pmatrix}",
            "\\begin{aligned}?&=?\\\\?&=?\\end{aligned}",
            "\\begin{smallmatrix}?\\\\?\\end{smallmatrix}",
            "\\begin{array}{lcr}?&xx&x\\\\xxx&?&xxx\\\\x&x&?\\end{array}",
            "\\pmod{?}",
            "\\hat{\\hat{?}}^2",
            "\\widehat{?}\\widetilde{?}",
            "\\mathbf{?}\\mathrm{?}\\mathcal{?}\\mathfrak{?}\\mathbb{?}\\mathsf{?}\\mathtt{?}\\mathit{?}\\bm{?}",
        ] {
            cases.push(wrapped.replace('?', base));
        }
    }
    for operator in OPERATORS {
        for limits in ["", "\\limits", "\\nolimits"] {
            for scripts in ["", "_1", "^n", "_{i=1}^n", "_{i=1,j=2}^{\\frac{n}{2}}", "_1^{\\sum}"] {
                for style in STYLES {
                    cases.push(format!("a{style}\\{operator}{limits}{scripts}b"));
                }
            }
        }
    }
    cases
}

fn tall() -> Vec<String> {
    let mut cases = Vec::new();
    let rows = |count: usize| format!("\\begin{{matrix}}{}\\end{{matrix}}", "x\\\\".repeat(count));
    for delimiter in DELIMITERS {
        for height in (1..12).chain([16, 25, 40, 60, 100, 200, 400]) {
            cases.push(format!("\\left{delimiter}{}\\right{delimiter}", rows(height)));
        }
        for size in ["big", "Big", "bigg", "Bigg", "bigl", "Bigr"] {
            cases.push(format!("a\\{size}{delimiter}^2"));
        }
        let nested =
            (0..12).fold("x".to_owned(), |inner, _| format!("\\left{delimiter}\\frac{{{inner}}}{{2}}\\right."));
        cases.push(nested);
    }
    for height in (1..40).chain([60, 100, 200, 400]) {
        cases.push(format!("\\sqrt{{{}}}", rows(height)));
        cases.push(format!("\\sqrt[3]{{\\scriptstyle{}}}", rows(height)));
        cases.push(format!("x^{{\\sqrt{{\\left({}\\right\\}}}}}}", rows(height)));
        cases.push(format!("\\widehat{{{}}}", "x".repeat(height)));
        cases.push(format!("\\overrightarrow{{{}}}", "x".repeat(height)));
        cases.push(format!("\\hat{{{}}}^2", "x".repeat(height)));
    }
    for columns in [1, 2, 7, 30, 100, 300] {
        for name in ["matrix", "pmatrix", "aligned", "smallmatrix"] {
            let row = vec!["x_1"; columns].join("&");
            cases.push(format!("\\begin{{{name}}}{row}\\\\{row}\\end{{{name}}}"));
        }
    }
    cases
}

fn letters() -> Vec<String> {
    let greek = ('\u{391}'..='\u{3A9}').chain('\u{3B1}'..='\u{3C9}');
    let letters = ('A'..='Z')
        .chain('a'..='z')
        .chain('0'..='9')
        .chain(greek)
        .chain("\u{3F5}\u{3D1}\u{3F0}\u{3D5}\u{3F1}\u{3D6}\u{131}\u{237}".chars());
    letters.flat_map(|letter| FONTS.map(|font| format!("\\{font}{{{letter}}}"))).collect()
}

pub fn laid_out() -> Vec<String> {
    let mut cases = corpus::recorded();
    cases.extend(letters());
    cases.extend(shapes());
    cases.extend(tall());
    cases
}
