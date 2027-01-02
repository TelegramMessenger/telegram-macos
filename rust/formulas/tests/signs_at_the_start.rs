use telegram_formulas::*;

const FONT: &str = "/../../packages/SwiftMath/Sources/SwiftMath/Resources/latinmodern-math.otf";

fn texts(latex: &str) -> Vec<String> {
    let font = Font::read(&std::fs::read(format!("{}{FONT}", env!("CARGO_MANIFEST_DIR"))).unwrap()).unwrap();
    let layout = render(latex, &font, 20.0, Mode::Display, &[]).unwrap_or_else(|error| panic!("{latex}: {error:?}"));
    let drawing = layout.drawing.unwrap_or_else(|| panic!("{latex}"));
    let text = |shape: &Shape| match shape {
        Shape::Text { text, .. } => Some(layout.text[text.start as usize..text.end as usize].to_owned()),
        _ => None,
    };
    drawing.shapes.iter().filter_map(text).filter(|text| !text.is_empty()).collect()
}

#[test]
fn a_minus_before_the_first_number_stands_at_it() {
    for (latex, expected) in [
        (r"\begin{pmatrix}-1&0\\0&-1\end{pmatrix}", &["−1", "0", "0", "−1"][..]),
        (r"\begin{cases}-3&a\\3&b\end{cases}", &["−3", "𝑎", "3", "𝑏"]),
        (r"\begin{array}{c}-\end{array}", &["−"]),
        (r"\dfrac{-5}{2}", &["−5", "2"]),
        (r"\(-1\)", &["−1"]),
        (r"$+7$", &["+7"]),
        (r"\displaystyle-4", &["−4"]),
        (r"\quad-4", &["−4"]),
        (r"x=\,-1", &["𝑥", "=", "−1"]),
        (r"(\;\pm1)", &["(", "±1", ")"]),
    ] {
        assert_eq!(texts(latex), expected, "{latex}");
    }
}

#[test]
fn a_minus_after_a_space_or_a_style_still_subtracts() {
    for (latex, same) in [
        (r"2\,-1", "2-1"),
        (r"2\displaystyle-1", "2-1"),
        (r"\(2-1\)", "2-1"),
        (r"\begin{matrix}2-1\end{matrix}", "2-1"),
        (r"\begin{aligned}2&-1\end{aligned}", "2-1"),
    ] {
        assert_eq!(texts(latex), ["2", "−", "1"], "{latex}");
        assert_eq!(texts(same), ["2", "−", "1"], "{same}");
    }
}
