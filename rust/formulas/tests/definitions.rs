use telegram_formulas::*;

const FONT: &str = "/../../packages/SwiftMath/Sources/SwiftMath/Resources/latinmodern-math.otf";

fn font() -> Font {
    Font::read(&std::fs::read(format!("{}{FONT}", env!("CARGO_MANIFEST_DIR"))).unwrap()).unwrap()
}

fn drawn(latex: &str) -> String {
    let layout = render(latex, &font(), 20.0, Mode::Display, &[]).unwrap_or_else(|error| panic!("{latex}: {error:?}"));
    let drawing = layout.drawing.unwrap_or_else(|| panic!("{latex}"));
    let shape = |shape: &Shape| match shape {
        Shape::Text { text, size, at, .. } => {
            format!("{} {size} {at:?};", &layout.text[text.start as usize..text.end as usize])
        }
        other => format!("{other:?};"),
    };
    let shapes: String = drawing.shapes.iter().map(shape).collect();
    format!("{} {} {} {shapes}", drawing.width, drawing.ascent, drawing.descent)
}

fn same(defined: &str, written: &str) {
    assert_eq!(drawn(defined), drawn(written), "{defined}");
}

fn error(latex: &str) -> Option<ErrorCode> {
    read(latex).err().map(|error| error.code)
}

#[test]
fn a_new_command_without_arguments_is_replaced_by_its_body() {
    same(r"\newcommand{\R}{\mathbb{R}} x\in\R", r"x\in\mathbb{R}");
    same(r"\newcommand\R{\mathbb{R}}x\in\R^n", r"x\in\mathbb{R}^n");
    same(r"\renewcommand{\epsilon}{\varepsilon}\epsilon>0", r"\varepsilon>0");
    same(r"\providecommand{\R}{\mathbb R}\providecommand{\R}{Q}\R", r"\mathbb R");
    same(r"\def\RR{\mathbb R} \RR^n", r"\mathbb R^n");
    same(r"\let\eps\varepsilon \eps>0", r"\varepsilon>0");
    same(r"\let\eps=\varepsilon \eps>0", r"\varepsilon>0");
}

#[test]
fn arguments_are_numbered_and_take_a_group_a_command_or_a_character() {
    same(r"\newcommand{\norm}[1]{\left\lVert#1\right\rVert} \norm{x}", r"\left\lVert x\right\rVert");
    same(r"\newcommand{\pair}[2]{(#1, #2)}\pair{a}{b}", r"(a, b)");
    same(r"\newcommand{\pair}[2]{(#1, #2)}\pair ab", r"(a, b)");
    same(r"\newcommand{\twice}[1]{#1#1}\twice\alpha", r"\alpha\alpha");
    same(r"\def\f#1#2{#1+#2} \f{a}{b}", r"a+b");
    same(r"\newcommand{\hash}[1]{##1 #1}\hash{x}", r"#1 x");
}

#[test]
fn the_first_argument_can_have_a_default_value() {
    let written = r"\newcommand{\root}[2][2]{\sqrt[#1]{#2}}";
    same(&format!(r"{written}\root{{x}}"), r"\sqrt[2]{x}");
    same(&format!(r"{written}\root[3]{{x}}"), r"\sqrt[3]{x}");
}

#[test]
fn a_macro_is_separated_from_the_letters_after_it() {
    same(r"\newcommand{\a}{\alpha}\a b", r"\alpha b");
    same(r"\newcommand{\a}{\alpha}\a\a", r"\alpha\alpha");
    same(r"\newcommand{\f}[1]{#1x}\f{\alpha}", r"\alpha x");
    same(r"\newcommand{\a}{x}\alpha\a", r"\alpha x");
    same(r"\newcommand{\a}{x} \\a", r"\\a");
}

#[test]
fn macros_can_use_each_other_and_a_declared_operator_is_an_operator() {
    same(r"\newcommand{\R}{\mathbb{R}}\newcommand{\Rn}{\R^n}\Rn", r"\mathbb{R}^n");
    same(r"\DeclareMathOperator{\tr}{tr}\tr A", r"\operatorname{tr}A");
    same(r"\DeclareMathOperator*{\argmin}{arg\,min}\argmin_x f", r"\operatorname*{arg\,min}_x f");
    same(r"$$\newcommand{\R}{\mathbb{R}}\R$$", r"\mathbb{R}");
}

