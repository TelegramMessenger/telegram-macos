use telegram_formulas::*;

const FONT: &str = "/../../packages/SwiftMath/Sources/SwiftMath/Resources/latinmodern-math.otf";

fn drawn(latex: &str) -> String {
    let font = Font::read(&std::fs::read(format!("{}{FONT}", env!("CARGO_MANIFEST_DIR"))).unwrap()).unwrap();
    let layout = render(latex, &font, 20.0, Mode::Display, &[]).unwrap();
    let text = |shape: &Shape| match shape {
        Shape::Text { text, .. } => &layout.text[text.start as usize..text.end as usize],
        _ => "",
    };
    layout.drawing.iter().flat_map(|drawing| &drawing.shapes).map(text).collect()
}

#[test]
fn a_pasted_character_without_a_command_is_drawn() {
    for character in "ℝℕℤℚℂⁿⁱ⁻⁺ᵢₙ⅓⅔–—∛✓€№“”速＝（），𝑥𝔹".chars() {
        assert!(drawn(&format!("a {character}")).ends_with(character), "{character}");
    }
}

#[test]
fn an_inverse_keeps_its_minus() {
    assert!(drawn("x⁻¹").contains('⁻'));
}

#[test]
fn invisible_characters_stay_invisible() {
    for latex in ["a\u{200B}b", "a\u{2062}b", "a\u{FEFF}b", "a\u{A0}b", "a\u{3000}b"] {
        assert_eq!(drawn(latex), drawn("ab"), "{latex:?}");
    }
}
