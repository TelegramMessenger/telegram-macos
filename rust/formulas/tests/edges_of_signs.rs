use telegram_formulas::*;

const FONT: &str = "/../../packages/SwiftMath/Sources/SwiftMath/Resources/latinmodern-math.otf";

fn font() -> Font {
    Font::read(&std::fs::read(format!("{}{FONT}", env!("CARGO_MANIFEST_DIR"))).unwrap()).unwrap()
}

fn drawn(latex: &str) -> Drawing {
    let layout = render(latex, &font(), 20.0, Mode::Display, &[]).unwrap_or_else(|error| panic!("{latex}: {error:?}"));
    layout.drawing.unwrap()
}

fn rounded(value: f64) -> f64 {
    (value * 100.0).round() / 100.0
}

fn letters(latex: &str) -> Vec<f64> {
    let place = |shape: &Shape| match shape {
        Shape::Text { at, .. } => Some(at.x),
        _ => None,
    };
    drawn(latex).shapes.iter().filter_map(place).collect()
}

#[test]
fn a_sign_wider_than_its_letter_has_room_at_the_edge() {
    let sizes = [
        (r"\vec{i}", 10.94, 2.02),
        (r"\hat{i}", 8.58, 0.0),
        (r"\hat{l}", 7.32, 0.0),
        (r"\bar{i}", 8.54, 0.0),
        ("p", 10.7, 0.64),
        ("j", 8.5, 0.26),
        (r"\! x", 10.86, -0.58),
    ];
    for (latex, width, start) in sizes {
        assert_eq!((rounded(drawn(latex).width), rounded(letters(latex)[0])), (width, start), "{latex}");
    }
}

#[test]
fn a_sign_over_a_narrow_letter_does_not_move_its_neighbours() {
    for mark in ["hat", "vec", "bar", "dddot"] {
        let latex = format!(r"a\{mark}{{i}}b");
        assert_eq!(letters(&latex).into_iter().map(rounded).collect::<Vec<_>>(), [0.0, 10.58, 17.48], "{mark}");
        assert_eq!(rounded(drawn(&latex).width), 26.06, "{mark}");
    }
}

#[test]
fn a_sign_that_fits_keeps_the_size_of_the_formula() {
    for (latex, width) in [("x", 11.44), (r"\hat{x}", 11.44), ("a+b", 43.61), (r"\sum", 28.88)] {
        assert_eq!(rounded(drawn(latex).width), width, "{latex}");
    }
}
