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
fn alignat_is_typeset_as_aligned() {
    for (latex, same) in [
        (r"\begin{alignat}{2}a&=b&c&=d\\e&=f&g&=h\end{alignat}", r"\begin{aligned}a&=b&c&=d\\e&=f&g&=h\end{aligned}"),
        (r"\begin{alignat*}{1} x&=1 \end{alignat*}", r"\begin{aligned}x&=1\end{aligned}"),
        (r"\begin{alignedat} { 3 }a&=1&b&=2\end{alignedat}", r"\begin{aligned}a&=1&b&=2\end{aligned}"),
    ] {
        assert_eq!(shapes(latex), shapes(same), "{latex:?}");
    }
}

#[test]
fn alignat_needs_its_count_and_holds_no_more_columns() {
    let font = Font::read(&std::fs::read(format!("{}{FONT}", env!("CARGO_MANIFEST_DIR"))).unwrap()).unwrap();
    for latex in [
        r"\begin{alignat}a&=b\end{alignat}",
        r"\begin{alignat}{}a&=b\end{alignat}",
        r"\begin{alignat}{0}a&=b\end{alignat}",
        r"\begin{alignedat}{1}a&=b&c\end{alignedat}",
        r"\begin{alignat}{99999999999999999999}a\end{alignat}",
    ] {
        assert!(render(latex, &font, 20.0, Mode::Display, &[]).is_err(), "{latex:?}");
    }
}
