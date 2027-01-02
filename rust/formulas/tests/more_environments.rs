use telegram_formulas::*;

const FONT: &str = "/../../packages/SwiftMath/Sources/SwiftMath/Resources/latinmodern-math.otf";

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

fn font() -> Font {
    Font::read(&std::fs::read(format!("{}{FONT}", env!("CARGO_MANIFEST_DIR"))).unwrap()).unwrap()
}

fn same(environment: &str, like: &str, argument: &str, body: &str) {
    let written = |name: &str| format!(r"\begin{{{name}}}{argument}{body}\end{{{name}}}");
    assert_eq!(drawn(&written(environment)), drawn(&written(like)), "{environment}");
}

#[test]
fn flalign_and_the_wide_alignment_environments_align_like_align() {
    let body = r"a&=b&c&=d\\e&=f&g&=h";
    same("flalign", "align", "", body);
    same("flalign*", "align*", "", body);
    same("xalignat", "alignat", "{2}", body);
    same("xalignat*", "alignat*", "{2}", body);
    same("xxalignat", "alignat", "{2}", body);
    same("xxalignat*", "alignat*", "{2}", body);
    same("flalign", "aligned", "", "a&=b\\\\c&=d");
}

#[test]
fn multline_is_one_column_of_lines_and_the_starred_forms_match() {
    same("multline", "gather", "", r"a+b+c\\d+e+f\\g");
    same("multline*", "gather*", "", r"a+b+c\\d+e+f");
    same("eqnarray*", "eqnarray", "", r"a&=&b\\c&<&d");
    same("smallmatrix*", "smallmatrix", "", r"a&b\\c&d");
    assert!(render(r"\begin{multline}a&b\end{multline}", &font(), 20.0, Mode::Display, &[]).is_err());
}

#[test]
fn small_matrices_with_delimiters_match_the_delimited_small_matrix() {
    let (open, close) = ("(", ")");
    for (name, left, right) in [
        ("psmallmatrix", open, close),
        ("bsmallmatrix", "[", "]"),
        ("Bsmallmatrix", r"\{", r"\}"),
        ("vsmallmatrix", "|", "|"),
        ("Vsmallmatrix", r"\|", r"\|"),
    ] {
        let body = r"a&b\\c&d";
        let small = format!(r"\begin{{smallmatrix}}{body}\end{{smallmatrix}}");
        let written = format!(r"\begin{{{name}}}{body}\end{{{name}}}");
        assert_eq!(drawn(&written), drawn(&format!(r"\left{left}{small}\right{right}")), "{name}");
    }
}
