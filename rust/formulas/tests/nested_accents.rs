use telegram_formulas::*;

const FONT: &str = "/../../packages/SwiftMath/Sources/SwiftMath/Resources/latinmodern-math.otf";

fn signs(latex: &str) -> Vec<f64> {
    let font = Font::read(&std::fs::read(format!("{}{FONT}", env!("CARGO_MANIFEST_DIR"))).unwrap()).unwrap();
    let layout = render(latex, &font, 20.0, Mode::Display, &[]).unwrap_or_else(|error| panic!("{latex}: {error:?}"));
    let shapes = layout.drawing.unwrap().shapes;
    let letter = shapes.iter().find_map(|shape| match shape {
        Shape::Text { at, .. } => Some(at.x),
        _ => None,
    });
    let place = |shape: &Shape| match shape {
        Shape::Sign { at, .. } => Some(((at.x - letter.unwrap()) * 100.0).round() / 100.0),
        _ => None,
    };
    shapes.iter().filter_map(place).collect()
}

#[test]
fn an_accent_over_an_accent_stands_above_the_letter() {
    for (outer, inner) in [("hat", "bar"), ("dot", "vec"), ("ddot", "vec"), ("bar", "dot"), ("tilde", "widehat")] {
        for letter in ["x", "r", "A", r"\mathbf{v}"] {
            let alone = signs(&format!(r"\{outer}{{{letter}}}"));
            let nested = signs(&format!(r"\{outer}{{\{inner}{{{letter}}}}}"));
            assert_eq!(nested.last(), alone.first(), r"\{outer} over \{inner} over {letter}");
        }
    }
    assert_eq!(signs(r"\hat{\bar{\dot{x}}}")[2], signs(r"\hat{x}")[0]);
}

#[test]
fn an_accent_over_several_letters_or_an_arrow_stands_in_the_middle() {
    assert_eq!(signs(r"\dot{\bar{xy}}")[1], signs(r"\dot{xy}")[0]);
    assert_eq!(signs(r"\dot{\overrightarrow{v}}"), [-5.15, 10.15]);
}
