use telegram_formulas::*;

const FONT: &str = "/../../packages/SwiftMath/Sources/SwiftMath/Resources/latinmodern-math.otf";

fn font() -> Font {
    Font::read(&std::fs::read(format!("{}{FONT}", env!("CARGO_MANIFEST_DIR"))).unwrap()).unwrap()
}

fn words(latex: &str) -> String {
    let layout = render(latex, &font(), 20.0, Mode::Display, &[]).unwrap_or_else(|error| panic!("{latex}: {error:?}"));
    let text = |shape: &Shape| match shape {
        Shape::Text { text, .. } => &layout.text[text.start as usize..text.end as usize],
        _ => "",
    };
    layout.drawing.iter().flat_map(|drawing| &drawing.shapes).map(text).collect()
}

#[test]
fn units_of_the_gensymb_package_draw_their_signs() {
    for (name, sign) in [
        ("celsius", "\u{2103}"),
        ("ohm", "\u{2126}"),
        ("micro", "\u{B5}"),
        ("perthousand", "\u{2030}"),
        ("euro", "\u{20AC}"),
    ] {
        assert_eq!(words(&format!(r"5\{name}")), format!("5{sign}"), "{name}");
        assert_eq!(words(&format!(r"\text{{5\{name}}}")), format!("5{sign}"), "{name} in text");
        assert!(read_for_authoring(&format!(r"20\{name}")).is_some(), "{name}");
    }
    assert_eq!(words(r"25\,\celsius"), "25\u{2103}");
    assert_eq!(words(r"\degree\celsius"), "\u{B0}\u{2103}");
}
