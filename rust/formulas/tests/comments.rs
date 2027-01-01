use telegram_formulas::*;

const FONT: &str = "/../../packages/SwiftMath/Sources/SwiftMath/Resources/latinmodern-math.otf";

fn shapes(latex: &str) -> String {
    let font = Font::read(&std::fs::read(format!("{}{FONT}", env!("CARGO_MANIFEST_DIR"))).unwrap()).unwrap();
    let layout = render(latex, &font, 20.0, Mode::Display, &[]).unwrap();
    let shape = |shape: &Shape| match *shape {
        Shape::Text { ref text, at, .. } => format!("{} {at:?};", &layout.text[text.start as usize..text.end as usize]),
        ref other => format!("{other:?};"),
    };
    layout.drawing.iter().flat_map(|drawing| &drawing.shapes).map(shape).collect()
}

#[test]
fn a_comment_is_not_drawn() {
    for (latex, same) in [
        ("x = 1 % note", "x = 1"),
        ("% first\nx + y", "x + y"),
        ("a + % } \\frac\r\n b", "a + b"),
        ("x^% two\n2", "x^2"),
        ("\\frac% top\n{1}% bottom\n{2}", "\\frac{1}{2}"),
        ("a \\\\% next\n b", "a \\\\ b"),
    ] {
        assert_eq!(shapes(latex), shapes(same), "{latex:?}");
    }
}

#[test]
fn a_percentage_keeps_what_follows_it() {
    assert_eq!(shapes("50% of x"), shapes("50 of x"));
    assert_ne!(shapes("50% of x"), shapes("50"));
    assert_ne!(shapes("50\\% of x"), shapes("50 of x"));
    assert_ne!(shapes("x \\% y"), shapes("x"));
    assert_ne!(shapes("\\text{a % b}"), shapes("\\text{a }"));
}
