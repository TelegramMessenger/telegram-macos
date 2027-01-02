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
fn a_command_draws_what_it_stands_for() {
    for (latex, same) in [
        ("x \\mbox{ if } y", "x \\text{ if } y"),
        ("\\pmb{x+1}", "\\boldsymbol{x+1}"),
        ("\\checkmark", "✓"),
        ("\\mathstrut x", "\\vphantom{(} x"),
        ("\\digamma", "ϝ"),
        ("\\Alpha\\Beta\\Epsilon\\Zeta\\Eta\\Iota\\Kappa", "ΑΒΕΖΗΙΚ"),
        ("\\Mu\\Nu\\Omicron\\Rho\\Tau\\Chi", "ΜΝΟΡΤΧ"),
    ] {
        assert_eq!(shapes(latex), shapes(same), "{latex:?}");
    }
}

#[test]
fn a_class_command_sets_the_spacing() {
    for name in ["mathord", "mathbin", "mathrel", "mathopen", "mathclose", "mathpunct", "mathinner"] {
        let drawn = shapes(&format!("a \\{name}{{+}} b"));
        assert!(drawn.contains('+') && drawn.contains('𝑏'), "{name}: {drawn}");
    }
    assert_eq!(shapes("a \\mathbin{\\circ} b"), shapes("a \\circ b"));
    assert_eq!(shapes("a \\mathrel{\\circ} b").matches("Point").count(), 3);
    assert_ne!(shapes("a \\mathrel{\\circ} b"), shapes("a \\circ b"));
    assert_ne!(shapes("a \\mathord{+} b"), shapes("a + b"));
    assert_ne!(shapes("a \\mathbin{x} b"), shapes("a x b"));
}

#[test]
fn a_binary_operator_command_is_drawn_where_it_is_ordinary() {
    for (before, after) in [("", "b"), ("a=", "b"), ("(", "b)"), ("x^{", "1}"), ("a", "=b"), ("a", "")] {
        let latex = format!("{before}\\mathbin{{-}}{after}");
        let same = format!("{before}\\mathord{{-}}{after}");
        assert_eq!(shapes(&latex), shapes(&same), "{latex:?}");
    }
}

#[test]
fn a_class_command_is_drawn_in_every_place() {
    for name in ["mathord", "mathbin", "mathrel", "mathopen", "mathclose", "mathpunct", "mathinner"] {
        for (before, after) in [("", "b"), ("a=", "b"), ("(", "b)"), ("x^{", "1}"), ("a", "=b"), ("a", "")] {
            let latex = format!("{before}\\{name}{{+}}{after}");
            assert!(shapes(&latex).contains('+'), "{latex:?}");
        }
    }
    for outer in ["mathord", "mathbin", "mathrel", "mathinner"] {
        for inner in ["mathbin", "mathrel"] {
            let latex = format!("a\\{outer}{{\\{inner}{{+}}}}b");
            assert!(shapes(&latex).contains('+'), "{latex:?}");
        }
    }
}

#[test]
fn a_grave_accent_command_in_text_draws_the_marked_letter() {
    for (latex, same) in [("\\text{tr\\`es}", "\\text{très}"), ("\\text{\\`{a}}", "\\text{à}")] {
        assert_eq!(shapes(latex), shapes(same), "{latex:?}");
    }
}

#[test]
fn a_row_end_before_the_end_of_an_environment_adds_no_row() {
    for (environment, rows) in [
        ("matrix", "a\\\\b"),
        ("pmatrix", "a&b\\\\c&d"),
        ("cases", "1&x>0\\\\0&x\\le0"),
        ("aligned", "a&=b\\\\c&=d"),
        ("align*", "a&=b"),
        ("gather", "a\\\\b"),
    ] {
        let plain = format!("\\begin{{{environment}}}{rows}\\end{{{environment}}}");
        for end in ["\\\\", "\\\\ ", "\\\\[4pt]\n", "\\cr "] {
            let latex = format!("\\begin{{{environment}}}{rows}{end}\\end{{{environment}}}");
            assert_eq!(shapes(&latex), shapes(&plain), "{latex:?}");
        }
    }
}
