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

#[test]
fn a_link_or_a_style_around_a_group_draws_only_the_group() {
    for wrapper in [
        r"\href{https://example.com/a?b=c&d#e}",
        r"\class{highlight}",
        r"\cssId{eq1}",
        r"\style{color: red; font-size: 2em}",
        r"\htmlClass{a b}",
    ] {
        assert_eq!(drawn(&format!(r"a+{wrapper}{{x^2}}=b")), drawn("a+{x^2}=b"), "{wrapper}");
        assert_eq!(drawn(&format!(r"\mathbf{{{wrapper}{{x}}}}")), drawn(r"\mathbf{x}"), "{wrapper} in a font");
    }
    assert_eq!(drawn(r"\frac{\href{u}{a}}{\class{c}{b}}"), drawn(r"\frac{a}{b}"));
}

#[test]
fn a_wrapper_with_a_broken_argument_is_refused() {
    for latex in [r"\class", r"\style{a", r"\cssId{a}{", r"\href{u}{x"] {
        assert!(read(latex).is_err(), "{latex}");
    }
}
