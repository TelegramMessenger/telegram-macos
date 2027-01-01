use telegram_formulas::*;

const FONT: &str = "/../../packages/SwiftMath/Sources/SwiftMath/Resources/latinmodern-math.otf";

fn drawn(latex: &str) -> String {
    let font = Font::read(&std::fs::read(format!("{}{FONT}", env!("CARGO_MANIFEST_DIR"))).unwrap()).unwrap();
    let layout = render(latex, &font, 20.0, Mode::Display, &[]).unwrap();
    let drawing = layout.drawing.unwrap();
    let shown = |shape: &Shape| match shape {
        Shape::Text { text, at, .. } => format!("{} {at:?};", &layout.text[text.start as usize..text.end as usize]),
        shape => format!("{shape:?};"),
    };
    format!("{} {}", drawing.width, drawing.shapes.iter().map(shown).collect::<String>())
}

#[test]
fn a_letter_with_a_combining_mark_is_drawn_like_its_command() {
    let pairs = [
        ("x\u{304}", r"\bar{x}"),
        ("v\u{20D7}", r"\vec{v}"),
        ("p\u{302}", r"\hat{p}"),
        ("q\u{307}", r"\dot{q}"),
        ("z\u{30C}", r"\check{z}"),
    ];
    for (pasted, command) in pairs {
        assert_eq!(drawn(pasted), drawn(command), "{pasted}");
    }
}
