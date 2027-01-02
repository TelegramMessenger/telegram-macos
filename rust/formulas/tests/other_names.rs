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
fn other_names_of_katex_draw_what_their_twins_draw() {
    for (name, twin) in [
        (r"a\gggtr b", r"a\ggg b"),
        (r"a\llless b", r"a\lll b"),
        (r"a\imageof b", "a\u{22B7} b"),
        (r"a\origof b", "a\u{22B6} b"),
        (r"a\Dagger b", "a\u{2021} b"),
        (r"a\And b", r"a\mathrel{\&}b"),
        (r"\left\lt x\right\gt", r"\left\langle x\right\rangle"),
        (r"a\nleqq b\ngeqq c", r"a\nleq b\ngeq c"),
        (r"a\lvertneqq b\gvertneqq c", r"a\lneqq b\gneqq c"),
        (r"\underbar{X}", r"\underline{X}"),
        (r"\TeX, \LaTeX, \KaTeX x", r"\text{TeX}, \text{LaTeX}, \text{KaTeX} x"),
        (r"\text{in \LaTeX}", r"\text{in \text{LaTeX}}"),
        (r"\weierp", r"\wp"),
        (r"\thetasym", r"\vartheta"),
        (r"\sect 5", r"\S 5"),
        (r"\mathsterling 5", r"\pounds 5"),
        (r"\varvdots", r"\vdots"),
        (r"\hearts\spades\clubs\diamonds", r"\heartsuit\spadesuit\clubsuit\diamondsuit"),
        (r"a\space b\nobreakspace c", r"a\ b\ c"),
        (r"a\newline b", r"a\\b"),
        (r"a\relax b\nobreak c", "abc"),
        (r"x^\relax 2", "x^2"),
    ] {
        same(name, twin);
    }
}
