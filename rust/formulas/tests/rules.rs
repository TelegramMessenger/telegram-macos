use telegram_formulas::*;

const FONT: &str = "/../../packages/SwiftMath/Sources/SwiftMath/Resources/latinmodern-math.otf";

fn drawn(latex: &str) -> Layout {
    let font = Font::read(&std::fs::read(format!("{}{FONT}", env!("CARGO_MANIFEST_DIR"))).unwrap()).unwrap();
    render(latex, &font, 20.0, Mode::Display, &[]).unwrap_or_else(|error| panic!("{latex}: {error:?}"))
}

fn bars(latex: &str) -> Vec<[f64; 4]> {
    let drawing = drawn(latex).drawing.unwrap_or_else(|| panic!("{latex}"));
    let round = |value: f64| (value * 100.0).round() / 100.0;
    let bar = |shape: &Shape| match *shape {
        Shape::Line { from, to, thickness, .. } => Some([from.x, to.x, from.y, thickness].map(round)),
        _ => None,
    };
    drawing.shapes.iter().filter_map(bar).collect()
}

fn size(latex: &str) -> [f64; 3] {
    let drawing = drawn(latex).drawing.unwrap_or_else(|| panic!("{latex}"));
    [drawing.width, drawing.ascent, drawing.descent].map(|value| (value * 100.0).round() / 100.0)
}

#[test]
fn a_rule_is_a_filled_box_of_the_given_size() {
    assert_eq!(size(r"\rule{1em}{2em}"), [20.0, 40.0, 0.0]);
    assert_eq!(bars(r"\rule{1em}{2em}"), [[0.0, 20.0, 20.0, 40.0]]);
    assert_eq!(size(r"\rule[-0.5em]{1em}{2em}"), [20.0, 30.0, 10.0]);
    assert_eq!(size(r"\rule [ 1em ] {1em} {1em}"), [20.0, 40.0, 0.0]);
    assert_eq!(bars(r"\rule{3em}{0.4pt}"), [[0.0, 60.0, 0.42, 0.83]]);
    assert_eq!(size(r"x^{\rule{1em}{1em}}").first(), size(r"x^{\rule{1em}{1em}{}}").first());
    assert_eq!(bars(r"x^{\rule{1em}{1em}}")[0][3], 20.0);
    assert!(bars(r"\large\rule{1em}{1em}")[0][3] > 20.0);
    assert_eq!(bars(r"x^{y^{\rule{1em}{1em}}}")[0][3], 20.0);
}

#[test]
fn the_rules_of_booktabs_are_drawn_as_hline() {
    let booktabs = r"\begin{array}{cc}\toprule a&b\\ \midrule c&d\\ \bottomrule\end{array}";
    let plain = r"\begin{array}{cc}\hline a&b\\ \hline c&d\\ \hline\end{array}";
    assert_eq!(bars(booktabs), bars(plain));
    assert_eq!(size(booktabs), size(plain));
    assert_eq!(bars(plain).len(), 3);
}

#[test]
fn an_empty_rule_keeps_its_space_and_draws_nothing() {
    assert_eq!(size(r"\rule{0pt}{2em}"), [0.0, 40.0, 0.0]);
    assert!(bars(r"\rule{0pt}{2em}").is_empty());
    assert!(bars(r"a\rule{-1em}{1em}b").is_empty());
}

#[test]
fn a_rule_without_its_two_lengths_is_refused() {
    for latex in [r"\rule", r"\rule{1em}", r"\rule{1em}{}", r"\rule{1}{2}", r"\rule[1em{1em}{1em}", r"\rule{1em}{1em"] {
        assert!(read(latex).is_err(), "{latex:?}");
    }
}

#[test]
fn an_answer_line_keeps_its_length_beside_a_script() {
    let line = r"\rule{1em}{0.4pt}";
    let plain = bars(line);
    for script in ["^2", "_i", "_i^2"] {
        let latex = format!("{line}{script}");
        let marked = bars(&latex);
        assert_eq!(marked[0][..2], plain[0][..2], "{latex}");
        assert!(size(&latex)[0] > size(line)[0], "{latex}");
    }
}
