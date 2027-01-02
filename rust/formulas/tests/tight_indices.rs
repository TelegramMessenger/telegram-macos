use telegram_formulas::*;

const FONT: &str = "/../../packages/SwiftMath/Sources/SwiftMath/Resources/latinmodern-math.otf";

fn gaps(latex: &str) -> Vec<f64> {
    let font = Font::read(&std::fs::read(format!("{}{FONT}", env!("CARGO_MANIFEST_DIR"))).unwrap()).unwrap();
    let layout = render(latex, &font, 18.0, Mode::Display, &[]).unwrap_or_else(|error| panic!("{latex}: {error:?}"));
    let drawing = layout.drawing.unwrap_or_else(|| panic!("{latex}"));
    let text = |shape: &Shape| match shape {
        Shape::Text { letters, size, at, .. } => {
            let letters = &layout.letters[letters.start as usize..letters.end as usize];
            let advance = letters.iter().map(|letter| f64::from(letter.advance)).sum::<f64>() * size / 1000.0;
            Some((*size, at.x, at.x + advance))
        }
        _ => None,
    };
    let texts: Vec<_> = drawing.shapes.iter().filter_map(text).collect();
    let same_line = texts.windows(2).filter(|pair| pair[0].0 == pair[1].0);
    same_line.map(|pair| ((pair[1].1 - pair[0].2) * 100.0).round() / 100.0).collect()
}

#[test]
fn relations_and_binary_signs_have_no_side_space_in_an_index() {
    for latex in [r"\,_{i=1}", r"\,^{n+1}", r"\,_{\,_{k<m}}", r"{\scriptstyle i=1}", r"\,_{i\in A}", r"\,_{a\cdot b}"] {
        assert_eq!(gaps(latex), [0.0, 0.0], "{latex}");
    }
}

#[test]
fn relations_and_binary_signs_keep_their_side_space_in_a_line() {
    for (latex, gap) in [("i=1", 5.0), ("n+1", 4.0), (r"\frac{n+1}{}", 4.0), (r"\textstyle i=1", 5.0)] {
        assert_eq!(gaps(latex), [gap, gap], "{latex}");
    }
}
