use telegram_formulas::*;

const FONT: &str = "/../../packages/SwiftMath/Sources/SwiftMath/Resources/latinmodern-math.otf";

fn drawn(latex: &str) -> String {
    let font = Font::read(&std::fs::read(format!("{}{FONT}", env!("CARGO_MANIFEST_DIR"))).unwrap()).unwrap();
    let layout = render(latex, &font, 20.0, Mode::Display, &[]).unwrap_or_else(|error| panic!("{latex}: {error:?}"));
    let shapes = layout.drawing.iter().flat_map(|drawing| &drawing.shapes).map(|shape| match shape {
        Shape::Text { text, size, at, .. } => {
            format!("{} {size} {at:?}", &layout.text[text.start as usize..text.end as usize])
        }
        other => format!("{other:?}"),
    });
    shapes.collect::<Vec<_>>().join("\n")
}

fn same(written: &str, meant: &str) {
    assert_eq!(drawn(written), drawn(meant), "{written}");
}

#[test]
fn an_expectation_value_of_physics_is_drawn() {
    same(r"\ev{A}", r"\left\langle A\right\rangle");
    same(r"\ev{A}{\psi}", r"\left\langle\psi\middle|A\middle|\psi\right\rangle");
    same(r"\expval{A}{\frac12}", r"\left\langle\frac12\middle|A\middle|\frac12\right\rangle");
    same(r"\ev*{A}{\psi}", r"\langle\psi|A|\psi\rangle");
    same(r"\ev*{A}", r"\langle A\rangle");
    same(r"\vev{\phi^2}", r"\left\langle0\middle|\phi^2\middle|0\right\rangle");
    same(r"\vev*{A}", r"\langle0|A|0\rangle");
    same(r"\expval{A}+1", r"\left\langle A\right\rangle+1");
}