#[test]
fn a_comment_does_not_define_or_expand() {
    same("\\newcommand{\\a}{x}% \\newcommand{\\b}{y}\n\\a", "x");
    assert_eq!(error("\\newcommand{\\a}{x}% \\a\n\\b"), Some(ErrorCode::InvalidCommand));
}

#[test]
fn unsupported_or_wrong_definitions_are_refused() {
    for latex in [
        r"\def\a#1.{x}\a 1.",
        r"\newcommand{\a}[10]{x}",
        r"\newcommand{abc}{x}",
        r"\newcommand{\a}{#1}\a",
        r"\newcommand{\a}[1]{#2}\a x",
        r"\newcommand{\a}[1]{x}\a",
        r"\newcommand{\a}{x",
        r"\let\a",
    ] {
        assert!(read(latex).is_err(), "{latex}");
    }
}

#[test]
fn recursion_is_cut_at_a_depth() {
    assert_eq!(error(r"\newcommand{\a}{\a}\a"), Some(ErrorCode::NestingTooDeep));
    assert_eq!(error(r"\newcommand{\a}{\b}\newcommand{\b}{\a}\a"), Some(ErrorCode::NestingTooDeep));
    let chain = |length: usize| {
        let mut latex = String::from(r"\newcommand{\m0}{x}");
        latex = latex.replace(r"\m0", r"\ma");
        for index in 1..=length {
            let name = |index: usize| "a".repeat(index + 1);
            latex.push_str(&format!(r"\newcommand{{\m{}}}{{\m{}}}", name(index), name(index - 1)));
        }
        format!("{latex}\\m{}", "a".repeat(length + 1))
    };
    assert_eq!(error(&chain(10)), None);
    assert_eq!(error(&chain(40)), Some(ErrorCode::NestingTooDeep));
}

#[test]
fn a_definition_cannot_grow_the_text_without_limit() {
    // Each level repeats the one before 16 times, so eight levels are far past the limit.
    let name = |level: usize| format!(r"\l{}", "z".repeat(level));
    let mut bomb = String::from(r"\newcommand{\lq}{xxxxxxxxxxxxxxxx}");
    for level in 1..=8 {
        let old = if level == 1 { r"\lq".to_string() } else { name(level - 1) };
        bomb.push_str(&format!(r"\newcommand{{{}}}{{{}}}", name(level), old.repeat(16)));
    }
    bomb.push_str(&name(8));
    assert_eq!(error(&bomb), Some(ErrorCode::TooComplex));
}

#[test]
fn the_number_of_definitions_and_of_uses_is_limited() {
    let many = |count: usize| (0..count).map(|index| format!(r"\newcommand{{\m{}}}{{x}}", "a".repeat(index + 1))).collect::<String>();
    assert_eq!(error(&many(64)), None);
    assert_eq!(error(&many(65)), Some(ErrorCode::TooComplex));
    let uses = |count: usize| format!(r"\newcommand{{\a}}{{x}}{}", r"\a".repeat(count));
    assert_eq!(error(&uses(4096)), None);
    assert_eq!(error(&uses(4097)), Some(ErrorCode::TooComplex));
    let long = format!(r"\newcommand{{\a}}{{{}}}", "x".repeat(4097));
    assert_eq!(error(&long), Some(ErrorCode::TooComplex));
}

#[test]
fn text_without_a_definition_is_read_as_before() {
    assert_eq!(error(r"\a"), Some(ErrorCode::InvalidCommand));
    assert_eq!(error(r"\default"), Some(ErrorCode::InvalidCommand));
    same(r"\left\{x\right\}\\a", r"\left\{x\right\}\\a");
}

#[test]
fn escaped_hashes_in_a_definition_stay_literal_while_parameters_after_line_breaks_expand() {
    same(r"\newcommand{\hash}{\#}\hash", r"\#");
    same(r"\def\hash{\#}\hash", r"\#");
    same(r"\newcommand{\card}[1]{\# #1}\card{S}", r"\# S");
    same(r"\newcommand{\card}[1]{\#1 = #1}\card{S}", r"\#1 = S");
    same(r"\newcommand{\twohashes}{\#\#}\twohashes", r"\#\#");
    same(r"\newcommand{\pair}[2]{#1\\#2}\pair{a}{b}", r"a\\b");
    same(r"\newcommand{\escaped}[1]{\\\#1}\escaped{x}", r"\\\#1");
    assert_eq!(error(r"\newcommand{\bad}{\##}\bad"), Some(ErrorCode::InvalidCommand));
    assert_eq!(error(r"\newcommand{\bad}{\\#}\bad"), Some(ErrorCode::InvalidCommand));
}
