use telegram_formulas::*;

const FONT: &str = "/../../packages/SwiftMath/Sources/SwiftMath/Resources/latinmodern-math.otf";

fn laid_out(latex: &str) -> Layout {
    let font = Font::read(&std::fs::read(format!("{}{FONT}", env!("CARGO_MANIFEST_DIR"))).unwrap()).unwrap();
    render(latex, &font, 20.0, Mode::Display, &[]).unwrap_or_else(|error| panic!("{latex}: {error:?}"))
}

fn text_of(latex: &str) -> String {
    let layout = laid_out(latex);
    let drawing = layout.drawing.as_ref().unwrap_or_else(|| panic!("{latex}"));
    let texts = drawing.shapes.iter().filter_map(|shape| match shape {
        Shape::Text { text, .. } => Some(&layout.text[text.start as usize..text.end as usize]),
        _ => None,
    });
    texts.collect()
}

#[test]
fn ams_symbols_that_had_no_name_are_drawn_with_a_glyph() {
    for (name, sign) in [
        ("backepsilon", '\u{3F6}'),
        ("bigstar", '\u{2605}'),
        ("blacklozenge", '\u{29EB}'),
        ("circledS", '\u{24C8}'),
        ("Finv", '\u{2132}'),
        ("Game", '\u{2141}'),
        ("maltese", '\u{2720}'),
        ("precapprox", '\u{2AB7}'),
        ("succapprox", '\u{2AB8}'),
        ("subseteqq", '\u{2AC5}'),
        ("supseteqq", '\u{2AC6}'),
        ("pitchfork", '\u{22D4}'),
        ("dashrightarrow", '\u{21E2}'),
        ("dashleftarrow", '\u{21E0}'),
    ] {
        let layout = laid_out(&format!(r"a\{name} b"));
        assert!(layout.pieces.iter().all(|piece| piece.glyph != 0), "{name}");
        assert!(text_of(&format!(r"\{name}")).contains(sign), "{name}");
    }
    assert_eq!(text_of(r"\smallfrown"), text_of(r"\frown"));
    assert_eq!(text_of(r"\smallint"), text_of(r"\int"));
}

#[test]
fn text_symbols_work_in_math_as_they_do_in_text() {
    for (name, sign) in [
        ("textdegree", "\u{B0}"),
        ("textbackslash", "\\"),
        ("textunderscore", "_"),
        ("textbar", "|"),
        ("textless", "<"),
        ("textgreater", ">"),
        ("textbraceleft", "{"),
        ("textdollar", "$"),
        ("textpercent", "%"),
        ("textregistered", "\u{AE}"),
        ("texttrademark", "\u{2122}"),
        ("textcopyright", "\u{A9}"),
        ("textbullet", "\u{2022}"),
        ("texteuro", "\u{20AC}"),
        ("textpm", "\u{B1}"),
    ] {
        assert_eq!(text_of(&format!(r"\{name}")), sign, "{name}");
        assert_eq!(text_of(&format!(r"\text{{\{name}}}")), sign, "{name} in text");
    }
    assert!(render(r"\textnothing", &Font::read(&std::fs::read(format!("{}{FONT}", env!("CARGO_MANIFEST_DIR"))).unwrap()).unwrap(), 20.0, Mode::Display, &[]).is_err());
}

#[test]
fn blackboard_bold_packages_write_the_same_letters_as_mathbb() {
    for name in ["mathbbm", "mathds", "mathbbold"] {
        assert_eq!(text_of(&format!(r"\{name}{{R1}}")), text_of(r"\mathbb{R1}"), "{name}");
        assert_eq!(text_of(&format!(r"\{name} N")), text_of(r"\mathbb N"), "{name}");
    }
}

#[test]
fn vertical_delimiter_names_size_around_content() {
    for (open, close) in [("arrowvert", "arrowvert"), ("Arrowvert", "Arrowvert"), ("bracevert", "bracevert")] {
        let layout = laid_out(&format!(r"\left\{open}\frac{{a}}{{b}}\right\{close}"));
        assert!(layout.pieces.iter().all(|piece| piece.glyph != 0), "{open}");
        assert!(layout.drawing.is_some(), "{open}");
    }
}
