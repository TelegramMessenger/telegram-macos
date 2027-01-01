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
fn subarray_stacks_lines_under_a_sum() {
    for (latex, same) in [
        (r"\sum_{\begin{subarray}{c}i<n\\j<m\end{subarray}}a", r"\sum_{\begin{smallmatrix}i<n\\j<m\end{smallmatrix}}a"),
        (r"\begin{subarray} { c } i \end{subarray}", r"\begin{smallmatrix}i\end{smallmatrix}"),
    ] {
        assert_eq!(shapes(latex), shapes(same), "{latex:?}");
    }
    assert_ne!(
        shapes(r"\sum_{\begin{subarray}{l}i\\j<m+1\end{subarray}}a"),
        shapes(r"\sum_{\begin{subarray}{c}i\\j<m+1\end{subarray}}a"),
    );
}

#[test]
fn subarray_has_one_column_that_is_left_or_centered() {
    let font = Font::read(&std::fs::read(format!("{}{FONT}", env!("CARGO_MANIFEST_DIR"))).unwrap()).unwrap();
    for latex in [
        r"\begin{subarray}i\end{subarray}",
        r"\begin{subarray}{r}i\end{subarray}",
        r"\begin{subarray}{lc}i\end{subarray}",
        r"\begin{subarray}{l}i&j\end{subarray}",
        r"\begin{subarray}{l}i",
    ] {
        assert!(render(latex, &font, 20.0, Mode::Display, &[]).is_err(), "{latex:?}");
    }
}
