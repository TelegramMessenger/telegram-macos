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
fn a_named_space_is_as_wide_as_in_katex() {
    for (latex, same) in [
        ("a\\enskip b", "a\\hskip0.5em b"),
        ("a\\negmedspace b", "a\\mkern-4mu b"),
        ("a\\negthickspace b", "a\\mkern-5mu b"),
        ("\\sum\\negthickspace\\sum", "\\sum\\mkern-5mu\\sum"),
        ("x^{a\\enskip b}_{\\negmedspace c}", "x^{a\\hskip0.5em b}_{\\mkern-4mu c}"),
        ("\\frac{a\\negthickspace b}{c}", "\\frac{a\\mkern-5mu b}{c}"),
        ("\\begin{matrix}a\\enskip&b\\end{matrix}", "\\begin{matrix}a\\hskip0.5em&b\\end{matrix}"),
        ("\\text{a\\enskip b}", "\\text{a\\enspace b}"),
    ] {
        assert_eq!(shapes(latex), shapes(same), "{latex:?}");
    }
}

#[test]
fn a_length_in_braces_is_read_as_in_katex() {
    for (latex, same) in [
        ("a\\kern{1em}b", "a\\kern1em b"),
        ("a\\mkern{-3mu}b", "a\\mkern-3mu b"),
        ("a\\mskip {10mu} b", "a\\mskip10mu b"),
        ("x^{a\\hskip{ .5em }b}", "x^{a\\hskip.5em b}"),
        ("\\text{a\\kern{1em}b}", "\\text{a\\quad{}b}"),
    ] {
        assert_eq!(shapes(latex), shapes(same), "{latex:?}");
    }
}
