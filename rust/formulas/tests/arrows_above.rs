use telegram_formulas::*;

const FONT: &str = "/../../packages/SwiftMath/Sources/SwiftMath/Resources/latinmodern-math.otf";

fn laid_out(latex: &str) -> Layout {
    let font = Font::read(&std::fs::read(format!("{}{FONT}", env!("CARGO_MANIFEST_DIR"))).unwrap()).unwrap();
    render(latex, &font, 20.0, Mode::Display, &[]).unwrap_or_else(|error| panic!("{latex}: {error:?}"))
}

fn rounded(length: f64) -> f64 {
    (length * 100.0).round() / 100.0
}

fn starts(latex: &str) -> Vec<(char, f64)> {
    let layout = laid_out(latex);
    let start = |shape: &Shape| match shape {
        Shape::Text { text, at, .. } => (layout.text[text.start as usize..].chars().next().unwrap(), rounded(at.x)),
        Shape::Sign { at, .. } => ('→', rounded(at.x)),
        shape => panic!("{latex}: {shape:?}"),
    };
    layout.drawing.as_ref().unwrap().shapes.iter().map(start).collect()
}

fn width(latex: &str) -> f64 {
    rounded(laid_out(latex).drawing.unwrap().width)
}

#[test]
fn an_arrow_wider_than_its_letter_has_room_on_both_sides() {
    for arrow in [r"\overrightarrow", r"\overleftarrow", r"\overleftrightarrow"] {
        assert_eq!(width(&format!("{arrow}{{v}}")), 20.0, "{arrow}");
        assert_eq!(starts(&format!("{arrow}{{v}}")), [('𝑣', 5.15), ('→', 0.0)], "{arrow}");
    }
    assert_eq!(starts(r"u\overrightarrow{v}w"), [('𝑢', 0.0), ('𝑣', 16.59), ('→', 11.44), ('𝑤', 31.44)]);
    assert_eq!(width(r"\frac{\overrightarrow{v}}{2}"), 20.0);
}

#[test]
fn an_arc_is_stretched_over_its_letters() {
    for arc in [r"\overparen", r"\wideparen", r"\overarc"] {
        for letters in ["M", "AB", "ABCDEF"] {
            let latex = format!("{arc}{{{letters}}}");
            assert!((width(letters)..=width(letters) + 10.1).contains(&width(&latex)), "{latex}");
            assert!(starts(&latex).iter().any(|(drawn, _)| *drawn == '\u{2192}'), "{latex}");
        }
    }
}

#[test]
fn an_exponent_stands_beside_the_arrow() {
    assert_eq!(starts(r"\overrightarrow{v}_1^2"), [('𝑣', 5.15), ('→', 0.0), ('2', 20.0), ('1', 20.0)]);
}

#[test]
fn an_exponent_beside_an_arrow_is_as_high_as_beside_a_letter() {
    let heights = |base: &str, scripts: &str| {
        let place = |shape: &Shape| match shape {
            Shape::Text { at, .. } => Some(at.y),
            _ => None,
        };
        let shapes = laid_out(&format!("x{base}{scripts}")).drawing.unwrap().shapes;
        let heights: Vec<_> = shapes.iter().filter_map(place).collect();
        let first = heights.len() - scripts.len() / 2;
        heights[first..].iter().map(|height| rounded(height - heights[0])).collect::<Vec<_>>()
    };
    for base in ["v", "AB", "ABCDEFGH", r"\frac{a}{b}"] {
        for scripts in ["^2", "_1", "_1^2"] {
            assert_eq!(
                heights(&format!(r"\overrightarrow{{{base}}}"), scripts),
                heights("v", scripts),
                "{base}{scripts}"
            );
        }
    }
}

#[test]
fn a_short_labeled_arrow_is_not_wider_than_its_parts() {
    assert_eq!(width(r"\xhookrightarrow{i}"), 32.71);
    assert_eq!(width(r"\overbrace{x_1+x_2}"), 62.45);
}

#[test]
fn a_long_sign_over_letters_of_a_whole_width_adds_nothing_to_it() {
    for latex in [r"\overrightarrow{AA}", r"\overrightarrow{111}", r"\overbrace{AAAAAAAAAA}"] {
        let drawing = laid_out(latex).drawing.unwrap();
        assert_eq!(drawing.width, drawing.width.round(), "{latex}");
    }
}

#[test]
fn a_long_arrow_is_as_wide_as_its_letters_and_keeps_its_head() {
    for letters in ["AB", "ABC", "ABCDEFGH"] {
        let layout = laid_out(&format!(r"\overrightarrow{{{letters}}}"));
        let arrow = layout.drawing.unwrap();
        assert!((arrow.width - width(letters)).abs() < 0.01, "{letters}: {}", arrow.width);
        let stretch = |shape: &Shape| match shape {
            Shape::Sign { stretch, .. } => Some(*stretch > 1.0),
            _ => None,
        };
        let is_stretched: Vec<_> = arrow.shapes.iter().filter_map(stretch).collect();
        assert_eq!(is_stretched, [false, true, false], "{letters}");
    }
}
