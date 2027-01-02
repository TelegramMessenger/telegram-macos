use telegram_formulas::*;

const FONT: &str = "/../../packages/SwiftMath/Sources/SwiftMath/Resources/latinmodern-math.otf";

fn height(latex: &str, mode: Mode) -> f64 {
    let font = Font::read(&std::fs::read(format!("{}{FONT}", env!("CARGO_MANIFEST_DIR"))).unwrap()).unwrap();
    let drawing = render(latex, &font, 20.0, mode, &[]).unwrap().drawing.unwrap();
    drawing.ascent + drawing.descent
}

#[test]
fn dbinom_and_tbinom_keep_their_size_on_any_line() {
    let [display, text] = [Mode::Display, Mode::Text].map(|mode| height(r"\binom{n}{k}", mode));
    assert!(display > text);
    for mode in [Mode::Display, Mode::Text] {
        assert_eq!(height(r"\dbinom{n}{k}", mode), display, "{mode:?}");
        assert_eq!(height(r"\tbinom{n}{k}", mode), text, "{mode:?}");
    }
}
