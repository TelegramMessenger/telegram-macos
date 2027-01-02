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

#[test]
fn a_typed_asterisk_is_the_one_of_mathematics() {
    for (written, meant) in [("a*b", r"a\ast b"), ("f^*", r"f^\ast"), ("x_*", r"x_\ast"), ("(*)", r"(\ast)")] {
        assert_eq!(drawn(written), drawn(meant), "{written}");
    }
    assert!(drawn(r"\text{a*b}").contains('*'));
}
