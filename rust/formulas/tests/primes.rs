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
fn an_apostrophe_is_a_raised_prime() {
    for (written, meant) in [
        ("f'(x)", r"f^{\prime}(x)"),
        ("f''", "f^{″}"),
        ("f'''_n", "f^{‴}_n"),
        ("f''''", "f^{‴′}"),
        ("y'_1", r"y_1^{\prime}"),
        ("y_1'", r"y_1^{\prime}"),
        ("x'^2", r"x^{\prime 2}"),
        ("x' ^{n+1}", r"x^{\prime n+1}"),
        ("{a+b}'", r"{a+b}^{\prime}"),
        ("'x", r"{}^{\prime}x"),
        (r"\mathrm{d}'", r"\mathrm{d}^{\prime}"),
    ] {
        assert_eq!(drawn(written), drawn(meant), "{written}");
    }
    let text = drawn(r"\text{it's}");
    assert!(text.contains('\'') && !text.contains('\u{2032}'), "{text}");
}

#[test]
fn a_prime_in_a_script_takes_the_shape_that_the_font_has_for_scripts() {
    let font = Font::read(&std::fs::read(format!("{}{FONT}", env!("CARGO_MANIFEST_DIR"))).unwrap()).unwrap();
    let glyphs = |latex: &str| {
        let layout = render(latex, &font, 20.0, Mode::Display, &[]).unwrap();
        layout.letters.iter().map(|letter| letter.glyph).collect::<Vec<_>>()
    };
    let full = glyphs("\u{2032}")[0];
    for latex in ["f'", r"f^\prime", "f^\u{2032}", "x^{a'}"] {
        assert!(!glyphs(latex).contains(&full), "{latex}");
    }
    assert_eq!(glyphs(r"\prime"), [full]);
}
