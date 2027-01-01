use telegram_formulas::*;

const FONT: &str = "/../../packages/SwiftMath/Sources/SwiftMath/Resources/latinmodern-math.otf";

fn shapes(latex: &str) -> String {
    let font = Font::read(&std::fs::read(format!("{}{FONT}", env!("CARGO_MANIFEST_DIR"))).unwrap()).unwrap();
    let layout = render(latex, &font, 20.0, Mode::Display, &[]).unwrap_or_else(|error| panic!("{latex:?}: {error:?}"));
    let shape = |shape: &Shape| match *shape {
        Shape::Text { ref text, at, .. } => format!("{} {at:?};", &layout.text[text.start as usize..text.end as usize]),
        ref other => format!("{other:?};"),
    };
    layout.drawing.iter().flat_map(|drawing| &drawing.shapes).map(shape).collect()
}

#[test]
fn a_horizontal_box_reads_its_argument_as_text() {
    for (latex, same) in [
        ("x \\hbox{ if } y", "x \\text{ if } y"),
        ("\\hbox x", "\\text x"),
        ("x_{\\hbox{max value}}^2", "x_{\\text{max value}}^2"),
        ("\\frac{\\hbox{rise}}{\\hbox{run}}", "\\frac{\\text{rise}}{\\text{run}}"),
        ("\\begin{cases}1&\\hbox{if }x>0\\end{cases}", "\\begin{cases}1&\\text{if }x>0\\end{cases}"),
        ("\\hbox{area $x^2$}", "\\text{area $x^2$}"),
        ("\\hbox{}+1", "\\text{}+1"),
    ] {
        assert_eq!(shapes(latex), shapes(same), "{latex:?}");
    }
    assert!(read("\\hbox{a").is_err());
}
