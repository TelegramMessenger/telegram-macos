use telegram_formulas::*;

const FONT: &str = "/../../packages/SwiftMath/Sources/SwiftMath/Resources/latinmodern-math.otf";

fn drawn(latex: &str) -> String {
    let font = Font::read(&std::fs::read(format!("{}{FONT}", env!("CARGO_MANIFEST_DIR"))).unwrap()).unwrap();
    let layout = render(latex, &font, 20.0, Mode::Display, &[]).unwrap_or_else(|error| panic!("{latex}: {error:?}"));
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

#[test]
fn a_plain_matrix_is_drawn_as_the_environment() {
    for (plain, environment) in [
        (r"\matrix{a&b\cr c&d}", r"\begin{matrix}a&b\\c&d\end{matrix}"),
        (r"\matrix{a&b\cr c&d\cr}", r"\begin{matrix}a&b\\c&d\end{matrix}"),
        (r"\pmatrix{x_{1}\cr {y}^{2}\cr }", r"\begin{pmatrix}x_{1}\\{y}^{2}\end{pmatrix}"),
        (r"\pmatrix {1&0\\0&1}+a", r"\begin{pmatrix}1&0\\0&1\end{pmatrix}+a"),
        (r"A=\left(\matrix{\matrix{a\cr b}&\frac{1}{2}}\right)", r"A=\left(\begin{matrix}\begin{matrix}a\\b\end{matrix}&\frac{1}{2}\end{matrix}\right)"),
    ] {
        assert_eq!(drawn(plain), drawn(environment), "{plain:?}");
    }
}

#[test]
fn an_open_plain_matrix_is_refused() {
    for latex in [r"\matrix a", r"\matrix{a&b", r"\pmatrix{a\cr"] {
        assert!(read(latex).is_err(), "{latex:?}");
    }
    assert!(read(r"\substack{a\\b}+\begin{matrix}c\end{matrix}").is_ok());
}
