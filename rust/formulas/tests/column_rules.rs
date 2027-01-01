use telegram_formulas::*;

const FONT: &str = "/../../packages/SwiftMath/Sources/SwiftMath/Resources/latinmodern-math.otf";

fn drawn(latex: &str) -> Drawing {
    let font = Font::read(&std::fs::read(format!("{}{FONT}", env!("CARGO_MANIFEST_DIR"))).unwrap()).unwrap();
    let layout = render(latex, &font, 20.0, Mode::Display, &[]).unwrap_or_else(|error| panic!("{latex}: {error:?}"));
    layout.drawing.unwrap_or_else(|| panic!("{latex}"))
}

fn lines(drawing: &Drawing) -> Vec<(Point, Point, f64)> {
    let line = |shape: &Shape| match *shape {
        Shape::Line { from, to, thickness, .. } => Some((from, to, thickness)),
        _ => None,
    };
    drawing.shapes.iter().filter_map(line).collect()
}

fn upright(drawing: &Drawing) -> Vec<[f64; 3]> {
    let is_upright = |(from, to, thickness): &(Point, Point, f64)| *thickness > to.x - from.x;
    let bar = |(from, to, height): (Point, Point, f64)| [(from.x + to.x) / 2.0, from.y - height / 2.0, from.y + height / 2.0];
    lines(drawing).into_iter().filter(is_upright).map(bar).collect()
}

#[test]
fn a_bar_between_column_letters_draws_a_vertical_rule() {
    let drawing = drawn(r"\begin{array}{cc|c}1&0&3\\0&1&4\end{array}");
    let [[x, bottom, top]] = upright(&drawing)[..] else { panic!("{:?}", lines(&drawing)) };
    assert!(x > drawing.width * 0.5 && x < drawing.width * 0.85, "{x} of {}", drawing.width);
    assert!(top - bottom > 40.0 && bottom >= -0.01 && top <= drawing.ascent + drawing.descent + 0.01, "{bottom} {top}");
    assert!(upright(&drawn(r"\begin{array}{ccc}1&0&3\\0&1&4\end{array}")).is_empty());
}

#[test]
fn outer_and_double_bars_stand_at_the_edges() {
    let drawing = drawn(r"\begin{array}{|c||c|}1&2\end{array}");
    let bars: Vec<f64> = upright(&drawing).iter().map(|bar| bar[0]).collect();
    assert_eq!(bars.len(), 4, "{bars:?}");
    assert!(bars[0] < 1.0 && bars[3] > drawing.width - 1.0, "{bars:?} of {}", drawing.width);
    assert!(bars[2] - bars[1] > 3.0 && bars[2] - bars[1] < 5.0, "{bars:?}");
}

#[test]
fn a_vertical_rule_meets_the_horizontal_ones() {
    let drawing = drawn(r"\begin{array}{|c|c|}\hline1&2\\\hline3&4\\\hline\end{array}");
    let flat: Vec<f64> = lines(&drawing).iter().filter(|line| line.2 < 2.0).map(|line| line.0.y).collect();
    let bars = upright(&drawing);
    assert_eq!((flat.len(), bars.len()), (3, 3), "{:?}", lines(&drawing));
    for [_, bottom, top] in bars {
        assert!((top - flat[0]).abs() < 1.0 && (bottom - flat[2]).abs() < 1.0, "{bottom} {top} {flat:?}");
    }
}
