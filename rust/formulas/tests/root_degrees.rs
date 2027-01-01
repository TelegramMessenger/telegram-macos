use telegram_formulas::*;

const FONT: &str = "/../../packages/SwiftMath/Sources/SwiftMath/Resources/latinmodern-math.otf";

fn drawn(latex: &str) -> Drawing {
    let font = Font::read(&std::fs::read(format!("{}{FONT}", env!("CARGO_MANIFEST_DIR"))).unwrap()).unwrap();
    let layout = render(latex, &font, 20.0, Mode::Display, &[]).unwrap_or_else(|error| panic!("{latex}: {error:?}"));
    layout.drawing.unwrap()
}

fn text_sizes(latex: &str) -> Vec<f64> {
    let size = |shape: &Shape| match shape {
        Shape::Text { size, .. } => Some(*size),
        _ => None,
    };
    drawn(latex).shapes.iter().filter_map(size).collect()
}

fn bar_height(drawing: &Drawing) -> f64 {
    let mut heights = drawing.shapes.iter().filter_map(|shape| match shape {
        Shape::Line { from, has_round_ends: true, .. } => Some(from.y - drawing.descent),
        _ => None,
    });
    (heights.next_back().unwrap() * 100.0).round() / 100.0
}

#[test]
fn a_degree_is_half_as_large_as_the_text() {
    assert_eq!(text_sizes(r"\sqrt[3]{8}"), [20.0, 10.0]);
    assert_eq!(text_sizes(r"\sqrt[n]{x}"), [20.0, 10.0]);
    assert_eq!(text_sizes(r"\sqrt[\frac12]{3}"), [20.0, 10.0, 10.0]);
    assert_eq!(text_sizes(r"x^{\sqrt[3]{2}}"), [20.0, 14.0, 7.0]);
}

#[test]
fn a_tall_degree_fits_and_keeps_the_bar_in_place() {
    for radicand in ["3", "x", "xy"] {
        let plain = drawn(&format!(r"\sqrt{{{radicand}}}"));
        for degree in ["3", "b", r"\frac{\frac12}{3}"] {
            let latex = format!(r"\sqrt[{degree}]{{{radicand}}}");
            let root = drawn(&latex);
            assert_eq!(bar_height(&root), bar_height(&plain), "{latex}");
            assert_eq!(root.ascent > plain.ascent, degree.contains("frac"), "{latex}");
        }
    }
}
