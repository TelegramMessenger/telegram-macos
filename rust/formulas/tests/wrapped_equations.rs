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

fn same(environment: &str, like: &str, body: &str) {
    let written = |name: &str| format!(r"\begin{{{name}}}{body}\end{{{name}}}");
    assert_eq!(drawn(&written(environment)), drawn(&written(like)), "{environment}");
}

#[test]
fn math_environments_of_a_single_equation_are_typeset_like_equation() {
    same("displaymath", "equation", r"a^2+b^2=c^2");
    same("math", "equation", r"E=mc^2");
    same("subequations", "equation", r"x=1");
    same("multlined", "multline", r"a+b+c\\d+e+f\\g");
    assert!(render(r"\begin{math}a&b\end{math}", &font(), 20.0, Mode::Display, &[]).is_err());
}

#[test]
fn subequations_wrap_aligned_blocks() {
    let wrapped = r"\begin{subequations}\begin{align}a&=b\\c&=d\end{align}\end{subequations}";
    let layout = render(wrapped, &font(), 20.0, Mode::Display, &[]).unwrap();
    assert!(layout.drawing.is_some());
    assert!(drawn(wrapped).len() > drawn(r"\begin{align}a&=b\\c&=d\end{align}").len() / 2);
}

#[test]
fn the_position_of_an_array_is_read_and_not_drawn() {
    let body = r"a&b\\c&d";
    let plain = drawn(&format!(r"\begin{{array}}{{cc}}{body}\end{{array}}"));
    for position in ["t", "b", "c", " t "] {
        let latex = format!(r"\begin{{array}}[{position}]{{cc}}{body}\end{{array}}");
        assert_eq!(drawn(&latex), plain, "{position}");
    }
    assert!(render(r"\begin{array}[x]{cc}a&b\end{array}", &font(), 20.0, Mode::Display, &[]).is_err());
}
