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
fn a_function_of_russian_notation_is_upright_as_in_katex() {
    for name in ["tg", "ctg", "arctg", "arcctg", "cotg", "cosec", "sh", "ch", "th", "cth"] {
        for (before, after) in [("", " x"), ("2", "^2 x"), ("a+", "_1(t)")] {
            let latex = format!("{before}\\{name}{after}");
            let same = format!("{before}\\operatorname{{{name}}}{after}");
            assert_eq!(shapes(&latex), shapes(&same), "{latex:?}");
        }
    }
}
