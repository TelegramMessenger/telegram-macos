use telegram_formulas::*;

const FONT: &str = "/../../packages/SwiftMath/Sources/SwiftMath/Resources/latinmodern-math.otf";

fn same(latex: &str, other: &str) {
    let font = Font::read(&std::fs::read(format!("{}{FONT}", env!("CARGO_MANIFEST_DIR"))).unwrap()).unwrap();
    let drawn = |source: &str| {
        let layout = render(source, &font, 20.0, Mode::Display, &[]).unwrap_or_else(|error| panic!("{source}: {error:?}"));
        let words = |range: &std::ops::Range<u32>| layout.text[range.start as usize..range.end as usize].to_owned();
        let shapes = layout.drawing.as_ref().into_iter().flat_map(|drawing| &drawing.shapes).map(|shape| match shape {
            Shape::Text { text, size, at, .. } => format!("{} {size} {at:?}", words(text)),
            other => format!("{other:?}"),
        });
        shapes.collect::<Vec<_>>()
    };
    assert_eq!(drawn(latex), drawn(other), "{latex}");
}

#[test]
fn double_brackets_and_corners_stand_without_left_and_right() {
    for latex in [r"\llbracket x\rrbracket", r"\ulcorner x\urcorner", r"\llcorner x\lrcorner"] {
        assert!(read(latex).is_ok(), "{latex}");
    }
}

#[test]
fn a_centred_colon_is_a_relation() {
    same(r"a\vcentcolon b", r"a:b");
}

#[test]
fn old_blackboard_letters_are_blackboard_letters() {
    same(r"\Bbb{R}^n", r"\mathbb{R}^n");
}

#[test]
fn a_modulus_in_parentheses_has_no_mod_word() {
    assert!(read(r"a\equiv b\pod{n}").is_ok());
    assert!(read(r"a\pod n").is_ok());
}
