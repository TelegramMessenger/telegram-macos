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
fn a_music_or_card_sign_is_drawn_as_its_character() {
    for (latex, same) in [
        ("\\flat\\natural\\sharp", "♭♮♯"),
        ("\\clubsuit\\diamondsuit\\heartsuit\\spadesuit", "♣♢♡♠"),
        ("C^\\sharp_\\flat+B\\flat", "C^♯_♭+B♭"),
        ("\\frac{\\heartsuit}{\\spadesuit}", "\\frac{♡}{♠}"),
        ("\\begin{matrix}\\clubsuit&\\natural\\end{matrix}", "\\begin{matrix}♣&♮\\end{matrix}"),
        ("\\sqrt{\\diamondsuit}", "\\sqrt{♢}"),
    ] {
        assert_eq!(shapes(latex), shapes(same), "{latex:?}");
    }
}
